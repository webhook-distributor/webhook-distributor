#!/usr/bin/env bash
# =============================================================================
# Demo 1 - NATS Core Load Test (nats bench)
# Demonstrates: fire-and-forget pub/sub — no persistence, no delivery guarantee.
#
# Configurable env vars:
#   MSGS         - number of messages (default: 18000)
#   SIZE         - payload size in bytes (default: 10240 = 10KB)
#   CLIENTS      - number of concurrent pub/sub clients (default: 1)
# =============================================================================
set -e
kubectl config use-context orbstack >/dev/null

MSGS=${MSGS:-18000}
SIZE=${SIZE:-10240}
CLIENTS=${CLIENTS:-1}
NAMESPACE="demo-nats-scale"
SUBJECT="bench.webhooks"

# ── Part 1: Banner ──────────────────────────────────────────────────────────
echo "╔══════════════════════════════════════════════════════════════╗"
printf "║  %-62s║\n" "DEMO 1: NATS Core — fire-and-forget pub/sub"
echo "╠══════════════════════════════════════════════════════════════╣"
printf "║  Messages:  %-49s║\n" "${MSGS}"
printf "║  Size:      %-49s║\n" "${SIZE} bytes ($(( SIZE / 1024 ))KB)"
printf "║  Total:     %-49s║\n" "$(( MSGS * SIZE / 1024 / 1024 ))MB"
printf "║  Clients:   %-49s║\n" "${CLIENTS} pub / ${CLIENTS} sub"
echo "╚══════════════════════════════════════════════════════════════╝"
echo ""

POD=$(kubectl get pod -l app=nats-tester -n "$NAMESPACE" -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)
if [ -z "$POD" ]; then
  echo "ERROR: nats-tester pod not found in namespace $NAMESPACE."
  echo "Run: kubectl apply -f namespace.yaml -f nats-server.yaml -f publisher.yaml"
  exit 1
fi

# ── Part 2: Run bench (nats bench prints msgs/sec natively) ─────────────────
echo "▶ Running nats bench..."
echo ""

START=$(date +%s)

kubectl exec "$POD" -n "$NAMESPACE" -- sh -c "
  nats bench sub ${SUBJECT} --msgs ${MSGS} --clients ${CLIENTS} --no-progress &
  SUB_PID=\$!
  sleep 0.5
  nats bench pub ${SUBJECT} --msgs ${MSGS} --size ${SIZE} --clients ${CLIENTS} --no-progress
  wait \$SUB_PID
"

END=$(date +%s)
TOTAL_TIME=$(( END - START ))

# ── Part 3: Result ───────────────────────────────────────────────────────────
echo ""
if [ "$TOTAL_TIME" -lt 60 ]; then STATUS="✓"; else STATUS="✗"; fi
echo "╔══════════════════════════════════════════════════════════════╗"
printf "║  %-62s║\n" "${STATUS} NATS Core result"
echo "╠══════════════════════════════════════════════════════════════╣"
printf "║  Total time:  %-47s║\n" "~${TOTAL_TIME}s"
echo "╚══════════════════════════════════════════════════════════════╝"
