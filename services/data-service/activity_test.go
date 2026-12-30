package main

import (
	"slices"
	"testing"
	"time"
)

func TestSubtractIntervalsClipsSleepToBoot(t *testing.T) {
	boot := timeInterval{100, 200}
	sleeps := []timeInterval{
		{230, 240}, // After the cutoff used to rebuild the current boot.
		{140, 160},
		{90, 110},
		{150, 170},
	}
	want := []timeInterval{{110, 140}, {170, 200}}
	if got := subtractIntervals(boot, sleeps); !slices.Equal(got, want) {
		t.Fatalf("awake intervals = %v, want %v", got, want)
	}
}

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

func TestSettleActiveAppAcrossMidnight(t *testing.T) {
	santiago, err := time.LoadLocation("America/Santiago")
	if err != nil {
		t.Fatal(err)
	}
	midnight := time.Date(2026, 1, 1, 0, 0, 0, 0, time.Local)
	// In Santiago the first instant of September 7 is 01:00.
	skipped := time.Date(2025, 9, 7, 1, 0, 0, 0, santiago)
	for _, tc := range []struct {
		name          string
		boundary      time.Time
		before, after time.Duration
		awake, want   float64
	}{
		{"split tick", midnight, 750 * time.Millisecond, 250 * time.Millisecond, 1, 0.25},
		{"exact midnight", midnight, time.Second, 0, 1, 0},
		{"skipped midnight", skipped, 2 * time.Second, time.Second, 3, 1},
		{"resume before midnight", midnight, 40 * time.Second, 500 * time.Millisecond, 1, 0.5},
		{"short suspend", midnight, 40 * time.Second, 5 * time.Second, 1, 1},
	} {
		t.Run(tc.name, func(t *testing.T) {
			start := tc.boundary.Add(-tc.before)
			now := tc.boundary.Add(tc.after)
			s := &Service{last: start}
			a := &s.state.Activity
			a.TodayAppsDay = day(start)
			a.Active = true
			a.ActiveApp = "editor"
			a.TodayApps = map[string]AppUsage{
				"editor": {Name: "Editor", Icon: "edit", Seconds: 60},
			}

			s.settleAt(now, tc.awake)
			got := a.TodayApps["editor"]
			if got.Seconds != tc.want || got.Name != "Editor" || got.Icon != "edit" {
				t.Fatalf("app = %+v, want Editor with icon edit and %v seconds", got, tc.want)
			}
		})
	}
}
