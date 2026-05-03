// Package forwardbus contains the domain logic for relaying webhook payloads
// to one or more downstream HTTP endpoints with retry & backoff.
package forwardbus

import (
	"context"
	"crypto/tls"
	"encoding/json"
	"fmt"
	"log"
	"math"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/ornavon/webhook-distributor/foundation/web"
)

// Config drives Forwarder behavior.
type Config struct {
	// Targets is the list of destination URLs each payload is delivered to.
	Targets []string
	// HostOverride, when non-empty, replaces the Host header on outbound
	// requests. When empty, the host is taken from each target URL.
	HostOverride string
	// SSLVerify toggles TLS certificate verification on outbound requests.
	SSLVerify bool
	// MaxRetries is the total number of attempts per delivery batch (>=1).
	MaxRetries int
	// BaseBackoff seeds the exponential backoff between attempts. Defaults to
	// one second when zero.
	BaseBackoff time.Duration
	// RequestTimeout is the per-request HTTP timeout. Defaults to 30 seconds
	// when zero.
	RequestTimeout time.Duration
}

// Forwarder relays webhook payloads against a fixed list of destinations.
type Forwarder struct {
	cfg    Config
	client *http.Client
}

// New builds a Forwarder with an HTTP client honoring the SSLVerify and
// timeout settings on cfg.
func New(cfg Config) *Forwarder {
	if cfg.BaseBackoff <= 0 {
		cfg.BaseBackoff = time.Second
	}
	if cfg.MaxRetries <= 0 {
		cfg.MaxRetries = 1
	}
	if cfg.RequestTimeout <= 0 {
		cfg.RequestTimeout = 30 * time.Second
	}
	return &Forwarder{
		cfg: cfg,
		client: &http.Client{
			Timeout: cfg.RequestTimeout,
			Transport: &http.Transport{
				TLSClientConfig: &tls.Config{InsecureSkipVerify: !cfg.SSLVerify}, //nolint:gosec
			},
		},
	}
}

// Forward decodes payload as a WebhookPayload envelope and delivers it to all
// configured Targets, retrying the whole batch with exponential backoff. It
// returns true only when every target acknowledged with a 2xx.
func (f *Forwarder) Forward(ctx context.Context, payload []byte) bool {
	var envelope web.WebhookPayload
	if err := json.Unmarshal(payload, &envelope); err != nil {
		log.Printf("forwardbus: decode envelope: %v", err)
		return false
	}

	for attempt := 0; attempt < f.cfg.MaxRetries; attempt++ {
		if attempt > 0 {
			wait := f.cfg.BaseBackoff * time.Duration(math.Pow(2, float64(attempt)))
			log.Printf("forwardbus: retrying in %s (attempt %d/%d)", wait, attempt+1, f.cfg.MaxRetries)
			select {
			case <-ctx.Done():
				return false
			case <-time.After(wait):
			}
		}
		if f.deliverAll(ctx, envelope) {
			return true
		}
	}
	return false
}

func (f *Forwarder) deliverAll(ctx context.Context, env web.WebhookPayload) bool {
	success := true
	for _, target := range f.cfg.Targets {
		if !f.deliver(ctx, target, env) {
			success = false
		}
	}
	return success
}

func (f *Forwarder) deliver(ctx context.Context, target string, env web.WebhookPayload) bool {
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, target, strings.NewReader(env.Body))
	if err != nil {
		log.Printf("forwardbus: build request to %s: %v", target, err)
		return false
	}
	req.Header.Set("Content-Type", "application/json")
	for k, v := range env.Headers {
		if strings.Contains(k, "X-Forwarded") {
			continue
		}
		req.Header.Set(k, v)
	}
	if f.cfg.HostOverride != "" {
		req.Host = f.cfg.HostOverride
	} else {
		req.Host = hostFromURL(target)
	}

	resp, err := f.client.Do(req)
	if err != nil {
		log.Printf("forwardbus: send to %s: %v", target, err)
		return false
	}
	defer resp.Body.Close()

	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		log.Printf("forwardbus: %s returned status %s", target, resp.Status)
		return false
	}
	log.Printf("forwardbus: %s acknowledged with %s", target, resp.Status)
	return true
}

func hostFromURL(raw string) string {
	u, err := url.Parse(raw)
	if err != nil {
		return ""
	}
	return u.Host
}

// ParseTargets splits a comma-separated list of URLs, trimming whitespace and
// dropping empty entries. It returns an error when the list is empty.
func ParseTargets(raw string) ([]string, error) {
	var out []string
	for _, t := range strings.Split(raw, ",") {
		t = strings.TrimSpace(t)
		if t == "" {
			continue
		}
		out = append(out, t)
	}
	if len(out) == 0 {
		return nil, fmt.Errorf("no destination URLs configured")
	}
	return out, nil
}
