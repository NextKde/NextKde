package main

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	lyricsCacheMaxEntries   = 256
	lyricsNegativeCacheTTL  = 24 * time.Hour
	lyricsMaximumBodyBytes  = 2 * 1024 * 1024
	lyricsUserAgent         = "NextKde/0.1 (+https://github.com/SuceV587/NextKde)"
	defaultYesPlayMusicBase = "http://127.0.0.1:27232"
	defaultSPlayerBase      = "http://127.0.0.1:14558"
	defaultLXMusicBase      = "http://127.0.0.1:23330"
	defaultLRCLIBBase       = "https://lrclib.net"
	defaultAMLLBase         = "https://api.amll.dev"
	defaultNeteaseBase      = "https://music.163.com"
)

// LyricsRequest describes the currently playing track from MPRIS.
type LyricsRequest struct {
	BusName     string `json:"busName"`
	TrackID     string `json:"trackId"`
	Title       string `json:"title"`
	Artist      string `json:"artist"`
	Album       string `json:"album"`
	DurationMs  int64  `json:"durationMs"`
	URL         string `json:"url"`
	AllowOnline bool   `json:"allowOnline"`
}

// LyricsSnapshot is the current resolved lyrics payload served to shell consumers.
type LyricsSnapshot struct {
	TrackKey  string      `json:"trackKey"`
	Source    string      `json:"source"`
	Status    string      `json:"status"`
	Error     string      `json:"error,omitempty"`
	WordTimed bool        `json:"wordTimed"`
	Lines     []LyricLine `json:"lines"`
	UpdatedAt int64       `json:"updatedAt"`
}

type lyricsCacheEntry struct {
	Snapshot   LyricsSnapshot `json:"snapshot"`
	StoredAt   int64          `json:"storedAt"`
	LastAccess int64          `json:"lastAccess"`
	Negative   bool           `json:"negative"`
}

// LyricResolver resolves lyrics from local sidecar files, local player APIs
// (YesPlayMusic, LX Music), and online providers (LRCLIB, AMLL TTML DB) with
// singleflight deduplication, dual-client proxy isolation, and disk caching.
type LyricResolver struct {
	mu            sync.Mutex
	localClient   *http.Client
	onlineClient  *DynamicHTTPClient
	cachePath     string
	cache         map[string]lyricsCacheEntry
	inflight      map[string]struct{}
	current       LyricsSnapshot
	requestSerial uint64
	onChanged     func()
	now           func() time.Time

	ypmBaseURL     string
	splayerBaseURL string
	lxBaseURL      string
	lrclibBaseURL  string
	amllBaseURL    string
	neteaseBaseURL string
}

func newLyricResolver(cachePath string, onChanged func()) *LyricResolver {
	r := &LyricResolver{
		localClient:   newLocalHTTPClient(),
		onlineClient:  newDynamicHTTPClient(""),
		cachePath:     cachePath,
		cache:         map[string]lyricsCacheEntry{},
		inflight:      map[string]struct{}{},
		current:       LyricsSnapshot{Source: "none", Status: "idle", Lines: []LyricLine{}},
		onChanged:     onChanged,
		now:           time.Now,
		ypmBaseURL:     defaultYesPlayMusicBase,
		splayerBaseURL: defaultSPlayerBase,
		lxBaseURL:      defaultLXMusicBase,
		lrclibBaseURL:  defaultLRCLIBBase,
		amllBaseURL:    defaultAMLLBase,
		neteaseBaseURL: defaultNeteaseBase,
	}
	r.loadCache()
	return r
}

func normalizeKeyPart(s string) string {
	return strings.ToLower(strings.Join(strings.Fields(strings.TrimSpace(s)), " "))
}

func buildTrackKey(req LyricsRequest) string {
	title := normalizeKeyPart(req.Title)
	artist := normalizeKeyPart(req.Artist)
	if title == "" && artist == "" {
		return normalizeKeyPart(req.URL)
	}
	durBucket := (req.DurationMs + 500) / 1000
	return fmt.Sprintf("%s|%s|%d", title, artist, durBucket)
}

func (r *LyricResolver) Snapshot() LyricsSnapshot {
	r.mu.Lock()
	defer r.mu.Unlock()
	snap := r.current
	if snap.Lines == nil {
		snap.Lines = []LyricLine{}
	}
	return snap
}

