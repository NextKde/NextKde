package main

import (
	"os"
	"testing"
)

// storedService starts a service in an empty directory and saves one city and
// one day of usage, as a session leaves them behind.
func storedService(t *testing.T) *Service {
	t.Helper()
	t.Setenv("XDG_STATE_HOME", t.TempDir())
	s := newService()
	lisbon := WeatherLocation{ID: "lisbon", Name: "Lisbon", Latitude: 38.72, Longitude: -9.14}
	s.state.Weather.Location = lisbon
	s.state.Weather.Locations = []WeatherLocation{lisbon}
	s.state.Activity.UptimeByDay["2026-12-01"] = 3600
	s.persist()
	return s
}

func requireStoredData(t *testing.T, s *Service) {
	t.Helper()
	if got := s.state.Weather.Locations; len(got) != 1 || got[0].ID != "lisbon" {
		t.Fatalf("cities after the restart: %+v", got)
	}
	if got := s.state.Activity.UptimeByDay["2026-12-01"]; got != 3600 {
		t.Fatalf("usage after the restart: %v", got)
	}
}

func TestDamagedStateIsReplacedByTheSnapshot(t *testing.T) {
	for name, damage := range map[string]func([]byte) []byte{
		"cut off": func(raw []byte) []byte { return raw[:len(raw)/2] },
		"zeroed":  func(raw []byte) []byte { return make([]byte, len(raw)) },
		"empty":   func([]byte) []byte { return nil },
	} {
		t.Run(name, func(t *testing.T) {
			s := storedService(t)
			raw, err := os.ReadFile(s.statePath)
			if err != nil {
				t.Fatal(err)
			}
			damaged := damage(raw)
			if err := os.WriteFile(s.statePath, damaged, 0644); err != nil {
				t.Fatal(err)
			}

			next := newService()
			requireStoredData(t, next)
			next.persist()
			requireStoredData(t, newService())

			kept, err := os.ReadFile(s.statePath + ".damaged")
			if len(damaged) == 0 {
				if !os.IsNotExist(err) {
					t.Fatalf("an empty file was kept: %v", err)
				}
			} else if string(kept) != string(damaged) {
				t.Fatalf("the damaged file was not kept: %v", err)
			}
		})
	}
}

func TestDamagedStateIsKeptWithoutASnapshot(t *testing.T) {
	s := storedService(t)
	if err := os.WriteFile(s.statePath, []byte(`{"weather":`), 0644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(s.snapshotPath, []byte("{"), 0644); err != nil {
		t.Fatal(err)
	}
	next := newService()
	if len(next.state.Weather.Locations) == 0 || next.state.Activity.UptimeByDay == nil {
		t.Fatalf("no usable defaults: %+v", next.state)
	}
	next.persist()
	if kept, _ := os.ReadFile(s.statePath + ".damaged"); string(kept) != `{"weather":` {
		t.Fatalf("the damaged file was not kept: %q", kept)
	}
}

func TestOneWrongValueDoesNotDropTheRest(t *testing.T) {
	s := storedService(t)
	raw := `{"desktop":{"updatedAt":"yesterday"},"weather":{"schemaVersion":1,` +
		`"location":{"id":"porto","name":"Porto","latitude":41.15,"longitude":-8.61},` +
		`"locations":[{"id":"porto","name":"Porto","latitude":41.15,"longitude":-8.61}]}}`
	if err := os.WriteFile(s.statePath, []byte(raw), 0644); err != nil {
		t.Fatal(err)
	}
	if got := newService().state.Weather.Location.ID; got != "porto" {
		t.Fatalf("city: %q", got)
	}
	if kept, _ := os.ReadFile(s.statePath + ".damaged"); string(kept) != raw {
		t.Fatalf("the file was not kept: %q", kept)
	}
}

func TestFirstStartLeavesNoCopy(t *testing.T) {
	t.Setenv("XDG_STATE_HOME", t.TempDir())
	s := newService()
	if _, err := os.Lstat(s.statePath + ".damaged"); !os.IsNotExist(err) {
		t.Fatalf("copy on the first start: %v", err)
	}
}
