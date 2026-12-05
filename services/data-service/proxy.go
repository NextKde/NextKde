package main

import (
	"bufio"
	"context"
	"errors"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

const (
	localHTTPTimeout       = 1200 * time.Millisecond
	onlineHTTPTimeout      = 7 * time.Second
	proxyBypassCooldown    = 60 * time.Second
	kioslaveProxyManual    = 1
	kioslaveProxyEnv       = 3
	kioslaveProxyDirect    = 0
)

// newLocalHTTPClient builds an HTTP client that strictly bypasses all system
// and environment proxies, ensuring loopback player APIs (YesPlayMusic,
// LX Music) are never hijacked by Clash/Mihomo/V2Ray.
func newLocalHTTPClient() *http.Client {
	transport := &http.Transport{
		Proxy: nil,
		DialContext: (&net.Dialer{
			Timeout:   800 * time.Millisecond,
			KeepAlive: 15 * time.Second,
		}).DialContext,
		MaxIdleConns:        4,
		IdleConnTimeout:     30 * time.Second,
		TLSHandshakeTimeout: 1 * time.Second,
	}
	return &http.Client{
		Transport: transport,
		Timeout:   localHTTPTimeout,
	}
}

type kioslaveProxyState struct {
	mode       int
	httpProxy  *url.URL
	httpsProxy *url.URL
	socksProxy *url.URL
	noProxy    []string
}

type dynamicProxyResolver struct {
	mu           sync.Mutex
	kioslavePath string
	lastMod      time.Time
	hasFile      bool
	kioslave     kioslaveProxyState
}

func newDynamicProxyResolver(kioslavePath string) *dynamicProxyResolver {
	if kioslavePath == "" {
		home, _ := os.UserHomeDir()
		cfgRoot := homePath("XDG_CONFIG_HOME", filepath.Join(home, ".config"))
		kioslavePath = filepath.Join(cfgRoot, "kioslaverc")
	}
	return &dynamicProxyResolver{kioslavePath: kioslavePath}
}

// isLoopbackHost returns true for localhost / 127.0.0.0/8 / ::1 so loopback
// endpoints are never routed through an external proxy even if onlineClient is used.
func isLoopbackHost(host string) bool {
	h := host
	if parsedHost, _, err := net.SplitHostPort(host); err == nil {
		h = parsedHost
	}
	h = strings.Trim(strings.ToLower(strings.TrimSpace(h)), "[]")
	if h == "localhost" || strings.HasSuffix(h, ".localhost") {
		return true
	}
	ip := net.ParseIP(h)
	return ip != nil && ip.IsLoopback()
}

func parseKioProxyURL(raw, defaultScheme string) *url.URL {
	s := strings.TrimSpace(raw)
	if s == "" {
		return nil
	}
	// KDE kioslaverc frequently stores "http://127.0.0.1 7890" (space before port).
	if parts := strings.Fields(s); len(parts) == 2 {
		if !strings.Contains(strings.TrimPrefix(strings.TrimPrefix(parts[0], "http://"), "https://"), ":") {
			s = parts[0] + ":" + parts[1]
		}
	}
	if !strings.Contains(s, "://") {
		s = defaultScheme + "://" + s
	}
	u, err := url.Parse(s)
	if err != nil || u.Host == "" {
		return nil
	}
	return u
}

func parseKioslaverc(path string) (kioslaveProxyState, bool) {
	file, err := os.Open(path)
	if err != nil {
		return kioslaveProxyState{}, false
	}
	defer file.Close()

	state := kioslaveProxyState{mode: -1}
	inProxySection := false
	scanner := bufio.NewScanner(file)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, ";") {
			continue
		}
		if strings.HasPrefix(line, "[") && strings.HasSuffix(line, "]") {
			inProxySection = strings.EqualFold(line, "[Proxy Settings]")
			continue
		}
		if !inProxySection {
			continue
		}
		key, val, ok := strings.Cut(line, "=")
		if !ok {
			continue
		}
		key = strings.TrimSpace(key)
		val = strings.TrimSpace(val)
		switch key {
		case "ProxyType":
			switch val {
			case "0":
				state.mode = kioslaveProxyDirect
			case "1":
				state.mode = kioslaveProxyManual
			case "3":
				state.mode = kioslaveProxyEnv
			default:
				state.mode = -1
			}
		case "httpProxy":
			state.httpProxy = parseKioProxyURL(val, "http")
		case "httpsProxy":
			state.httpsProxy = parseKioProxyURL(val, "http")
		case "socksProxy":
			state.socksProxy = parseKioProxyURL(val, "socks5")
		case "NoProxyFor":
			for _, item := range strings.Split(val, ",") {
				trimmed := strings.ToLower(strings.TrimSpace(item))
				if trimmed != "" {
					state.noProxy = append(state.noProxy, trimmed)
				}
			}
		}
	}
	return state, state.mode >= 0
}

func hostMatchesNoProxy(host string, rules []string) bool {
	if len(rules) == 0 {
		return false
	}
	h := host
	if parsedHost, _, err := net.SplitHostPort(host); err == nil {
		h = parsedHost
	}
	h = strings.Trim(strings.ToLower(strings.TrimSpace(h)), "[]")
	for _, rule := range rules {
		if rule == "*" {
			return true
		}
		r := strings.TrimPrefix(rule, ".")
		if h == r || strings.HasSuffix(h, "."+r) {
			return true
		}
	}
	return false
}

