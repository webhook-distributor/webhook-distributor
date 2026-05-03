package forwardbus

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"

	"github.com/ornavon/webhook-distributor/foundation/web"
)

func TestForwardSuccess(t *testing.T) {
	var hits int32
	var gotBody string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		atomic.AddInt32(&hits, 1)
		b, _ := io.ReadAll(r.Body)
		gotBody = string(b)
		w.WriteHeader(http.StatusOK)
	}))
	defer srv.Close()

	f := New(Config{
		Targets:        []string{srv.URL},
		MaxRetries:     3,
		BaseBackoff:    time.Millisecond,
		RequestTimeout: time.Second,
	})

	payload, _ := json.Marshal(web.WebhookPayload{Body: `{"hello":"world"}`, Headers: map[string]string{"X-Test": "yes"}})
	if !f.Forward(context.Background(), payload) {
		t.Fatalf("expected forward success")
	}
	if atomic.LoadInt32(&hits) != 1 {
		t.Fatalf("expected exactly 1 delivery, got %d", hits)
	}
	if gotBody != `{"hello":"world"}` {
		t.Fatalf("unexpected body forwarded: %q", gotBody)
	}
}

func TestForwardRetriesThenSucceeds(t *testing.T) {
	var hits int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		n := atomic.AddInt32(&hits, 1)
		if n < 3 {
			w.WriteHeader(http.StatusInternalServerError)
			return
		}
		w.WriteHeader(http.StatusOK)
	}))
	defer srv.Close()

	f := New(Config{
		Targets:        []string{srv.URL},
		MaxRetries:     5,
		BaseBackoff:    time.Millisecond,
		RequestTimeout: time.Second,
	})

	payload, _ := json.Marshal(web.WebhookPayload{Body: `{}`})
	if !f.Forward(context.Background(), payload) {
		t.Fatalf("expected forward to eventually succeed")
	}
	if got := atomic.LoadInt32(&hits); got != 3 {
		t.Fatalf("expected 3 attempts, got %d", got)
	}
}

func TestForwardFailsAfterMaxRetries(t *testing.T) {
	var hits int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		atomic.AddInt32(&hits, 1)
		w.WriteHeader(http.StatusInternalServerError)
	}))
	defer srv.Close()

	f := New(Config{
		Targets:        []string{srv.URL},
		MaxRetries:     3,
		BaseBackoff:    time.Millisecond,
		RequestTimeout: time.Second,
	})

	payload, _ := json.Marshal(web.WebhookPayload{Body: `{}`})
	if f.Forward(context.Background(), payload) {
		t.Fatalf("expected forward failure")
	}
	if got := atomic.LoadInt32(&hits); got != 3 {
		t.Fatalf("expected 3 attempts, got %d", got)
	}
}

func TestForwardSkipsXForwardedHeaders(t *testing.T) {
	headerSeen := make(map[string]string)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		headerSeen["X-Test"] = r.Header.Get("X-Test")
		headerSeen["X-Forwarded-For"] = r.Header.Get("X-Forwarded-For")
		w.WriteHeader(http.StatusOK)
	}))
	defer srv.Close()

	f := New(Config{
		Targets:        []string{srv.URL},
		MaxRetries:     1,
		BaseBackoff:    time.Millisecond,
		RequestTimeout: time.Second,
	})

	payload, _ := json.Marshal(web.WebhookPayload{
		Body:    `{}`,
		Headers: map[string]string{"X-Test": "yes", "X-Forwarded-For": "1.2.3.4"},
	})
	if !f.Forward(context.Background(), payload) {
		t.Fatalf("expected success")
	}
	if headerSeen["X-Test"] != "yes" {
		t.Fatalf("expected X-Test passthrough, got %q", headerSeen["X-Test"])
	}
	if headerSeen["X-Forwarded-For"] != "" {
		t.Fatalf("expected X-Forwarded-For to be stripped, got %q", headerSeen["X-Forwarded-For"])
	}
}

func TestParseTargets(t *testing.T) {
	got, err := ParseTargets(" http://a , http://b ,, http://c ")
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	want := []string{"http://a", "http://b", "http://c"}
	if len(got) != len(want) {
		t.Fatalf("got %v, want %v", got, want)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("[%d] got %q, want %q", i, got[i], want[i])
		}
	}

	if _, err := ParseTargets("   ,, "); err == nil {
		t.Fatalf("expected error for empty target list")
	}
}
