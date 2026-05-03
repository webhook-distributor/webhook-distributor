#!/usr/bin/env bash
# =============================================================================
# Monitoring stack: NATS exporters in k8s + Prometheus & Grafana via Docker
#
# Architecture:
#   k8s (monitoring ns)  →  4× natsio/prometheus-nats-exporter  →  NodePorts 30771-30774
#   Docker               →  Prometheus  (scrapes localhost:3077x)
#   Docker               →  Grafana     (queries Prometheus, serves :3000)
# =============================================================================
set -e
kubectl config use-context orbstack >/dev/null
DEMO_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "▶ Deploying NATS exporters to k8s (monitoring namespace)..."
kubectl apply -f "$DEMO_DIR/namespace.yaml"
kubectl apply -f "$DEMO_DIR/exporters.yaml"
kubectl rollout status deployment/exporter-nats-scale          -n monitoring --timeout=60s
kubectl rollout status deployment/exporter-jetstream-scale     -n monitoring --timeout=60s
kubectl rollout status deployment/exporter-webhook-distributor -n monitoring --timeout=60s
kubectl rollout status deployment/exporter-dynamic-subjects    -n monitoring --timeout=60s
echo "    ✓ Exporters ready on NodePorts 30771-30774"
echo ""

echo "▶ Starting Prometheus + Grafana via Docker Compose..."
docker compose -f "$DEMO_DIR/docker-compose.yml" up -d --pull missing
echo ""

echo "╔══════════════════════════════════════════════════════════════╗"
echo "║  Monitoring stack is ready!                                 ║"
echo "╠══════════════════════════════════════════════════════════════╣"
echo "║  Grafana:    http://localhost:3000  (no login needed)       ║"
echo "║  Prometheus: http://localhost:9090                          ║"
echo "╚══════════════════════════════════════════════════════════════╝"
