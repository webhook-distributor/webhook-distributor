#!/usr/bin/env bash
set -e
kubectl config use-context orbstack >/dev/null

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

echo "=== Demo 4: Webhook distributor ==="
echo ""

echo "[1/3] Building webhook-sink and forwarder images..."
docker build -t webhook-sink:demo "$REPO_ROOT/webhook-sink/"
docker build -t webhook-forwarder:demo "$REPO_ROOT/forwarder/"

echo "[2/3] Deploying to namespace: demo-jetstream (webhook-distributor)..."
kubectl apply -f "$SCRIPT_DIR/namespace.yaml"
kubectl apply -f "$SCRIPT_DIR/nats.yaml"
kubectl apply -f "$SCRIPT_DIR/echo-server.yaml"
kubectl apply -f "$SCRIPT_DIR/webhook-sink.yaml"
kubectl apply -f "$SCRIPT_DIR/forwarder.yaml"

echo "[3/3] Waiting for pods to be ready..."
kubectl rollout status deployment/nats -n demo-jetstream --timeout=60s
kubectl rollout status deployment/echo-test -n demo-jetstream --timeout=60s
kubectl rollout status deployment/echo-live -n demo-jetstream --timeout=60s
kubectl rollout status deployment/webhook-sink -n demo-jetstream --timeout=60s
kubectl rollout status deployment/forwarder-test -n demo-jetstream --timeout=60s
kubectl rollout status deployment/forwarder-live -n demo-jetstream --timeout=60s

echo ""
echo "✓ Demo 4 deployed!"
echo ""
echo "--- DEMO SCRIPT ---"
echo ""
echo "Architecture:"
echo "  webhook-sink (port 30081) → JetStream stream 'webhooks'"
echo "    stripe.webhooks.test → forwarder-test → echo-test"
echo "    stripe.webhooks.live → forwarder-live → echo-live"
echo ""
echo "1) Watch logs:"
echo "   kubectl logs -f deployment/forwarder-test -n demo-jetstream"
echo "   kubectl logs -f deployment/forwarder-live -n demo-jetstream"
echo "   kubectl logs -f deployment/echo-test -n demo-jetstream"
echo ""
echo "2) Send a TEST webhook (livemode: false → routed to stripe.webhooks.test):"
echo "   curl -s -X POST http://localhost:30081/webhook \\"
echo "        -H 'Content-Type: application/json' \\"
echo "        -d '{\"type\": \"payment_intent.succeeded\", \"livemode\": false, \"data\": {\"object\": {}}}'"
echo ""
echo "3) Send a LIVE webhook (livemode: true → routed to stripe.webhooks.live):"
echo "   curl -s -X POST http://localhost:30081/webhook \\"
echo "        -H 'Content-Type: application/json' \\"
echo "        -d '{\"type\": \"payment_intent.succeeded\", \"livemode\": true, \"data\": {\"object\": {}}}'"
echo ""
echo "4) Simulate forwarder downtime:"
echo "   kubectl scale deployment/forwarder-test -n demo-jetstream --replicas=0"
echo ""
echo "5) Send webhooks while forwarder is down (stored in JetStream!):"
echo "   curl -s -X POST http://localhost:30081/webhook \\"
echo "        -H 'Content-Type: application/json' \\"
echo "        -d '{\"type\": \"payment_intent.succeeded\", \"livemode\": false, \"data\": {\"object\": {}}}'"
echo ""
echo "6) Bring forwarder back - messages are delivered from JetStream:"
echo "   kubectl scale deployment/forwarder-test -n demo-jetstream --replicas=1"
echo ""
echo "--- KEY FEATURES: persistence + livemode-based subject routing ---"
