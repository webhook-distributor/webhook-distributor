// Package metrics exposes Prometheus collectors used across services.
package metrics

import (
	"github.com/prometheus/client_golang/prometheus"
	"github.com/prometheus/client_golang/prometheus/promauto"
)

// MessagesReceived counts JetStream messages pulled by the forwarder.
var MessagesReceived = promauto.NewCounter(prometheus.CounterOpts{
	Name: "webhook_forwarder_messages_received_total",
	Help: "Total number of messages received from NATS",
})

// NATSConnected reports the current NATS connection state (1 = connected).
var NATSConnected = promauto.NewGauge(prometheus.GaugeOpts{
	Name: "webhook_forwarder_nats_connected",
	Help: "NATS connection status (1 = connected, 0 = disconnected)",
})
