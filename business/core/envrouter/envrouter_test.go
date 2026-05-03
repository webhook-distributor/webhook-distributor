package envrouter

import (
	"net/http/httptest"
	"strings"
	"testing"
)

func TestDetectStripe(t *testing.T) {
	tests := []struct {
		name        string
		body        string
		metadataKey string
		want        string
		wantErr     bool
	}{
		{
			name:        "metadata wins over livemode",
			body:        `{"livemode":true,"data":{"object":{"metadata":{"env":"  QA "}}}}`,
			metadataKey: "env",
			want:        "qa",
		},
		{
			name:        "metadata key not set falls back to livemode true",
			body:        `{"livemode":true,"data":{"object":{}}}`,
			metadataKey: "env",
			want:        "live",
		},
		{
			name:        "metadata key not set falls back to livemode false",
			body:        `{"livemode":false,"data":{"object":{"metadata":{"other":"x"}}}}`,
			metadataKey: "env",
			want:        "test",
		},
		{
			name:        "empty metadata key skips metadata lookup",
			body:        `{"livemode":true,"data":{"object":{"metadata":{"env":"qa"}}}}`,
			metadataKey: "",
			want:        "live",
		},
		{
			name:        "non-string metadata value falls back",
			body:        `{"livemode":false,"data":{"object":{"metadata":{"env":42}}}}`,
			metadataKey: "env",
			want:        "test",
		},
		{
			name:        "invalid json errors",
			body:        `not-json`,
			metadataKey: "env",
			wantErr:     true,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got, err := Detect(Stripe, []byte(tt.body), nil, StripeOptions{MetadataKey: tt.metadataKey}, UnitOptions{})
			if tt.wantErr {
				if err == nil {
					t.Fatalf("expected error, got %q", got)
				}
				return
			}
			if err != nil {
				t.Fatalf("unexpected error: %v", err)
			}
			if got != tt.want {
				t.Fatalf("got %q, want %q", got, tt.want)
			}
		})
	}
}

func TestDetectUnitTags(t *testing.T) {
	t.Run("single object tag", func(t *testing.T) {
		body := `{"data":{"attributes":{"tags":{"env":"Sandbox"}}}}`
		got, err := Detect(Unit, []byte(body), httptest.NewRequest("POST", "/webhook/unit", strings.NewReader("")),
			StripeOptions{}, UnitOptions{TagKey: "env"})
		if err != nil {
			t.Fatalf("unexpected error: %v", err)
		}
		if got != "sandbox" {
			t.Fatalf("got %q, want sandbox", got)
		}
	})

	t.Run("array tag from first event", func(t *testing.T) {
		body := `{"data":[{"attributes":{"tags":{"env":"qa"}}},{"attributes":{"tags":{"env":"prod"}}}]}`
		got, err := Detect(Unit, []byte(body), httptest.NewRequest("POST", "/webhook/unit", strings.NewReader("")),
			StripeOptions{}, UnitOptions{TagKey: "env"})
		if err != nil {
			t.Fatalf("unexpected error: %v", err)
		}
		if got != "qa" {
			t.Fatalf("got %q, want qa", got)
		}
	})
}

func TestDetectUnitFallbacks(t *testing.T) {
	t.Run("path segment fallback", func(t *testing.T) {
		body := `{"data":[]}`
		req := httptest.NewRequest("POST", "/webhook/unit/Sandbox", strings.NewReader(""))
		got, err := Detect(Unit, []byte(body), req, StripeOptions{}, UnitOptions{TagKey: "env"})
		if err != nil {
			t.Fatalf("unexpected error: %v", err)
		}
		if got != "sandbox" {
			t.Fatalf("got %q, want sandbox", got)
		}
	})

	t.Run("default env fallback when path is bare", func(t *testing.T) {
		body := `{"data":{"attributes":{"tags":{}}}}`
		req := httptest.NewRequest("POST", "/", strings.NewReader(""))
		got, err := Detect(Unit, []byte(body), req, StripeOptions{}, UnitOptions{TagKey: "env", DefaultEnv: " QA "})
		if err != nil {
			t.Fatalf("unexpected error: %v", err)
		}
		if got != "qa" {
			t.Fatalf("got %q, want qa", got)
		}
	})

	t.Run("no env anywhere errors", func(t *testing.T) {
		body := `{"data":{"attributes":{"tags":{}}}}`
		req := httptest.NewRequest("POST", "/", strings.NewReader(""))
		_, err := Detect(Unit, []byte(body), req, StripeOptions{}, UnitOptions{TagKey: "env"})
		if err == nil {
			t.Fatalf("expected error when env cannot be resolved")
		}
	})
}

func TestDetectUnsupportedIntegration(t *testing.T) {
	_, err := Detect("paypal", []byte(`{}`), nil, StripeOptions{}, UnitOptions{})
	if err == nil {
		t.Fatalf("expected error for unsupported integration")
	}
}

func TestDetectIntegrationCaseInsensitive(t *testing.T) {
	body := `{"livemode":true,"data":{"object":{}}}`
	got, err := Detect("STRIPE", []byte(body), nil, StripeOptions{MetadataKey: "env"}, UnitOptions{})
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if got != "live" {
		t.Fatalf("got %q, want live", got)
	}
}
