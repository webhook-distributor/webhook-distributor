# Demo 4 — Webhook Distributor Architecture

**Ingestion**

```mermaid
flowchart LR
    client["Load Tester"]
    sink["webhook-sink"]
    nats["JetStream\nstripe.webhooks"]

    client -->|"/webhook"| sink
    sink -->|"publish"| nats
```

**Delivery**

```mermaid
flowchart LR
    nats["JetStream\nstripe.webhooks"]
    fwd["webhook-forwarder"]

    nats -->|"deliver"| fwd
```

**Key difference from Demo 3:** sink → NATS is async and fast; forwarder can be scaled horizontally; messages persist even if the forwarder is down.
