# go-webhook-delivery

A durable webhook sender demonstrating signed at-least-once delivery, retries, crash recovery, replay, and receiver idempotency with Go and PostgreSQL.

[What is a webhook?](#what-is-a-webhook-start-here) · [Run the demo](#run-the-demo) · [Study the code](#study-the-code-in-this-order)

```text
event_id: 5d…
delivery_id: 91…
delivery_status: succeeded
attempts: [{"attempt_number":1,"outcome":"retryable"},{"attempt_number":2,"outcome":"succeeded"}]
receiver_counts: {"shipments":1,"webhook_requests":2}
```

## Project overview and quick demo

The API stores work, PostgreSQL queues it, the worker delivers it, and the demo receiver acts like a shipping app. Only Docker with Compose v2 is required—no host Go, PostgreSQL, Make, or curl.

### Run the demo

```bash
docker compose up --build -d --wait
docker compose --profile tools run --rm demo
```

The one-off `migrate` container runs every `*.up.sql` before the Go services. PostgreSQL, API, receiver, and worker have health checks and dependency gates. The API, worker, receiver, and demo reuse `go-webhook-delivery:local`.

```bash
# tests and race detector in a Go container
docker compose --profile tools run --rm test
# inspect status and logs
docker compose ps
docker compose logs -f api worker receiver
# stop; add -v to erase data
docker compose down
docker compose down -v
```

### Curl walkthrough (curl also runs in Docker)

```bash
docker run --rm --network go-webhook-delivery_default curlimages/curl:8.12.1 \
  -sS -H 'Authorization: Bearer demo-token' -H 'Content-Type: application/json' \
  -d '{"type":"order.created","payload":{"order_id":123}}' http://api:8080/v1/events

docker run --rm --network go-webhook-delivery_default curlimages/curl:8.12.1 \
  -sS -H 'Authorization: Bearer demo-token' http://api:8080/v1/deliveries/DELIVERY_ID

docker run --rm --network go-webhook-delivery_default curlimages/curl:8.12.1 \
  -sS -H 'Authorization: Bearer demo-token' http://api:8080/v1/deliveries/DELIVERY_ID/attempts

docker run --rm --network go-webhook-delivery_default curlimages/curl:8.12.1 \
  -sS -X POST -H 'Authorization: Bearer demo-token' -H 'Idempotency-Key: interview-demo' \
  http://api:8080/v1/deliveries/FAILED_DELIVERY_ID/replay
```

## What is a webhook? Start here

A webhook is an automatic HTTP request one app sends to another when something happens.

Here a Laravel store first submits `POST /v1/events` with `order.created` and `{"order_id":123}` to the Go API. That only accepts durable work. Later the Go worker sends a different request, `POST /webhooks`, to the shipping app. The demo represents Laravel with curl and the shipping app with the Go receiver. In production the shipping app gives the sender its public HTTPS webhook URL; this version configures one `WEBHOOK_URL`.

- **Event:** order 123 was created; its ID never changes.
- **Webhook endpoint:** the shipping app’s `/webhooks` URL.
- **Delivery:** the durable job to notify that URL.
- **Attempt:** one HTTP try for that delivery.
- **Acknowledgment:** a `2xx` saying the receiver accepted it.
- **Retry:** another automatic attempt for the same delivery/event.
- **Replay:** an operator-created new delivery for the same event after failure.

## One webhook from start to finish

1. The store creates order 123 and submits `POST /v1/events`.
2. `API.create` inserts event and delivery in one transaction, commits, then returns `202`. This means “saved,” not “delivered.”
3. `Claim` locks due work with `FOR UPDATE SKIP LOCKED`, leases it, records an attempt, and commits before network I/O.
4. The worker sends JSON with `Webhook-Id`, `Webhook-Timestamp`, and `Webhook-Signature: v1=<hex HMAC-SHA256>`. It signs the exact bytes `timestamp + "." + body`.
5. The receiver verifies the raw body, timestamp, and constant-time HMAC, then atomically records the event and shipment.
6. `200` makes the worker finish the attempt and delivery, conditional on its claim token.

```json
{"id":"EVENT_UUID","payload":{"order_id":123},"type":"order.created"}
```

The primary demo commits the shipment, then sleeps beyond the sender’s 700 ms timeout. The sender cannot know whether processing happened, so it retries with the same event ID and a fresh timestamp. The receiver’s unique `event_id` detects the duplicate, skips a second shipment, and returns `200`.

| Value | Retry | Manual replay |
|---|---|---|
| Event ID | same | same |
| Delivery ID | same | new |
| Attempt ID/number | new | starts on new delivery |

```text
Store -> API -> PostgreSQL: event + pending delivery
Worker -> Receiver: attempt 1
Receiver -> PostgreSQL: event + shipment COMMIT
Receiver --x Worker: response arrives after timeout
Worker -> Receiver: attempt 2, same event ID
Receiver -> Worker: duplicate; 200
Worker -> PostgreSQL: delivery succeeded
```

This is **at-least-once delivery**: delivery may occur more than once, so receivers must deduplicate. It can still fail when retries run out. The 3 s lease exceeds the 700 ms request timeout, leaving time to save the result. An expired in-progress attempt becomes `interrupted_unknown`; a claim token prevents its stale worker overwriting a newer result.

## Study the code in this order

| Step | Source / exact function | Look for |
|---|---|---|
| HTTP | `internal/app/app.go` — `API.Handler`, `API.create` | auth; `202` after commit |
| persistence | `API.create` | event + delivery transaction |
| queue | `Claim` | `SKIP LOCKED`, lease, token |
| concurrency | `RunWorker`, `deliver` | bounded goroutines, context timeout |
| signing | `Sign`, `Verify` | exact bytes, `hmac.Equal` |
| receiver | `Receiver.webhook` | unique event + shipment transaction |
| schema | `migrations/001_init.up.sql` | separated models and uniqueness |

### 1. HTTP and persistence

`tx.Exec(events)`, `tx.Exec(deliveries)`, then `tx.Commit` makes acceptance all-or-nothing. It prevents acknowledging an event without queueing it. Exercise: stop PostgreSQL and submit; expect no `202`. Interview: **Why 202?** Durable acceptance is complete, delivery is asynchronous.

### 2. Go concurrency and cancellation

`RunWorker` starts `Concurrency` goroutines over a bounded channel. `NewRequestWithContext` applies the timeout; SIGTERM cancels the root context and servers shut down gracefully. It resembles a fixed Laravel queue-worker pool. Exercise: `docker compose up -d --scale worker=2`; each row is still claimed once. Interview: **Why bounded?** It caps connections, memory, and downstream load.

### 3. PostgreSQL as a queue

```sql
SELECT id ... FOR UPDATE SKIP LOCKED LIMIT 1
```

Competitors skip locked rows. The short transaction commits before HTTP; an expired lease allows recovery. Exercise: `docker compose kill worker && docker compose up -d worker`; work recovers after 3 s. Interview: **Why a token?** An expired worker must not overwrite its successor.

### 4. Retries, idempotency, and replay

```sql
INSERT INTO receiver_events(event_id) VALUES($1) ON CONFLICT DO NOTHING
```

Backoff is capped exponential with ±20% jitter. Network errors, timeouts, `408`, `429`, and `5xx` retry; other non-2xx are terminal. Replay’s unique `(replay_of,replay_key)` makes concurrent duplicate requests return one delivery. Exercise: run the demo; expect two requests and one shipment. Interview: **Retry vs replay?** Another attempt on one delivery versus a new operator-created delivery preserving the event.

### 5. Webhook signing

```go
h.Write([]byte(timestamp + ".")); h.Write(body)
```

Verification happens before JSON decoding and rejects stale timestamps. Exercise: run the test command; tampered bytes fail. Interview: **What changes on retry?** Timestamp/signature; event ID and payload stay stable.

### Reproducible failure scenarios

Use a Docker curl command shaped like the walkthrough to `PUT /admin/mode/503`, submit an event, and inspect it after four attempts. Restore `PUT /admin/mode/normal`, then replay with an `Idempotency-Key`: same event ID, new delivery ID, preserved original history.

For lease recovery, submit work and immediately `docker compose kill worker`; after the 3 s lease run `docker compose up -d worker`. The new worker marks the abandoned attempt `interrupted_unknown` and safely retries.

## Explain it in an interview

“A Laravel store says order 123 was created. The API transactionally stores the event and delivery, then returns 202. A bounded Go worker leases it via `SKIP LOCKED`, signs the exact body, and calls shipping. Shipping atomically deduplicates and creates a shipment. In the demo it commits but responds too slowly, so the sender retries. The stable event ID identifies the duplicate. We observe two requests, one shipment, and success.”

- **Why 202?** Work is accepted but delivery is unfinished.
- **Receiver commits, sender times out?** Retry the ambiguous outcome; receiver idempotency prevents duplicate business effects.
- **Worker dies after claim?** Lease expiry lets another worker record `interrupted_unknown` and reclaim; the token fences stale completion.
- **Retry vs replay?** Automatic attempt on one delivery versus idempotent operator-created new delivery.
- **Why PostgreSQL?** It keeps queue/state transactions and architecture small. Reconsider for huge throughput, fan-out, or independent broker scaling.

First run `docker compose up --build -d --wait`, read **What is a webhook? Start here**, run the demo, then open `internal/app/app.go` at `API.create`.
# go-webhook-delivery
