package main

import (
	"bufio"
	"encoding/json"
	"math"
	"net"
	"os"
	"path/filepath"
	"strconv"
	"sync"
	"testing"
	"time"
)

func TestSelectCurrentCPUTemperaturePrefersPackageSensor(t *testing.T) {
	readings := []SensorReading{
		{Source: "thermal", Device: "kernel", Label: "TCPU", MilliC: 77050},
		{Source: "thermal", Device: "kernel", Label: "x86_pkg_temp", MilliC: 77000},
		{Source: "hwmon", Device: "coretemp", Label: "Core 12", MilliC: 74000},
		{Source: "hwmon", Device: "coretemp", Label: "Package id 0", MilliC: 72000},
		{Source: "hwmon", Device: "nvme", Label: "Composite", MilliC: 88000},
	}

	if got := selectCurrentCPUTemperature(readings); got != 72000 {
		t.Fatalf("package temperature = %v, want 72000", got)
	}
}

func TestSelectCurrentCPUTemperatureFallsBackToPackageThermalZone(t *testing.T) {
	readings := []SensorReading{
		{Source: "thermal", Device: "kernel", Label: "TCPU", MilliC: 76050},
		{Source: "thermal", Device: "kernel", Label: "x86_pkg_temp", MilliC: 75000},
		{Source: "hwmon", Device: "coretemp", Label: "Core 0", MilliC: 79000},
	}

	if got := selectCurrentCPUTemperature(readings); got != 75000 {
		t.Fatalf("fallback package temperature = %v, want 75000", got)
	}
}

func TestRollingTemperatureMaximumUsesFiveMinuteWindow(t *testing.T) {
	now := time.Date(2026, 8, 25, 12, 0, 0, 0, time.UTC).UnixMilli()
	history := []MetricSample{
		{At: now - int64(6*time.Minute/time.Millisecond), CurrentMilliC: 99000},
		// Legacy sample: no currentMilliC, so maximumMilliC is the fallback.
		{At: now - int64(4*time.Minute/time.Millisecond), AverageMilliC: 78000, MaximumMilliC: 81000},
		{At: now - int64(2*time.Minute/time.Millisecond), CurrentMilliC: 74000},
		{At: now, CurrentMilliC: 70000},
	}

	if got := rollingTemperatureMaximum(history, now, 5*time.Minute); got != 81000 {
		t.Fatalf("rolling maximum = %v, want 81000", got)
	}
}

func TestDesktopSubscriptionImmediatelyAnnouncesSnapshot(t *testing.T) {
	service := &Service{desktopSubscribers: map[*subscriberConn]struct{}{}}
	server, client := net.Pipe()
	defer server.Close()
	defer client.Close()

	done := make(chan struct{})
	go func() {
		service.subscribeDesktop(&subscriberConn{Conn: server})
		close(done)
	}()
	line, err := bufio.NewReader(client).ReadString('\n')
	if err != nil {
		t.Fatal(err)
	}
	var event struct {
		Version int                    `json:"version"`
		Event   string                 `json:"event"`
		Payload map[string]interface{} `json:"payload"`
	}
	if err := json.Unmarshal([]byte(line), &event); err != nil {
		t.Fatalf("invalid event %q: %v", line, err)
	}
	if event.Version != 1 || event.Event != "desktop.changed" {
		t.Fatalf("unexpected initial notification %#v", event)
	}
	<-done
}

func TestRefreshDesktopReconcilesCompleteDirectory(t *testing.T) {
	directory := t.TempDir()
	service := &Service{desktopDirectory: directory}

	if !service.refreshDesktop() {
		t.Fatal("initial directory state was not accepted")
	}
	if service.refreshDesktop() {
		t.Fatal("unchanged directory produced a false update")
	}
	path := filepath.Join(directory, "first.txt")
	if err := os.WriteFile(path, []byte("first"), 0600); err != nil {
		t.Fatal(err)
	}
	if !service.refreshDesktop() {
		t.Fatal("new file was not found by complete reconciliation")
	}
	if len(service.state.Desktop.Entries) != 1 ||
		service.state.Desktop.Entries[0].Path != path {
		t.Fatalf("unexpected desktop snapshot: %#v", service.state.Desktop.Entries)
	}
}