func (r *dynamicProxyResolver) reloadKioslaveLocked() {
	if r.kioslavePath == "" {
		r.hasFile = false
		return
	}
	info, err := os.Stat(r.kioslavePath)
	if err != nil {
		r.hasFile = false
		r.lastMod = time.Time{}
		r.kioslave = kioslaveProxyState{mode: -1}
		return
	}
	if r.hasFile && info.ModTime().Equal(r.lastMod) {
		return
	}
	parsed, ok := parseKioslaverc(r.kioslavePath)
	r.hasFile = ok
	r.lastMod = info.ModTime()
	r.kioslave = parsed
}

func envProxyForURL(target *url.URL) *url.URL {
	if target == nil {
		return nil
	}
	if noProxy := firstNonEmptyEnv("NO_PROXY", "no_proxy"); noProxy != "" {
		var rules []string
		for _, item := range strings.Split(noProxy, ",") {
			if t := strings.ToLower(strings.TrimSpace(item)); t != "" {
				rules = append(rules, t)
			}
		}
		if hostMatchesNoProxy(target.Host, rules) {
			return nil
		}
	}
	var raw string
	switch strings.ToLower(target.Scheme) {
	case "https":
		raw = firstNonEmptyEnv("HTTPS_PROXY", "https_proxy", "ALL_PROXY", "all_proxy", "HTTP_PROXY", "http_proxy")
	default:
		raw = firstNonEmptyEnv("HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy")
	}
	return parseKioProxyURL(raw, "http")
}

func firstNonEmptyEnv(keys ...string) string {
	for _, k := range keys {
		if v := strings.TrimSpace(os.Getenv(k)); v != "" {
			return v
		}
	}
	return ""
}

// ProxyFunc resolves the proxy URL dynamically on every request without
// relying on net/http's sync.Once environment cache.
func (r *dynamicProxyResolver) ProxyFunc(req *http.Request) (*url.URL, error) {
	if req == nil || req.URL == nil || isLoopbackHost(req.URL.Host) {
		return nil, nil
	}
	r.mu.Lock()
	r.reloadKioslaveLocked()
	hasKio := r.hasFile
	kio := r.kioslave
	r.mu.Unlock()

	if hasKio {
		switch kio.mode {
		case kioslaveProxyDirect:
			// Even when KDE says Direct, honor explicit process env if present.
			return envProxyForURL(req.URL), nil
		case kioslaveProxyManual:
			if hostMatchesNoProxy(req.URL.Host, kio.noProxy) {
				return nil, nil
			}
			if strings.EqualFold(req.URL.Scheme, "https") && kio.httpsProxy != nil {
				return kio.httpsProxy, nil
			}
			if kio.httpProxy != nil {
				return kio.httpProxy, nil
			}
			if kio.socksProxy != nil {
				return kio.socksProxy, nil
			}
			return nil, nil
		case kioslaveProxyEnv:
			return envProxyForURL(req.URL), nil
		}
	}
	return envProxyForURL(req.URL), nil
}

// DynamicHTTPClient executes online HTTP requests with dynamic KDE/env proxy
// resolution and automatic direct fallback if the configured proxy is down.
type DynamicHTTPClient struct {
	resolver     *dynamicProxyResolver
	proxyClient  *http.Client
	directClient *http.Client

	mu               sync.Mutex
	proxyBypassUntil time.Time
	now              func() time.Time
}

func newDynamicHTTPClient(kioslavePath string) *DynamicHTTPClient {
	resolver := newDynamicProxyResolver(kioslavePath)
	dialer := &net.Dialer{
		Timeout:   4 * time.Second,
		KeepAlive: 30 * time.Second,
	}
	proxyTransport := &http.Transport{
		Proxy:               resolver.ProxyFunc,
		DialContext:         dialer.DialContext,
		MaxIdleConns:        8,
		IdleConnTimeout:     45 * time.Second,
		TLSHandshakeTimeout: 5 * time.Second,
	}
	directTransport := &http.Transport{
		Proxy:               nil,
		DialContext:         dialer.DialContext,
		MaxIdleConns:        8,
		IdleConnTimeout:     45 * time.Second,
		TLSHandshakeTimeout: 5 * time.Second,
	}
	return &DynamicHTTPClient{
		resolver:     resolver,
		proxyClient:  &http.Client{Transport: proxyTransport, Timeout: onlineHTTPTimeout},
		directClient: &http.Client{Transport: directTransport, Timeout: onlineHTTPTimeout},
		now:          time.Now,
	}
}

func isLikelyProxyError(err error) bool {
	if err == nil || errors.Is(err, context.Canceled) {
		return false
	}
	msg := strings.ToLower(err.Error())
	return strings.Contains(msg, "proxyconnect") ||
		strings.Contains(msg, "connection refused") ||
		strings.Contains(msg, "socks connect") ||
		strings.Contains(msg, "eof")
}

// Do runs the request through the dynamic proxy client, automatically falling
// back to a direct connection if the proxy itself is unreachable.
func (c *DynamicHTTPClient) Do(req *http.Request) (*http.Response, error) {
	if req == nil || req.URL == nil {
		return c.directClient.Do(req)
	}
	if isLoopbackHost(req.URL.Host) {
		return c.directClient.Do(req)
	}
	proxyURL, _ := c.resolver.ProxyFunc(req)
	if proxyURL == nil {
		return c.directClient.Do(req)
	}

	c.mu.Lock()
	bypassed := c.now().Before(c.proxyBypassUntil)
	c.mu.Unlock()
	if bypassed {
		return c.directClient.Do(req)
	}

	resp, err := c.proxyClient.Do(req)
	if err == nil {
		return resp, nil
	}
	if !isLikelyProxyError(err) || req.Context().Err() != nil {
		return nil, err
	}

	c.mu.Lock()
	c.proxyBypassUntil = c.now().Add(proxyBypassCooldown)
	c.mu.Unlock()

	retryReq := req.Clone(req.Context())
	return c.directClient.Do(retryReq)
}