func (r *LyricResolver) ClearCache() {
	r.mu.Lock()
	r.cache = map[string]lyricsCacheEntry{}
	r.current = LyricsSnapshot{Source: "none", Status: "idle", Lines: []LyricLine{}, UpdatedAt: r.now().UnixMilli()}
	cachePath := r.cachePath
	r.mu.Unlock()
	if cachePath != "" {
		_ = os.Remove(cachePath)
	}
	if r.onChanged != nil {
		r.onChanged()
	}
}

func (r *LyricResolver) loadCache() {
	if r.cachePath == "" {
		return
	}
	raw, err := os.ReadFile(r.cachePath)
	if err != nil {
		return
	}
	var entries map[string]lyricsCacheEntry
	if json.Unmarshal(raw, &entries) == nil && entries != nil {
		r.cache = entries
	}
}

func (r *LyricResolver) persistCacheLocked() {
	if r.cachePath == "" {
		return
	}
	// Evict least-recently-used entries if over capacity.
	for len(r.cache) > lyricsCacheMaxEntries {
		var oldestKey string
		var oldestAccess int64 = 1<<62 - 1
		for k, v := range r.cache {
			if v.LastAccess < oldestAccess {
				oldestAccess = v.LastAccess
				oldestKey = k
			}
		}
		if oldestKey == "" {
			break
		}
		delete(r.cache, oldestKey)
	}
	raw, err := json.Marshal(r.cache)
	if err != nil {
		return
	}
	dir := filepath.Dir(r.cachePath)
	if err := os.MkdirAll(dir, 0700); err != nil {
		return
	}
	tmp := r.cachePath + ".tmp"
	if err := os.WriteFile(tmp, raw, 0600); err == nil {
		_ = os.Rename(tmp, r.cachePath)
	}
}

// Resolve returns immediately with either a fresh cached snapshot or a "loading"
// snapshot while launching a deduplicated background fetch.
func (r *LyricResolver) Resolve(req LyricsRequest) LyricsSnapshot {
	key := buildTrackKey(req)
	nowMs := r.now().UnixMilli()
	if key == "" {
		r.mu.Lock()
		r.requestSerial++
		r.current = LyricsSnapshot{Source: "none", Status: "idle", Lines: []LyricLine{}, UpdatedAt: nowMs}
		snap := r.current
		r.mu.Unlock()
		return snap
	}

	r.mu.Lock()
	r.requestSerial++
	serial := r.requestSerial

	if entry, ok := r.cache[key]; ok {
		expired := entry.Negative && time.Since(time.UnixMilli(entry.StoredAt)) > lyricsNegativeCacheTTL
		if !expired {
			entry.LastAccess = nowMs
			r.cache[key] = entry
			snap := entry.Snapshot
			snap.UpdatedAt = nowMs
			r.current = snap
			r.mu.Unlock()
			return snap
		}
		delete(r.cache, key)
	}

	loading := LyricsSnapshot{
		TrackKey:  key,
		Source:    "none",
		Status:    "loading",
		Lines:     []LyricLine{},
		UpdatedAt: nowMs,
	}
	r.current = loading

	if _, already := r.inflight[key]; already {
		r.mu.Unlock()
		return loading
	}
	r.inflight[key] = struct{}{}
	r.mu.Unlock()

	go r.resolveAsync(key, serial, req)
	return loading
}

func (r *LyricResolver) resolveAsync(key string, serial uint64, req LyricsRequest) {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	snap, cacheable, negative := r.fetchPipeline(ctx, key, req)

	r.mu.Lock()
	delete(r.inflight, key)
	nowMs := r.now().UnixMilli()
	snap.UpdatedAt = nowMs
	if snap.Lines == nil {
		snap.Lines = []LyricLine{}
	}
	if cacheable {
		r.cache[key] = lyricsCacheEntry{
			Snapshot:   snap,
			StoredAt:   nowMs,
			LastAccess: nowMs,
			Negative:   negative,
		}
		r.persistCacheLocked()
	}
	shouldNotify := false
	if serial == r.requestSerial {
		r.current = snap
		shouldNotify = true
	}
	r.mu.Unlock()

	if shouldNotify && r.onChanged != nil {
		r.onChanged()
	}
}

