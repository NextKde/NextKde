package main

import (
	"math"
	"os/exec"
	"sort"
	"strconv"
	"strings"
	"time"
)

// uptimeDayLimit bounds the per-day uptime ledger. Keys are ISO calendar
// dates, so lexical order is chronological and the map can be trimmed by
// keeping the newest keys.
const uptimeDayLimit = 90

const (
	currentJournalSeedVersion  = 2
	settleMaxStepSeconds       = 120.0
	settleMaxClockDriftSeconds = 5.0
)

type timeInterval struct {
	start float64
	end   float64
}

func day(t time.Time) string { return t.Format("2006-01-02") }

// journalTimestampFirst returns the boot start epoch timestamp after systemd
// has adjusted the RTC timezone (falling back to the earliest boot record when
// logind records are absent) without buffering the whole journal.
func journalTimestampFirst(boot string) float64 {
	out, err := exec.Command("sh", "-c",
		"exec journalctl -b \"$1\" -u systemd-logind.service -o short-unix --no-pager 2>/dev/null | head -n1",
		"journal-first-logind", boot).Output()
	if err == nil || len(out) > 0 {
		if ts := shortUnixTimestamp(strings.TrimSpace(string(out))); ts > 0 {
			return ts
		}
	}
	out, err = exec.Command("sh", "-c",
		"exec journalctl -b \"$1\" -o short-unix --no-pager 2>/dev/null | head -n1",
		"journal-first", boot).Output()
	if err != nil && len(out) == 0 {
		return 0
	}
	return shortUnixTimestamp(strings.TrimSpace(string(out)))
}

// journalTimestampLast uses journalctl's own tail read, so a years-long boot
// log costs one line instead of an unbounded in-memory copy.
func journalTimestampLast(boot string) float64 {
	out, err := exec.Command("journalctl", "-b", boot, "-o", "short-unix",
		"--no-pager", "-n", "1").Output()
	if err != nil && len(out) == 0 {
		return 0
	}
	return shortUnixTimestamp(strings.TrimSpace(string(out)))
}

func shortUnixTimestamp(line string) float64 {
	if line == "" {
		return 0
	}
	// short-unix timestamps are epoch seconds with a fractional tail.
	parsed, err := strconv.ParseFloat(strings.SplitN(line, " ", 2)[0], 64)
	if err != nil || parsed <= 0 {
		return 0
	}
	return parsed
}

func parseSleepIntervals(raw string) []timeInterval {
	var intervals []timeInterval
	var sleepStart float64
	inSleep := false
	for _, line := range strings.Split(raw, "\n") {
		trimmed := strings.TrimSpace(line)
		if trimmed == "" {
			continue
		}
		parts := strings.SplitN(trimmed, " ", 2)
		if len(parts) < 2 {
			continue
		}
		ts := shortUnixTimestamp(parts[0])
		if ts <= 0 {
			continue
		}
		msg := parts[1]
		switch {
		case strings.Contains(msg, "Performing sleep operation"),
			strings.Contains(msg, "Entering sleep state"),
			strings.Contains(msg, "Suspending system"),
			strings.Contains(msg, "Hibernating system"):
			sleepStart = ts
			inSleep = true
		case strings.Contains(msg, "System returned from sleep operation"),
			strings.Contains(msg, "System returned from sleep state"),
			strings.Contains(msg, "System resumed"):
			if inSleep && ts > sleepStart {
				intervals = append(intervals, timeInterval{start: sleepStart, end: ts})
				inSleep = false
			}
		}
	}
	return intervals
}

func subtractIntervals(base timeInterval, exclusions []timeInterval) []timeInterval {
	if base.end <= base.start {
		return nil
	}
	sorted := make([]timeInterval, len(exclusions))
	copy(sorted, exclusions)
	sort.Slice(sorted, func(i, j int) bool {
		if sorted[i].start == sorted[j].start {
			return sorted[i].end < sorted[j].end
		}
		return sorted[i].start < sorted[j].start
	})
	var result []timeInterval
	cursor := base.start
	for _, ex := range sorted {
		start := math.Max(base.start, ex.start)
		end := math.Min(base.end, ex.end)
		// A sleep recorded after the boot cutoff must not extend the awake span.
		if end <= start || end <= cursor {
			continue
		}
		if start > cursor {
			result = append(result, timeInterval{start: cursor, end: start})
		}
		if end > cursor {
			cursor = end
		}
	}
	if cursor < base.end {
		result = append(result, timeInterval{start: cursor, end: base.end})
	}
	return result
}

