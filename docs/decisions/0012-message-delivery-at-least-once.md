# 0012: Outgoing messages are delivered at least once

Date: 2026-12-17. Status: accepted (2026-12-17).
Settles the delivery-guarantee question that 0007 D4 left for `spec/messaging.qnt`.

## Context

Outgoing email and SMS go through an outbox in Postgres and a background worker (0007 D4).
If the worker crashes, or loses the provider's answer, after handing a message to Mailjet or
Twilio but before recording that, it cannot tell whether the message went out. It must
either retry (the message may arrive twice) or give up (it may be lost).

Neither provider can make a retry harmless. Twilio's Messages API documents no idempotency
key (one Twilio error page mentions an `Idempotency-Key` header without saying which APIs
take it), and Mailjet's Send API v3.1 documents no deduplication; its `CustomID` is a
tracking label (both checked 2026-12-17).

Messages known today: the sign-in code, the invite email, and the driver confirmation email
(batch and resend). Route missed-food texts come later. Replies to a donor's text are part of
Twilio's webhook response, not the outbox, so this question doesn't apply to them.

## Decision

- **D1: Every outgoing message is delivered at least once.** After a crash or a lost answer,
  the worker tries again. A duplicate is allowed only when an attempt's outcome was never
  recorded: a crash after handing the message over, a lost provider answer, or a lease lost
  before recording. A worker never sends a message whose delivery is recorded, and two
  workers never send it at the same time.
- **D2: Messages may expire.** A message can carry an expiry (the sign-in code does). Nothing
  is sent once it has expired, so a late retry never delivers a dead code; the message is
  marked expired.
- **D3: Retries are limited.** A transient error (provider down, rate limit, no answer) is
  retried later, up to a maximum number of attempts; a permanent error (invalid address or
  number) is not retried. A message that runs out of attempts, or fails permanently, is
  marked failed, where a person can see it.
- **D4: "Resend" is a new message,** not a retry: for example, a user asks for a new sign-in
  code, or a coordinator resends a driver's confirmation email (0010 D10).
- **D5: Per-type guarantees later if needed.** If a future message must never be doubled, a
  per-type "at most once" setting can be added to the spec then.

## Consequences

- `spec/messaging.qnt` models requests, the outbox, workers that claim a message with a lease,
  send it and record the outcome, and can crash at any point; leases that expire; the
  provider's answers (delivered, transient, permanent, answer lost); expiry and the attempt
  limit. Invariants: no message is delivered more often than once plus its unrecorded
  attempts; nothing is delivered after it expires; a message recorded as sent was delivered;
  a message is marked failed only after a permanent error or its last attempt.
- Implementation rule that the spec assumes: a worker checks that it still holds the lease
  just before calling the provider, and the lease lasts much longer than the provider call's
  timeout. Claiming uses `SELECT ... FOR UPDATE SKIP LOCKED` and a lease token, so a worker
  whose lease was taken over cannot record an outcome.
- Twilio status callbacks and Mailjet events could later show whether an "unknown" attempt
  actually went out. Not needed for this decision.