func (r *LyricResolver) fetchPipeline(ctx context.Context, key string, req LyricsRequest) (LyricsSnapshot, bool, bool) {
	// 1. Local .lrc sidecar (zero network).
	if lines, wordTimed, ok := fetchLocalSidecarLRC(req.URL); ok {
		return LyricsSnapshot{
			TrackKey:  key,
			Source:    "local",
			Status:    "ready",
			WordTimed: wordTimed,
			Lines:     lines,
		}, true, false
	}

	busLower := strings.ToLower(req.BusName)

	// 2a. SPlayer-Next local External API (strictly bypasses proxy via localClient).
	//     Reads SPlayer's exact parsed word-by-word lyrics directly from /api/lyrics.
	if strings.Contains(busLower, "splayer") {
		if lines, wordTimed, ok := r.fetchSPlayerNext(ctx); ok {
			return LyricsSnapshot{
				TrackKey:  key,
				Source:    "splayer",
				Status:    "ready",
				WordTimed: wordTimed,
				Lines:     lines,
			}, true, false
		}
	}

	// 2b. YesPlayMusic local API (strictly bypasses proxy via localClient).
	if strings.Contains(busLower, "yesplaymusic") {
		if lines, wordTimed, ncmID, ok := r.fetchYesPlayMusic(ctx, req); ok {
			// Upgrade to AMLL word-timed TTML if available and online allowed.
			if !wordTimed && req.AllowOnline && ncmID != "" {
				if ttmlLines, ttmlWordTimed, okT := r.fetchAMLLByNcmID(ctx, ncmID); okT {
					return LyricsSnapshot{
						TrackKey:  key,
						Source:    "amll-ttml",
						Status:    "ready",
						WordTimed: ttmlWordTimed,
						Lines:     ttmlLines,
					}, true, false
				}
			}
			return LyricsSnapshot{
				TrackKey:  key,
				Source:    "yesplaymusic",
				Status:    "ready",
				WordTimed: wordTimed,
				Lines:     lines,
			}, true, false
		}
	}

	// 3. LX Music local API (strictly bypasses proxy via localClient).
	if strings.Contains(busLower, "lx-music") || strings.Contains(busLower, "lxmusic") {
		if lines, wordTimed, ok := r.fetchLXMusic(ctx); ok {
			return LyricsSnapshot{
				TrackKey:  key,
				Source:    "lxmusic",
				Status:    "ready",
				WordTimed: wordTimed,
				Lines:     lines,
			}, true, false
		}
	}

	if !req.AllowOnline {
		return LyricsSnapshot{
			TrackKey: key,
			Source:   "none",
			Status:   "empty",
			Lines:    []LyricLine{},
		}, false, false
	}

	// 4. Online: AMLL TTML DB (word-by-word karaoke lyrics).
	//    First try direct hit by NetEase ID if available, then metadata search.
	if ncmID := extractNeteaseID(req.TrackID); ncmID != "" {
		if lines, wordTimed, ok := r.fetchAMLLByNcmID(ctx, ncmID); ok {
			return LyricsSnapshot{
				TrackKey:  key,
				Source:    "amll-ttml",
				Status:    "ready",
				WordTimed: wordTimed,
				Lines:     lines,
			}, true, false
		}
	}
	if req.Title != "" {
		if lines, wordTimed, ok := r.searchAMLL(ctx, req); ok {
			return LyricsSnapshot{
				TrackKey:  key,
				Source:    "amll-ttml",
				Status:    "ready",
				WordTimed: wordTimed,
				Lines:     lines,
			}, true, false
		}
	}

	// 5. Online: LRCLIB exact match -> smart search fallback.
	if req.Title != "" {
		lines, wordTimed, statusCode, err := r.fetchLRCLIB(ctx, req)
		if err == nil && len(lines) > 0 {
			return LyricsSnapshot{
				TrackKey:  key,
				Source:    "lrclib",
				Status:    "ready",
				WordTimed: wordTimed,
				Lines:     lines,
			}, true, false
		}
		// 6. Online: NetEase Cloud Music search + YRC/LRC fallback (strong CJK/Vocaloid coverage).
		if ncmLines, ncmWordTimed, okN := r.fetchNeteaseOnline(ctx, req); okN {
			return LyricsSnapshot{
				TrackKey:  key,
				Source:    "netease",
				Status:    "ready",
				WordTimed: ncmWordTimed,
				Lines:     ncmLines,
			}, true, false
		}
		if err == nil && (statusCode == http.StatusNotFound || statusCode == http.StatusOK) {
			return LyricsSnapshot{
				TrackKey: key,
				Source:   "none",
				Status:   "empty",
				Lines:    []LyricLine{},
			}, true, true
		}
		if err != nil {
			return LyricsSnapshot{
				TrackKey: key,
				Source:   "none",
				Status:   "error",
				Error:    err.Error(),
				Lines:    []LyricLine{},
			}, false, false
		}
	}

	return LyricsSnapshot{
		TrackKey: key,
		Source:   "none",
		Status:   "empty",
		Lines:    []LyricLine{},
	}, true, true
}

