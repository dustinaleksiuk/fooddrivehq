# 0018: Migrations run as a deploy step, under their own database user

Date: 2026-12-19. Status: accepted (2026-12-21). D2 and D3 completed when it was built, 2026-12-21 (how the
two users are made).
Settles how database migrations reach the demo and production (0016 D8 chose EF Core
migrations but not when they run).

## Context

The sign-in skeleton (pull request #5) applies each module's migrations when the app starts,
before it serves requests. That is simple, but:

- The app's database user has to own the schema to change it. Postgres applies row-level
  security (0001) to everyone except a table's owner, unless the table also says
  `FORCE ROW LEVEL SECURITY`. So an app that migrates itself skips the food drive isolation
  policies, unless every table remembers `FORCE`.
- Today the app connects as the user the Postgres image creates (`fooddrivehq` in
  `deploy/compose.yaml`), which is a superuser. Superusers skip row-level security
  altogether, so that user can't be the app's either way.
- A failed migration shows up as an app that won't start rather than as a failed deploy.
- With several copies of the app (0007 D3, 0006 phase 2), each one tries to migrate. EF Core
  9 and later take a lock first, so this is probably safe, but it hasn't been checked for the
  Npgsql provider. Microsoft's EF Core documentation advises against migrating at startup in
  production.

Options considered:

1. Migrate at startup (what #5 does).
2. A separate step using the same image: the app started with `--migrate` applies every
   module's migrations and exits, the way `--health-check` probes and exits.
3. An EF Core migration bundle (`dotnet ef migrations bundle`), a separate executable that
   the deploy runs. Like option 2, but with a second thing to build and ship.
4. The SQL from `dotnet ef migrations script --idempotent`, run with `psql`. The deploy then
   needs `psql` and network access to the database.

Dustin expects one copy of the app for a long time, perhaps always. Row-level security comes
with the Access module's first per-food-drive tables, which is sooner.

## Decision

- **D1: Migrations run as a step of their own, before the new version starts** (option 2).
  The same image started with `--migrate` applies every module's migrations in order and
  exits: zero on success, non-zero on failure. The app itself never migrates.
- **D2: Two database users.**
  - A migration user owns the module schemas and runs `--migrate`.
  - The app user is not a superuser and owns nothing. It may read and write the modules'
    tables and use their sequences, and nothing else, so the row-level security policies
    always apply to it.
  - On the demo the superuser the Postgres image creates stays for administration and
    backups only; neither the app nor the migrator uses it.
  - Each migration grants the app user what it needs on the tables it creates; a test checks
    that the app user owns nothing and can't change the schema.
  - They are named `fooddrivehq_migrator` and `fooddrivehq_app` everywhere, since migrations
    name the app user in their grants.
  - One SQL file, `deploy/database-users.sql`, makes them. `psql` runs it as the superuser
    before every migration step, and running it again changes nothing. It also sets their
    passwords, and hands the migration user any module table it doesn't own yet: the demo's
    existing ones, and those a restored backup brings back. The alternatives were Postgres's
    own first-start scripts, which never run on a database that already exists (the demo's),
    and letting `--migrate` do it, which would give the app's image the superuser's password.
- **D3: Everywhere the same way.**
  - Demo: two one-shot services in `compose.yaml`, `database-users` and then `migrate`; the
    app starts only after both finish successfully (`service_completed_successfully`), so
    `docker compose up -d --wait` fails a deploy whose migration fails. The app then stays
    down until it is fixed. Terraform generates the two new passwords and keeps them in
    Parameter Store, like the superuser's.
  - Local development and tests: the AppHost runs the same SQL file, then the same project
    with `--migrate`, as resources of their own, and the app waits for them to complete. Module
    tests migrate as the migration user and run the module as the app user, so a forgotten
    grant fails them.
  - Production (0006 phase 2): the same command, run once before the new version; how is
    settled with phase 2.
- **D4: When.** Pull request #5 keeps migrating at startup; sign-in's tables have no
  row-level security. The switch is made before, or together with, the Access module's first
  per-food-drive tables, so those tables never exist with the old setup.
- **D5: Once more than one copy runs, or deploys are meant to have no downtime, every
  migration must work with the app version before it**: add first, remove in a later release
  ("expand, then contract"). Until then this is good practice, not a rule.

## Consequences

- Least privilege: a bug or an injection in the app can't drop or alter tables.
- Row-level security needs no `FORCE` on every table. The migration user, as owner, is not
  bound by the policies, which data migrations that span food drives need.
- A deploy gains a step, and the demo's Compose file, boot script and Terraform change
  (0006, 0009). The shutdown backup (`pg_dump`) keeps running as the superuser, so it still
  sees every food drive's rows.
- Two connection strings: the app's, and the migrator's, which only the migrate step sees.
- An image and the server's Compose file now depend on each other: an image from before this
  change ignores `--migrate` and never exits. The smoke test therefore starts the previous
  image with the deploy files of its own commit. Rolling the demo back past this change needs
  the old Compose file too.
- Several copies of the app later need no change to migrations: one migrator runs per deploy.