func TestRollDayResetsTodayAppsOnDayChange(t *testing.T) {
	service := &Service{}
	service.state.Activity.TodayAppsDay = "2026-09-19"
	service.state.Activity.TodayApps = map[string]AppUsage{
		"firefox": {Name: "Firefox", Seconds: 300},
	}
	service.state.Activity.UptimeByDay = map[string]float64{"2026-09-19": 3600}

	service.rollDay(time.Date(2026, 9, 20, 8, 0, 0, 0, time.Local))

	if len(service.state.Activity.TodayApps) != 0 {
		t.Fatalf("TodayApps was not reset on day change: %#v", service.state.Activity.TodayApps)
	}
	if service.state.Activity.TodayAppsDay != "2026-09-20" {
		t.Fatalf("TodayAppsDay = %q, want 2026-09-20", service.state.Activity.TodayAppsDay)
	}
	if service.state.Activity.UptimeByDay["2026-09-19"] != 3600 {
		t.Fatal("uptime history must survive the day rollover")
	}
}

func TestRollDayKeepsTodayAppsWithinSameDay(t *testing.T) {
	service := &Service{}
	service.state.Activity.TodayAppsDay = "2026-09-20"
	service.state.Activity.TodayApps = map[string]AppUsage{
		"firefox": {Name: "Firefox", Seconds: 300},
	}

	service.rollDay(time.Date(2026, 9, 20, 23, 0, 0, 0, time.Local))

	if service.state.Activity.TodayApps["firefox"].Seconds != 300 {
		t.Fatal("same-day rollDay must keep TodayApps")
	}
}

func TestRollDayTrimsUptimeByDayToLimit(t *testing.T) {
	service := &Service{}
	service.state.Activity.TodayAppsDay = "2026-09-20"
	service.state.Activity.UptimeByDay = map[string]float64{}
	for i := 0; i < uptimeDayLimit+10; i++ {
		key := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC).
			AddDate(0, 0, i).Format("2006-01-02")
		service.state.Activity.UptimeByDay[key] = float64(i)
	}

	service.rollDay(time.Date(2026, 9, 20, 8, 0, 0, 0, time.Local))

	if len(service.state.Activity.UptimeByDay) != uptimeDayLimit {
		t.Fatalf("UptimeByDay keys = %d, want %d",
			len(service.state.Activity.UptimeByDay), uptimeDayLimit)
	}
	// The newest keys must be the ones that survive the trim.
	newest := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC).
		AddDate(0, 0, uptimeDayLimit+9).Format("2006-01-02")
	if _, ok := service.state.Activity.UptimeByDay[newest]; !ok {
		t.Fatalf("newest key %q was trimmed", newest)
	}
	oldest := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC).Format("2006-01-02")
	if _, ok := service.state.Activity.UptimeByDay[oldest]; ok {
		t.Fatalf("oldest key %q survived the trim", oldest)
	}
}

func TestAcquireInstanceLockIsExclusive(t *testing.T) {
	socketPath := filepath.Join(t.TempDir(), "kos-data.sock")
	first, err := acquireInstanceLock(socketPath)
	if err != nil {
		t.Fatal(err)
	}

	second, err := acquireInstanceLock(socketPath)
	if err == nil {
		_ = second.Close()
		t.Fatal("second service instance acquired the same lock")
	}

	if err = first.Close(); err != nil {
		t.Fatal(err)
	}
	third, err := acquireInstanceLock(socketPath)
	if err != nil {
		t.Fatalf("lock was not released after close: %v", err)
	}
	_ = third.Close()
}

