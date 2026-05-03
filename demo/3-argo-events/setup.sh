#!/usr/bin/env bash
set -e
kubectl config use-context orbstack >/dev/null

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "=== Demo 3: Argo Events (JetStream abstraction, no content routing) ==="
echo ""

echo "[1/2] Deploying Argo Events resources to namespace: argo-events..."
kubectl apply -f "$SCRIPT_DIR/rbac.yaml"
kubectl apply -f "$SCRIPT_DIR/eventbus.yaml"
kubectl apply -f "$SCRIPT_DIR/eventsource.yaml"
kubectl apply -f "$SCRIPT_DIR/sensor.yaml"

echo "[2/2] Scaling up Argo Events controller..."
kubectl scale deployment/controller-manager -n argo-events --replicas=1
kubectl scale deployment/events-webhook -n argo-events --replicas=1

echo "Waiting for controller to be ready..."
kubectl rollout status deployment/controller-manager -n argo-events --timeout=90s

echo "Waiting for EventBus StatefulSet..."
kubectl wait --for=jsonpath='{.status.readyReplicas}'=1 statefulset/eventbus-default-js \
  -n argo-events --timeout=120s 2>/dev/null || echo "(EventBus still starting up - wait a moment)"

echo ""
echo "✓ Demo 3 deployed!"
echo ""
echo "--- DEMO SCRIPT ---"
echo ""
echo "1) Find the EventSource service IP:"
echo "   kubectl get svc -n argo-events"
echo "   EVENTSOURCE_IP=\$(kubectl get svc webhook-eventsource-svc -n argo-events -o jsonpath='{.spec.clusterIP}')"
echo ""
echo "2) Port-forward the EventSource:"
echo "   kubectl port-forward svc/webhook-eventsource-svc 12000:12000 -n argo-events"
echo ""
echo "3) Send a 'live' webhook:"
echo "   curl -s -X POST http://localhost:12000/webhook \\"
echo "        -H 'Content-Type: application/json' \\"
echo "        -d '{\"type\": \"payment_intent.succeeded\", \"livemode\": true, \"data\": {\"object\": {}}}'"
echo ""
echo "4) Watch the triggered pod:"
echo "   kubectl get pods -n argo-events -w"
echo "   kubectl logs -l app=webhook-triggered -n argo-events --tail=20"
echo ""
echo "5) Send a 'test' webhook:"
echo "   curl -s -X POST http://localhost:12000/webhook \\"
echo "        -H 'Content-Type: application/json' \\"
echo "        -d '{\"type\": \"payment_intent.succeeded\", \"livemode\": false, \"data\": {\"object\": {}}}'"
echo ""
echo "--- LIMITATION: Both live and test events trigger the SAME sensor."
echo "    Argo Events abstracts JetStream but you can't route based on"
echo "    message content (livemode field) without custom code in each trigger."
echo "    You'd need separate EventSources per environment - more complexity, ---"
echo "    not less. This is exactly what webhook-distributor solves. ---"
