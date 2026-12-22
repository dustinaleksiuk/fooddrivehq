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

Read `PLAN.md` next: it holds the current status, next steps, open questions and backlog.

## Decisions already made

All of them are in `docs/decisions/`. Read 0001 (direction), 0002 (late-pickup behaviour
changes), 0003 (phone line messages by phase), 0004 (phases at the organization level),
0005 (access, drivers, carry-over), 0006 (hosting), 0007 (modular monolith), 0008 (AWS
account layout), 0009 (keeping the demo's data), 0010 (one area per driver record, links
end at Off-season), 0011 (late pickups: dispatch, test pickups, phase details), 0012
(messages delivered at least once), 0013 (testing that the code follows the specs) and 0014
(outcomes of requests in the access spec), 0015 ("organization" renamed to "food drive"),
0016 (code layout and how modules talk), 0017 (how people sign in), 0018 (migrations as
a deploy step, under their own database user), 0019 (.NET 11), 0020 (building and
smoke-testing the image on a native arm64 runner), 0021 (how the outbox worker runs and
sends email), 0022 (pages as static Razor components with htmx, HTML emails, no logic
in the pages), 0023 (styling with daisyUI), 0024 (the FoodDrives module, its tables and
isolation), 0025 (who sees people and food drives) and 0026 (routes, groups and imports)
before working.
Decisions 0001-0014 say "organization"; it means a food drive. In short:

