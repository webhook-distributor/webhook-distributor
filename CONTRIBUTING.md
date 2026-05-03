# Contributing

Thanks for your interest in contributing to **webhook-distributor**. This guide
covers how to get a local development environment running, the coding
conventions we follow, and how to submit your changes.

## Table of contents

- [Getting started](#getting-started)
- [Build](#build)
- [Test](#test)
- [Lint](#lint)
- [Project layout](#project-layout)
- [Filing an issue](#filing-an-issue)
- [Submitting a pull request](#submitting-a-pull-request)
- [Commit messages](#commit-messages)
- [Code of Conduct](#code-of-conduct)

## Getting started

You will need:

- Go **1.22.x** (matching the version used in CI)
- `golangci-lint` (install via <https://golangci-lint.run/usage/install/>)
- Docker + Docker Compose (only required for the end-to-end tests)

Clone the repository and fetch dependencies:

```bash
git clone https://github.com/<owner>/webhook-distributor.git
cd webhook-distributor
go mod download
```

## Build

All service binaries live under `app/services/`. Build them all with:

```bash
go build ./app/services/...
```

Or build a single service:

```bash
go build -o bin/sink      ./app/services/sink
go build -o bin/forwarder ./app/services/forwarder
```

## Test

Run the full unit-test suite with the race detector and coverage reporting —
the same invocation CI uses:

```bash
go test -race ./...
```

To also produce a coverage profile:

```bash
go test -race -coverprofile=coverage.out ./...
go tool cover -html=coverage.out
```

The end-to-end suite is its own Go module under `e2e/` so docker-driven tests
don't run with the standard unit-test invocation. Run it explicitly:

```bash
docker compose -f e2e/docker-compose.test.yml up -d --build --wait
(cd e2e && go test -v ./...)
docker compose -f e2e/docker-compose.test.yml down -v --remove-orphans
```

## Lint

We use [`golangci-lint`](https://golangci-lint.run/) with the default
configuration. Run both checks locally before opening a PR:

```bash
go vet ./...
golangci-lint run
```

## Project layout

The repository follows Bill Kennedy's domain-driven Go layout (see the Ardan
Labs [`service`](https://github.com/ardanlabs/service) template). One Go module
lives at the root, plus a separate module for end-to-end tests.

```
app/services/        Process entry points — one subdirectory per binary
  sink/              Webhook ingestion HTTP service
  forwarder/         JetStream consumer that replays to downstream URLs
business/            Business / domain logic
  core/              Domain packages (envrouter, forwardbus)
  sys/               Cross-cutting business support (natsx)
foundation/          Generic library code with no business knowledge
  web/               HTTP primitives (health handler, payload envelope)
  metrics/           Prometheus collectors
zarf/                Build & deployment artifacts
  docker/            Per-service Dockerfiles
e2e/                 End-to-end tests + docker-compose harness (own Go module)
demo/                Standalone demo scenarios
```

Guidelines:

- Keep files under 500 lines; split by responsibility, not by layer.
- Put typed interfaces at the boundaries of each package.
- Validate and sanitize all inputs at system boundaries.
- Do not add secrets, credentials, or `.env` files to the repository.

## Filing an issue

Before opening a new issue, please search existing issues to avoid duplicates.
When filing, pick one of the provided templates:

- **Bug report** — include version, steps to reproduce, actual vs expected
  behavior, environment, and logs.
- **Feature request** — describe the problem you want solved before proposing
  an implementation.

## Submitting a pull request

1. Fork the repository and create a topic branch from `main`.
2. Make your change, adding or updating tests.
3. Run `go test -race ./...`, `go vet ./...`, and `golangci-lint run`.
4. Push your branch and open a pull request against `main`.
5. Fill in the PR template — especially the "How tested" section.
6. A maintainer will review; please be responsive to review feedback.

Small, focused PRs are much easier to review than large ones.

## Commit messages

We **recommend** (but do not strictly require) the
[Conventional Commits](https://www.conventionalcommits.org/) style, e.g.:

```
feat(forwarder): retry failed deliveries with exponential backoff
fix(sink): handle empty payloads without panicking
chore(deps): bump golang.org/x/net to v0.30.0
```

This makes changelogs and release notes easier to generate, but clear
imperative-mood messages are always acceptable.

## Code of Conduct

By participating in this project you agree to abide by the
[Code of Conduct](./CODE_OF_CONDUCT.md).
