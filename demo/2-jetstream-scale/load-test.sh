#!/usr/bin/env bash
# =============================================================================
# Demo 2 - JetStream Load Test (nats bench js)
# Demonstrates: JetStream persists every message. Use NO_SUB=1 to publish
# with no consumer running — messages queue safely — then run again to drain.
#
# Configurable env vars:
#   MSGS     - number of messages (default: 18000)
#   SIZE     - payload size in bytes (default: 10240 = 10KB)
#   CLIENTS  - number of concurrent pub/sub clients (default: 1)
#   NO_SUB   - set to 1 to publish only (no consumer), shows persistence
# =============================================================================
set -e
kubectl config use-context orbstack >/dev/null

MSGS=${MSGS:-18000}
SIZE=${SIZE:-10240}
CLIENTS=${CLIENTS:-1}
NO_SUB=${NO_SUB:-0}
NAMESPACE="demo-jetstream-scale"
SUBJECT="bench.webhooks"
STREAM="benchstream"

# ── Part 1: Banner ──────────────────────────────────────────────────────────
echo "╔══════════════════════════════════════════════════════════════╗"
printf "║  %-62s║\n" "DEMO 2: JetStream — persistent pub/sub"
echo "╠══════════════════════════════════════════════════════════════╣"
printf "║  Messages:  %-49s║\n" "${MSGS}"
printf "║  Size:      %-49s║\n" "${SIZE} bytes ($(( SIZE / 1024 ))KB)"
printf "║  Total:     %-49s║\n" "$(( MSGS * SIZE / 1024 / 1024 ))MB"
if [ "$NO_SUB" = "1" ]; then
  printf "║  Mode:      %-49s║\n" "publish only — messages queue in JetStream"
else
  printf "║  Clients:   %-49s║\n" "${CLIENTS} pub / ${CLIENTS} sub"
fi
echo "╚══════════════════════════════════════════════════════════════╝"
echo ""

POD=$(kubectl get pod -l app=nats-tester -n "$NAMESPACE" -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)
if [ -z "$POD" ]; then
  echo "ERROR: nats-tester pod not found in namespace $NAMESPACE."
  echo "Run: kubectl apply -f namespace.yaml -f js-server.yaml -f publisher.yaml"
  exit 1
fi

# ── Part 2: Run bench (nats bench prints msgs/sec natively) ─────────────────
echo "▶ Using pod: $POD"
echo ""

# Clear any stale stream from a previous run so --create always succeeds
kubectl exec "$POD" -n "$NAMESPACE" -- nats stream delete "$STREAM" --force 2>/dev/null || true

START=$(date +%s)

if [ "$NO_SUB" = "1" ]; then
  echo "▶ Publishing ${MSGS} messages with NO consumer (msgs/sec shown below)..."
  echo ""
  kubectl exec "$POD" -n "$NAMESPACE" -- \
    nats bench js pub sync "$SUBJECT" \
      --msgs "$MSGS" --size "$SIZE" --clients "$CLIENTS" \
      --create --storage memory --no-progress
  echo ""
  echo "  ${MSGS} messages queued in stream '${STREAM}'. Run without NO_SUB=1 to drain."
else
  echo "▶ Step 1/2: Publishing ${MSGS} messages (msgs/sec shown below)..."
  echo ""
  kubectl exec "$POD" -n "$NAMESPACE" -- \
    nats bench js pub sync "$SUBJECT" \
      --msgs "$MSGS" --size "$SIZE" --clients "$CLIENTS" \
      --create --storage memory --no-progress
  echo ""
  echo "▶ Step 2/2: Consuming all ${MSGS} messages (msgs/sec shown below)..."
  echo ""
  kubectl exec "$POD" -n "$NAMESPACE" -- \
    nats bench js ordered --filter "$SUBJECT" --msgs "$MSGS" --clients "$CLIENTS" --no-progress
fi

END=$(date +%s)
TOTAL_TIME=$(( END - START ))

# ── Part 3: Result ───────────────────────────────────────────────────────────
echo ""
if [ "$TOTAL_TIME" -lt 60 ]; then STATUS="✓"; else STATUS="✗"; fi
echo "╔══════════════════════════════════════════════════════════════╗"
printf "║  %-62s║\n" "${STATUS} JetStream result"
echo "╠══════════════════════════════════════════════════════════════╣"
printf "║  Total time:  %-47s║\n" "~${TOTAL_TIME}s"
echo "╚══════════════════════════════════════════════════════════════╝"
