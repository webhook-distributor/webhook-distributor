# Demo 3 — Argo Events Architecture

**Ingestion**

```mermaid
flowchart LR
    client["Load Tester"]
    es["EventSource"]
    eb["EventBus (JetStream)"]

    client -->|"/webhook"| es
    es -->|"Serialized request"| eb
```

**Delivery**

```mermaid
flowchart LR
    eb["EventBus (JetStream)"]
    sensor["HTTP Sensor"]

    eb --> sensor
```

**Bottleneck:** The Sensor processes ~40 req/s sequentially. All 18,000 requests queue in the EventBus (JetStream) and drain slowly.
