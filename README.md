# Webhook Distributor

An open-source Go-based webhook distributor that reliably ingests provider
webhooks and routes them to downstream services using NATS JetStream. The
project ships two binaries: `sink` (ingestion) and `forwarder` (replay).

## Dynamic Environment Routing

Webhook Distributor's core differentiator is **dynamic environment routing
via subject-per-env**. The sink inspects integration-specific signals on each
inbound webhook (e.g. Stripe `livemode` or metadata, Unit tags or URL path)
to derive an environment (e.g. `live`, `test`, `sandbox`, `qa`). That
environment is appended to the NATS subject (e.g. `stripe.webhooks.live`,
`stripe.webhooks.test`, `unit.webhooks.sandbox`) so each forwarder
deployment can subscribe only to the subject matching its own environment.
This allows a single ingestion pipeline to fan out webhooks to multiple
downstream environments without coupling providers to your deployment
topology.

## Architecture

```mermaid
flowchart TD
A["Webhook Source (Stripe)"]-- POST --> B

subgraph infra
B["sink"]
B -- "extract env (livemode / metadata)" --> B
B -- PUBLISH stripe.webhooks.live / stripe.webhooks.test --> C["NATS JetStream"]
end

subgraph "Instance: test (e.g. QA)"
    C <-- POLL stripe.webhooks.test --> D["forwarder"]
    D -- POST --> PSQA["Payments Service"]
end

subgraph "Instance: live (e.g. Production)"
    C <-- POLL stripe.webhooks.live --> E["forwarder"]
    E -- POST --> PSPROD["Payments Service"]
end
```

- **Webhook Source**: The origin of the webhooks (Stripe, Unit, etc.).
- **sink**: Receives webhooks, extracts the **environment** from
  integration-specific metadata (e.g. Stripe `livemode` or metadata, Unit
  tags or URL path), and publishes to an env-specific NATS subject.
- **NATS JetStream**: Stores messages per subject; each subject includes the
  environment so forwarders can subscribe by env.
- **forwarder**: Each deployment subscribes to a single subject that includes
  its environment (e.g. `stripe.webhooks.test`).

## Project layout

The repository follows Bill Kennedy's domain-driven Go layout
([Ardan Labs `service`](https://github.com/ardanlabs/service)). One Go module
at the root contains the services and shared business / foundation code.

```
app/services/        Process entry points (sink, forwarder)
business/            Domain logic (core/) and system support (sys/)
foundation/          Generic libraries with no business knowledge
zarf/docker/         Per-service Dockerfiles
e2e/                 End-to-end tests + docker-compose harness (own module)
demo/                Standalone demo scenarios
```

## Components

- [`app/services/sink`](./app/services/sink/README.md) — webhook ingestion HTTP service.
- [`app/services/forwarder`](./app/services/forwarder/README.md) — JetStream consumer that replays to downstream URLs.

## Setup and Installation

Prerequisites:

- Go 1.22 or higher
- NATS Server (with JetStream enabled)

Clone and build:

```shell
git clone https://github.com/<your-org>/webhook-distributor.git
cd webhook-distributor
go build ./app/services/...
```

Each service runs independently — see the per-service READMEs above for the
required environment variables.

## End-to-end testing

```shell
docker compose -f e2e/docker-compose.test.yml up -d --build --wait
(cd e2e && go test -v ./...)
docker compose -f e2e/docker-compose.test.yml down -v --remove-orphans
```

## Contributing

See [CONTRIBUTING.md](./CONTRIBUTING.md). Contributions are welcome — please
fork the repository and submit a pull request for any improvements or bug
fixes.

## License

This project is licensed under the MIT License. See the [LICENSE](./LICENSE)
file for more details.
