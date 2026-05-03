# NATS scale demo (Cloud Native Rejekts)

Two workloads: NATS server + one bench pod. From the bench pod you run both `nats bench sub` and `nats bench pub` (subject is the first argument, e.g. `foo`); run sub in the background then pub so both stats appear in one terminal.

```mermaid
flowchart LR
  P["NATS tester"]
  N["NATS server"]

  P -->|"publish"| N
  N -->|"deliver"| P
```

| Workload        | Purpose |
|-----------------|--------|
| **NATS server** | Message broker (Service name: `nats`, port 4222) |
| **nats-tester** | Pod to exec into and run `nats bench sub` + `nats bench pub` (same subject) in one session |

## Deploy (staging cluster)

From this directory:

```bash
# Create namespace (optional)
kubectl create namespace nats-demo
kubectl config set-context --current --namespace=nats-demo

# Deploy NATS server first
kubectl apply -f nats-server.yaml

# Wait until NATS is ready
kubectl wait --for=condition=available deployment/nats --timeout=60s

# Deploy bench pod
kubectl apply -f publisher.yaml
```

Or apply everything at once:

```bash
kubectl apply -f nats-server.yaml -f publisher.yaml
kubectl wait --for=condition=available deployment/nats deployment/nats-tester --timeout=120s
```

## Run the benchmark (for recording)

One terminal: exec into the bench pod, start the subscriber in the background, then run the publisher. Both use the same subject (e.g. `foo`) and the same `--msgs` and `--size`; you’ll see both pub and sub stats in one session.

```bash
kubectl exec -it deployment/nats-tester -- sh -c 'nats bench sub foo --msgs 100000 --size 128 & nats bench pub foo --msgs 100000 --size 128'
```

Or step by step inside the pod:

```bash
kubectl exec -it deployment/nats-tester -- sh
# then inside the pod:
nats bench sub foo --msgs 100000 --size 128 &
nats bench pub foo --msgs 100000 --size 128
```

### Velocity check: 300 requests × 10 KB each

```bash
k exec -it deployment/nats-tester -- sh -c 'nats bench sub foo --msgs 300 --size 10240 & nats bench pub foo --msgs 300 --size 10240'
```

(10 KB = 10240 bytes.) The tool prints **msgs/sec** (and bytes/sec) for both pub and sub — that’s the velocity. Run a few times and use the median for a stable number.

### Example benchmark commands

Use the same subject for both `sub` and `pub` (e.g. `foo`). Match `--msgs` and `--size` on both.

- **Throughput:**  
  `nats bench sub foo --msgs 500000 --size 256 & nats bench pub foo --msgs 500000 --size 256`
- **Larger payload:**  
  `nats bench sub foo --msgs 10000 --size 4096 & nats bench pub foo --msgs 10000 --size 4096`
- **Quick demo:**  
  `nats bench sub foo --msgs 50000 --size 128 & nats bench pub foo --msgs 50000 --size 128`

## Cleanup

```bash
kubectl delete -f nats-server.yaml -f publisher.yaml
# If you created the namespace:
kubectl delete namespace nats-demo
```
