package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync/atomic"
	"testing"
	"time"
)

func TestParseLRCAndEnhancedWordTiming(t *testing.T) {
	raw := `[offset:500]
[00:01.00]<00:01.00>Hel<00:01.40>lo <00:01.80>World
[00:04.00]Second line`
	lines, wordTimed := ParseLRC(raw)
	if !wordTimed {
		t.Fatalf("expected wordTimed=true for enhanced LRC")
	}
	if len(lines) != 2 {
		t.Fatalf("expected 2 lines, got %d", len(lines))
	}
	// offset:500 advances lyrics by 500ms -> 1000 - 500 = 500ms.
	if lines[0].StartMs != 500 || lines[0].Text != "Hello World" {
		t.Fatalf("unexpected first line: %+v", lines[0])
	}
	if len(lines[0].Words) != 3 || lines[0].Words[1].StartMs != 900 {
		t.Fatalf("unexpected words: %+v", lines[0].Words)
	}
}

func TestParseYRCAndTranslationMerge(t *testing.T) {
	yrc := `[1000,2000](1000,500,0)你(1500,500,0)好`
	trans := `[00:01.05]Hello`
	lines, wordTimed := AutoParseLyrics(yrc, trans)
	if !wordTimed || len(lines) != 1 {
		t.Fatalf("expected 1 word-timed YRC line, got %+v (wordTimed=%v)", lines, wordTimed)
	}
	if lines[0].Text != "你好" || lines[0].Translation != "Hello" {
		t.Fatalf("unexpected merged line: %+v", lines[0])
	}
}

func TestParseTTML(t *testing.T) {
	ttml := `<?xml version="1.0" encoding="UTF-8"?>
<tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata">
  <body><div>
    <p begin="00:01.000" end="00:03.000">
      <span begin="00:01.000" end="00:01.500">夜</span><span begin="00:01.500" end="00:02.200">空</span>
      <span ttm:role="x-translation">Night sky</span>
      <span ttm:role="x-bg">echo</span>
    </p>
  </div></body>
</tt>`
	lines, wordTimed := ParseTTML(ttml)
	if !wordTimed || len(lines) != 1 {
		t.Fatalf("expected 1 word-timed TTML line, got %+v (wordTimed=%v)", lines, wordTimed)
	}
	if lines[0].Text != "夜空" || lines[0].Translation != "Night sky" || len(lines[0].Words) != 2 {
		t.Fatalf("unexpected TTML line: %+v", lines[0])
	}
}

func TestLyricResolverYesPlayMusicAndCache(t *testing.T) {
	var hits atomic.Int32
	ypm := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hits.Add(1)
		switch r.URL.Path {
		case "/player":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"currentTrack": map[string]any{"id": 12345, "name": "Blue Bird"},
			})
		case "/api/lyric":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"lrc":    map[string]any{"lyric": "[00:01.00]Habataitara"},
				"tlyric": map[string]any{"lyric": "[00:01.00]如果振翅高飞"},
			})
		default:
			w.WriteHeader(http.StatusNotFound)
		}
	}))
	defer ypm.Close()

	done := make(chan struct{}, 2)
	cachePath := filepath.Join(t.TempDir(), "lyrics-cache.json")
	resolver := newLyricResolver(cachePath, func() {
		select {
		case done <- struct{}{}:
		default:
		}
	})
	resolver.ypmBaseURL = ypm.URL

	req := LyricsRequest{
		BusName:     "org.mpris.MediaPlayer2.yesplaymusic",
		Title:       "Blue Bird",
		Artist:      "Ikimonogakari",
		DurationMs:  215000,
		AllowOnline: false,
	}
	initial := resolver.Resolve(req)
	if initial.Status != "loading" {
		t.Fatalf("expected initial loading status, got %+v", initial)
	}
	select {
	case <-done:
	case <-time.After(3 * time.Second):
		t.Fatal("timed out waiting for async lyric resolution")
	}

	snap := resolver.Snapshot()
	if snap.Status != "ready" || snap.Source != "yesplaymusic" || len(snap.Lines) != 1 {
		t.Fatalf("unexpected resolved snapshot: %+v", snap)
	}
	if snap.Lines[0].Translation != "如果振翅高飞" {
		t.Fatalf("expected merged translation, got %+v", snap.Lines[0])
	}

	// Second call must hit memory cache without touching HTTP.
	beforeHits := hits.Load()
	cached := resolver.Resolve(req)
	if cached.Status != "ready" || hits.Load() != beforeHits {
		t.Fatalf("expected cache hit without HTTP call, status=%s hits=%d->%d", cached.Status, beforeHits, hits.Load())
	}

	// Fresh resolver instance must recover from disk cache.
	reloaded := newLyricResolver(cachePath, nil)
	diskHit := reloaded.Resolve(req)
	if diskHit.Status != "ready" || len(diskHit.Lines) != 1 {
		t.Fatalf("expected disk cache hit after restart, got %+v", diskHit)
	}
}