- **Stack:** C# / ASP.NET Core on .NET 11 (0019; .NET 12 LTS after the September 2027
  drive), server-rendered pages + htmx (static Razor components, never Blazor's interactive modes, 0022; daisyUI, 0023), PostgreSQL, Docker. Aspire for local development
  only. Mailjet for email, Twilio for calls and SMS. Canada only.
- **Sign-in:** Google, Microsoft, emailed one-time code. No passwords. Invite-only.
- **Roles:** scoped assignments (user, role, scope). Platform admin, food drive admin,
  food drive viewer (read-only stats), region coordinator, area coordinator, call-centre
  staff. Several per user, within one food drive.
- **Secret links:** per driver, and per route (shareable). Route volunteers never sign in.
- **Isolation:** food drives isolated; Postgres row-level security as a second line. Every
  request names its food drive (in the URL); the app never derives it from the user (0014).
- **Retention:** after a drive keep stats, purge donor personal data, carry routes over.
- **Shape:** one deployable app in modules (FoodDrives, LatePickups, Routes, SignIn,
  Messaging; 0024), each owning its tables. No state in process memory; outbox and jobs in
  Postgres; audio in S3.
- **Code (0016):** one project and one Postgres schema per module; modules talk only by a
  direct call in the same transaction or by an outbox row, never through an event bus; one
  transaction per spec step; one file per spec action; cross-module joins only on a
  module's published `<module>_read` views; EF Core, one `DbContext` per module.
  How the code is laid out in practice: `docs/code-layout.md`.

## Glossary

| Term | Meaning | Rails term |
|---|---|---|
| Food drive | The overall event, in which volunteers deliver flyers and collect food on their routes; also the tenant: one drive, running one event at a time (usually yearly). Called "organization" in decisions 0001-0014 | food drive |
| Region | Group of areas | stake |
| Area | Local unit with its own coordinator and drivers | ward |
| Event | One year's drive: Upcoming, Open, Closed (+ off-season, see 0003) | event |
| Pickup | A late pickup: food put out late or missed by the volunteers, reported by a donor. Drivers are dispatched to it | pickup |
| Staff | Call-centre person who assigns pickups to areas | call-centre user |
| Driver | Collects late pickups in an area via a secret link | driver |
| Group | A team in a region that borrows routes from areas; no boundary, drivers or late pickups (0026) | (none) |
| Route volunteer | The person, usually for a family, who has a route for one event. Not a driver | (none) |
| Route | A flyer drop and food-collection route run by a family or individual | (none; paper maps) |

Drivers' per-area pickup lists are **not** routes.

## How to work

1. **The spec is the source of truth.** For any behaviour change, change the Quint spec first,
   run it, and get Dustin's agreement on the spec change. Never edit a spec or a test to match
   broken code. Never weaken a test or invariant to make a check pass.
2. **Record decisions.** Every real choice gets a short record in `docs/decisions/NNNN-*.md`
   (context, decision, consequences). Don't rewrite accepted records; supersede them.
3. **Small, reviewable changes.** One concern per commit or PR. When to commit: item 4.
4. **Pull requests (from sign-in on, agreed 2026-12-18).** Every change reaches `main` through
   a pull request, specs and docs included; nobody pushes to `main` directly (branch
   protection enforces it).
   - The AI commits on its branch, pushes it and opens (or updates) the pull request
     without asking, once the checks below pass locally and no question for Dustin is
     outstanding (agreed 2026-12-19). Otherwise it asks first. The AI never merges; Dustin
     merges, or asks the AI to after his review.
   - Before pushing: build and tests pass, and when a spec changed, that spec's full check
     passes (`spec/check.sh <spec>`), with its results in the description. Code-only
     changes leave the full spec run to CI.
   - Squash-merge: one pull request, one commit on `main`. Keep pull requests small (split a
     feature such as sign-in into several).
   - The description says, under separate headings, what changed in specs, decisions, and
     the mapping from spec actions to code and the abstraction function (Dustin reviews
     these closely, 0013 D9), and what else changed (he skims it).
5. **One worktree per workstream (agreed 2026-12-18).** Several sessions may work at once, so
   a session never switches branches in the main folder (`~/dev/FoodDriveHQ`), which stays
   on `main`. Each workstream (one branch, one pull request) gets its own worktree beside
   it, started from the latest `main`:
   `git fetch && git worktree add ../FoodDriveHQ-<branch> -b <branch> origin/main`.
   Only when Dustin asks to carry on before a pull request merges, the next one starts from
   that pull request's branch instead, with it as its GitHub base. Once the first merges
   (squashed), move the second onto `main` with
   `git rebase --onto origin/main <first-branch>` and force-push the second branch (never
   `main`); do the same after any change to the first.
   Work, build and test only in that folder. When the pull request is merged (or closed),
   remove it: `git worktree remove ../FoodDriveHQ-<branch>`, `git branch -D <branch>`
   (GitHub deletes the remote branch on merge), then `git pull` in the main folder.
   Uncommitted work blocks `git worktree remove`; ask Dustin rather than forcing it.
6. **Gates (once code exists):** build with warnings as errors, unit tests, model-based tests
   replaying Quint traces against the real service and Postgres (how: 0013), Playwright
   acceptance tests, Twilio contract tests, and Quint typecheck, tests and a
   simulation of each spec (`spec/check.sh`, CI's "Specs" job). All must pass before merge;
   branch protection requires "Build and test", "Image" and "Specs".
7. **Keep `PLAN.md` current.** Update its status, next steps and open questions at the end of
   each working session. Change this file only when a standing instruction changes.

## Quint

Installed: Quint 0.35.0 (`quint` on PATH via nvm). The `quint-modeling`, `quint-lang` and
`quint-verification` skills are available in Claude Code.

```bash
spec/check.sh             # every spec: typecheck, tests, simulation, witnesses
spec/check.sh pickups     # one spec
```

`spec/check.sh` holds every spec's invariant and witness lists; CI runs it on every pull
request. Details in `spec/README.md`.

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
  invariant catches each one. A first-try pass proves little. For `access.qnt` this is
  scripted: `python3 spec/mutate_access.py` (about 2 minutes). Rerun it after changing
  `access.qnt`, and add a mutation for each new rule. When reworking another spec, write
  the same kind of script for it.

## Legacy app

`../fooddrive` = `~/dev/fooddrive` (Rails 8, Ruby 4; Ruby is not installed on this machine, so
read the code rather than running it). Useful files when porting: `app/models/pickup.rb`,
`app/models/user.rb` (call-centre assignment), `app/controllers/twilio_controller.rb`,
`app/controllers/driver_*`, `app/controllers/pickups_controller.rb`,
`app/models/call_response.rb` + `app/controllers/call_responses_controller.rb` (phone
messages), `app/models/permission_checker.rb` (today's roles), `db/structure.sql`.
Its README documents current infrastructure (AWS S3 and CloudFront for audio, Twilio setup).
Spec-to-Rails correspondence is in `spec/legacy/README.md`.
