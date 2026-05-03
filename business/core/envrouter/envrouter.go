// Package envrouter derives the target environment from an inbound webhook so
// the sink can route to subject-per-env JetStream topics.
package envrouter

import (
	"fmt"
	"net/http"
	"strings"
)

// IntegrationType enumerates the supported webhook providers.
type IntegrationType string

const (
	Stripe IntegrationType = "stripe"
	Unit   IntegrationType = "unit"
)

// StripeOptions controls how Stripe webhooks are mapped to environments.
type StripeOptions struct {
	// MetadataKey is the field on data.object.metadata that carries the
	// caller-supplied environment. When empty, only Livemode is consulted.
	MetadataKey string
}

// UnitOptions controls how Unit webhooks are mapped to environments.
type UnitOptions struct {
	// TagKey is the attributes.tags entry that carries the env. Empty disables
	// tag-based detection.
	TagKey string
	// DefaultEnv is the fallback when neither tags nor URL path carry env.
	DefaultEnv string
}

// Detect inspects body and request to derive the target environment for the
// supplied integration. The returned env is normalized (lowercased, trimmed).
// An error is returned only when no environment can be resolved.
func Detect(integration IntegrationType, body []byte, r *http.Request, stripe StripeOptions, unit UnitOptions) (string, error) {
	switch IntegrationType(strings.ToLower(string(integration))) {
	case Stripe:
		return stripeEnv(body, stripe.MetadataKey)
	case Unit:
		return unitEnv(body, r, unit.TagKey, unit.DefaultEnv)
	default:
		return "", fmt.Errorf("unsupported integration: %q", string(integration))
	}
}

func normalize(s string) string {
	return strings.ToLower(strings.TrimSpace(s))
}
