# PLAN.md: Food Drive HQ

Current status, next steps, open questions and backlog. Update it at the end of each working
session. Standing instructions are in `AGENTS.md`. When finished items make this file hard to
read, move them to `PLAN-ARCHIVE.md`.

## Current status (2026-12-13)

- Done: Quint spec of the late-pickup flow (`spec/pickups.qnt`), a frozen model of the Rails
  app (`spec/legacy/`), decision records 0001-0003.
- Accepted 2026-12-12: 0004 (phases and schedules at the organization level) and 0005
  (access rules, drivers, carry-over). These settled the earlier open questions.
- Written 2026-12-13, awaiting Dustin's review: `spec/access.qnt` + `access_test.qnt`
  (roles, scopes, isolation, drivers and links, confirmation, carry-over). Extra rules
  agreed while writing it are listed in its header comment.
- Accepted 2026-12-13: 0006 (hosting in two phases: a stoppable t4g.small EC2 demo at
  `demo.citywidefooddrive.org`, then Lightsail; Terraform with state in S3; Aspire for
  local development only; backups from phase 2).
- Accepted 2026-12-13: 0007 (one deployable app in modules, no state in process memory,
  outbox and jobs in Postgres, audio in S3).
- Step 2a done 2026-12-13: local walking skeleton. `FoodDriveHQ.slnx` with `src/`
  FoodDriveHQ.AppHost (Aspire 17, local only), FoodDriveHQ.ServiceDefaults, FoodDriveHQ.Web
  (placeholder home page, `/health` that checks Postgres, `/alive`), and
  `tests/FoodDriveHQ.Tests` (xUnit v3 on Microsoft.Testing.Platform; starts the stack through
  Aspire and checks `/health`). Warnings as errors, central package versions, SDK pinned in
  `global.json`. Multi-arch `Dockerfile` (cross-publishes, chiseled non-root runtime image,
  port 8080). No hosting yet; CI is step 2c.
- Step 2b done 2026-12-13: `deploy/compose.yaml` + `deploy/Caddyfile` (app, Postgres 16,
  Caddy with automatic HTTPS). Settings come from a `.env` file on the server
  (`deploy/.env.example`; never committed). Only Caddy publishes ports. The app's container
  health check is the app itself: `dotnet FoodDriveHQ.Web.dll --health-check` (`HealthProbe`
  in ServiceDefaults, chosen by Dustin over no check or an extra binary), so
  `docker compose up -d --wait` fails a deploy that never gets healthy. Tested here with
  `SITE_ADDRESS=localhost`; not yet run on a server.
- **Postgres 16 everywhere** (AppHost now; Compose and CI when written), because Lightsail
  managed Postgres offers nothing newer (checked 2026-12-13; community support for 16 runs to
  about November 2028). Don't use features from 17 or later.
- Local development runs over HTTP only: the .NET dev certificate isn't trusted on this
  machine, and on the server Caddy terminates HTTPS in front of plain HTTP anyway.
- Docker on this machine is Ubuntu's `docker.io`; `docker-buildx` was installed separately so
  `docker build` uses BuildKit.
