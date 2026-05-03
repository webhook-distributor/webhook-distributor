# JetStream scale demo (Cloud Native Rejekts)

Two workloads: JetStream server + one bench pod. Demonstrates JetStream persistent pub/sub using `nats bench --js`. The stream is created automatically on first publish.

```mermaid
flowchart LR
  P["NATS tester"]
  JS["JetStream server"]

  P -->|"publish (persisted)"| JS
  JS -->|"deliver (durable)"| P
```

| Workload          | Purpose |
|-------------------|--------|
| **JetStream server** | NATS with JetStream enabled (Service name: `jetstream`, port 4222) |
| **nats-tester**   | Pod to exec into and run `nats bench --js` pub + sub |

## Deploy

```bash
kubectl create namespace demo-jetstream-scale
kubectl apply -f js-server.yaml -f publisher.yaml -n demo-jetstream-scale
kubectl wait --for=condition=available deployment/jetstream deployment/nats-tester -n demo-jetstream-scale --timeout=120s
```

## Run the benchmark

Exec into the bench pod and run publisher + subscriber. The `--js` flag uses JetStream; a stream named `BENCH` is created automatically.

```bash
kubectl exec -it deployment/nats-tester -n demo-jetstream-scale -- sh
```

Then inside the pod:

```bash
# 18 000 messages × 10 KB (matches our webhook load)
nats bench bench.test --js --msgs 18000 --size 10240 --pub 1 --sub 1
```

For pure throughput (no size constraint):

```bash
nats bench bench.test --js --msgs 100000 --size 128 --pub 1 --sub 1
```

### Key difference from plain NATS

Run the same benchmark but scale pub to 0 (publish only, no consumer):

```bash
# Messages pile up in JetStream — none are lost
nats bench bench.test --js --msgs 18000 --size 10240 --pub 1 --no-sub

# Then start consuming — all 18000 are delivered
nats bench bench.test --js --msgs 18000 --size 10240 --no-pub --sub 1
```

Compare with plain NATS (demo 1): if the subscriber is absent, **all messages are dropped**.

## Cleanup

```bash
kubectl delete namespace demo-jetstream-scale
```
