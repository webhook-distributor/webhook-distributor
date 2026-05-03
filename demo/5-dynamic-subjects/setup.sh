#!/usr/bin/env bash
set -e
kubectl config use-context orbstack >/dev/null
DEMO_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$DEMO_DIR/../.." && pwd)"

echo "▶ Building images..."
docker build -t webhook-sink:demo "$REPO_ROOT/webhook-sink"
docker build -t webhook-forwarder:demo "$REPO_ROOT/forwarder"

echo "▶ Deploying demo-dynamic-subjects..."
kubectl apply -f "$DEMO_DIR/namespace.yaml"
kubectl apply -f "$DEMO_DIR/nats.yaml"
kubectl apply -f "$DEMO_DIR/webhook-sink.yaml"
kubectl apply -f "$DEMO_DIR/echo-servers.yaml"
kubectl apply -f "$DEMO_DIR/forwarder.yaml"

echo "▶ Waiting for rollout..."
kubectl rollout status deployment/nats           -n demo-dynamic-subjects --timeout=60s
kubectl rollout status deployment/webhook-sink   -n demo-dynamic-subjects --timeout=60s
kubectl rollout status deployment/echo-app-instance-1 -n demo-dynamic-subjects --timeout=60s
kubectl rollout status deployment/echo-app-instance-2 -n demo-dynamic-subjects --timeout=60s
kubectl rollout status deployment/echo-app-instance-3 -n demo-dynamic-subjects --timeout=60s
kubectl rollout status deployment/forwarder-app-instance-1 -n demo-dynamic-subjects --timeout=60s
kubectl rollout status deployment/forwarder-app-instance-2 -n demo-dynamic-subjects --timeout=60s
kubectl rollout status deployment/forwarder-app-instance-3 -n demo-dynamic-subjects --timeout=60s

echo "✓ demo-dynamic-subjects is ready. webhook-sink on http://localhost:30082/webhook"