- Repo housekeeping (2026-12-13): the old `dustinaleksiuk/FoodDriveHq` repo on GitHub is
  deleted. The new public repo https://github.com/dustinaleksiuk/fooddrivehq was created
  and `main` pushed the same day; secret scanning and push protection are on.
  History was rewritten to Dustin's GitHub noreply address, which is set in this repo's git
  config. The local backups of the old history were deleted 2026-12-13 (with Dustin's OK),
  so no commit in the repo holds his work email.
- Tools installed 2026-12-13: .NET SDK 10.0.116 (Ubuntu `dotnet/backports` PPA), Docker 29
  and Compose v2. Dustin is in the docker group (works since his reboot).
- Bugs found in the Rails app are logged in `../fooddrive/KNOWN_BUGS.md`. Fixing them is a
  separate effort; don't fix them from here.

## Next steps (in order, confirm with Dustin before starting each)

Dustin chose (2026-12-13) to do the skeleton (step 2) before the spec review (step 1).

1. Review `spec/access.qnt`; then the phase model (0004) and the `pickups.qnt` changes
   0005 calls for (per-driver links across areas, confirmed save of driver-without-area).
2. Walking skeleton per 0006 phase 1, in this order:
   a. ~~Local: solution, AppHost, app with health page, Dockerfile.~~ Done 2026-12-13.
   b. ~~Server: hand-written `compose.yaml` (app + Postgres 16 + Caddy).~~ Done 2026-12-13.
   c. GitHub Actions CI: `.github/workflows/ci.yml`, written 2026-12-13, not yet run on
      GitHub. Agreed with Dustin: pull requests build, test and build the image without
      pushing; pushes to `main` (and manual runs) also push to
      `ghcr.io/dustinaleksiuk/fooddrivehq`, only if build and test pass. Tags `latest` and
      `sha-<short commit>` (version tags: see small follow-ups). `linux/arm64` only, for
      the t4g demo; phase 2 settles its own architecture (one re:Post report says
      Lightsail containers may need an amd64-only image). Remaining: the first run on
      GitHub, then Dustin makes the GHCR package public once, so the server can pull
      without a token (0006 D5). "Update the instance if it is running" needs AWS, so
      it belongs to step d.
   d. AWS in Terraform (state in S3): the EC2 demo with start/stop and auto-shutdown,
      Route53 update at boot, OIDC role for Actions. Dustin sets up AWS CLI access first;
      the AI runs `plan`, Dustin approves each `apply`.
3. `spec/messaging.qnt` (0007 D4), before any code sends email or SMS through the outbox:
   requests, the outbox, a worker that can crash at any point (before sending, after sending
   but before recording it), and retries. Invariant: no retry repeats a message that was
   already delivered. Mutation-check it by removing the guard. Settle the open question on
   delivery guarantees first.
4. Sign-in as the first feature, then port the late-pickup flow against `spec/pickups.qnt`.
   As part of the port, set the Twilio hotline's fallback URL to static TwiML outside the app
   (0007).
5. `spec/routes.qnt`: routes, route contacts, missed-food texts (after the ArcGIS meeting).

## Open questions (ask Dustin; don't decide alone)

- Delivery guarantee for outgoing messages, possibly per message type. If the worker crashes
  between handing a message to Twilio or Mailjet and recording that, it can't tell whether
  the message went out. Retry (it may go out twice) or don't (it may be lost)? A lost
  sign-in code just gets re-requested; a missed driver alert or a doubled donor text is
  worse. Check whether Twilio and Mailjet offer a way to make a resend harmless before deciding.

## Small follow-ups

- Tests share the local Postgres data volume with development. Give tests their own
  (throwaway) database before any test writes data.
- Image version tags. CI (step 2c) tags images `latest` and `sha-<short commit>` only.
  Once there are releases, add version tags (e.g. `v1.2.3` from a git tag), and decide
  whether the server should pin a version instead of following `latest`. Do this before
  production (0006 phase 2) at the latest.

## Backlog (wanted, not yet specified)

- **Driver confirmation for the year.** Each driver confirms they will drive this year: they get
  an email and click a button, and are marked confirmed. Region coordinators need a report of
  who has confirmed. Today (Rails): the driver welcome email links to `driver_confirmations#new`
  on the driver's secret link, which sets `drivers.confirmed_at`; the report is
  `pages/ascii_driver_report` (drivers by ward with status), which Dustin emails to the
  coordinators by hand. Wanted: the system does more of this (an in-app report for region
  and area coordinators; maybe reminders to unconfirmed drivers). Fits 0005: confirmation
  belongs to the driver's assignment for the event, so it resets each year with "use again".
  The Rails email also says it confirms the email address works. Dustin (2026-12-12): today a
  "send email" checkbox on the driver form sends it, and re-checking it re-sends (clunky);
  wanted: enter all drivers, then send the emails in one batch, with a way to resend to one
  driver. No automatic reminders (some drivers were volunteered by others and shouldn't be
  pestered); in-app report only. Modelled in `spec/access.qnt` (batch send, resend,
  confirm via link); the report's layout is UI.
