#!/usr/bin/env bash
# =============================================================================
# Demo 3 - Argo Events Load Test (HTTP trigger)
# Demonstrates: Argo Events with HTTP trigger handles load better than pod
# creation, BUT still routes ALL events to the same endpoint regardless of
# message content (livemode: true/false). There is no subject-based routing.
#
# Configurable env vars:
#   TOTAL         - number of requests to send (default: 18000)
#   PAYLOAD_SIZE  - webhook payload size in bytes (default: 10240 = 10KB)
#   PORT_FORWARD  - local port for EventSource (default: 12000)
# =============================================================================
set -e
kubectl config use-context orbstack >/dev/null

TOTAL=${TOTAL:-18000}
PAYLOAD_SIZE=${PAYLOAD_SIZE:-10240}
PF_PORT=${PORT_FORWARD:-12000}
URL="http://localhost:${PF_PORT}/webhook"

echo "╔══════════════════════════════════════════════════════════════╗"
printf "║  %-62s║\n" "DEMO 3: Argo Events — HTTP trigger"
echo "╠══════════════════════════════════════════════════════════════╣"
printf "║  Total:    %-51s║\n" "${TOTAL} requests × ${PAYLOAD_SIZE} bytes = $(( TOTAL * PAYLOAD_SIZE / 1024 / 1024 ))MB"
printf "║  Mode:     %-50s║\n" "all requests fired concurrently"
printf "║  Trigger:  %-52s║\n" "HTTP POST → echo-server (no pod creation)"
echo "╚══════════════════════════════════════════════════════════════╝"
echo ""

# ── Step 1: Port-forward the EventSource ───────────────────────────────────
echo "▶ [1/5] Setting up port-forward to EventSource on port ${PF_PORT}..."
pkill -f "port-forward.*webhook-eventsource-svc" 2>/dev/null || true
sleep 1
kubectl port-forward svc/webhook-eventsource-svc "${PF_PORT}:12000" -n argo-events >/dev/null 2>&1 &
PF_PID=$!
trap "kill $PF_PID 2>/dev/null" EXIT
sleep 3
echo "    ✓ EventSource available at http://localhost:${PF_PORT}/webhook"
echo ""

# ── Step 2: Baseline sensor trigger count ──────────────────────────────────
echo "▶ [2/5] Recording baseline from sensor logs..."
SENSOR_DEPLOY=$(kubectl get deployment -n argo-events -l sensor-name=webhook --no-headers -o custom-columns=":metadata.name" 2>/dev/null | head -1)
if [ -z "$SENSOR_DEPLOY" ]; then
  echo "    ERROR: could not find sensor deployment. Is demo 3 set up?"
  exit 1
fi
BASELINE=$(kubectl logs "deployment/$SENSOR_DEPLOY" -n argo-events 2>/dev/null | grep -c "Successfully processed trigger" || true)
BASELINE=${BASELINE:-0}
echo "    Sensor baseline: ${BASELINE} triggers already fired"
echo ""

# ── Step 3: Send the load ───────────────────────────────────────────────────
echo "▶ [3/5] Sending ${TOTAL} requests concurrently..."
echo "    Mix: half livemode:false (test), half livemode:true (live)"
echo ""

SEND_START=$(date +%s)

python3 - <<PYTHON
import threading, time, json, urllib.request, urllib.error

TOTAL        = int("${TOTAL}")
PAYLOAD_SIZE = int("${PAYLOAD_SIZE}")
URL          = "${URL}"

padding = "X" * max(0, PAYLOAD_SIZE - 120)
# Alternate between livemode true/false to show lack of routing
payloads = [
    json.dumps({"type": "payment_intent.succeeded", "livemode": False,
                "data": {"object": {"id": "pi_test", "description": padding}}}).encode(),
    json.dumps({"type": "payment_intent.succeeded", "livemode": True,
                "data": {"object": {"id": "pi_live", "description": padding}}}).encode(),
]

success_count = [0]
error_count   = [0]
latencies     = []
lock          = threading.Lock()

