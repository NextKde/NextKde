package main

import (
	"encoding/xml"
	"io"
	"math"
	"regexp"
	"sort"
	"strconv"
	"strings"
)

// LyricWord represents one timed syllable or word inside a LyricLine.
type LyricWord struct {
	StartMs int64  `json:"startMs"`
	EndMs   int64  `json:"endMs"`
	Text    string `json:"text"`
}

// LyricLine is the canonical timeline entry shared by kos-data-service and QML.
type LyricLine struct {
	StartMs     int64       `json:"startMs"`
	EndMs       int64       `json:"endMs"`
	Text        string      `json:"text"`
	Translation string      `json:"translation,omitempty"`
	Words       []LyricWord `json:"words,omitempty"`
}

var (
	lrcOffsetPattern   = regexp.MustCompile(`(?i)\[offset:([+-]?\d+)\]`)
	lrcTimeTagPattern  = regexp.MustCompile(`^\[(\d+):(\d{2})(?:[.:](\d{1,3}))?\]`)
	elrcWordTagPattern = regexp.MustCompile(`<(\d+):(\d{2})(?:[.:](\d{1,3}))?>`)
	yrcLinePattern     = regexp.MustCompile(`^\[(\d+),(\d+)\](.*)$`)
	yrcWordPattern     = regexp.MustCompile(`\((\d+),(\d+),\d+\)([^(]*)`)
)

func parseFractionMs(frac string) int64 {
	switch len(frac) {
	case 0:
		return 0
	case 1:
		v, _ := strconv.ParseInt(frac, 10, 64)
		return v * 100
	case 2:
		v, _ := strconv.ParseInt(frac, 10, 64)
		return v * 10
	default:
		v, _ := strconv.ParseInt(frac[:3], 10, 64)
		return v
	}
}

func parseClockMs(minStr, secStr, fracStr string) (int64, bool) {
	mins, err1 := strconv.ParseInt(minStr, 10, 64)
	secs, err2 := strconv.ParseInt(secStr, 10, 64)
	if err1 != nil || err2 != nil || secs >= 60 {
		return 0, false
	}
	return (mins*60+secs)*1000 + parseFractionMs(fracStr), true
}

func finalizeLineEndTimes(lines []LyricLine) []LyricLine {
	sort.SliceStable(lines, func(i, j int) bool {
		return lines[i].StartMs < lines[j].StartMs
	})
	// Merge stacked bilingual lines sharing the same timestamp (within 10ms)
	// so original + translation do not collide or cause rapid line flicker.
	merged := make([]LyricLine, 0, len(lines))
	for _, line := range lines {
		if len(merged) > 0 {
			prev := &merged[len(merged)-1]
			delta := line.StartMs - prev.StartMs
			if delta < 0 {
				delta = -delta
			}
			if delta <= 10 && prev.Text != "" && line.Text != "" && prev.Translation == "" && len(line.Words) == 0 {
				prev.Translation = line.Text
				continue
			}
		}
		merged = append(merged, line)
	}
	lines = merged

	for i := range lines {
		if lines[i].EndMs <= lines[i].StartMs {
			if i+1 < len(lines) && lines[i+1].StartMs > lines[i].StartMs {
				lines[i].EndMs = lines[i+1].StartMs
			} else {
				lines[i].EndMs = lines[i].StartMs + 5000
			}
		}
		if len(lines[i].Words) > 0 {
			for w := range lines[i].Words {
				if lines[i].Words[w].EndMs <= lines[i].Words[w].StartMs {
					if w+1 < len(lines[i].Words) && lines[i].Words[w+1].StartMs > lines[i].Words[w].StartMs {
						lines[i].Words[w].EndMs = lines[i].Words[w+1].StartMs
					} else {
						lines[i].Words[w].EndMs = lines[i].EndMs
					}
				}
			}
		}
	}
	return lines
}

// isNeteaseCreditJSON skips NetEase's inline JSON credit headers like {"t":0,"c":[{"tx":"作词: ..."}]}.
func isNeteaseCreditJSON(s string) bool {
	t := strings.TrimSpace(s)
	return strings.HasPrefix(t, "{") && strings.HasSuffix(t, "}") && strings.Contains(t, `"c":`)
}

