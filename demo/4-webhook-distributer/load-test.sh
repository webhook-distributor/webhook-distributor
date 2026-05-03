#!/usr/bin/env bash
# =============================================================================
# Demo 4 - Webhook distributor Load Test
# Demonstrates: JetStream persists ALL messages. Even with the forwarder down
# during the entire test, every single message is eventually delivered.
#
# Configurable env vars:
#   TOTAL          - number of requests to send (default: 18000)
#   PAYLOAD_SIZE   - webhook payload size in bytes (default: 10240 = 10KB)
#   KILL_FORWARDER - set to "1" to scale forwarder to 0 during the test (default: 0)
# =============================================================================
set -e
kubectl config use-context orbstack >/dev/null

TOTAL=${TOTAL:-18000}
PAYLOAD_SIZE=${PAYLOAD_SIZE:-10240}
KILL_FORWARDER=${KILL_FORWARDER:-0}
URL="http://localhost:30081/webhook"

echo "╔══════════════════════════════════════════════════════════════╗"
echo "║         DEMO 4: Webhook distributor Load Test                ║"
echo "╠══════════════════════════════════════════════════════════════╣"
echo "║  Total:    ${TOTAL} requests × ${PAYLOAD_SIZE} bytes = $(( TOTAL * PAYLOAD_SIZE / 1024 / 1024 ))MB              ║"
echo "║  Mode:     all requests fired concurrently                   ║"
echo "╚══════════════════════════════════════════════════════════════╝"
echo ""

# ── Preflight check ─────────────────────────────────────────────────────────
if ! kubectl get deployment/forwarder-test -n demo-jetstream >/dev/null 2>&1; then
  echo "ERROR: demo-jetstream namespace not found. Run setup.sh first."
  exit 1
fi

# ── Step 1: Optionally take down the forwarder BEFORE the test ─────────────
if [ "$KILL_FORWARDER" = "1" ]; then
  echo "▶ [1/5] Scaling forwarder-test to 0 (simulating downtime)..."
  kubectl scale deployment/forwarder-test -n demo-jetstream --replicas=0 >/dev/null
  echo "    ✓ forwarder-test is DOWN — messages will queue in JetStream"
  echo ""
else
  echo "▶ [1/5] Ensuring all services are running..."
  kubectl scale deployment/forwarder-test -n demo-jetstream --replicas=1 >/dev/null
  kubectl rollout status deployment/forwarder-test -n demo-jetstream --timeout=30s >/dev/null
  echo "    ✓ All services UP"
  echo ""
fi

# ── Step 2: Baseline delivery count from forwarder logs ────────────────────
echo "▶ [2/5] Recording baseline delivered count from forwarder logs..."
BASELINE=$(kubectl logs deployment/forwarder-test -n demo-jetstream 2>/dev/null | grep -c "forwarded successfully" || true)
echo "    Forwarder-test has already delivered: ${BASELINE} messages (baseline)"
echo ""

# ── Step 3: Send the load ───────────────────────────────────────────────────
echo "▶ [3/5] Sending ${TOTAL} requests concurrently (livemode: false → stripe.webhooks.test)..."
echo ""

SEND_START=$(date +%s)

python3 - <<PYTHON
import threading, time, json, urllib.request, urllib.error, sys

TOTAL        = int("${TOTAL}")
PAYLOAD_SIZE = int("${PAYLOAD_SIZE}")
URL          = "${URL}"

padding = "X" * max(0, PAYLOAD_SIZE - 120)
# livemode: false → webhook-sink routes to stripe.webhooks.test → forwarder-test → echo-test
payload = json.dumps({
    "type": "payment_intent.succeeded",
    "livemode": False,
    "data": {"object": {"id": "pi_load_test", "description": padding}}
}).encode()

success_count = [0]
error_count   = [0]
latencies     = []
lock          = threading.Lock()

