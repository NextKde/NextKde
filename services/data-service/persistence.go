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

// Leave the original in place until the first atomic save. A crash between
// recovery and that save must not turn the next startup into a first run.
func keepDamagedState(path string, raw []byte) error {
	backup := path + ".damaged"
	f, err := os.OpenFile(backup, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if errors.Is(err, os.ErrExist) {
		// Preserve earlier recoveries. Never follow a link or replace a directory.
		if info, statErr := os.Lstat(backup); statErr == nil && info.Mode().IsRegular() {
			f, err = os.CreateTemp(filepath.Dir(path), filepath.Base(backup)+".*")
		}
	}
	if err != nil {
		return err
	}
	if _, err = f.Write(raw); err == nil {
		err = f.Sync()
	}
	if err = errors.Join(err, f.Close()); err != nil {
		_ = os.Remove(f.Name())
		return err
	}
	fmt.Fprintln(os.Stderr, "kept damaged state in", f.Name())
	return nil
}

func (s *Service) blockPersistence(err error) {
	s.persistenceBlocked = true
	fmt.Fprintln(os.Stderr, "state and snapshot writes disabled until restart:", err)
}

// ReadFile also returns ENOENT for a dangling link, which must be preserved.
func missingEntry(path string, err error) bool {
	if !errors.Is(err, os.ErrNotExist) {
		return false
	}
	_, statErr := os.Lstat(path)
	return errors.Is(statErr, os.ErrNotExist)
}

func (s *Service) loadState() {
	raw, err := os.ReadFile(s.statePath)
	if missingEntry(s.statePath, err) {
		return
	}
	if err != nil {
		// A failed read may have returned only a prefix. Never back that up
		// as if it were the complete file, or move the unreadable entry.
		s.blockPersistence(err)
	} else {
		// Unmarshalling null directly into a struct succeeds without loading it.
		state := &s.state
		err = json.Unmarshal(raw, &state)
		if err == nil && state != nil {
			return
		}
		if len(raw) > 0 {
			if backupErr := keepDamagedState(s.statePath, raw); backupErr != nil {
				s.blockPersistence(backupErr)
			}
		}
		// Only a field error leaves a partially usable object. A top-level
		// array or scalar needs the same snapshot fallback as truncated JSON.
		var wrongType *json.UnmarshalTypeError
		if errors.As(err, &wrongType) && wrongType.Field != "" {
			return
		}
	}
	var snapshot Snapshot
	raw, err = os.ReadFile(s.snapshotPath)
	if err != nil {
		if !missingEntry(s.snapshotPath, err) {
			s.blockPersistence(err)
		}
		return
	}
	if err := json.Unmarshal(raw, &snapshot); err != nil {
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
	if s.persistenceBlocked {
		s.mu.Unlock()
		return
	}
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