// ParseLRC parses standard LRC and enhanced word-timed LRC (<mm:ss.xx>word).
func ParseLRC(raw string) ([]LyricLine, bool) {
	if strings.TrimSpace(raw) == "" {
		return nil, false
	}
	var offsetMs int64
	if matches := lrcOffsetPattern.FindAllStringSubmatch(raw, -1); len(matches) > 0 {
		last := matches[len(matches)-1]
		if parsed, err := strconv.ParseInt(last[1], 10, 64); err == nil {
			offsetMs = parsed
		}
	}

	var lines []LyricLine
	wordTimed := false
	for _, rawLine := range strings.Split(strings.ReplaceAll(raw, "\r\n", "\n"), "\n") {
		rest := strings.TrimSpace(rawLine)
		if rest == "" || isNeteaseCreditJSON(rest) {
			continue
		}
		var timestamps []int64
		for {
			m := lrcTimeTagPattern.FindStringSubmatch(rest)
			if m == nil {
				break
			}
			if ms, ok := parseClockMs(m[1], m[2], m[3]); ok {
				adjusted := ms - offsetMs
				if adjusted < 0 {
					adjusted = 0
				}
				timestamps = append(timestamps, adjusted)
			}
			rest = rest[len(m[0]):]
		}
		if len(timestamps) == 0 {
			continue
		}
		rest = strings.TrimSpace(rest)

		// Check for enhanced LRC inline word timestamps: <mm:ss.xx>
		wordMatches := elrcWordTagPattern.FindAllStringSubmatchIndex(rest, -1)
		if len(wordMatches) > 0 {
			var words []LyricWord
			var plain strings.Builder
			for idx, loc := range wordMatches {
				minStr := rest[loc[2]:loc[3]]
				secStr := rest[loc[4]:loc[5]]
				fracStr := ""
				if loc[6] >= 0 && loc[7] >= 0 {
					fracStr = rest[loc[6]:loc[7]]
				}
				startMs, ok := parseClockMs(minStr, secStr, fracStr)
				if !ok {
					continue
				}
				startMs -= offsetMs
				if startMs < 0 {
					startMs = 0
				}
				textEnd := len(rest)
				if idx+1 < len(wordMatches) {
					textEnd = wordMatches[idx+1][0]
				}
				token := rest[loc[1]:textEnd]
				if token == "" {
					continue
				}
				words = append(words, LyricWord{
					StartMs: startMs,
					EndMs:   startMs,
					Text:    token,
				})
				plain.WriteString(token)
			}
			if len(words) > 1 {
				wordTimed = true
			}
			for _, ts := range timestamps {
				copied := make([]LyricWord, len(words))
				copy(copied, words)
				lines = append(lines, LyricLine{
					StartMs: ts,
					Text:    strings.TrimSpace(plain.String()),
					Words:   copied,
				})
			}
			continue
		}

		for _, ts := range timestamps {
			lines = append(lines, LyricLine{
				StartMs: ts,
				Text:    rest,
			})
		}
	}
	if len(lines) == 0 {
		return nil, false
	}
	return finalizeLineEndTimes(lines), wordTimed
}

