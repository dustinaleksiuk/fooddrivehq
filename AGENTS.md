# AGENTS.md: Food Drive HQ

Read this first. It is the handoff for any AI session working in this repo.

## What this is

Food Drive HQ coordinates community food drives: a late-pickup call centre (donors phone or
text about missed food, staff assign each pickup to an area, drivers claim and collect it),
the people and places behind it, and soon the food-collection routes. It replaces the Rails
app in `../fooddrive` (absolute path `~/dev/fooddrive`, GitHub `dustinaleksiuk/fooddrive`;
Heroku, Postgres), which only handles late pickups and uses church terms. When you need to
know how something works today, read that repo (see "Legacy app" below).

The owner, Dustin, is a C# developer. He wants to **learn to build software from formal specs
with AI doing all of the implementation**. He reviews decisions and spec changes closely and
skims code. Don't make him a bottleneck, but never make a real design choice silently.

**Deadline:** ready for the September 2027 food drive. Deploy early and often.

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
3. Sign-in as the first feature, then port the late-pickup flow against `spec/pickups.qnt`.
4. `spec/routes.qnt`: routes, route contacts, missed-food texts (after the ArcGIS meeting).

## Open questions (ask Dustin; don't decide alone)

- Accept 0006 as written?
- Infrastructure as code: Terraform (recommended: plan/apply review fits our workflow; state
  in an S3 bucket) or CloudFormation (no state to manage, AWS only)?
- Instance size for the demo: t4g.small (ARM, cheaper; CI builds an arm64 image) or t3.small
  (x86, simplest build)?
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

## Decisions already made

All of them are in `docs/decisions/`. Read 0001 (direction), 0002 (late-pickup behaviour
changes), 0003 (phone line messages by phase), 0004 (phases at the organization level) and
0005 (access, drivers, carry-over) and 0006 (hosting) before working. In short:

- **Stack:** C# / ASP.NET Core, server-rendered pages + htmx, PostgreSQL, Docker. Mailjet for
  email, Twilio for calls and SMS. Canada only.
- **Sign-in:** Google, Microsoft, emailed one-time code. No passwords. Invite-only.
- **Roles:** scoped assignments (user, role, scope). Platform admin, organization admin,
  organization viewer (read-only stats), region coordinator, area coordinator, call-centre
  staff. Several per user, within one organization.
- **Secret links:** per driver, and per route (shareable). Route contacts never sign in.
- **Isolation:** organizations isolated; Postgres row-level security as a second line.
- **Retention:** after a drive keep stats, purge donor personal data, carry routes over.

## Glossary

| Term | Meaning | Rails term |
|---|---|---|
| Organization | One food drive (the tenant) | food drive |
| Region | Group of areas | stake |
| Area | Local unit with its own coordinator and drivers | ward |
| Event | One year's drive: Upcoming, Open, Closed (+ off-season, see 0003) | event |
| Pickup | A late pickup reported by a donor | pickup |
| Staff | Call-centre person who assigns pickups to areas | call-centre user |
| Driver | Collects late pickups in an area via a secret link | driver |
| Route | A flyer drop and food-collection route run by a family or individual | (none; paper maps) |

Drivers' per-area pickup lists are **not** routes.

## How to work

1. **The spec is the source of truth.** For any behaviour change, change the Quint spec first,
   run it, and get Dustin's agreement on the spec change. Never edit a spec or a test to match
   broken code. Never weaken a test or invariant to make a check pass.
2. **Record decisions.** Every real choice gets a short record in `docs/decisions/NNNN-*.md`
   (context, decision, consequences). Don't rewrite accepted records; supersede them.
3. **Small, reviewable changes.** One concern per commit or PR. Commit only when Dustin asks.
4. **Gates (once code exists):** build with warnings as errors, unit tests, model-based tests
   replaying Quint traces against the real service and Postgres, Playwright acceptance tests,
   Twilio contract tests. All must pass before merge.
5. **Keep this file current.** Update "Current status", "Next steps" and "Open questions" at
   the end of each working session.

## Quint

Installed: Quint 0.35.0 (`quint` on PATH via nvm). The `quint-modeling`, `quint-lang` and
`quint-verification` skills are available in Claude Code.

```bash
cd spec
quint typecheck pickups.qnt
quint test pickups_test.qnt --main=pickups_test
quint run pickups.qnt --main=pickups_small --max-samples=5000 --max-steps=30 \
  --invariants validationsHold driverOnlyOnActionablePickups driverMatchesArea awaitingHasNoArea \
               noLostUpdates noPickupsWhileClosed \
  --witnesses wCall wText wStaffCreate wSave wDelete wClaim wUnclaim wComplete wPickedUp wWillNot wIgnored
```

The commands for `access.qnt` are in `spec/README.md`.

Conventions used in these specs:
- Use `quint run` (random simulation) while modelling. Use `quint verify` only when Dustin asks.
- Typecheck is not enough; always run. Check that every action's witness is observed.
- A spec module takes `const`s; a small instance module (`pickups_small`) supplies values.
- Tests live in `*_test.qnt` and import the spec with `import m(CONSTS...).* from "./m"`.
- Gotchas we hit: `exists` is a built-in name; `Option` is not built in (we define
  `type Option[a] = Some(a) | None`); a `match` whose branches assign different variables won't
  typecheck (guard with `isSome` instead); in tests, `x.fail()` must be the LAST step of a
  `run` because a failed action leaves no state for `.then`. Also: `enabled` and `next` are
  built-in names; a sum-type variant takes ONE argument (wrap several in a tuple); an
  instance module can't pass the spec's own variant constructors as const values (use
  plain strings/sets); in `step`, give each `any` branch only the `nondet`s it uses, since
  shared choices made each step take seconds (the simulator searches a disabled step's
  choices).
- Mutation check: after a spec passes, break the rule it guards in a few ways and confirm an
  invariant catches each one. A first-try pass proves little.

## Legacy app

`../fooddrive` = `~/dev/fooddrive` (Rails 8, Ruby 4; Ruby is not installed on this machine, so
read the code rather than running it). Useful files when porting: `app/models/pickup.rb`,
`app/models/user.rb` (call-centre assignment), `app/controllers/twilio_controller.rb`,
`app/controllers/driver_*`, `app/controllers/pickups_controller.rb`,
`app/models/call_response.rb` + `app/controllers/call_responses_controller.rb` (phone
messages), `app/models/permission_checker.rb` (today's roles), `db/structure.sql`.
Its README documents current infrastructure (AWS S3 and CloudFront for audio, Twilio setup).
Spec-to-Rails correspondence is in `spec/legacy/README.md`.
