# PLAN.md: Food Drive HQ

Current status, next steps, open questions and backlog. Update it at the end of each working
session. Standing instructions are in `AGENTS.md`. When finished items make this file hard to
read, move them to `PLAN-ARCHIVE.md`.

## Current status (2026-12-22)

- 2026-12-22: routes designed with Dustin: 0026 accepted, `spec/routes.qnt` written, groups added
  to `spec/access.qnt`. The map and address lookup are still to be decided.

- Done: Quint spec of the late-pickup flow (`spec/pickups.qnt`), a frozen model of the Rails
  app (`spec/legacy/`), decision records 0001-0003.
- Accepted 2026-12-12: 0004 (phases and schedules at the organization level) and 0005
  (access rules, drivers, carry-over). These settled the earlier open questions.
- Written 2026-12-13: `spec/access.qnt` + `access_test.qnt` (roles, scopes, isolation,
  drivers and links, confirmation, carry-over).
- Review of `access.qnt` done 2026-12-17. Dustin's answers produced 0010 (accepted
  2026-12-17): one area per driver record; a link lasts the event unless replaced on purpose
  (replacing means confirming again; "resend" sends the same link); links end at Off-season
  (by hand or by the optional date) and "use again" issues a fresh one; area coordinators
  carry over between events (review list for region coordinators and above); deleting an
  area deletes its drivers; stats at every level; the last organization admin can't remove
  their own role. `spec/access.qnt` reworked to match: 54 tests, 5000 traces clean,
  mutation check 17 of 18 caught (details in `spec/README.md`).
- 2026-12-17: the phase model (0004) and 0005 D16 worked into `spec/pickups.qnt`, with
  0011 (accepted 2026-12-17: drivers claim and coordinators don't assign or see late
  pickups for now; staff test pickups in Upcoming; purged pickups frozen, their rows kept
  for yearly stats; date rules; phase stays in `pickups.qnt`). 40 tests, 5000 traces
  clean; mutation check 10 of 11 caught (details in `spec/README.md`).