func extractNeteaseID(trackID string) string {
	for _, prefix := range []string{"/com/163/music/", "/org/mpris/MediaPlayer2/Track/"} {
		if strings.HasPrefix(trackID, prefix) {
			candidate := strings.TrimPrefix(trackID, prefix)
			if candidate != "" && isAllDigits(candidate) && candidate != "0" {
				return candidate
			}
		}
	}
	return ""
}

func isAllDigits(s string) bool {
	for _, r := range s {
		if r < '0' || r > '9' {
			return false
		}
	}
	return len(s) > 0
}

func fetchLocalSidecarLRC(trackURL string) ([]LyricLine, bool, bool) {
	if !strings.HasPrefix(trackURL, "file://") {
		return nil, false, false
	}
	u, err := url.Parse(trackURL)
	if err != nil || u.Path == "" {
		return nil, false, false
	}
	ext := filepath.Ext(u.Path)
	base := strings.TrimSuffix(u.Path, ext)
	for _, candidate := range []string{base + ".ttml", base + ".lrc"} {
		raw, err := os.ReadFile(candidate)
		if err != nil || len(raw) == 0 || len(raw) > lyricsMaximumBodyBytes {
			continue
		}
		lines, wordTimed := AutoParseLyrics(string(raw), "")
		if len(lines) > 0 {
			return lines, wordTimed, true
		}
	}
	return nil, false, false
}