func TestLyricResolverLocalSidecarAndNegativeCache(t *testing.T) {
	dir := t.TempDir()
	audioPath := filepath.Join(dir, "song.flac")
	lrcPath := filepath.Join(dir, "song.lrc")
	_ = os.WriteFile(audioPath, []byte("fake"), 0600)
	_ = os.WriteFile(lrcPath, []byte("[00:02.00]Local lyric line\n"), 0600)

	done := make(chan struct{}, 2)
	resolver := newLyricResolver(filepath.Join(dir, "cache.json"), func() {
		select {
		case done <- struct{}{}:
		default:
		}
	})
	resolver.Resolve(LyricsRequest{
		Title:       "Local Song",
		Artist:      "Artist",
		URL:         "file://" + audioPath,
		AllowOnline: false,
	})
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for local sidecar lrc")
	}
	snap := resolver.Snapshot()
	if snap.Source != "local" || len(snap.Lines) != 1 || snap.Lines[0].Text != "Local lyric line" {
		t.Fatalf("unexpected local sidecar snapshot: %+v", snap)
	}

	// Negative cache test with 404 LRCLIB server (and empty AMLL search).
	var lrcHits atomic.Int32
	lrcSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/api/get" {
			lrcHits.Add(1)
		}
		w.WriteHeader(http.StatusNotFound)
	}))
	defer lrcSrv.Close()
	resolver.lrclibBaseURL = lrcSrv.URL
	resolver.amllBaseURL = lrcSrv.URL
	resolver.neteaseBaseURL = lrcSrv.URL

	missingReq := LyricsRequest{Title: "Instrumental Track", Artist: "Nobody", AllowOnline: true}
	resolver.Resolve(missingReq)
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for 404 lrclib")
	}
	if lrcHits.Load() != 1 {
		t.Fatalf("expected 1 lrclib call, got %d", lrcHits.Load())
	}
	// Next resolve must hit negative cache without another HTTP call.
	neg := resolver.Resolve(missingReq)
	if neg.Status != "empty" || lrcHits.Load() != 1 {
		t.Fatalf("expected negative cache hit, status=%s hits=%d", neg.Status, lrcHits.Load())
	}
}

func TestParseBilingualSameTimestampAndStripNeteaseJSON(t *testing.T) {
	raw := `{"t":0,"c":[{"tx":"作词: 测试"}]}
[00:10.00]Hello world
[00:10.00]你好世界
[00:15.00]Next line`
	lines, _ := ParseLRC(raw)
	if len(lines) != 2 {
		t.Fatalf("expected 2 merged lines, got %d: %+v", len(lines), lines)
	}
	if lines[0].Text != "Hello world" || lines[0].Translation != "你好世界" {
		t.Fatalf("expected bilingual merge on same timestamp, got %+v", lines[0])
	}
}

func TestAMLLSearchWordByWordAndLRCLIBFuzzyFallback(t *testing.T) {
	amll := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/v1/lyrics/search":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": map[string]any{
					"items": []map[string]any{
						{"id": 777, "musicNames": []string{"夜曲"}, "artistNames": []string{"周杰伦"}},
					},
				},
			})
		case "/v1/lyrics/get":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": map[string]any{
					"lyrics": `<tt><body><div><p begin="00:01.000" end="00:03.000"><span begin="00:01.000" end="00:01.800">为</span><span begin="00:01.800" end="00:02.600">你</span></p></div></body></tt>`,
				},
			})
		}
	}))
	defer amll.Close()

	done := make(chan struct{}, 2)
	resolver := newLyricResolver(filepath.Join(t.TempDir(), "c.json"), func() {
		select {
		case done <- struct{}{}:
		default:
		}
	})
	resolver.amllBaseURL = amll.URL
	resolver.Resolve(LyricsRequest{
		Title:       "夜曲 (Live)",
		Artist:      "周杰伦",
		AllowOnline: true,
	})
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for AMLL search")
	}
	snap := resolver.Snapshot()
	if snap.Source != "amll-ttml" || !snap.WordTimed || len(snap.Lines) != 1 || len(snap.Lines[0].Words) != 2 {
		t.Fatalf("expected word-timed AMLL TTML from search, got %+v", snap)
	}
}

func TestSPlayerNextLocalAPIWordByWord(t *testing.T) {
	sp := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/lyrics" {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"source":        map[string]any{"wordTimed": true},
			"lyricOffsetMs": 0,
			"lyric": []map[string]any{
				{
					"startTime":       1000,
					"endTime":         3000,
					"isBG":            false,
					"translatedLyric": "Wanderer",
					"words": []map[string]any{
						{"startTime": 1000, "endTime": 1800, "word": "群星"},
						{"startTime": 1800, "endTime": 3000, "word": "之下"},
					},
				},
			},
		})
	}))
	defer sp.Close()

	done := make(chan struct{}, 2)
	resolver := newLyricResolver(filepath.Join(t.TempDir(), "sp.json"), func() {
		select {
		case done <- struct{}{}:
		default:
		}
	})
	resolver.splayerBaseURL = sp.URL
	resolver.Resolve(LyricsRequest{
		BusName:     "org.mpris.MediaPlayer2.splayer_next.instance555807",
		Title:       "群星下的游荡者",
		Artist:      "Calia-林焰, 星尘",
		AllowOnline: false,
	})
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for SPlayer-Next /api/lyrics")
	}
	snap := resolver.Snapshot()
	if snap.Source != "splayer" || !snap.WordTimed || len(snap.Lines) != 1 || len(snap.Lines[0].Words) != 2 {
		t.Fatalf("unexpected SPlayer-Next snapshot: %+v", snap)
	}
}