def send(i):
    t0 = time.monotonic()
    payload = payloads[i % 2]
    try:
        req = urllib.request.Request(URL, data=payload,
              headers={"Content-Type": "application/json"}, method="POST")
        with urllib.request.urlopen(req, timeout=30) as r:
            with lock:
                success_count[0] += 1
                latencies.append(time.monotonic() - t0)
    except Exception:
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
print(f"  Accepted:         {success_count[0]}/{TOTAL}  ({success_count[0]/wall_elapsed:.0f} req/s)")
print(f"  Errors/rejected:  {error_count[0]}")
print(f"  Latency p50: {p50:.1f}ms  p99: {p99:.1f}ms")
PYTHON

SEND_END=$(date +%s)
SEND_TIME=$(( SEND_END - SEND_START ))
echo ""

# ── Step 4: Wait for sensor to process all events ──────────────────────────
echo "▶ [4/5] Waiting for sensor to process all ${TOTAL} events..."
DELIVERY_START=$(date +%s)
EXPECTED=$(( BASELINE + TOTAL ))

while true; do
  CURRENT=$(kubectl logs "deployment/$SENSOR_DEPLOY" -n argo-events 2>/dev/null | grep -c "Successfully processed trigger" || true)
  CURRENT=${CURRENT:-0}
  DELIVERED=$(( CURRENT - BASELINE ))
  ELAPSED=$(( $(date +%s) - DELIVERY_START ))

  printf "\r  Triggered: %5d / %5d  (%ds elapsed)" "$DELIVERED" "$TOTAL" "$ELAPSED"

  if [ "$CURRENT" -ge "$EXPECTED" ]; then
    echo ""
    break
  fi

  if [ "$ELAPSED" -gt 300 ]; then
    echo ""
    echo "  Timeout — triggered so far: ${DELIVERED}/${TOTAL}"
    DELIVERED_FINAL=$DELIVERED
    break
  fi

  sleep 2
done
DELIVERED_FINAL=${DELIVERED_FINAL:-$DELIVERED}

DELIVERY_END=$(date +%s)
TOTAL_TIME=$(( DELIVERY_END - SEND_START ))
TOTAL_TIME=${TOTAL_TIME:-0}

# ── Step 5: Show the routing limitation ────────────────────────────────────
echo ""
echo "▶ [5/5] Demonstrating the routing limitation..."
echo ""
echo "    All ${TOTAL} events (live + test mixed) were sent to the SAME echo-server."
echo "    To separate them you would need 2 EventSources + 2 EventBuses + 2 Sensors."
echo ""

if (( TOTAL_TIME < 60 )); then STATUS="✓"; else STATUS="✗"; fi
echo "╔══════════════════════════════════════════════════════════════╗"
printf "║  %-62s║\n" "${STATUS} Argo Events result"
echo "╠══════════════════════════════════════════════════════════════╣"
printf "║  Requests sent:    %-42s║\n" "${TOTAL}"
printf "║  Events triggered: %-42s║\n" "${DELIVERED_FINAL}/${TOTAL}"
printf "║  Send time:        %-42s║\n" "~${SEND_TIME}s"
printf "║  Total time:       %-42s║\n" "~${TOTAL_TIME}s"
echo "╠══════════════════════════════════════════════════════════════╣"
printf "║  %-62s║\n" "✗ THROUGHPUT: sensor bottleneck ~40 req/s"
printf "║  %-60s║\n" "  EventSource accepts fast but sensor queue backs up"
echo "║                                                              ║"
printf "║  %-62s║\n" "✗ ROUTING: live + test go to the SAME trigger"
printf "║  %-60s║\n" "  To separate: 2 EventSources + 2 Buses + 2 Sensors"
printf "║  %-60s║\n" "  = 6x the YAML, no content-based routing"
echo "║                                                              ║"
printf "║  %-60s║\n" "  webhook-distributor: single sink, routes by livemode"
echo "╚══════════════════════════════════════════════════════════════╝"