- 2026-12-17: 0012 accepted (every outgoing message delivered at least once; Twilio and
  Mailjet offer no safe resend; messages may expire; limited retries). `spec/messaging.qnt`
  written: outbox, workers with leases that can crash at any point, provider answers,
  expiry, attempt limit. 15 tests, 10000 traces clean, mutation check 9 of 10 caught (the
  tenth guards a case that can't happen); details in `spec/README.md`.
- Accepted 2026-12-18: 0013 (testing that the code follows the specs: Quint traces replayed
  against the app and Postgres with a full-state comparison after every step; refusal
  outcomes for outside requests; drift fails the build; Stryker.NET weekly; never against
  AWS). Built together with sign-in.
- 2026-12-18: `spec/access.qnt` reworked so outside requests record an outcome (0013 D5),
  written up as 0014 (accepted 2026-12-18).
- 2026-12-18: "Organization" renamed to "food drive" everywhere except accepted decisions
  (0015). One food drive runs one event at a time, several a year allowed; one person, one
  food drive stays, with every request naming its food drive so this can be lifted later
  (0014). Twelve refusal reasons (starting a running event or
  entering Off-season twice is refused, Dustin 2026-12-18), permission checked first, repeats `Ok`
  with nothing changed, `signIn` (invite-only) and `openLink` added, confirmation by token
  only. 61 tests; 10000 traces clean, every witness reached; mutation check in
  `spec/README.md`.
- Accepted 2026-12-18: 0016 (code layout and how modules talk): no message broker or event
  bus; modules talk by direct call in one transaction or by an outbox row; one Postgres
  transaction per spec step; one project and one schema per module; one file per spec
  action; cross-module joins only on read views a module publishes (`<module>_read`);
  EF Core with one `DbContext` per module, migration SQL shown in each pull request.
  Dustin's goal (2026-12-18): review specs, decisions, the harness mapping and migration
  SQL, and stop reading code once the gates prove themselves on sign-in.
- 2026-12-18: 0017 (how people sign in) accepted 2026-12-18, written from Dustin's answers:
  codes last 10 minutes, work once, die after 5 wrong tries, a new one cancels the old; 5
  requests an hour per email; the forms never reveal who is invited; Google and Microsoft
  with any account whose email the provider vouches for; sessions in Postgres, 90 days
  unused; no hosted identity service; platform admins create food drives; Mailpit locally,
  Mailjet (Dustin's existing account) on the demo. `spec/signin.qnt` written (17 tests,
  10000 traces clean, mutation check 17 of 17 caught); `CreateFoodDrive` added to
  `spec/access.qnt` (63 tests). Details in `spec/README.md`.
- Accepted 2026-12-13: 0006 (hosting in two phases: a stoppable t4g.small EC2 demo at
  `demo.citywidefooddrive.org`, then Lightsail; Terraform with state in S3; Aspire for
  local development only; backups from phase 2).
- Accepted 2026-12-13: 0007 (one deployable app in modules, no state in process memory,
  outbox and jobs in Postgres, audio in S3).
- Accepted 2026-12-13: 0008 (a separate AWS member account "Food Drive HQ", 258442726655,
  under Dustin's existing account as organization management account; Identity Center
  sign-in; Terraform in `infra/bootstrap`, `infra/account`, `infra/demo`).
- Step 2a done 2026-12-13: local walking skeleton. `FoodDriveHQ.slnx` with `src/`
  FoodDriveHQ.AppHost (Aspire 17, local only), FoodDriveHQ.ServiceDefaults, FoodDriveHQ.Web
  (placeholder home page, `/health` that checks Postgres, `/alive`), and
  `tests/FoodDriveHQ.Tests` (xUnit v3 on Microsoft.Testing.Platform; starts the stack through
  Aspire and checks `/health`). Warnings as errors, central package versions, SDK pinned in
  `global.json`. Multi-arch `Dockerfile` (cross-publishes, chiseled non-root runtime image,
  port 8080). CI in step 2c; AWS in step 2d (done 2026-12-15).
- Accepted 2026-12-14: 0009 (keep the demo's data: a separate data volume, server files
  from S3 at every boot, a `pg_dump` to S3 at every shutdown, kept 35 days). Supersedes the
  phase 1 part of 0006 D4. The Compose file now keeps data in folders under `DATA_DIR`.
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
- 2026-12-19: moved to .NET 11 (0019, proposed): SDK 11.0.101, `net11.0`, EF Core 11,
  runtime image `aspnet:11.0-resolute-chiseled`. Same end of support as .NET 10
  (2028-11-14); move to .NET 12 LTS after the September 2027 drive.
- Tools installed 2026-12-13: .NET SDK 10.0.116 (Ubuntu `dotnet/backports` PPA; SDK 11.0.101
  added 2026-12-19), Docker 29
  and Compose v2, AWS CLI 2.43 (official installer), Terraform 1.17 (HashiCorp apt repo).
  `sudo` doesn't work through Claude Code's `!` prefix (no terminal for the password), so
  Dustin runs `sudo` commands in his own terminal. `aws sso login` must keep running until
  the browser redirects back to it. Dustin is in the docker group (works since his reboot).
- 2026-12-19: first deploy since 2026-12-15, after `terraform plan` showed no drift: the demo
  runs `7fa1a12` (.NET 11) and created the `signin` schema at startup. Same day, a smoke test
  in CI (`.github/scripts/smoke-test.sh`): the Image job builds on a native arm64 runner,
  starts the image in the real Compose stack (app, Postgres 16, Caddy) first on the deployed
  `latest` and then upgraded to the new build on the same database, checks `/health` through
  Caddy and that the app logged no errors, and only then pushes the image it tested.
  The smoke test took 19 s in CI. Recorded as 0020 (accepted 2026-12-19): the repository must stay
  public for the free arm64 runner.
  Its first run on `main` (#7) pushed the old image back as `latest`: the smoke test's pull of
  the deployed `latest` overwrote the local tag on the new build. Fixed in the next pull
  request (the build gets only a local tag; the push step tags it and checks its commit).
- 2026-12-20: sign-in chain step 4a in a pull request: `FoodDriveHQ.Messaging` (schema
  `messaging`, table `messages`, sequence `lease_tokens`; one operation per `messaging.qnt`
  action; an outbox worker inside the app; email over SMTP with MailKit), Mailpit in the
  AppHost, and sign-in's code email wired to the outbox (`Web/SignInCodeOutbox.cs`). Replay of
  `messaging.qnt` traces from `quint run --mbt` (no spec change). After each step the replay also
  tries the steps the spec forbids (probes); mutation check by hand 12 of 13 caught (the 13th
  can't happen). 0021 accepted 2026-12-20: the worker is a background task in the app's
  process; 5 attempts, retries after 1-4 minutes, 5-minute leases, 30 s timeout; Mailjet over
  SMTP in step 5, not its HTTP API. When invites are built, revisit retry timing for messages
  with no expiry (0021). Without an SMTP host
  (the demo until step 5) the worker logs a warning and sends nothing.
- 2026-12-20: 0022 proposed (pages and emails): pages and htmx fragments are Razor components
  rendered statically, never an interactive Blazor mode (a test enforces it); htmx served
  from the app; pages work without JavaScript; emails in HTML with a text alternative,
  rendered once into the outbox; no business logic in pages, so another front end could
  call the same module operations later.
- 2026-12-21: 0023 proposed (styling): daisyUI 5 on Tailwind, built with Tailwind's
  standalone CLI (no Node.js); built-in `light` and `dark` themes picked by the device's
  setting; pages use shared Razor components that wrap daisyUI; emails use inline styles.
- 2026-12-21: 0022 and 0023 amended after review (Dustin agreed): endpoints return
  `RazorComponentResult` and components only render, not `MapRazorComponents`; a fragment
  only for `HX-Request-Type: partial` (boosted requests get the whole page), with
  `Vary`; htmx 4 (`:inherited`, `hx-disable`, errors swapped); the antiforgery token in
  `hx-headers`; the Tailwind CLI per build machine (linux-x64, linux-arm64).
- 2026-12-21: sign-in chain step 4b merged as #14: the sign-in pages (email, code, "me",
  sign out) as static Razor components with htmx 4.0.2 and daisyUI 5.8.3 on Tailwind 4.3.5;
  the session cookie; platform admins from configuration (`Access:PlatformAdmins`, the only
  people invited until Access exists); Data Protection keys in `signin.data_protection_keys`
  (Dustin chose the sign-in schema); the code email in HTML too (`messaging.messages.html_body`);
  forwarded headers from Caddy, so the per-IP limit counts visitors; Playwright acceptance tests
  in the test project (Dustin's choice), with and without JavaScript. Dustin prefers the latest
  versions of libraries and tools.
- Bugs found in the Rails app are logged in `../fooddrive/KNOWN_BUGS.md`. Fixing them is a
  separate effort; don't fix them from here.

## Next steps (in order, confirm with Dustin before starting each)

Dustin chose (2026-12-13) to do the skeleton (step 2) before the spec review (step 1).
Step 2 is done (2026-12-15). Recommended order from here (2026-12-15): review `access.qnt`
first (sign-in is built against it, and 0005's `pickups.qnt` changes depend on how access
treats drivers and links), then the `pickups.qnt` changes, then the delivery-guarantee
question and `messaging.qnt` (sign-in's emailed code goes through the outbox), then sign-in
together with the harness that replays Quint traces against the app and Postgres. The
pickups port needs only the updated `pickups.qnt`; routes (step 5) block nothing.
Since 2026-12-18 every change goes through a pull request (AGENTS.md, How to work 4).
Branch protection on `main`: a pull request is required with no approval, "Build and test"
and "Image" must pass, and the branch must be up to date with `main`. It applies to admins
too; no force-push or deletion; linear history. The repo allows squash-merge only and
deletes merged branches.
Now: the first sign-in slice (0017 D11) with trace replay and the drift checks (0013 D1-D4)
against `signin.qnt`, as a chain of pull requests, one after another (Dustin 2026-12-18):
  1. ~~Harness groundwork: tests get a throwaway Postgres (`--Postgres:Throwaway=true`), the
     pull request template, and `spec/check.sh` run by a "Specs" job in CI.~~ Merged as #4.
  2. ~~Sign-in module skeleton: project, schema, `DbContext`, first migration; limits as settings.~~
     Merged as #5 (2026-12-19): `FoodDriveHQ.SignIn`, schema `signin` with `codes`,
     `code_requests` and `sessions`, settings section `SignIn`, migrated at startup;
     `docs/code-layout.md` written (0016 D9).
     0018 proposed in the same pull request (2026-12-19); carried out in step 6. Until then
     the app migrates at startup.
  3. ~~Code sign-in actions (one file per spec action) plus trace replay with full-state comparison.~~
     Merged as #9 (2026-12-19): all five operations, `ProviderSignIn` included at the module
     level, and the replay of `signin.qnt` traces. A mutation check by hand (13 bugs put in
     one at a time) caught 12 in the replay; the 13th, an off-by-one at the request window's
     edge, is caught by an edge test. Not yet: the invariants as SQL checks (0013 D6).
  4. Split in two (Dustin 2026-12-20):
     a. ~~Messaging module: outbox table, a worker with leases, an email sender (SMTP to
        Mailpit locally), replay of `messaging.qnt` traces; sign-in's code email wired to it.~~
        Merged as #11 (2026-12-20), with 0021 accepted.
     b. ~~Web edge: forms, cookie, "me" page (your email, and "platform admin" when
        configuration says so; roles come with Access), platform admins from configuration,
        Mailpit, Playwright acceptance test. Pages as in 0022, including the HTML code email
        (an HTML body column in `messaging.messages`) and the test that no interactive
        render mode is on, and the daisyUI styling and shared components of 0023.~~
        Merged as #14 (2026-12-21).
  5. ~~Demo: Mailjet and platform admins.~~ Merged as #16 and applied 2026-12-21; Dustin
     signed in on the demo with a code emailed through Mailjet. The Mailjet keys
     (`/fooddrivehq/demo/mailjet-api-key`, `mailjet-secret-key`, SecureString) and the
     admins (`platform-admins`, emails separated by commas) are made by hand in Parameter
     Store, not by Terraform, so secrets stay out of the state and emails out of the repo;
     `boot.sh` writes them to `app.env`, which only the app container reads. The demo has
     its own Mailjet subaccount (Dustin: keep it separate, since the old and new systems may
     both run this year as a pilot). A subaccount has its own API key and sender list, so the
     domain is validated there too, with the same DNS records (`infra/account`).
  6. ~~Migrations as a deploy step and two database users (0018, accepted 2026-12-21).~~ Merged as #18 and rolled
     out to the demo 2026-12-21. One SQL file, `deploy/database-users.sql`, makes the users
     and hands existing tables to the migration user; the demo, the AppHost and the tests all
     run it. Checked on the demo: both grant migrations applied, and the app connects as
     `fooddrivehq_app`, which owns nothing. Rolling the demo back past #18 needs the old
     Compose file too: an older image ignores `--migrate` and never exits.
  7. Next: creating food drives, invites and roles (0017 D11), which brings the first
     per-food-drive tables and their row-level security.
     Design done 2026-12-21, in a pull request of its own: 0024 accepted (the FoodDrives
     module, until then called Access; tables, row-level security, slugs, removing people,
     first platform admins, invites). `access.qnt` gained slugs (`SlugTaken`) and removing a
     person (`RemoveUser`, `LastRole`): 69 tests. The code follows as the four pull requests
     of 0024 D9. Merged as #20 (2026-12-21). The first is split in two (Dustin 2026-12-21:
     split when it gets big):
     a. ~~The module with its tables, row-level security, the operations on food drives, roles
        and staff, and the replay of `access_people` traces.~~ Merged as #21 (2026-12-22).
        The traces do include `openLink` and
        `driverConfirms` (0024 D9 says they don't): with no drivers the spec refuses every
        token, so the replay checks that and doesn't call the app.
     b. ~~The first platform admins at startup (0024 D6), and sign-in and the "me" page reading
        real roles; `ConfiguredPlatformAdmins` is gone.~~ Merged as #22 (2026-12-22). From its
        first start on the demo, the `platform-admins` parameter no longer has any effect there.
     c. D9's second pull request: the pages to create a food drive (`/food-drives`) and to see,
        add and remove its people (`/d/<slug>/people`), with 0025 (who sees people; accepted
        2026-12-22). Merged as #23 (2026-12-22). There is no page yet for platform admins
        themselves; the operations exist.
     d. Next: D9's third pull request, invite emails (0024 D7, D8), spec first. Until then the
        people page says to tell people themselves. Dustin (2026-12-22) most wants a food drive
        set up so that he can start on map integration for the routes (step 5), so ask him
        whether invites and regions/areas come before that.
     With regions and areas (D9's fourth), decide on a "change role" action (0025 D3).
CI installs Quint's evaluator itself since #19 (2026-12-21, `.github/actions/install-quint`):
Quint's own download goes through GitHub's API and failed at random on its rate limit. When
upgrading Quint, change the versions and checksum there.
Google and Microsoft sign-in (Dustin, 2026-12-19): the chain is email codes only. The rule
(`ProviderSignIn`) is built and replayed in step 3, so the spec and code stay matched; the
web side (redirects, app registrations, client secrets) waits until more of the app is
built, and both are done before the September 2027 drive. Google first (0017 D6).

1. ~~Review `spec/access.qnt`.~~ Done 2026-12-17 (0010). ~~The phase model (0004) and the
   `pickups.qnt` changes.~~ Done 2026-12-17 (0011).
2. Walking skeleton per 0006 phase 1, in this order:
   a. ~~Local: solution, AppHost, app with health page, Dockerfile.~~ Done 2026-12-13.
   b. ~~Server: hand-written `compose.yaml` (app + Postgres 16 + Caddy).~~ Done 2026-12-13.
   c. ~~GitHub Actions CI.~~ Done 2026-12-13: `.github/workflows/ci.yml`. Pull requests
      build, test and build the image without pushing; pushes to `main` (and manual runs)
      also push to `ghcr.io/dustinaleksiuk/fooddrivehq`, only if build and test pass. Tags
      `latest` and `sha-<short commit>` (version tags: see small follow-ups). `linux/arm64`
      only, for the t4g demo; phase 2 settles its own architecture (one re:Post report says
      Lightsail containers may need an amd64-only image). First run green; the GHCR package
      is public (confirmed by an anonymous pull of the manifest). Actions are pinned by
      major version, not SHA. "Update the instance if it is running" needs AWS: step d.
   d. ~~AWS in Terraform (state in S3): the EC2 demo with start/stop and auto-shutdown,
      Route53 update at boot, OIDC role for Actions.~~ Done 2026-12-15. The AI runs
      `plan`, Dustin approves each `apply`. How to run it: `infra/README.md`.
      - Done 2026-12-13: AWS CLI 2 and Terraform 1.17 installed. Identity Center user
        `daleksiuk`, permission set AdministratorAccess (8 h). Member account created (0008);
        its root user has a password and MFA. CLI profiles: `fooddrivehq` (member account,
        used for everything) and `fooddrive` (management account; no longer works since
        the assignment was removed in item 2). Cleanup of the old `citywidefooddrive.org` setup in the management account,
        with Dustin's OK: deleted the dangling `api` CNAME (to a Beanstalk app that no
        longer exists), the `www` record, CloudFront distribution E34BWJ1GYJK3YM, the
        `www.citywidefooddrive.org` bucket (an old React app; Dustin didn't want a copy),
        both certificate-validation records and both certificates. **Leave everything
        `yycfooddrive.org` alone: it serves the live Rails app.**
      - Applied: `infra/bootstrap` (state bucket `fooddrivehq-tfstate-258442726655`,
        versioned, encrypted, private, HTTPS only; its own state migrated into it) and
        `infra/account` (zone `citywidefooddrive.org` Z06498712IS7YF7SXYCNK, US$20/month
        budget alert to the account's `cwfd-admin` email alias for actual and forecast, GitHub OIDC
        provider). Both plan clean. The budget email is in a git-ignored `terraform.tfvars`
        (the repo is public); recreate it from `infra/account/main.tf` on a new machine.
      - Next, in order:
        1. ~~Name servers at HostPapa.~~ Done 2026-12-13: set to the new zone's
           (ns-1319.awsdns-36.org, ns-147.awsdns-18.com, ns-1734.awsdns-24.co.uk,
           ns-823.awsdns-38.net); the .org registry showed them about 10 minutes later.
        2. ~~Old zone and management-account sign-in.~~ Done 2026-12-15 with Dustin's OK:
           deleted the old zone Z0549303FP00A618TGSC (it held only NS and SOA; the .org
           registry and public resolvers already answered with the new name servers) and
           removed `daleksiuk`'s assignment to the management account (229941336230).
           Identity Center sign-in now reaches only the member account; the `fooddrive`
           CLI profile no longer works. The management account (other domains' zones,
           billing, Identity Center itself) is reached through its root user (MFA on).
        3. ~~`infra/demo`~~ Done 2026-12-15, and `https://demo.citywidefooddrive.org/health`
           is Healthy. Instance i-07601a8dd49c536b3 in ca-central-1a, data volume, bucket
           `fooddrivehq-demo-258442726655`. How it works and how to restore:
           `infra/README.md`. Verified: the backup and restore test, and a stop and start
           that kept a marker row, wrote a shutdown backup and mounted the data volume
           before Docker. The first apply failed partway (EC2 refuses an apostrophe in a
           security group rule description), so the first instance booted without
           outbound access and was replaced. Right after a start, a resolver may still
           hold a "no such name" or old-IP answer for up to 15 minutes. Original scope:
           t4g.small, Ubuntu 24.04 (unattended security updates are on by
           default; Dustin chose it over Amazon Linux), security group with 80/443 only,
           no SSH (Session Manager instead), an instance role limited to updating the
           `demo.` record and reading the app's settings from Parameter Store. Boot script:
           install Docker, write the Compose files, update the DNS record, write `.env`
           from Parameter Store (Terraform generates the Postgres password), pull and
           start. A timer on the instance stops it (not terminate) 4 hours after boot
           (Dustin: keep it). Done when `https://demo.citywidefooddrive.org/health` is
           Healthy.
        4. ~~GitHub Actions.~~ Done 2026-12-15: role `fooddrivehq-github-demo`
           (`infra/demo/github.tf`), trusted only by jobs in the GitHub environment `demo`,
           which accepts only `main`. It may start and stop the demo and run one fixed SSM
           command, `FoodDriveHQ-UpdateDemo` (reruns the boot service). Workflows "Start
           demo" and "Stop demo" (manual, Actions tab) and CI's `update-demo` job, which
           skips a stopped demo; logic in `.github/scripts/demo.sh`. All three tested on
           the real server, and the 4-hour auto-stop fired on time with its backup.
      - Run Command (`aws ssm send-command`) runs scripts with `sh`, and
        `docker compose exec -T` swallows the rest of a script fed on standard input:
        copy a script to a file on the instance and run it with `bash file </dev/null`.
      - Dustin declined the AWS CLI's offer to install AWS agent skills and an MCP server
        (keeps AWS changes to visible CLI commands and reviewed Terraform plans).
3. ~~`spec/messaging.qnt` (0007 D4).~~ Done 2026-12-17 (0012).
4. Sign-in as the first feature, with the conformance harness (0013 D1-D5), then port the
   late-pickup flow against `spec/pickups.qnt` (with its refusal outcomes, 0013 D5). After
   sign-in: invariants as SQL checks and constraints (D6), a first Stryker.NET run by hand
   (D7), and the weekly long run (D8).
   As part of the port, set the Twilio hotline's fallback URL to static TwiML outside the app
   (0007).
   The port also moves events and their dates from `pickups.qnt` to the FoodDrives module
   (0024 D1), a spec change to review first.
5. Routes, before invite emails (Dustin, 2026-12-22). Design in 0026 and `spec/routes.qnt`; the
   order of the code is 0026 D17. `routes.qnt` gets its replay harness with its first code (0013).
   Assume `ROUTEID` is stable and `ACTV` = 1 means current until the GIS volunteer confirms.
   Route pages close in Off-season (Dustin, 2026-12-21).

## Open questions (ask Dustin; don't decide alone)

- Maps and address lookup (0026, raised 2026-12-22): Google, Mapbox or MapLibre for the map;
  Google, Mapbox or the city's open address list for addresses. Settle before any map code. Test
  lookups with addresses as donors say them (numbered streets, condos).

- Missed food (raised 2026-12-22): text the route's volunteer first, and offer the pickup to
  drivers after about 30 minutes without an answer? Work out in detail with Dustin.

- Email that Mailjet accepts but doesn't deliver (raised 2026-12-21; settled for invites by
  0024 D8: "never signed in" and send again; still open for driver emails): the outbox's `Sent` means only that Mailjet took the message. On 2026-12-21 it
  accepted two sign-in codes and held them, because the sender wasn't validated, and the app
  couldn't know. Someone waiting for a code notices; nobody may notice a lost invite or
  driver email. Should the app take Mailjet's reports of blocked and bounced messages (its
  event webhooks), and who sees them? It would add to 0012 and `spec/messaging.qnt`.

- Outbox retention (raised 2026-12-20): every message stays in `messaging.messages` with
  its body, sign-in codes included. Delete or blank sent, failed and expired messages after
  some days? Donor texts (routes, later) would make this a personal-data question (0004 D8).

- Logging (raised 2026-12-16): where should the app's logs go? Locally Aspire's dashboard
  shows them; on the demo and in production they need a home (container logs, CloudWatch,
  or something else), with cost and donor personal data in mind.

## Small follow-ups

- The sign-in replay rarely reaches the request window's exact edge: three requests from
  one email within the hour, then one more exactly 60 minutes after the oldest. Measured
  2026-12-20 with a witness for that case: 0.59% of traces, and adding a 60-minute tick to
  `signin_small` raised it only to 0.75%, so that idea was dropped. Each run's 100 random
  traces reach it about half the time, so CI's fresh seeds catch an off-by-one there
  eventually, and the edge test in `SignInOperationsTests` catches it every time.
- `pickups.qnt` simulation takes about 6 minutes for 5000 traces (the save form's many
  random choices). Fine for now; trim if it gets in the way.

- Image version tags. CI (step 2c) tags images `latest` and `sha-<short commit>` only.
  Once there are releases, add version tags (e.g. `v1.2.3` from a git tag), and decide
  whether the server should pin a version instead of following `latest`. Do this before
  production (0006 phase 2) at the latest.
- Production deploys (0006 phase 2), agreed 2026-12-15: a separate AWS role and GitHub
  environment per environment, never one shared role. Production gets a `production`
  environment with Dustin's approval required, deploys a chosen version tag rather than
  whatever just merged, and uses Lightsail calls instead of the demo's start/stop and SSM
  command. Shared: the OIDC provider (`infra/account`), the image, CI's build and test
  jobs; maybe the health wait in `.github/scripts/demo.sh`, moved to a shared script then.
- Keep the app image patched: CI only rebuilds on a commit, so the .NET base image goes
  stale between commits. Add a weekly scheduled CI rebuild and Dependabot (NuGet, Actions,
  base images) before production.
- The management account has three old IAM users (`administrator` from 2017,
  `serverless`, `silverberry-administrator`) outside this project. Dustin may want to check
  them for long-lived access keys. Not ours to change.

## Backlog (wanted, not yet specified)

- **Routes, later** (Dustin, 2026-12-22): someone from outside the organization finds an open
  route and takes it; group coordinators ask for routes; drop-off locations kept by each region,
  with the areas that use each, shown on the route page with pickup times; a QR code to hand a
  route to someone; drawing or changing boundaries in the app, for when nobody maintains them in
  ArcGIS.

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
- **Rolodex (directory of everyone involved).** Raised by Dustin 2026-12-17. One place to
  see who does what in the drive and how to reach them: food drive admins, region
  coordinators, area coordinators, call-centre staff, drivers, maybe route contacts. Most
  useful at the food drive level (e.g. all region coordinators at a glance), but each
  level should see the people relevant to it. It reads from the role assignments in
  `spec/access.qnt` (and drivers' areas), so it mostly needs no new data beyond contact
  details. Questions to settle before specifying it:
  1. Who sees whom? Settled for people with roles (0025: whoever runs that level); open for
     seeing people above you, and for viewers. Possible rule: you see everyone in your scope and above it (an area
     coordinator sees their area's drivers, their region coordinator and the food drive
     admins), and food-drive-level people see everyone. Can a food drive viewer see it?
  2. Which contact details: name, email, phone? People sign in with an email, but drivers
     and route contacts never sign in; do we store a phone for everyone?
  3. Are drivers and route contacts in it, or only people with roles?
  4. Consent and privacy: volunteers' phone numbers shown to other volunteers. Do people
     opt in, or can they hide their phone? Unlike donor data it isn't purged after the
     drive (it carries over with "use again", 0005), so say so in the retention rules.
  5. Export (CSV, printable list) for coordinators who want it offline?
  Belongs in the FoodDrives module (0024); the visibility rule goes into `spec/access.qnt` as a
  query with an invariant (no one sees contacts outside the rule; food drives stay
  isolated).
- **Coordinators assign drivers to late pickups** (0011 D1; not needed today). One more
  operation in `pickups.qnt`; pickups are stored the same way. Coordinators would see
  address and notes, never the donor's phone number. Questions to settle then: can they
  take a pickup back from a driver, record the outcome for a driver, move a pickup to
  another area, and does the driver get a text or email?
- **MCP server** (Dustin, 2026-12-18; for future consideration). Let people use their own
  AI agents to work with the system (for example a coordinator asking for their area's
  drivers who haven't confirmed, or staff checking pickups). Questions to settle before
  specifying it:
  1. Which operations it offers: read-only first, or changes too?
  2. Sign-in: MCP clients authorize with OAuth; it must grant exactly the user's own
     assignments, through the same permission rule as the web app (0010: one set of roles,
     one rule), never a broader service account.
  3. Donor personal data reaching third-party AI services: allowed for staff, or kept out?
     Retention (0004 D8) can't reach data copied into someone's agent.
  4. Auditing what agents did, and rate limits.
- **Self-service sign-up and closing a food drive** (Dustin, 2026-12-17; low priority).
  A new food drive signs up and runs itself without a platform admin; a food drive can
  be closed by its own admins through a proper "close food drive" operation with its own
  data rules (0010 D8 is why removing the last admin is refused instead).