// Regression test for the "concurrent map iteration and map write" panic:
// activity.snapshot used to shallow-copy s.state.Activity and marshal the
// response after releasing s.mu, while settle/rollDay kept mutating the live
// TodayApps and UptimeByDay maps. The snapshot is now deep-copied under the
// lock via marshal+unmarshal, so racing writers must stay safe under -race.
func TestActivitySnapshotConcurrentWithSettle(t *testing.T) {
	service := &Service{last: time.Now()}
	service.state.Activity.TodayApps = map[string]AppUsage{
		"firefox": {Name: "Firefox", Seconds: 300},
	}
	service.state.Activity.UptimeByDay = map[string]float64{}
	service.state.Activity.Active = true
	service.state.Activity.ActiveApp = "firefox"
	service.state.Activity.TodayAppsDay = day(time.Now())

	deadline := time.Now().Add(300 * time.Millisecond)
	done := make(chan struct{})
	go func() {
		defer close(done)
		for time.Now().Before(deadline) {
			service.mu.Lock()
			service.settle(time.Now())
			service.state.Activity.TodayApps["writer"] = AppUsage{
				Name:    "Writer",
				Seconds: float64(time.Now().UnixNano() % 100),
			}
			service.state.Activity.UptimeByDay[day(time.Now())] += 0.5
			service.mu.Unlock()
		}
	}()

	for time.Now().Before(deadline) {
		response := service.handleRequest(DataRequest{
			Version:   1,
			RequestID: "race",
			Operation: "activity.snapshot",
		})
		if !response.OK {
			t.Fatalf("activity.snapshot failed: %#v", response.Error)
		}
		// The race used to fire here: the outer marshal iterated maps that
		// the writer goroutine was mutating.
		raw, err := json.Marshal(response)
		if err != nil {
			t.Fatalf("marshal response: %v", err)
		}
		var decoded struct {
			OK     bool `json:"ok"`
			Result struct {
				Activity struct {
					TodayApps   map[string]AppUsage `json:"todayApps"`
					UptimeByDay map[string]float64  `json:"uptimeByDay"`
				} `json:"activity"`
			} `json:"result"`
		}
		if err := json.Unmarshal(raw, &decoded); err != nil {
			t.Fatalf("snapshot payload is not the documented shape: %v", err)
		}
		if !decoded.OK || decoded.Result.Activity.TodayApps == nil {
			t.Fatalf("snapshot payload missing activity data: %s", raw)
		}
	}
	<-done
}

// Same race class for weather.snapshot: the shallow WeatherState copy shared
// the Locations backing array that setWeatherLocation mutates in place.
func TestWeatherSnapshotConcurrentWithLocationWrites(t *testing.T) {
	service := &Service{last: time.Now()}
	service.state.Weather.Locations = []WeatherLocation{
		{ID: "open-meteo:1", Name: "Berlin", Latitude: 52.5, Longitude: 13.4},
		{ID: "open-meteo:2", Name: "Paris", Latitude: 48.9, Longitude: 2.4},
	}
	service.state.Weather.Current = &WeatherCurrent{Time: "2026-09-20T12:00", Temperature: 21}
	service.state.Weather.Hourly = []WeatherHourlyPoint{
		{Time: "2026-09-20T13:00", Temperature: 22},
	}
	service.state.Weather.Daily = []WeatherDay{
		{Date: "2026-09-20", TemperatureMaximum: 24, TemperatureMinimum: 14},
	}

	deadline := time.Now().Add(300 * time.Millisecond)
	done := make(chan struct{})
	go func() {
		defer close(done)
		counter := 0
		for time.Now().Before(deadline) {
			counter++
			service.mu.Lock()
			// Mirror setWeatherLocation's in-place write into the shared
			// Locations backing array plus the wholesale slice/pointer swaps.
			service.state.Weather.Locations[0] = WeatherLocation{
				ID: "open-meteo:1", Name: "Berlin",
				Latitude: 52.5, Longitude: float64(counter),
			}
			service.state.Weather.Current = &WeatherCurrent{
				Time: "2026-09-20T12:00", Temperature: float64(counter),
			}
			service.state.Weather.Hourly = append(service.state.Weather.Hourly[:1],
				WeatherHourlyPoint{Time: "x", Temperature: float64(counter)})
			service.mu.Unlock()
		}
	}()

	for time.Now().Before(deadline) {
		response := service.handleRequest(DataRequest{
			Version:   1,
			RequestID: "race",
			Operation: "weather.snapshot",
		})
		if !response.OK {
			t.Fatalf("weather.snapshot failed: %#v", response.Error)
		}
		raw, err := json.Marshal(response)
		if err != nil {
			t.Fatalf("marshal response: %v", err)
		}
		var decoded struct {
			OK     bool `json:"ok"`
			Result struct {
				Weather struct {
					Locations []WeatherLocation `json:"locations"`
				} `json:"weather"`
			} `json:"result"`
		}
		if err := json.Unmarshal(raw, &decoded); err != nil {
			t.Fatalf("snapshot payload is not the documented shape: %v", err)
		}
		if !decoded.OK || len(decoded.Result.Weather.Locations) != 2 {
			t.Fatalf("snapshot payload missing weather data: %s", raw)
		}
	}
	<-done
}