func (r *LyricResolver) fetchSPlayerNext(ctx context.Context) ([]LyricLine, bool, bool) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, r.splayerBaseURL+"/api/lyrics", nil)
	if err != nil {
		return nil, false, false
	}
	resp, err := r.localClient.Do(req)
	if err != nil {
		return nil, false, false
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, false, false
	}
	var payload struct {
		Lyric []struct {
			StartTime       int64  `json:"startTime"`
			EndTime         int64  `json:"endTime"`
			IsBG            bool   `json:"isBG"`
			TranslatedLyric string `json:"translatedLyric"`
			Words           []struct {
				StartTime int64  `json:"startTime"`
				EndTime   int64  `json:"endTime"`
				Word      string `json:"word"`
			} `json:"words"`
		} `json:"lyric"`
		Source *struct {
			WordTimed bool `json:"wordTimed"`
		} `json:"source"`
		LyricOffsetMs int64 `json:"lyricOffsetMs"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, lyricsMaximumBodyBytes)).Decode(&payload); err != nil {
		return nil, false, false
	}
	if len(payload.Lyric) == 0 {
		return nil, false, false
	}
	offset := payload.LyricOffsetMs
	var lines []LyricLine
	wordTimed := payload.Source != nil && payload.Source.WordTimed
	for _, item := range payload.Lyric {
		if item.IsBG {
			continue
		}
		var textBuf strings.Builder
		var words []LyricWord
		for _, w := range item.Words {
			textBuf.WriteString(w.Word)
			if w.EndTime > w.StartTime {
				ws := w.StartTime - offset
				we := w.EndTime - offset
				if ws < 0 {
					ws = 0
				}
				if we < ws {
					we = ws
				}
				words = append(words, LyricWord{StartMs: ws, EndMs: we, Text: w.Word})
			}
		}
		text := strings.TrimSpace(textBuf.String())
		if text == "" {
			continue
		}
		startMs := item.StartTime - offset
		endMs := item.EndTime - offset
		if startMs < 0 {
			startMs = 0
		}
		if endMs <= startMs {
			endMs = startMs
		}
		if len(words) > 1 {
			wordTimed = true
		} else {
			words = nil
		}
		lines = append(lines, LyricLine{
			StartMs:     startMs,
			EndMs:       endMs,
			Text:        text,
			Translation: strings.TrimSpace(item.TranslatedLyric),
			Words:       words,
		})
	}
	if len(lines) == 0 {
		return nil, false, false
	}
	return finalizeLineEndTimes(lines), wordTimed, true
}

func (r *LyricResolver) fetchNeteaseOnline(ctx context.Context, track LyricsRequest) ([]LyricLine, bool, bool) {
	cleanTitle := cleanTrackTitle(track.Title)
	if cleanTitle == "" {
		return nil, false, false
	}
	query := cleanTitle
	if track.Artist != "" {
		firstArtist := strings.TrimSpace(strings.FieldsFunc(track.Artist, func(r rune) bool {
			return r == ',' || r == '/' || r == '&' || r == '、'
		})[0])
		if firstArtist != "" {
			query = cleanTitle + " " + firstArtist
		}
	}
	params := url.Values{}
	params.Set("s", query)
	params.Set("type", "1")
	params.Set("limit", "10")
	searchReq, err := http.NewRequestWithContext(ctx, http.MethodGet, r.neteaseBaseURL+"/api/search/get/web?"+params.Encode(), nil)
	if err != nil {
		return nil, false, false
	}
	searchReq.Header.Set("User-Agent", lyricsUserAgent)
	searchReq.Header.Set("Referer", "https://music.163.com/")
	sResp, err := r.onlineClient.Do(searchReq)
	if err != nil {
		return nil, false, false
	}
	defer sResp.Body.Close()
	if sResp.StatusCode != http.StatusOK {
		return nil, false, false
	}
	var searchPayload struct {
		Result struct {
			Songs []struct {
				ID       int64  `json:"id"`
				Name     string `json:"name"`
				Duration int64  `json:"duration"`
				Artists  []struct {
					Name string `json:"name"`
				} `json:"artists"`
			} `json:"songs"`
		} `json:"result"`
	}
	if err := json.NewDecoder(io.LimitReader(sResp.Body, lyricsMaximumBodyBytes)).Decode(&searchPayload); err != nil {
		return nil, false, false
	}
	normTitle := normalizeKeyPart(cleanTitle)
	var bestID int64
	bestScore := -1
	for _, song := range searchPayload.Result.Songs {
		score := 0
		sn := normalizeKeyPart(song.Name)
		if sn == normTitle {
			score += 100
		} else if strings.Contains(sn, normTitle) || strings.Contains(normTitle, sn) {
			score += 50
		} else {
			continue
		}
		var names []string
		for _, a := range song.Artists {
			names = append(names, a.Name)
		}
		if track.Artist != "" && artistMatches(strings.Join(names, " / "), track.Artist) {
			score += 40
		}
		if track.DurationMs > 0 && song.Duration > 0 {
			diff := song.Duration - track.DurationMs
			if diff < 0 {
				diff = -diff
			}
			if diff <= 3000 {
				score += 30
			} else if diff <= 8000 {
				score += 15
			} else if diff > 25000 {
				score -= 40
			}
		}
		if score > bestScore {
			bestScore = score
			bestID = song.ID
		}
	}
	if bestID <= 0 {
		return nil, false, false
	}

	lURL := fmt.Sprintf("%s/api/song/lyric?id=%d&lv=1&tv=1&yv=1", r.neteaseBaseURL, bestID)
	lReq, err := http.NewRequestWithContext(ctx, http.MethodGet, lURL, nil)
	if err != nil {
		return nil, false, false
	}
	lReq.Header.Set("User-Agent", lyricsUserAgent)
	lReq.Header.Set("Referer", "https://music.163.com/")
	lResp, err := r.onlineClient.Do(lReq)
	if err != nil {
		return nil, false, false
	}
	defer lResp.Body.Close()
	if lResp.StatusCode != http.StatusOK {
		return nil, false, false
	}
	var lyricPayload struct {
		Yrc struct {
			Lyric string `json:"lyric"`
		} `json:"yrc"`
		Lrc struct {
			Lyric string `json:"lyric"`
		} `json:"lrc"`
		Tlyric struct {
			Lyric string `json:"lyric"`
		} `json:"tlyric"`
	}
	if err := json.NewDecoder(io.LimitReader(lResp.Body, lyricsMaximumBodyBytes)).Decode(&lyricPayload); err != nil {
		return nil, false, false
	}
	primary := lyricPayload.Yrc.Lyric
	if strings.TrimSpace(primary) == "" {
		primary = lyricPayload.Lrc.Lyric
	}
	lines, wordTimed := AutoParseLyrics(primary, lyricPayload.Tlyric.Lyric)
	return lines, wordTimed, len(lines) > 0
}

func (r *LyricResolver) fetchYesPlayMusic(ctx context.Context, req LyricsRequest) ([]LyricLine, bool, string, bool) {
	playerReq, err := http.NewRequestWithContext(ctx, http.MethodGet, r.ypmBaseURL+"/player", nil)
	if err != nil {
		return nil, false, "", false
	}
	resp, err := r.localClient.Do(playerReq)
	if err != nil {
		return nil, false, "", false
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, false, "", false
	}
	var playerPayload struct {
		CurrentTrack struct {
			ID   json.Number `json:"id"`
			Name string      `json:"name"`
		} `json:"currentTrack"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, lyricsMaximumBodyBytes)).Decode(&playerPayload); err != nil {
		return nil, false, "", false
	}
	trackID := strings.TrimSpace(playerPayload.CurrentTrack.ID.String())
	if trackID == "" || trackID == "0" {
		return nil, false, "", false
	}
	// Guard against stale player response when user switched tracks.
	if req.Title != "" && playerPayload.CurrentTrack.Name != "" &&
		!strings.EqualFold(normalizeKeyPart(req.Title), normalizeKeyPart(playerPayload.CurrentTrack.Name)) {
		return nil, false, "", false
	}

	lyricReq, err := http.NewRequestWithContext(ctx, http.MethodGet, r.ypmBaseURL+"/api/lyric?id="+url.QueryEscape(trackID), nil)
	if err != nil {
		return nil, false, trackID, false
	}
	lResp, err := r.localClient.Do(lyricReq)
	if err != nil {
		return nil, false, trackID, false
	}
	defer lResp.Body.Close()
	if lResp.StatusCode != http.StatusOK {
		return nil, false, trackID, false
	}
	var lyricPayload struct {
		Yrc struct {
			Lyric string `json:"lyric"`
		} `json:"yrc"`
		Lrc struct {
			Lyric string `json:"lyric"`
		} `json:"lrc"`
		Tlyric struct {
			Lyric string `json:"lyric"`
		} `json:"tlyric"`
	}
	if err := json.NewDecoder(io.LimitReader(lResp.Body, lyricsMaximumBodyBytes)).Decode(&lyricPayload); err != nil {
		return nil, false, trackID, false
	}
	primary := lyricPayload.Yrc.Lyric
	if strings.TrimSpace(primary) == "" {
		primary = lyricPayload.Lrc.Lyric
	}
	lines, wordTimed := AutoParseLyrics(primary, lyricPayload.Tlyric.Lyric)
	if len(lines) == 0 {
		return nil, false, trackID, false
	}
	return lines, wordTimed, trackID, true
}