// ParseYRC parses NetEase word-timed YRC format: [startMs,durMs](wStart,wDur,0)word.
func ParseYRC(raw string) ([]LyricLine, bool) {
	if strings.TrimSpace(raw) == "" {
		return nil, false
	}
	var lines []LyricLine
	wordTimed := false
	for _, rawLine := range strings.Split(strings.ReplaceAll(raw, "\r\n", "\n"), "\n") {
		trimmed := strings.TrimSpace(rawLine)
		if trimmed == "" || isNeteaseCreditJSON(trimmed) {
			continue
		}
		m := yrcLinePattern.FindStringSubmatch(trimmed)
		if m == nil {
			continue
		}
		lineStart, err1 := strconv.ParseInt(m[1], 10, 64)
		lineDur, err2 := strconv.ParseInt(m[2], 10, 64)
		if err1 != nil || err2 != nil {
			continue
		}
		wordMatches := yrcWordPattern.FindAllStringSubmatch(m[3], -1)
		if len(wordMatches) == 0 {
			continue
		}
		var words []LyricWord
		var plain strings.Builder
		for _, wm := range wordMatches {
			ws, e1 := strconv.ParseInt(wm[1], 10, 64)
			wd, e2 := strconv.ParseInt(wm[2], 10, 64)
			if e1 != nil || e2 != nil || wm[3] == "" {
				continue
			}
			words = append(words, LyricWord{
				StartMs: ws,
				EndMs:   ws + wd,
				Text:    wm[3],
			})
			plain.WriteString(wm[3])
		}
		if len(words) == 0 {
			continue
		}
		if len(words) > 1 {
			wordTimed = true
		}
		lines = append(lines, LyricLine{
			StartMs: lineStart,
			EndMs:   lineStart + lineDur,
			Text:    strings.TrimSpace(plain.String()),
			Words:   words,
		})
	}
	if len(lines) == 0 {
		return nil, false
	}
	return finalizeLineEndTimes(lines), wordTimed
}

func parseTTMLTimestampMs(raw string) (int64, bool) {
	s := strings.TrimSpace(raw)
	if s == "" {
		return 0, false
	}
	if strings.HasSuffix(s, "ms") {
		v, err := strconv.ParseFloat(strings.TrimSuffix(s, "ms"), 64)
		if err != nil {
			return 0, false
		}
		return int64(math.Round(v)), true
	}
	if strings.HasSuffix(s, "s") {
		v, err := strconv.ParseFloat(strings.TrimSuffix(s, "s"), 64)
		if err != nil {
			return 0, false
		}
		return int64(math.Round(v * 1000)), true
	}
	parts := strings.Split(s, ":")
	if len(parts) == 2 {
		mins, err1 := strconv.ParseFloat(parts[0], 64)
		secs, err2 := strconv.ParseFloat(parts[1], 64)
		if err1 != nil || err2 != nil {
			return 0, false
		}
		return int64(math.Round((mins*60 + secs) * 1000)), true
	}
	if len(parts) == 3 {
		hours, err1 := strconv.ParseFloat(parts[0], 64)
		mins, err2 := strconv.ParseFloat(parts[1], 64)
		secs, err3 := strconv.ParseFloat(parts[2], 64)
		if err1 != nil || err2 != nil || err3 != nil {
			return 0, false
		}
		return int64(math.Round((hours*3600 + mins*60 + secs) * 1000)), true
	}
	v, err := strconv.ParseFloat(s, 64)
	if err != nil {
		return 0, false
	}
	return int64(math.Round(v * 1000)), true
}

func xmlAttr(attrs []xml.Attr, local string) string {
	for _, a := range attrs {
		if a.Name.Local == local {
			return a.Value
		}
	}
	return ""
}

