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
- Drafted 2026-12-13, awaiting Dustin's written acceptance: 0006 (hosting in two phases:
  a stoppable EC2 demo at `demo.citywidefooddrive.org`, then Lightsail; private repo
  `dustinaleksiuk/fooddrivehq`; backups from phase 2). Agreed in conversation.
- Accepted 2026-12-13: 0007 (one deployable app in modules, no state in process memory,
  outbox and jobs in Postgres, audio in S3).
- No C# code yet. No hosting or CI yet.
- Bugs found in the Rails app are logged in `../fooddrive/KNOWN_BUGS.md`. Fixing them is a
  separate effort; don't fix them from here.

## Next steps (in order, confirm with Dustin before starting each)

1. Review `spec/access.qnt`; then the phase model (0004) and the `pickups.qnt` changes
   0005 calls for (per-driver links across areas, confirmed save of driver-without-area).
2. Walking skeleton per 0006 phase 1: ASP.NET Core app with a health page, Dockerfile,
   Compose stack (app + Postgres + Caddy), GitHub Actions build and deploy, the EC2 demo
   with start/stop and auto-shutdown, Route53 record update at boot. All AWS resources as
   code. Before starting: settle the open questions below; Dustin sets up AWS CLI access
   locally (the AI runs plan, Dustin approves each apply) and creates the private repo.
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

- Accept 0006 as written?
- Infrastructure as code: Terraform (recommended: plan/apply review fits our workflow; state
  in an S3 bucket) or CloudFormation (no state to manage, AWS only)?
- Instance size for the demo: t4g.small (ARM, cheaper; CI builds an arm64 image) or t3.small
  (x86, simplest build)?
- Delivery guarantee for outgoing messages, possibly per message type. If the worker crashes
  between handing a message to Twilio or Mailjet and recording that, it can't tell whether
  the message went out. Retry (it may go out twice) or don't (it may be lost)? A lost
  sign-in code just gets re-requested; a missed driver alert or a doubled donor text is
  worse. Check whether Twilio and Mailjet offer a way to make a resend harmless before deciding.
- Spec work (step 1) and the skeleton (step 2) can go in either order; which first?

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
