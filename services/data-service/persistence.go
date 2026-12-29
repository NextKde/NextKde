package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"time"
)

func writeJSONBytes(path string, raw []byte) error {
	if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
		return err
	}
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, raw, 0644); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

// loadState reads what the last run stored. The service replaces both files
// right after the start, so a state.json that cannot be read is put aside
// first, and snapshot.json, the other copy of the same data, is used instead.
func (s *Service) loadState() {
	raw, err := os.ReadFile(s.statePath)
	if errors.Is(err, os.ErrNotExist) {
		return
	}
	if err == nil {
		if err = json.Unmarshal(raw, &s.state); err == nil {
			return
		}
	}
	fmt.Fprintln(os.Stderr, "cannot read", s.statePath+":", err)
	if raw == nil || len(raw) > 0 { // An empty file holds nothing worth keeping.
		if err := os.Rename(s.statePath, s.statePath+".damaged"); err != nil {
			fmt.Fprintln(os.Stderr, "cannot keep it as a copy:", err)
		}
	}
	// A single value of the wrong type does not stop the others from loading.
	var wrongType *json.UnmarshalTypeError
	if errors.As(err, &wrongType) {
		return
	}
	var snapshot Snapshot
	if raw, err = os.ReadFile(s.snapshotPath); err == nil {
		err = json.Unmarshal(raw, &snapshot)
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "cannot read", s.snapshotPath+":", err)
		return
	}
	s.state = State{
		Metrics:  snapshot.Metrics,
		Activity: snapshot.Activity,
		Desktop:  snapshot.Desktop,
		Weather:  snapshot.Weather,
	}
}

// persist marshals state.json and snapshot.json under s.mu — the same
// sanctioned pattern as snapshotResult — so the encoder never iterates maps
// or slices that concurrent writers mutate, then performs the actual disk
// writes after releasing the lock so no blocking IO stalls state updates.
func (s *Service) persist() {
	// Serialize snapshot capture and both renames. Concurrent callers otherwise
	// share the same .tmp paths and may overwrite newer state with an older copy.
	s.persistMu.Lock()
	defer s.persistMu.Unlock()
	s.mu.Lock()
	s.settle(time.Now())
	snapshot := Snapshot{
		SchemaVersion: 1,
		GeneratedAt:   time.Now().UnixMilli(),
		Metrics:       s.state.Metrics,
		Activity:      s.state.Activity,
		Desktop:       s.state.Desktop,
		Weather:       s.state.Weather,
	}
	stateRaw, stateErr := json.Marshal(s.state)
	snapshotRaw, snapshotErr := json.Marshal(snapshot)
	s.mu.Unlock()
	if stateErr == nil {
		_ = writeJSONBytes(s.statePath, stateRaw)
	}
	// snapshot.json stays written for backward compatibility: the external
	// kos-weather app reads it as its offline fallback.
	if snapshotErr == nil {
		_ = writeJSONBytes(s.snapshotPath, snapshotRaw)
	}
}
