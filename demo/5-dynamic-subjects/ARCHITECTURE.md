# Demo 5 — Dynamic Subjects Architecture

**Ingestion — subjects auto-created per app-instance**

```mermaid
flowchart LR
    client["Load Test"]
    sink["webhook-sink"]

    subgraph nats["JetStream (auto-created subjects)"]
        s1["stripe/unit/gauth.webhooks.app-instance-1"]
        s2["stripe/unit/gauth.webhooks.app-instance-2"]
        s3["stripe/unit/gauth.webhooks.app-instance-3"]
        sdots["*.webhooks.app-instance-4…60  (queued)"]
    end

    client -->|"POST"| sink
    sink --> s1 & s2 & s3 & sdots
```

**Delivery — one forwarder per app-instance**

```mermaid
flowchart LR
    s1["stripe/unit/gauth\n.webhooks.app-instance-1"]
    s2["stripe/unit/gauth\n.webhooks.app-instance-2"]
    s3["stripe/unit/gauth\n.webhooks.app-instance-3"]

    fwd1["forwarder-1"]
    fwd2["forwarder-2"]
    fwd3["forwarder-3"]

    echo1["app-instance-1"]
    echo2["app-instance-2"]
    echo3["app-instance-3"]

    s1 --> fwd1 --> echo1
    s2 --> fwd2 --> echo2
    s3 --> fwd3 --> echo3
```