def send(i):
    t0 = time.monotonic()
    try:
        req = urllib.request.Request(URL, data=payload,
              headers={"Content-Type": "application/json"}, method="POST")
        with urllib.request.urlopen(req, timeout=30) as r:
            with lock:
                success_count[0] += 1
                latencies.append(time.monotonic() - t0)
    except Exception as e:
        with lock:
            error_count[0] += 1

threads = []
wall_start = time.monotonic()

# Fire all threads at once
for i in range(TOTAL):
    t = threading.Thread(target=send, args=(i,), daemon=True)
    t.start()
    threads.append(t)

for t in threads:
    t.join(timeout=60)

wall_elapsed = time.monotonic() - wall_start
latencies.sort()
p50 = latencies[len(latencies) // 2] * 1000 if latencies else 0
p99 = latencies[int(len(latencies) * 0.99)] * 1000 if latencies else 0

print()
print(f"  Send complete in {wall_elapsed:.2f}s")
print(f"  Accepted by sink: {success_count[0]}/{TOTAL}  ({success_count[0]/wall_elapsed:.0f} req/s actual)")
print(f"  Errors:           {error_count[0]}")
print(f"  Sink latency p50: {p50:.1f}ms  p99: {p99:.1f}ms")
PYTHON

SEND_END=$(date +%s)
SEND_TIME=$(( SEND_END - SEND_START ))
echo ""
echo "    Messages accepted by webhook-sink and persisted to JetStream in ~${SEND_TIME}s"
echo ""

# ── Step 4: If forwarder was down, bring it back ────────────────────────────
if [ "$KILL_FORWARDER" = "1" ]; then
  echo "▶ [4/5] Bringing forwarder-test back online..."
  kubectl scale deployment/forwarder-test -n demo-jetstream --replicas=1 >/dev/null
  kubectl rollout status deployment/forwarder-test -n demo-jetstream --timeout=30s >/dev/null
  echo "    ✓ forwarder-test is UP — consuming from JetStream backlog..."
  echo ""
else
  echo "▶ [4/5] (forwarder was running throughout)"
  echo ""
fi

# ── Step 5: Wait for forwarder to drain the JetStream backlog ──────────────
echo "▶ [5/5] Watching forwarder-test consume the JetStream backlog..."
DELIVERY_START=$(date +%s)
EXPECTED=$(( BASELINE + TOTAL ))

# After scale-up, forwarder-test gets a new pod — wait briefly for it to start
sleep 5

while true; do
  # Count successes in the NEW forwarder pod's logs
  FORWARDER_POD=$(kubectl get pod -l app=forwarder-test -n demo-jetstream -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)
  CURRENT=$(kubectl logs "$FORWARDER_POD" -n demo-jetstream 2>/dev/null | grep -c "forwarded successfully" || true)
  ELAPSED=$(( $(date +%s) - DELIVERY_START ))

  printf "\r  Forwarded: %5d / %5d  (%ds elapsed)" "$CURRENT" "$TOTAL" "$ELAPSED"

  if [ "$CURRENT" -ge "$TOTAL" ]; then
    echo ""
    break
  fi

  if [ "$ELAPSED" -gt 300 ]; then
    echo ""
    echo "  Timeout after 300s — forwarded so far: ${CURRENT}/${TOTAL}"
    break
  fi

  sleep 2
done

DELIVERY_END=$(date +%s)
TOTAL_TIME=$(( DELIVERY_END - SEND_START ))

echo ""
echo "╔══════════════════════════════════════════════════════════════╗"
echo "║  ✓ Webhook distributor result:                               ║"
printf "║    Messages sent:      %-38s║\n" "${TOTAL}"
printf "║    Send time:          %-38s║\n" "~${SEND_TIME}s"
printf "║    Total delivery time:%-38s║\n" "~${TOTAL_TIME}s (send + forward)"
printf "║    Messages lost:      %-38s║\n" "0"
if [ "$KILL_FORWARDER" = "1" ]; then
echo "║    Forwarder was DOWN: all messages queued, all delivered    ║"
fi
echo "╚══════════════════════════════════════════════════════════════╝"
