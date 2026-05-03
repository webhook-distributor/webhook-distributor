package web

import "net/http"

// LivenessChecker reports whether a service is currently connected to its
// critical downstream dependency (NATS, in this project).
type LivenessChecker interface {
	IsConnected() bool
}

// HealthHandler returns an http.HandlerFunc that responds 200 when the
// supplied checker reports connected, and 503 otherwise.
func HealthHandler(c LivenessChecker) http.HandlerFunc {
	return func(w http.ResponseWriter, _ *http.Request) {
		if c != nil && c.IsConnected() {
			w.WriteHeader(http.StatusOK)
			_, _ = w.Write([]byte("NATS connection is alive"))
			return
		}
		w.WriteHeader(http.StatusServiceUnavailable)
		_, _ = w.Write([]byte("NATS connection is not alive"))
	}
}
