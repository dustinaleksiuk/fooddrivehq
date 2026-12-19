# 0018: Migrations run as a deploy step, under their own database user

Date: 2026-12-19. Status: proposed.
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
- **D3: Everywhere the same way.**
  - Demo: a one-shot `migrate` service in `compose.yaml`; the app starts only after it
    finishes successfully (`service_completed_successfully`), so `docker compose up -d --wait`
    fails a deploy whose migration fails. Terraform generates the second password and keeps
    it in Parameter Store, like the first.
  - Local development and tests: the AppHost runs the same project with `--migrate` as its
    own resource, and the app waits for it to complete.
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
- Several copies of the app later need no change to migrations: one migrator runs per deploy.