func (r *LyricResolver) fetchLXMusic(ctx context.Context) ([]LyricLine, bool, bool) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, r.lxBaseURL+"/lyric", nil)
	if err != nil {
		return nil, false, false
	}
	resp, err := r.localClient.Do(req)
	if err != nil {
		return nil, false, false
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, false, false
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, lyricsMaximumBodyBytes))
	if err != nil {
		return nil, false, false
	}
	lines, wordTimed := AutoParseLyrics(string(body), "")
	return lines, wordTimed, len(lines) > 0
}

func (r *LyricResolver) fetchAMLLByNcmID(ctx context.Context, ncmID string) ([]LyricLine, bool, bool) {
	endpoint := r.amllBaseURL + "/v1/lyrics/get?ncmMusicId=" + url.QueryEscape(ncmID)
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return nil, false, false
	}
	req.Header.Set("User-Agent", lyricsUserAgent)
	resp, err := r.onlineClient.Do(req)
	if err != nil {
		return nil, false, false
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, false, false
	}
	var payload struct {
		Data struct {
			Lyrics string `json:"lyrics"`
		} `json:"data"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, lyricsMaximumBodyBytes)).Decode(&payload); err != nil {
		return nil, false, false
	}
	lines, wordTimed := ParseTTML(payload.Data.Lyrics)
	return lines, wordTimed, len(lines) > 0
}

func cleanTrackTitle(raw string) string {
	s := strings.TrimSpace(raw)
	// Strip trailing bracketed edition suffixes like "(Live)", "[Remastered]", "(feat. ...)"
	for _, pair := range [][2]string{{"(", ")"}, {"[", "]"}, {"（", "）"}, {"【", "】"}} {
		for {
			idx := strings.LastIndex(s, pair[0])
			if idx <= 0 || !strings.HasSuffix(s, pair[1]) {
				break
			}
			inner := strings.ToLower(s[idx+len(pair[0]) : len(s)-len(pair[1])])
			if strings.Contains(inner, "feat") || strings.Contains(inner, "live") ||
				strings.Contains(inner, "remaster") || strings.Contains(inner, "ver") ||
				strings.Contains(inner, "edit") || strings.Contains(inner, "mix") ||
				strings.Contains(inner, "伴奏") || strings.Contains(inner, "现场") {
				s = strings.TrimSpace(s[:idx])
				continue
			}
			break
		}
	}
	return s
}

func artistMatches(candidateArtists string, targetArtist string) bool {
	t := normalizeKeyPart(targetArtist)
	c := normalizeKeyPart(candidateArtists)
	if t == "" || c == "" {
		return false
	}
	if strings.Contains(c, t) || strings.Contains(t, c) {
		return true
	}
	// Check individual artist tokens split by / , & 、
	splitter := func(r rune) bool {
		return r == '/' || r == ',' || r == '&' || r == '、' || r == ';'
	}
	for _, part := range strings.FieldsFunc(t, splitter) {
		p := normalizeKeyPart(part)
		if len(p) >= 2 && strings.Contains(c, p) {
			return true
		}
	}
	return false
}

func (r *LyricResolver) searchAMLL(ctx context.Context, track LyricsRequest) ([]LyricLine, bool, bool) {
	cleanTitle := cleanTrackTitle(track.Title)
	if cleanTitle == "" {
		return nil, false, false
	}
	params := url.Values{}
	params.Set("musicName", cleanTitle)
	params.Set("pageSize", "25")
	endpoint := r.amllBaseURL + "/v1/lyrics/search?" + params.Encode()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return nil, false, false
	}
	req.Header.Set("User-Agent", lyricsUserAgent)
	resp, err := r.onlineClient.Do(req)
	if err != nil {
		return nil, false, false
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, false, false
	}
	var payload struct {
		Data struct {
			Items []struct {
				ID          json.Number `json:"id"`
				MusicNames  []string    `json:"musicNames"`
				ArtistNames []string    `json:"artistNames"`
			} `json:"items"`
		} `json:"data"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, lyricsMaximumBodyBytes)).Decode(&payload); err != nil {
		return nil, false, false
	}
	normTitle := normalizeKeyPart(cleanTitle)
	bestID := ""
	bestScore := 0
	for _, item := range payload.Data.Items {
		score := 0
		for _, name := range item.MusicNames {
			nn := normalizeKeyPart(name)
			if nn == normTitle {
				score = 100
				break
			}
			if strings.Contains(nn, normTitle) || strings.Contains(normTitle, nn) {
				if score < 60 {
					score = 60
				}
			}
		}
		if score == 0 {
			continue
		}
		joinedArtists := strings.Join(item.ArtistNames, " / ")
		if track.Artist != "" {
			if artistMatches(joinedArtists, track.Artist) {
				score += 50
			} else {
				// Require artist match when track has an artist to avoid wrong-song TTML.
				continue
			}
		}
		if score > bestScore {
			bestScore = score
			bestID = strings.TrimSpace(item.ID.String())
		}
	}
	if bestID == "" {
		return nil, false, false
	}

	getReq, err := http.NewRequestWithContext(ctx, http.MethodGet, r.amllBaseURL+"/v1/lyrics/get?id="+url.QueryEscape(bestID), nil)
	if err != nil {
		return nil, false, false
	}
	getReq.Header.Set("User-Agent", lyricsUserAgent)
	getResp, err := r.onlineClient.Do(getReq)
	if err != nil {
		return nil, false, false
	}
	defer getResp.Body.Close()
	if getResp.StatusCode != http.StatusOK {
		return nil, false, false
	}
	var lyricPayload struct {
		Data struct {
			Lyrics string `json:"lyrics"`
		} `json:"data"`
	}
	if err := json.NewDecoder(io.LimitReader(getResp.Body, lyricsMaximumBodyBytes)).Decode(&lyricPayload); err != nil {
		return nil, false, false
	}
	lines, wordTimed := ParseTTML(lyricPayload.Data.Lyrics)
	return lines, wordTimed, len(lines) > 0
}