// ParseTTML parses AMLL-compatible TTML lyrics with word spans and translations.
func ParseTTML(raw string) ([]LyricLine, bool) {
	if !strings.Contains(raw, "<p") {
		return nil, false
	}
	dec := xml.NewDecoder(strings.NewReader(raw))
	var lines []LyricLine
	wordTimed := false

	inP := false
	var current LyricLine
	var plain strings.Builder
	var trans strings.Builder

	type spanState struct {
		role    string
		startMs int64
		endMs   int64
		hasTime bool
		buf     strings.Builder
	}
	var spanStack []*spanState

	for {
		tok, err := dec.Token()
		if err == io.EOF {
			break
		}
		if err != nil {
			break
		}
		switch t := tok.(type) {
		case xml.StartElement:
			switch t.Name.Local {
			case "p":
				beginMs, okB := parseTTMLTimestampMs(xmlAttr(t.Attr, "begin"))
				if !okB {
					continue
				}
				endMs, _ := parseTTMLTimestampMs(xmlAttr(t.Attr, "end"))
				inP = true
				current = LyricLine{StartMs: beginMs, EndMs: endMs}
				plain.Reset()
				trans.Reset()
				spanStack = spanStack[:0]
			case "span":
				if !inP {
					continue
				}
				role := xmlAttr(t.Attr, "role")
				b, okB := parseTTMLTimestampMs(xmlAttr(t.Attr, "begin"))
				e, okE := parseTTMLTimestampMs(xmlAttr(t.Attr, "end"))
				spanStack = append(spanStack, &spanState{
					role:    role,
					startMs: b,
					endMs:   e,
					hasTime: okB && okE && e >= b,
				})
			}
		case xml.CharData:
			if !inP {
				continue
			}
			text := string(t)
			if len(spanStack) > 0 {
				top := spanStack[len(spanStack)-1]
				top.buf.WriteString(text)
			} else {
				plain.WriteString(text)
			}
		case xml.EndElement:
			switch t.Name.Local {
			case "span":
				if !inP || len(spanStack) == 0 {
					continue
				}
				top := spanStack[len(spanStack)-1]
				spanStack = spanStack[:len(spanStack)-1]
				content := top.buf.String()
				switch top.role {
				case "x-translation":
					if trimmed := strings.TrimSpace(content); trimmed != "" {
						if trans.Len() > 0 {
							trans.WriteByte(' ')
						}
						trans.WriteString(trimmed)
					}
				case "x-bg", "x-roman":
					// Skip background vocals & romanization for compact top-bar display.
				default:
					if content != "" {
						plain.WriteString(content)
						if top.hasTime {
							current.Words = append(current.Words, LyricWord{
								StartMs: top.startMs,
								EndMs:   top.endMs,
								Text:    content,
							})
						}
					}
				}
			case "p":
				if !inP {
					continue
				}
				inP = false
				current.Text = strings.TrimSpace(plain.String())
				current.Translation = strings.TrimSpace(trans.String())
				if current.Text != "" {
					if len(current.Words) > 1 {
						wordTimed = true
					}
					lines = append(lines, current)
				}
			}
		}
	}
	if len(lines) == 0 {
		return nil, false
	}
	return finalizeLineEndTimes(lines), wordTimed
}

// MergeTranslations attaches translation lines onto mainLines by closest StartMs.
func MergeTranslations(mainLines, transLines []LyricLine) []LyricLine {
	if len(mainLines) == 0 || len(transLines) == 0 {
		return mainLines
	}
	for i := range mainLines {
		if mainLines[i].Translation != "" {
			continue
		}
		var bestDelta int64 = 351
		bestText := ""
		for _, tl := range transLines {
			if tl.Text == "" {
				continue
			}
			delta := mainLines[i].StartMs - tl.StartMs
			if delta < 0 {
				delta = -delta
			}
			if delta < bestDelta {
				bestDelta = delta
				bestText = tl.Text
			}
		}
		if bestText != "" {
			mainLines[i].Translation = bestText
		}
	}
	return mainLines
}

// AutoParseLyrics detects TTML, YRC, or LRC and optionally merges LRC translations.
func AutoParseLyrics(raw, translationRaw string) ([]LyricLine, bool) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return nil, false
	}
	var lines []LyricLine
	var wordTimed bool
	switch {
	case strings.Contains(trimmed, "<tt") || strings.Contains(trimmed, "<p "):
		lines, wordTimed = ParseTTML(trimmed)
	case yrcLinePattern.MatchString(firstNonEmptyLine(trimmed)):
		lines, wordTimed = ParseYRC(trimmed)
	default:
		lines, wordTimed = ParseLRC(trimmed)
	}
	if len(lines) > 0 && strings.TrimSpace(translationRaw) != "" {
		transLines, _ := ParseLRC(translationRaw)
		lines = MergeTranslations(lines, transLines)
	}
	return lines, wordTimed
}

func firstNonEmptyLine(s string) string {
	for _, line := range strings.Split(s, "\n") {
		if t := strings.TrimSpace(line); t != "" {
			return t
		}
	}
	return ""
}
