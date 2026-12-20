# 0021: How the outbox worker runs and sends email

Date: 2026-12-20. Status: accepted (2026-12-20).
Fills in what 0012 and `spec/messaging.qnt` leave to the implementation: where the worker
runs, its timing, and how email leaves the app (sign-in chain step 4a).

## Context

0012 settled the rules: at least once, expiry, a limited number of attempts. The spec leaves
out timing (retry delays, how long a lease lasts, when a lost lease is taken back) and the
provider. 0017 D10 named Mailpit locally and Mailjet on the demo, and 0013 D4 fakes the
provider in the replay. The first message is the sign-in code, which lasts 10 minutes, so a
retry that waits too long is as bad as none.

## Decision

- **D1: The worker is a background task in the app's own process,** not a separate service,
  process or container. A request only writes its message to the outbox, in the same
  transaction as its other changes (0016 D2), and answers at once; it never waits for the
  email. The worker starts with the
  app, runs apart from web requests (a slow or broken mail server never slows a page), and
  polls the outbox every 5 seconds. Each round it takes back leases that have run out, marks
  expired messages, then claims, sends and records messages one at a time until none is
  ready. No second copy of the app is run to send. When two copies do run (during a deploy,
  or if production ever needs two servers), each has its own worker, and leases keep them
  apart.
  With no SMTP host set, it logs a warning and sends nothing (the demo, until step 5).
- **D2: Timing defaults,** all settings in the `Messaging` section:
  - 5 attempts (spec `MAX_ATTEMPTS`).
  - A transient error waits 1 minute times the attempts used so far before the next try
    (1, 2, 3, 4 minutes): about 10 minutes in all, the life of a sign-in code.
  - A lease lasts 5 minutes; a provider call times out after 30 seconds.
  - A worker calls the provider only if its lease, and the message, will still be good when
    the call has to end (now + 30 s). This is how the code keeps 0012's rule that the lease
    outlasts the call, and that nothing arrives after it expires.
  - A lease is taken back only once it has run out. The spec allows it at any moment, which
    is safe but would let two workers call the provider at once.
- **D3: Email goes out over SMTP,** with MailKit: Mailpit locally (in the Aspire AppHost and
  the tests). A 5xx refusal of the recipient or the message is a permanent error (0012 D3);
  every other refusal, a timeout or a dropped connection is transient. A refusal of our
  sender address or our login counts as transient because the fault is in our setup, so
  those messages run out of attempts and show as failed.
  On the demo and in production (step 5), the same sender talks to Mailjet's SMTP relay on
  port 587, with the API key and secret as user name and password: settings only, no second
  sender. So the code that delivers to Mailpit in every test run is the code that delivers to
  Mailjet, and another provider would also be a change of settings.
  Mailjet's HTTP Send API was not chosen. Its answer at send time is mostly format checks and a
  message ID; real failures (no such mailbox) come back later as bounces either way, and both
  leave the same doubt after a timeout, which 0012 already handles. It would mean a second
  sender that no test exercises. If bounce tracking is wanted later (0012 leaves status
  callbacks for later), the API's message IDs and event webhooks can be added then.
- **D4: A claimed message that expires before it is sent** isn't marked expired by its
  worker. The worker drops it, as the spec's `send` is disabled; the lease runs out and
  `expireLease` returns it to pending (or failed, after its last attempt); then
  `markExpired` marks it. The spec is unchanged.

## Consequences

- The replay sets the spec's small instance: 3 attempts, no retry delay, and a lease longer
  than any trace, because the spec loses leases only when a trace says so. The driver then
  takes a lease back directly (`ExpireLease` for one message). Hand-written tests cover the
  timing that the replay doesn't: leases running out, the look-ahead before a call, retry
  delays, a provider that never answers.
- Every message stays in `messaging.messages` with its body, including sign-in codes, which
  are useless after 10 minutes. How long to keep sent messages is still open (PLAN.md).
- Latency: a message leaves within about 5 seconds of its request. If the app restarts in the
  middle of a send, that message waits for its lease to run out (5 minutes) and is retried, so
  a sign-in code can rarely arrive with about half its life left; the person can ask for a
  new one. If 5 seconds is ever too slow, Postgres `LISTEN`/`NOTIFY` can wake the worker when a
  message is written.
- The retry timing suits messages that expire, like the sign-in code: the worker gives up
  after about 10 minutes. Invites and driver confirmation emails don't expire, and an hour's
  Mailjet outage would fail them. Revisit when invites are built: longer waits between retries
  for messages with no expiry, under the same 0012 rules.
- D4 means an expired message can end as failed if its last attempt was the one in flight. If
  that matters to people reading the outbox, the spec could let a worker mark a claimed message
  expired; small change, not needed now.