func journalSleepIntervals(boot string) []timeInterval {
	out, err := exec.Command("journalctl", "-b", boot,
		"-u", "systemd-suspend.service",
		"-u", "systemd-hibernate.service",
		"-u", "systemd-suspend-then-hibernate.service",
		"-u", "systemd-hybrid-sleep.service",
		"-o", "short-unix", "--no-pager").Output()
	if err != nil && len(out) == 0 {
		return nil
	}
	return parseSleepIntervals(string(out))
}

func parseBootList(raw string) []string {
	var boots []string
	for _, line := range strings.Split(raw, "\n") {
		fields := strings.Fields(line)
		if len(fields) < 2 {
			continue
		}
		if _, err := strconv.Atoi(fields[0]); err != nil {
			continue
		}
		boots = append(boots, fields[1])
	}
	return boots
}

// seedJournalHistory attributes uptime from past boots recorded by journald,
// subtracting suspend/hibernate intervals. When upgrading from v1 seeding, it
// also rebuilds the journal-covered days (including the current boot) so prior
// sleep-inflated 24h totals are corrected automatically.
func (s *Service) seedJournalHistory() {
	s.mu.Lock()
	seeded := s.state.Activity.JournalSeeded
	seedVersion := s.state.Activity.JournalSeedVersion
	s.mu.Unlock()
	if seeded && seedVersion >= currentJournalSeedVersion {
		return
	}
	upgrading := seeded && seedVersion < currentJournalSeedVersion

	listRaw, err := exec.Command("journalctl", "--list-boots", "--reverse",
		"--no-pager").Output()
	if err != nil {
		return
	}
	boots := parseBootList(string(listRaw))
	if len(boots) == 0 || (!upgrading && len(boots) <= 1) {
		s.mu.Lock()
		s.state.Activity.JournalSeeded = true
		s.state.Activity.JournalSeedVersion = currentJournalSeedVersion
		s.mu.Unlock()
		return
	}
	// Boots beyond 84 stay outside the bounded daily view.
	limit := len(boots)
	if limit > 85 {
		limit = 85
	}

	if upgrading {
		rebuilt := map[string]float64{}
		nowSec := float64(time.Now().UnixMilli()) / 1000.0
		for i := 0; i < limit; i++ {
			boot := boots[i]
			first := journalTimestampFirst(boot)
			last := nowSec
			if i >= 1 {
				last = journalTimestampLast(boot)
			}
			if first <= 0 || last <= first {
				continue
			}
			sleeps := journalSleepIntervals(boot)
			for _, seg := range subtractIntervals(timeInterval{start: first, end: last}, sleeps) {
				addIntervalToMap(rebuilt, seg.start*1000, seg.end*1000)
			}
		}
		s.mu.Lock()
		if s.state.Activity.UptimeByDay == nil {
			s.state.Activity.UptimeByDay = map[string]float64{}
		}
		if len(rebuilt) > 0 {
			earliestDay := ""
			for k := range rebuilt {
				if earliestDay == "" || k < earliestDay {
					earliestDay = k
				}
			}
			for k := range s.state.Activity.UptimeByDay {
				if k >= earliestDay {
					delete(s.state.Activity.UptimeByDay, k)
				}
			}
			for k, v := range rebuilt {
				s.state.Activity.UptimeByDay[k] = v
			}
		}
		s.state.Activity.JournalSeeded = true
		s.state.Activity.JournalSeedVersion = currentJournalSeedVersion
		s.last = time.Now()
		s.rollDay(s.last)
		s.mu.Unlock()
		s.persist()
		return
	}

	for i := 1; i < limit; i++ {
		boot := boots[i]
		first := journalTimestampFirst(boot)
		last := journalTimestampLast(boot)
		if first <= 0 || last <= first {
			continue
		}
		sleeps := journalSleepIntervals(boot)
		segments := subtractIntervals(timeInterval{start: first, end: last}, sleeps)
		s.mu.Lock()
		for _, seg := range segments {
			s.addInterval(seg.start*1000, seg.end*1000)
		}
		s.mu.Unlock()
	}
	s.mu.Lock()
	s.state.Activity.JournalSeeded = true
	s.state.Activity.JournalSeedVersion = currentJournalSeedVersion
	s.mu.Unlock()
	s.persist()
}

func addIntervalToMap(target map[string]float64, start, end float64) {
	addIntervalInLocation(target, start, end, time.Local)
}

// nextActivityBoundary stops at local midnight or an earlier offset change.
// Re-check the local date there since midnight can be skipped or repeated.
func nextActivityBoundary(date time.Time) time.Time {
	_, offset := date.Zone()
	boundary := time.Date(date.Year(), date.Month(), date.Day()+1, 0, 0, 0, 0, time.UTC).
		Add(-time.Duration(offset) * time.Second)
	if _, transition := date.ZoneBounds(); transition.After(date) && transition.Before(boundary) {
		return transition
	}
	return boundary.In(date.Location())
}

