# AGENTS.md: Food Drive HQ

Read this first. It is the handoff for any AI session working in this repo.

## What this is

Food Drive HQ coordinates community food drives: a late-pickup call centre (donors phone or
text about missed food, staff assign each pickup to an area, drivers claim and collect it),
the people and places behind it, and soon the food-collection routes. It replaces the Rails
app in `../fooddrive` (Heroku, Postgres), which only handles late pickups and uses church
terms.

The owner, Dustin, is a C# developer. He wants to **learn to build software from formal specs
with AI doing all of the implementation**. He reviews decisions and spec changes closely and
skims code. Don't make him a bottleneck, but never make a real design choice silently.

**Deadline:** ready for the September 2027 food drive. Deploy early and often.

## Current status (2026-12-11)

- Done: Quint spec of the late-pickup flow (`spec/pickups.qnt`), a frozen model of the Rails
  app (`spec/legacy/`), decision records 0001-0002.
- No C# code yet. No domain, hosting or CI yet.
- Bugs found in the Rails app are logged in `../fooddrive/KNOWN_BUGS.md`. Fixing them is a
  separate effort; don't fix them from here.

## Next steps (in order, confirm with Dustin before starting each)

1. `spec/access.qnt`: roles, scoped assignments, organization isolation, secret links.
2. Walking skeleton: ASP.NET Core app with a health page, Dockerfile, GitHub Actions build
   and deploy, Postgres with automated off-site backups, TLS, the new domain. Needs from
   Dustin: domain name, DNS provider (suggested Cloudflare), host (suggested a DigitalOcean
   Toronto droplet), GitHub repo name and owner.
3. Sign-in as the first feature, then port the late-pickup flow against `spec/pickups.qnt`.
4. `spec/routes.qnt`: routes, route contacts, missed-food texts (after the ArcGIS meeting).

## Open questions (ask Dustin; don't decide alone)

- **Phone and text messages per event phase.** Today an admin screen manages "call responses"
  (Rails `CallResponse`: spoken text or uploaded audio, whether to offer a voicemail recording,
  the text-message reply, whether texts create pickups; one active per event). Before the drive
  the message gives event info such as the date; after it, it says the drive is over and where
  to take food. Off-season, Twilio "TwiML Bins" answer without the server. Dustin wants these
  managed at **organization** scope. Not yet in any spec. Proposal to discuss: the organization
  configures one message for each event phase (Upcoming, Open, Closed), the system picks it from
  the event status, and only the Open phase records voicemails and creates pickups (consistent
  with decision 0002 D4). Then record it as a decision and add it to the specs.
- `spec/pickups.qnt` allows a pickup with a driver but no area (staff can clear the area on the
  admin form). Keep or forbid?
- Should a driver have one link covering all their areas, instead of one record and link per
  area (today's behaviour)?

## Decisions already made

All of them are in `docs/decisions/`. Read 0001 (direction) and 0002 (late-pickup behaviour
changes) before working. In short:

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
| Event | One year's drive: Upcoming, Open, Closed | event |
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

Conventions used in these specs:
- Use `quint run` (random simulation) while modelling. Use `quint verify` only when Dustin asks.
- Typecheck is not enough; always run. Check that every action's witness is observed.
- A spec module takes `const`s; a small instance module (`pickups_small`) supplies values.
- Tests live in `*_test.qnt` and import the spec with `import m(CONSTS...).* from "./m"`.
- Gotchas we hit: `exists` is a built-in name; `Option` is not built in (we define
  `type Option[a] = Some(a) | None`); a `match` whose branches assign different variables won't
  typecheck (guard with `isSome` instead); in tests, `x.fail()` must be the LAST step of a
  `run` because a failed action leaves no state for `.then`.

## Legacy app

`../fooddrive` (Rails 8, Ruby 4). Useful files when porting: `app/models/pickup.rb`,
`app/models/user.rb` (call-centre assignment), `app/controllers/twilio_controller.rb`,
`app/controllers/driver_*`, `app/controllers/pickups_controller.rb`, `db/structure.sql`.
Its README documents current infrastructure (AWS S3 and CloudFront for audio, Twilio setup).
Spec-to-Rails correspondence is in `spec/legacy/README.md`.
