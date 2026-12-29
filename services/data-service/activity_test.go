package main

import (
	"testing"
	"time"
)

func TestUptimeAcrossMidnightTransitions(t *testing.T) {
	loc, err := time.LoadLocation("America/Santiago")
	if err != nil {
		t.Fatal(err)
	}
	t.Run("skipped midnight", func(t *testing.T) {
		// 23:59:59 is followed by 01:00:00 on the next day.
		start := time.Date(2025, 9, 6, 23, 30, 0, 0, loc)
		end := start.Add(time.Hour)
		got := map[string]float64{}
		addIntervalInLocation(got, float64(start.UnixMilli()), float64(end.UnixMilli()), loc)
		if len(got) != 2 || got["2025-09-06"] != 1800 || got["2025-09-07"] != 1800 {
			t.Fatalf("uptime = %v, want 1800 seconds on each day", got)
		}
	})
	t.Run("repeated final hour", func(t *testing.T) {
		// Start in the first 23:30, before the clock returns to 23:00.
		start := time.Date(2025, 4, 6, 2, 30, 0, 0, time.UTC)
		end := start.Add(2 * time.Hour)
		got := map[string]float64{}
		addIntervalInLocation(got, float64(start.UnixMilli()), float64(end.UnixMilli()), loc)
		if len(got) != 2 || got["2025-04-05"] != 5400 || got["2025-04-06"] != 1800 {
			t.Fatalf("uptime = %v, want 5400 seconds before midnight and 1800 after", got)
		}
	})
}

func TestUptimeRecomputesMidnightAfterOffsetChange(t *testing.T) {
	loc, err := time.LoadLocation("America/New_York")
	if err != nil {
		t.Fatal(err)
	}
	// The spring transition at 02:00 makes this a 23-hour day.
	start := time.Date(2025, 3, 9, 0, 0, 0, 0, loc)
	end := start.Add(24 * time.Hour)
	got := map[string]float64{}
	addIntervalInLocation(got, float64(start.UnixMilli()), float64(end.UnixMilli()), loc)
	if len(got) != 2 || got["2025-03-09"] != 23*3600 || got["2025-03-10"] != 3600 {
		t.Fatalf("uptime = %v, want 23 hours on March 9 and one hour on March 10", got)
	}
}