// Regression test for the JSONL interleave/deadlock class: broadcasts and
// request-response writes share each conn, and before per-conn write mutexes
// their bytes could interleave mid-line while racing deadline ops could arm
// (or clear) a deadline under another writer. Now every writer goes through
// writeLine, so each line the client reads must be exactly one JSON value.
func TestBroadcastDoesNotInterleaveWithResponses(t *testing.T) {
	service := &Service{desktopSubscribers: map[*subscriberConn]struct{}{}}
	server, client := net.Pipe()
	defer server.Close()
	defer client.Close()

	const broadcasts, responses = 30, 30

	readDone := make(chan error, 1)
	go func() {
		reader := bufio.NewReader(client)
		// One subscribe announcement + all broadcasts + all responses.
		for i := 0; i < 1+broadcasts+responses; i++ {
			line, err := reader.ReadBytes('\n')
			if err != nil {
				readDone <- err
				return
			}
			var value map[string]interface{}
			if err := json.Unmarshal(line, &value); err != nil {
				readDone <- err
				return
			}
		}
		readDone <- nil
	}()

	conn := &subscriberConn{Conn: server}
	service.subscribeDesktop(conn)
	defer service.unsubscribeDesktop(conn)

	var wg sync.WaitGroup
	wg.Add(2)
	go func() {
		defer wg.Done()
		for i := 0; i < broadcasts; i++ {
			service.publishDesktop()
		}
	}()
	go func() {
		defer wg.Done()
		for i := 0; i < responses; i++ {
			response, _ := json.Marshal(DataResponse{Version: 1, OK: true})
			if err := conn.writeLine(append(response, '\n'), 2*time.Second); err != nil {
				t.Errorf("response write failed: %v", err)
				return
			}
		}
	}()
	wg.Wait()

	select {
	case err := <-readDone:
		if err != nil {
			t.Fatalf("client read an interleaved/corrupt line: %v", err)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("timed out reading broadcast/response lines")
	}
}

// A subscriber that never reads must not stall publishes: the write deadline
// bounds each broadcast write and the conn is dropped after it expires, so
// publishDesktop returns quickly instead of blocking the event system.
func TestPublishDesktopDoesNotBlockOnUnreadConn(t *testing.T) {
	service := &Service{desktopSubscribers: map[*subscriberConn]struct{}{}}
	server, client := net.Pipe()
	defer server.Close()
	defer client.Close()

	conn := &subscriberConn{Conn: server}
	// Never read on client: the subscribe announcement write itself blocks
	// until the deadline, so it must run off the test goroutine.
	subscribed := make(chan struct{})
	go func() {
		service.subscribeDesktop(conn)
		close(subscribed)
	}()
	defer service.unsubscribeDesktop(conn)
	// Never read on client: every write blocks until the 100ms deadline,
	// so the conn is removed after the first publish and later publishes
	// have no subscribers at all.
	start := time.Now()
	for i := 0; i < 3; i++ {
		service.publishDesktop()
	}
	if elapsed := time.Since(start); elapsed > time.Second {
		t.Fatalf("publishes took %v; a stalled subscriber must not block them", elapsed)
	}
	<-subscribed
}

// readDisk reports the root filesystem's statfs counters without forking df:
// total is nonzero on any machine that can run this test and used never
// exceeds total.
func TestReadDiskReportsRootFilesystem(t *testing.T) {
	used, total := readDisk()
	if total <= 0 {
		t.Skip("root filesystem statfs unavailable")
	}
	if used < 0 || used > total {
		t.Fatalf("readDisk = (%v, %v); want 0 <= used <= total", used, total)
	}
}

// readTemperature enumerates sensors lazily and caches them; a second call
// must return the same probe set instead of re-globbing sysfs.
func TestReadTemperatureCachesSensorEnumeration(t *testing.T) {
	service := &Service{}
	_, first := service.readTemperature()
	probes := service.sensors
	_, second := service.readTemperature()
	if len(first) != len(second) || len(second) != len(probes) {
		t.Fatalf("cached enumeration changed between calls: %d vs %d probes %d",
			len(first), len(second), len(probes))
	}
}

func TestSettleIgnoresSuspendWallClockJump(t *testing.T) {
	before := time.Date(2026, 12, 6, 0, 44, 38, 0, time.Local)
	after := time.Date(2026, 12, 6, 9, 28, 17, 0, time.Local)
	service := &Service{last: before}
	service.state.Activity.TodayAppsDay = "2026-12-06"
	service.state.Activity.Active = true
	service.state.Activity.ActiveApp = "antigravity.desktop"
	service.state.Activity.TodayApps = map[string]AppUsage{
		"antigravity.desktop": {Name: "Antigravity", Seconds: 10},
	}
	service.state.Activity.UptimeByDay = map[string]float64{}

	// Monotonic delta looks like ~1s across suspend, while wall-clock jumped 8h43m.
	service.settleAt(after, 1.0)

	if got := service.state.Activity.UptimeByDay["2026-12-06"]; got != 0 {
		t.Fatalf("UptimeByDay credited %v across suspend wall-clock jump, want 0", got)
	}
	if got := service.state.Activity.TodayApps["antigravity.desktop"].Seconds; got != 10 {
		t.Fatalf("TodayApps credited across suspend: got %v, want 10", got)
	}
}

func TestSettleCapsShortSuspendToMonotonicDelta(t *testing.T) {
	before := time.Date(2026, 12, 6, 14, 0, 0, 0, time.Local)
	after := time.Date(2026, 12, 6, 14, 0, 45, 0, time.Local)
	service := &Service{last: before}
	service.state.Activity.TodayAppsDay = "2026-12-06"
	service.state.Activity.Active = true
	service.state.Activity.ActiveApp = "firefox.desktop"
	service.state.Activity.TodayApps = map[string]AppUsage{
		"firefox.desktop": {Name: "Firefox", Seconds: 5},
	}
	service.state.Activity.UptimeByDay = map[string]float64{}

	service.settleAt(after, 1.0)

	if got := service.state.Activity.UptimeByDay["2026-12-06"]; got != 1.0 {
		t.Fatalf("UptimeByDay = %v, want 1.0 (monotonic awake delta)", got)
	}
	if got := service.state.Activity.TodayApps["firefox.desktop"].Seconds; got != 6.0 {
		t.Fatalf("TodayApps seconds = %v, want 6.0", got)
	}
}

func TestSettlePausesWhileSessionLocked(t *testing.T) {
	t0 := time.Date(2026, 12, 6, 10, 0, 0, 0, time.Local)
	service := &Service{last: t0}
	service.state.Activity.TodayAppsDay = "2026-12-06"
	service.state.Activity.Active = true
	service.state.Activity.ActiveApp = "firefox.desktop"
	service.state.Activity.TodayApps = map[string]AppUsage{
		"firefox.desktop": {Name: "Firefox", Seconds: 0},
	}
	service.state.Activity.UptimeByDay = map[string]float64{}

	resp := service.handleRequest(DataRequest{
		Version:   1,
		RequestID: "lock-1",
		Operation: "activity.session-state",
		Payload:   map[string]interface{}{"locked": true},
	})
	if !resp.OK {
		t.Fatalf("activity.session-state lock failed: %#v", resp.Error)
	}

	service.settleAt(t0.Add(30*time.Second), 30.0)
	if got := service.state.Activity.UptimeByDay["2026-12-06"]; got != 0 {
		t.Fatalf("UptimeByDay credited %v while session locked, want 0", got)
	}

	resp = service.handleRequest(DataRequest{
		Version:   1,
		RequestID: "lock-2",
		Operation: "activity.session-state",
		Payload:   map[string]interface{}{"locked": false},
	})
	if !resp.OK {
		t.Fatalf("activity.session-state unlock failed: %#v", resp.Error)
	}
	// Simulate 2 seconds elapsed right after unlocking without backfilling locked period.
	service.mu.Lock()
	service.last = t0.Add(30 * time.Second)
	service.settleAt(t0.Add(32*time.Second), 2.0)
	service.mu.Unlock()
	if got := service.state.Activity.UptimeByDay["2026-12-06"]; got != 2.0 {
		t.Fatalf("UptimeByDay after unlock = %v, want 2.0", got)
	}
}

func TestParseAndSubtractSleepIntervals(t *testing.T) {
	day1Start := time.Date(2026, 12, 5, 22, 0, 0, 0, time.Local)
	sleep1Start := time.Date(2026, 12, 5, 23, 0, 0, 0, time.Local)
	sleep1End := time.Date(2026, 12, 6, 8, 0, 0, 0, time.Local)
	sleep2Start := time.Date(2026, 12, 6, 9, 0, 0, 0, time.Local)
	sleep2End := time.Date(2026, 12, 6, 10, 0, 0, 0, time.Local)
	bootEnd := time.Date(2026, 12, 6, 11, 0, 0, 0, time.Local)

	rawLog := "" +
		strconv.FormatInt(sleep1Start.Unix(), 10) + ".100 host systemd-sleep[1]: Performing sleep operation 'suspend'...\n" +
		strconv.FormatInt(sleep1End.Unix(), 10) + ".100 host systemd-sleep[1]: System returned from sleep operation 'suspend'.\n" +
		strconv.FormatInt(sleep2Start.Unix(), 10) + ".500 host systemd-sleep[2]: Entering sleep state 'suspend'...\n" +
		strconv.FormatInt(sleep2End.Unix(), 10) + ".500 host systemd-sleep[2]: System returned from sleep state 'suspend'.\n"

	sleeps := parseSleepIntervals(rawLog)
	if len(sleeps) != 2 {
		t.Fatalf("parsed %d sleep intervals, want 2: %#v", len(sleeps), sleeps)
	}

	awake := subtractIntervals(timeInterval{
		start: float64(day1Start.Unix()),
		end:   float64(bootEnd.Unix()),
	}, sleeps)
	got := map[string]float64{}
	for _, seg := range awake {
		addIntervalToMap(got, seg.start*1000, seg.end*1000)
	}

	if math.Abs(got["2026-12-05"]-3600) > 1 {
		t.Fatalf("2026-12-05 awake seconds = %v, want ~3600", got["2026-12-05"])
	}
	if math.Abs(got["2026-12-06"]-7200) > 1 {
		t.Fatalf("2026-12-06 awake seconds = %v, want ~7200", got["2026-12-06"])
	}

	// Per-day buckets must never exceed 86400s even with overlapping inputs.
	capped := map[string]float64{"2026-12-06": 86000}
	capStart := time.Date(2026, 12, 6, 22, 0, 0, 0, time.Local)
	capEnd := time.Date(2026, 12, 6, 23, 30, 0, 0, time.Local)
	addIntervalToMap(capped, float64(capStart.UnixMilli()), float64(capEnd.UnixMilli()))
	if capped["2026-12-06"] != 86400 {
		t.Fatalf("capped day seconds = %v, want 86400", capped["2026-12-06"])
	}
}

func TestParseBootList(t *testing.T) {
	raw := `
IDX BOOT ID                          FIRST ENTRY                 LAST ENTRY
  0 be1b4a50ad7344b38881d6d08ef427df Sat 2026-12-05 22:59:06 CST Sun 2026-12-06 10:53:35 CST
 -1 f69976427932465b9660b1ad1fb8d99b Sat 2026-12-05 22:54:10 CST Sat 2026-12-05 14:58:39 CST
`
	boots := parseBootList(raw)
	if len(boots) != 2 ||
		boots[0] != "be1b4a50ad7344b38881d6d08ef427df" ||
		boots[1] != "f69976427932465b9660b1ad1fb8d99b" {
		t.Fatalf("parseBootList = %#v, want 2 boot IDs", boots)
	}
}

func TestCPUTimesCountGuestTimeOnce(t *testing.T) {
	// user nice system idle iowait irq softirq steal guest guest_nice
	const before = "cpu  1000 100 200 5000 50 10 20 0 400 60\ncpu0 1 2 3 4\n"
	// 40 ticks of user time and 10 of nice time, all of it inside a virtual
	// machine, against 45 idle and 5 waiting for the disk: half busy.
	const after = "cpu  1040 110 200 5045 55 10 20 0 440 70\ncpu0 1 2 3 4\n"
	firstTotal, firstIdle, ok := cpuTimes(before)
	if !ok {
		t.Fatal("counters were not read")
	}
	total, idle, _ := cpuTimes(after)
	if busy := 1 - (idle-firstIdle)/(total-firstTotal); busy != 0.5 {
		t.Fatalf("busy = %v, want 0.5", busy)
	}
	// Kernels without the later columns still work.
	if total, idle, ok := cpuTimes("cpu  1 2 3 4\n"); !ok || total != 10 || idle != 4 {
		t.Fatalf("short line: total %v, idle %v, ok %v", total, idle, ok)
	}
	for _, raw := range []string{"", "cpu  1 2 3\n"} {
		if _, _, ok := cpuTimes(raw); ok {
			t.Fatalf("%q was accepted", raw)
		}
	}
}
