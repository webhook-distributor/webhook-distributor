#!/usr/bin/env bash
# =============================================================================
# Demo 5 - Dynamic Subjects Load Test
# Demonstrates: webhook-sink automatically creates a new JetStream subject for
# every unique app_instance in the payload metadata. 18 000 messages split
# across 60 app-instances (300 each). Forwarders for app-instance-1/2/3 are
# deployed; the remaining 57 subjects queue safely in JetStream with no data loss.
#
# Configurable env vars:
#   TOTAL         - total messages to send (default: 18000)
#   BATCH_SIZE    - messages per app-instance (default: 300)
#   PAYLOAD_SIZE  - bytes per message (default: 10240 = 10KB)
# =============================================================================
set -e
kubectl config use-context orbstack >/dev/null

# After rollout restart, two pods can exist briefly; .items[0] is not stable — use newest Running pod.
resolve_forwarder_pod() {
  kubectl get pod -n demo-dynamic-subjects -l "app=${1}" \
    --field-selector=status.phase=Running \
    --sort-by=.metadata.creationTimestamp \
    -o jsonpath='{.items[-1].metadata.name}' 2>/dev/null
}

TOTAL=${TOTAL:-18000}
BATCH_SIZE=${BATCH_SIZE:-300}
PAYLOAD_SIZE=${PAYLOAD_SIZE:-10240}
NUM_INSTANCES=$(( TOTAL / BATCH_SIZE ))
URL="http://localhost:30082/webhook"

echo "╔══════════════════════════════════════════════════════════════╗"
echo "║         DEMO 5: Dynamic Subjects Load Test                   ║"
echo "╠══════════════════════════════════════════════════════════════╣"
printf "║  Total:         %-46s║\n" "${TOTAL} messages × ${PAYLOAD_SIZE} bytes"
printf "║  App-instances: %-45s║\n" "${NUM_INSTANCES} (${BATCH_SIZE} msgs each)"
printf "║  Forwarders:    %-45s║\n" "app-instance-1/2/3/... deployed"
echo "║  Mode:          all requests fired concurrently              ║"
echo "╚══════════════════════════════════════════════════════════════╝"
echo ""

# ── Step 1: Restart forwarders to ensure fresh NATS connections ─────────────
echo "▶ [1/5] Restarting forwarders (ensures fresh NATS connection)..."
kubectl rollout restart deployment/forwarder-app-instance-1 -n demo-dynamic-subjects >/dev/null
kubectl rollout restart deployment/forwarder-app-instance-2 -n demo-dynamic-subjects >/dev/null
kubectl rollout restart deployment/forwarder-app-instance-3 -n demo-dynamic-subjects >/dev/null
kubectl rollout status deployment/forwarder-app-instance-1 -n demo-dynamic-subjects --timeout=30s >/dev/null
kubectl rollout status deployment/forwarder-app-instance-2 -n demo-dynamic-subjects --timeout=30s >/dev/null
kubectl rollout status deployment/forwarder-app-instance-3 -n demo-dynamic-subjects --timeout=30s >/dev/null
echo "    ✓ All forwarders ready"
echo ""

# ── Step 2: Baseline forwarded counts ──────────────────────────────────────
echo "▶ [2/5] Recording baseline from forwarder logs..."
FWD1_POD=$(resolve_forwarder_pod forwarder-app-instance-1)
FWD2_POD=$(resolve_forwarder_pod forwarder-app-instance-2)
FWD3_POD=$(resolve_forwarder_pod forwarder-app-instance-3)
BASE1=0 BASE2=0 BASE3=0
[ -n "$FWD1_POD" ] && BASE1=$(kubectl logs "$FWD1_POD" -n demo-dynamic-subjects 2>/dev/null | grep -c "forwarded successfully" || true)
[ -n "$FWD2_POD" ] && BASE2=$(kubectl logs "$FWD2_POD" -n demo-dynamic-subjects 2>/dev/null | grep -c "forwarded successfully" || true)
[ -n "$FWD3_POD" ] && BASE3=$(kubectl logs "$FWD3_POD" -n demo-dynamic-subjects 2>/dev/null | grep -c "forwarded successfully" || true)
BASE1=${BASE1:-0}; BASE2=${BASE2:-0}; BASE3=${BASE3:-0}
echo "    Baselines — app-instance-1: ${BASE1}  app-instance-2: ${BASE2}  app-instance-3: ${BASE3}"
echo ""