func addIntervalInLocation(target map[string]float64, start, end float64, loc *time.Location) {
	if target == nil || end <= start {
		return
	}
	for cursor := start; cursor < end; {
		date := time.UnixMilli(int64(cursor)).In(loc)
		boundary := nextActivityBoundary(date)
		segmentEnd := math.Min(end, float64(boundary.UnixMilli()))
		seconds := (segmentEnd - cursor) / 1000
		if seconds > 0 {
			key := day(date)
			target[key] += seconds
			if target[key] > 86400 {
				target[key] = 86400
			}
		}
		cursor = segmentEnd
	}
}

// addInterval credits seconds between start and end (epoch millis) to the
// matching calendar day's uptime bucket. Per-app attribution lives in
// settle(), which only ever credits the current day.
func (s *Service) addInterval(start, end float64) {
	if end <= start {
		return
	}
	// State written by early versions and focused test fixtures may omit this
	// map. Recreate it before settling time so persistence cannot panic.
	if s.state.Activity.UptimeByDay == nil {
		s.state.Activity.UptimeByDay = map[string]float64{}
	}
	addIntervalToMap(s.state.Activity.UptimeByDay, start, end)
}

// rollDay performs the two calendar-day maintenance steps: TodayApps is a
// per-day view that must not carry yesterday's rows forward, and UptimeByDay
// is trimmed to a bounded trailing window so the persisted ledger cannot
// grow with every recorded day. It is cheap on the steady path — an equal
// day key and a ledger inside the limit return without allocating.
func (s *Service) rollDay(now time.Time) {
	today := day(now)
	if s.state.Activity.TodayAppsDay != today {
		s.state.Activity.TodayAppsDay = today
		// The still-foreground app re-enters with zeroed seconds but keeps
		// its name and icon, or the usage card renders a blank row until the
		// next focus change re-announces it.
		carry, existed := s.state.Activity.TodayApps[s.state.Activity.ActiveApp]
		s.state.Activity.TodayApps = map[string]AppUsage{}
		if existed && s.state.Activity.Active {
			s.state.Activity.TodayApps[s.state.Activity.ActiveApp] =
				AppUsage{Name: carry.Name, Icon: carry.Icon}
		}
	}
	if s.state.Activity.TodayApps == nil {
		s.state.Activity.TodayApps = map[string]AppUsage{}
	}
	if len(s.state.Activity.UptimeByDay) <= uptimeDayLimit {
		return
	}
	keys := make([]string, 0, len(s.state.Activity.UptimeByDay))
	for key := range s.state.Activity.UptimeByDay {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	for _, key := range keys[:len(keys)-uptimeDayLimit] {
		delete(s.state.Activity.UptimeByDay, key)
	}
}

// settle credits the wall-clock seconds since the last call into today's
// uptime bucket and, while a foreground app is tracked, that app's session
// total. Both monotonic and wall-clock deltas are bounded so waking from
// suspend/hibernate or locking the session never credits sleeping time.
func (s *Service) settle(now time.Time) {
	s.settleAt(now, now.Sub(s.last).Seconds())
}

func (s *Service) settleAt(now time.Time, monoSeconds float64) {
	s.rollDay(now)
	if s.sessionLocked {
		s.last = now
		return
	}
	// On Linux, Go's time.Now().Sub() reads CLOCK_MONOTONIC, which pauses
	// during suspend/hibernate. Check both monotonic and wall-clock deltas so
	// waking from sleep never credits the sleeping wall-clock span.
	wallSeconds := now.Round(0).Sub(s.last.Round(0)).Seconds()
	if monoSeconds > 0 && monoSeconds < settleMaxStepSeconds &&
		wallSeconds > 0 && wallSeconds < settleMaxStepSeconds {
		credited := wallSeconds
		startMs := float64(s.last.UnixMilli())
		endMs := float64(now.UnixMilli())
		if math.Abs(wallSeconds-monoSeconds) > settleMaxClockDriftSeconds {
			credited = monoSeconds
			startMs = endMs - credited*1000
		}
		if credited > 0 {
			s.addInterval(startMs, endMs)
			if s.state.Activity.Active && s.state.Activity.ActiveApp != "" {
				app := s.state.Activity.TodayApps[s.state.Activity.ActiveApp]
				// rollDay already discarded yesterday's app usage. Only credit
				// the part of this (at most two-minute) tick that falls today.
				start := now.Add(-time.Duration(math.Round(credited * float64(time.Second))))
				for start.YearDay() != now.YearDay() {
					start = nextActivityBoundary(start)
				}
				app.Seconds += now.Sub(start).Seconds()
				s.state.Activity.TodayApps[s.state.Activity.ActiveApp] = app
			}
		}
	}
	s.last = now
}
