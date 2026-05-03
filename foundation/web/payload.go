// Package web provides primitives shared by the sink and forwarder web layers.
package web

// WebhookPayload is the envelope persisted to NATS so the forwarder can replay
// the original HTTP request faithfully against downstream services.
type WebhookPayload struct {
	Body    string            `json:"body"`
	Headers map[string]string `json:"headers"`
}
