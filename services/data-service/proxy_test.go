package main

import (
	"context"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestLocalClientAlwaysBypassesProxyEnv(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{"ok":true}`))
	}))
	defer srv.Close()

	// Point env proxies to a dead port; localClient must still succeed directly.
	t.Setenv("HTTP_PROXY", "http://127.0.0.1:1")
	t.Setenv("HTTPS_PROXY", "http://127.0.0.1:1")
	t.Setenv("ALL_PROXY", "socks5://127.0.0.1:1")
	t.Setenv("NO_PROXY", "")

	client := newLocalHTTPClient()
	resp, err := client.Get(srv.URL)
	if err != nil {
		t.Fatalf("localClient failed under dead proxy env: %v", err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("expected 200, got %d", resp.StatusCode)
	}
}

func TestParseKioslavercManualAndSpacePort(t *testing.T) {
	dir := t.TempDir()
	kioPath := filepath.Join(dir, "kioslaverc")
	content := `[Proxy Settings]
ProxyType=1
httpProxy=http://127.0.0.1 7890
httpsProxy=http://127.0.0.1:7891
socksProxy=socks5://127.0.0.1 7892
NoProxyFor=localhost,127.0.0.1,.internal.example
`
	if err := os.WriteFile(kioPath, []byte(content), 0600); err != nil {
		t.Fatal(err)
	}

	resolver := newDynamicProxyResolver(kioPath)
	reqHTTPS, _ := http.NewRequest(http.MethodGet, "https://lrclib.net/api/get", nil)
	p, err := resolver.ProxyFunc(reqHTTPS)
	if err != nil || p == nil || p.Host != "127.0.0.1:7891" {
		t.Fatalf("expected https proxy 127.0.0.1:7891, got %v (err=%v)", p, err)
	}

	reqHTTP, _ := http.NewRequest(http.MethodGet, "http://example.com/a", nil)
	p, err = resolver.ProxyFunc(reqHTTP)
	if err != nil || p == nil || p.Host != "127.0.0.1:7890" {
		t.Fatalf("expected http proxy 127.0.0.1:7890, got %v (err=%v)", p, err)
	}

	reqNoProxy, _ := http.NewRequest(http.MethodGet, "https://api.internal.example/x", nil)
	if p, _ := resolver.ProxyFunc(reqNoProxy); p != nil {
		t.Fatalf("expected NoProxyFor match to return nil, got %v", p)
	}

	reqLoopback, _ := http.NewRequest(http.MethodGet, "http://127.0.0.1:27232/player", nil)
	if p, _ := resolver.ProxyFunc(reqLoopback); p != nil {
		t.Fatalf("expected loopback to bypass proxy, got %v", p)
	}
}

func TestDynamicHTTPClientFallbackWhenProxyDown(t *testing.T) {
	// Start an upstream server on loopback, and simulate a non-loopback host
	// via custom proxyClient/directClient test using a dead proxy URL.
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte("direct-ok"))
	}))
	defer upstream.Close()

	dir := t.TempDir()
	kioPath := filepath.Join(dir, "kioslaverc")
	_ = os.WriteFile(kioPath, []byte("[Proxy Settings]\nProxyType=1\nhttpProxy=http://127.0.0.1:1\n"), 0600)

	client := newDynamicHTTPClient(kioPath)
	// Override directClient transport to route example.test to our httptest server
	// while proxyClient attempts to talk to dead proxy 127.0.0.1:1.
	upURL, _ := url.Parse(upstream.URL)
	dialer := &net.Dialer{Timeout: 2 * time.Second}
	client.directClient.Transport = &http.Transport{
		Proxy: nil,
		DialContext: func(ctx context.Context, network, _ string) (net.Conn, error) {
			return dialer.DialContext(ctx, network, upURL.Host)
		},
	}
	fallbackReq, _ := http.NewRequest(http.MethodGet, "http://lyrics.example.test/api/get", nil)
	resp, err := client.Do(fallbackReq)
	if err != nil {
		t.Fatalf("expected direct fallback to succeed when proxy is dead, got err=%v", err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("expected 200 from fallback upstream, got %d", resp.StatusCode)
	}
	if !isLikelyProxyError(errStr("proxyconnect tcp: dial tcp 127.0.0.1:7890: connect: connection refused")) {
		t.Fatalf("expected proxyconnect connection refused to be classified as proxy error")
	}

	// Verify hot-reload when kioslaverc changes from ProxyType=1 to ProxyType=0.
	time.Sleep(15 * time.Millisecond)
	_ = os.WriteFile(kioPath, []byte("[Proxy Settings]\nProxyType=0\n"), 0600)
	t.Setenv("HTTP_PROXY", "")
	t.Setenv("HTTPS_PROXY", "")
	t.Setenv("ALL_PROXY", "")
	req, _ := http.NewRequest(http.MethodGet, "https://lrclib.net/api/get", nil)
	if p, _ := client.resolver.ProxyFunc(req); p != nil {
		t.Fatalf("expected direct after kioslaverc hot-reload, got %v", p)
	}
}

type errStr string

func (e errStr) Error() string { return string(e) }
