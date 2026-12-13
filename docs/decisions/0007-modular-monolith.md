# 0007: One deployable app in modules, ready to scale out

Date: 2026-12-13. Status: accepted.

## Context

Before building infrastructure we asked whether parts of the system should be separate
services that scale on their own. The Rails app is a single app, a monolith. The expected
load is small and predictable: one organization's peak is a drive day with a few dozen staff,
some drivers, and a few hundred calls and texts. Several services would weaken what we rely
on: row-level security in one Postgres (0001), model-based tests that replay Quint traces
against one service, and cheap single-container hosting (0006).

## Decision

- **D1: One deployable app**, a single ASP.NET Core image and one Postgres database. No
  separate services unless a measured need arises; a new decision record would cover that.
- **D2: Modules follow the specs.** Access, Pickups, Routes and Messaging (Twilio and
  Mailjet). Each module owns its tables. Other modules call it only through its own code
  API and never read or write its tables directly.
- **D3: No state in process memory.** Sessions, locks, job state and anything else that must
  survive a restart live in Postgres, so two copies of the app can run behind a load balancer.
  This also allows zero-downtime deploys.
- **D4: Outgoing messages and background work go through Postgres.** A request that needs
  an email or SMS sent writes it to an outbox table in the same transaction as its other
  changes. A background worker sends it. The same applies to batch emails, the post-drive
  purge and other jobs. The worker starts inside the app. If it ever needs to run on its own,
  it becomes the same image with a different start command, not a separate codebase.
- **D5: Large files in object storage.** Call recordings and other audio go to S3, not to
  the database or the container's disk.

## Consequences

- Scaling out means running more copies of the same image (Lightsail supports this), not a
  re-architecture.
- If one module ever has to become its own service, the boundary and the data ownership
  already exist, so the move is mostly mechanical.
- Sending is retried from the outbox, so it can happen more than once. Senders must
  tolerate duplicates, or record what was sent, so a retry doesn't text a donor twice.
- Twilio's hotline webhook needs to stay up, which is a different problem from scale. It is
  handled with Twilio's fallback URL pointing at static TwiML outside the app. That is set up
  during the late-pickup port, since the phase 1 demo takes no real calls.