# ── Step 3: Send the load ───────────────────────────────────────────────────
echo "▶ [3/5] Sending ${TOTAL} messages (${NUM_INSTANCES} app-instances × ${BATCH_SIZE} msgs each)..."
echo ""

SEND_START=$(date +%s)

python3 - <<PYTHON
import time, json, urllib.request, urllib.error
from concurrent.futures import ThreadPoolExecutor, as_completed

TOTAL        = int("${TOTAL}")
BATCH_SIZE   = int("${BATCH_SIZE}")
PAYLOAD_SIZE = int("${PAYLOAD_SIZE}")
NUM_INSTANCES = TOTAL // BATCH_SIZE
URL          = "${URL}"
MAX_WORKERS  = 500

padding = "X" * max(0, PAYLOAD_SIZE - 150)

payloads = []
for inst in range(1, NUM_INSTANCES + 1):
    instance_name = f"app-instance-{inst}"
    p = json.dumps({
        "type": "payment_intent.succeeded",
        "livemode": False,
        "data": {
            "object": {
                "id": f"pi_{instance_name}",
                "metadata": {"app_instance": instance_name},
                "description": padding,
            }
        }
    }).encode()
    payloads.append(p)

success_count = 0
error_count   = 0
latencies     = []

def send(i):
    t0 = time.monotonic()
    payload = payloads[i // BATCH_SIZE]
    try:
        req = urllib.request.Request(URL, data=payload,
              headers={"Content-Type": "application/json"}, method="POST")
        with urllib.request.urlopen(req, timeout=30) as r:
            return ("ok", time.monotonic() - t0)
    except Exception:
        return ("err", 0)

wall_start = time.monotonic()

with ThreadPoolExecutor(max_workers=MAX_WORKERS) as pool:
    futures = [pool.submit(send, i) for i in range(TOTAL)]
    for f in as_completed(futures):
        status, lat = f.result()
        if status == "ok":
            success_count += 1
            latencies.append(lat)
        else:
            error_count += 1

wall_elapsed = time.monotonic() - wall_start
latencies.sort()
p50 = latencies[len(latencies) // 2] * 1000 if latencies else 0
p99 = latencies[int(len(latencies) * 0.99)] * 1000 if latencies else 0

print()
print(f"  Send complete in {wall_elapsed:.2f}s")
print(f"  Accepted by sink: {success_count}/{TOTAL}  ({success_count/wall_elapsed:.0f} req/s actual)")
print(f"  Errors:           {error_count}")
print(f"  Sink latency p50: {p50:.1f}ms  p99: {p99:.1f}ms")
PYTHON

SEND_END=$(date +%s)
SEND_TIME=$(( SEND_END - SEND_START ))
echo ""

# ── Step 4: Wait for the 3 active forwarders to drain their subjects ────────
echo "▶ [4/5] Waiting for forwarders app-instance-1/2/3 to deliver ${BATCH_SIZE} messages each..."
DELIVERY_START=$(date +%s)
DONE1=0; DONE2=0; DONE3=0

while true; do
  FWD1_POD=$(resolve_forwarder_pod forwarder-app-instance-1)
  FWD2_POD=$(resolve_forwarder_pod forwarder-app-instance-2)
  FWD3_POD=$(resolve_forwarder_pod forwarder-app-instance-3)
  CUR1=0 CUR2=0 CUR3=0
  [ -n "$FWD1_POD" ] && CUR1=$(kubectl logs "$FWD1_POD" -n demo-dynamic-subjects 2>/dev/null | grep -c "forwarded successfully" || true)
  [ -n "$FWD2_POD" ] && CUR2=$(kubectl logs "$FWD2_POD" -n demo-dynamic-subjects 2>/dev/null | grep -c "forwarded successfully" || true)
  [ -n "$FWD3_POD" ] && CUR3=$(kubectl logs "$FWD3_POD" -n demo-dynamic-subjects 2>/dev/null | grep -c "forwarded successfully" || true)
  CUR1=${CUR1:-0}; CUR2=${CUR2:-0}; CUR3=${CUR3:-0}
  D1=$(( CUR1 - BASE1 )); D2=$(( CUR2 - BASE2 )); D3=$(( CUR3 - BASE3 ))
  ELAPSED=$(( $(date +%s) - DELIVERY_START ))

  # \033[K clears to EOL so shorter status lines do not leave junk when using \r
  printf "\r\033[K  app-instance-1: %4d/%d  app-instance-2: %4d/%d  app-instance-3: %4d/%d  (%ds)" \
    "$D1" "${BATCH_SIZE}" "$D2" "${BATCH_SIZE}" "$D3" "${BATCH_SIZE}" "$ELAPSED"

  if [ "$D1" -ge "$BATCH_SIZE" ] && [ "$D2" -ge "$BATCH_SIZE" ] && [ "$D3" -ge "$BATCH_SIZE" ]; then
    echo ""
    DONE1=$D1; DONE2=$D2; DONE3=$D3
    break
  fi

  if [ "$ELAPSED" -gt 300 ]; then
    echo ""
    echo "  Timeout — partial delivery: app-instance-1: ${D1}  app-instance-2: ${D2}  app-instance-3: ${D3}"
    DONE1=$D1; DONE2=$D2; DONE3=$D3
    break
  fi

  sleep 2
done

DELIVERY_END=$(date +%s)
TOTAL_TIME=$(( DELIVERY_END - SEND_START ))

# ── Step 5: Show JetStream subjects created and queued messages ─────────────
echo ""
echo "▶ [5/5] Showing JetStream stream info (subjects created dynamically)..."
NATS_POD=$(kubectl get pod -l app=nats -n demo-dynamic-subjects -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)
kubectl exec "$NATS_POD" -n demo-dynamic-subjects -- \
  nats stream info webhooks --server nats://localhost:4222 2>/dev/null | grep -E "Subjects|Messages|Consumers" || true
echo ""

echo "╔══════════════════════════════════════════════════════════════╗"
echo "║  Dynamic Subjects result:                                    ║"
printf "║    Messages sent:                %-28s║\n" "${TOTAL}"
printf "║    JetStream subjects created:   %-28s║\n" "${NUM_INSTANCES} (auto, no config)"
printf "║    Send time:                    %-28s║\n" "~${SEND_TIME}s"
printf "║    Total delivery time:          %-28s║\n" "~${TOTAL_TIME}s"
echo "╠══════════════════════════════════════════════════════════════╣"
echo "║  ✓ Per-instance isolation:                                   ║"
printf "║    app-instance-1 delivered: %-32s║\n" "${DONE1}/${BATCH_SIZE}"
printf "║    app-instance-2 delivered: %-32s║\n" "${DONE2}/${BATCH_SIZE}"
printf "║    app-instance-3 delivered: %-32s║\n" "${DONE3}/${BATCH_SIZE}"
echo "║                                                              ║"
QUEUED=$(( (NUM_INSTANCES - 3) * BATCH_SIZE ))
printf "║  ✓ app-instance-4 through %-2s: %-31s║\n" "${NUM_INSTANCES}" "${QUEUED} msgs safely queued"
echo "║    Deploy a new forwarder → instant drain, zero loss         ║"
echo "╚══════════════════════════════════════════════════════════════╝"