func (r *LyricResolver) fetchLRCLIB(ctx context.Context, track LyricsRequest) ([]LyricLine, bool, int, error) {
	params := url.Values{}
	params.Set("track_name", track.Title)
	if track.Artist != "" {
		params.Set("artist_name", track.Artist)
	}
	if track.Album != "" {
		params.Set("album_name", track.Album)
	}
	if track.DurationMs > 0 {
		params.Set("duration", strconv.FormatInt((track.DurationMs+500)/1000, 10))
	}
	endpoint := r.lrclibBaseURL + "/api/get?" + params.Encode()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return nil, false, 0, err
	}
	req.Header.Set("Accept", "application/json")
	req.Header.Set("User-Agent", lyricsUserAgent)

	resp, err := r.onlineClient.Do(req)
	if err != nil {
		return nil, false, 0, err
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusOK {
		var payload struct {
			SyncedLyrics string `json:"syncedLyrics"`
		}
		if err := json.NewDecoder(io.LimitReader(resp.Body, lyricsMaximumBodyBytes)).Decode(&payload); err != nil {
			return nil, false, resp.StatusCode, err
		}
		lines, wordTimed := AutoParseLyrics(payload.SyncedLyrics, "")
		if len(lines) > 0 {
			return lines, wordTimed, resp.StatusCode, nil
		}
	} else if resp.StatusCode != http.StatusNotFound {
		return nil, false, resp.StatusCode, fmt.Errorf("lrclib returned HTTP %d", resp.StatusCode)
	}

	// Smart fallback: fuzzy search LRCLIB when exact /api/get misses (e.g., "(Live)", album mismatch).
	cleanTitle := cleanTrackTitle(track.Title)
	searchParams := url.Values{}
	searchParams.Set("track_name", cleanTitle)
	if track.Artist != "" {
		searchParams.Set("artist_name", track.Artist)
	}
	searchReq, err := http.NewRequestWithContext(ctx, http.MethodGet, r.lrclibBaseURL+"/api/search?"+searchParams.Encode(), nil)
	if err != nil {
		return nil, false, http.StatusNotFound, nil
	}
	searchReq.Header.Set("Accept", "application/json")
	searchReq.Header.Set("User-Agent", lyricsUserAgent)
	sResp, err := r.onlineClient.Do(searchReq)
	if err != nil {
		return nil, false, 0, err
	}
	defer sResp.Body.Close()
	if sResp.StatusCode != http.StatusOK {
		return nil, false, http.StatusNotFound, nil
	}
	var results []struct {
		TrackName    string  `json:"trackName"`
		ArtistName   string  `json:"artistName"`
		Duration     float64 `json:"duration"`
		SyncedLyrics string  `json:"syncedLyrics"`
	}
	if err := json.NewDecoder(io.LimitReader(sResp.Body, lyricsMaximumBodyBytes)).Decode(&results); err != nil {
		return nil, false, http.StatusNotFound, nil
	}
	targetDurSec := float64(track.DurationMs) / 1000.0
	normTitle := normalizeKeyPart(cleanTitle)
	bestSynced := ""
	bestScore := -1
	for _, cand := range results {
		if strings.TrimSpace(cand.SyncedLyrics) == "" {
			continue
		}
		score := 0
		cn := normalizeKeyPart(cand.TrackName)
		if cn == normTitle {
			score += 100
		} else if strings.Contains(cn, normTitle) || strings.Contains(normTitle, cn) {
			score += 50
		} else {
			continue
		}
		if track.Artist != "" && artistMatches(cand.ArtistName, track.Artist) {
			score += 40
		}
		if targetDurSec > 0 && cand.Duration > 0 {
			diff := cand.Duration - targetDurSec
			if diff < 0 {
				diff = -diff
			}
			if diff <= 3 {
				score += 30
			} else if diff <= 8 {
				score += 15
			} else if diff > 20 {
				score -= 40
			}
		}
		if score > bestScore {
			bestScore = score
			bestSynced = cand.SyncedLyrics
		}
	}
	if bestSynced == "" {
		return nil, false, http.StatusNotFound, nil
	}
	lines, wordTimed := AutoParseLyrics(bestSynced, "")
	return lines, wordTimed, http.StatusOK, nil
}
