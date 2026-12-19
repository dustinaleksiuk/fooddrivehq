# 0016: Code layout and how modules talk to each other

Date: 2026-12-18. Status: accepted (2026-12-18).

## Context

AI agents write all of the code. Dustin reviews specs and decisions closely and skims the
code (0013 D9). Agents work best in code whose shape is predictable: they find things by
name and copy the patterns that already exist, so the first feature (sign-in) becomes the
template for the rest. 0007 settled one deployable app in modules (Access, Pickups, Routes,
Messaging), each owning its tables, with an outbox in Postgres. It did not settle:

- how modules call each other, and whether to add an event bus or message broker;
- what must happen in one transaction when a request touches more than one module;
- how each module's code is laid out, and how its boundary is enforced.

Facts that shape this:

- Load is small: one server, a few hundred users (0007).
- The conformance harness (0013 D1) compares the full state after every step. That works
  only if a step has finished when it returns. Work done later in the background by another
  module leaves no clear moment to compare.
- Some steps touch more than one module. Entering Off-season purges pickups (`pickups.qnt`)
  and ends driver links (`access.qnt`, 0010 D4). The phase may later move to a shared
  module (0011 D7). Pickups refer to areas, which Access owns.

## Decision

- **D1: No message broker or in-process event bus.** No RabbitMQ, Kafka, MassTransit,
  MediatR notifications or similar. A new decision record would be needed to add one.
- **D2: Two ways for modules to communicate, and only two.**
  - **Direct call, same transaction:** for changes that must succeed or fail together.
    One module calls another's public API, and both write in the request's single database
    transaction.
  - **Outbox row, same transaction:** for side effects that may happen later or be retried
    (email, SMS, batch jobs, 0007 D4 and 0012). The worker runs them afterwards.
- **D3: Each spec step is one transaction.** One spec action maps to one application
  service call, which runs in one Postgres transaction, even when it touches several
  modules. When a call returns, every change the spec makes in that step is committed or
  none is. The harness can then compare state right after each call.
- **D4: One project per module.** `FoodDriveHQ.Access`, `FoodDriveHQ.Pickups`,
  `FoodDriveHQ.Messaging`, and later `FoodDriveHQ.Routes`. A module's types are `internal`
  by default. Its public API (application services, request and outcome types) is the only
  thing other projects can see, so the compiler enforces the boundary. `FoodDriveHQ.Web`
  holds the pages, htmx endpoints, Twilio webhooks and sign-in redirects, and calls the
  modules' public APIs only. A module may reference another module's project only for that
  module's public API, and the references must not form a cycle.
- **D5: One Postgres schema per module** (`access`, `pickups`, `messaging`, `routes`).
  A module reads and writes only its own schema. An architecture test fails the build if
  one module's code names another module's schema. Foreign keys across schemas are allowed,
  because they enforce invariants in the database (0013 D6) without reading the other
  module's data in code.
- **D6: Inside a module, one file per operation, named after the spec action.** For
  example, `Access/Operations/InviteUser.cs` holds the request, the handler and its
  `Ok | Refused(reason)` outcome (0013 D5, 0014). Refusal reasons are a C# type that
  mirrors the spec's reasons. Keep it shallow: the handler talks to the database directly,
  with no repository, service and manager layers in between. Shared code inside a module
  goes in plain helper classes. Register services explicitly; no reflection or
  naming-convention magic (no MediatR, no assembly scanning).
- **D7: Pages that need data from several modules.** By default the page calls each
  module's public API, with batch lookups (for example "areas by these IDs", never one
  call per row). That costs a few short queries per page, not one per row. When a page
  really needs a join (reports, stats, a directory of people), the module that owns the
  data publishes a read-only view in a schema of its own (`access_read`, `pickups_read`
  and so on). That view is part of the module's public API, like a public method. Other
  modules' SQL may join on it but never on another module's tables. The architecture
  test (D5) allows those schemas. Writes always go through the owning module's API.
- **D8: EF Core for data access and migrations.** One `DbContext` per module, mapped to
  its own schema, with its own migrations history table in that schema. All of a
  request's contexts share one `NpgsqlConnection` and transaction (D3). No lazy loading.
  Lost updates are prevented with optimistic concurrency on Postgres's `xmin` column
  (`noLostUpdates` in `pickups.qnt`). Where LINQ is awkward, for reports and the read
  views of D8, plain SQL runs through EF Core (`Database.SqlQuery`), not a second
  library. A pull request that adds a migration includes the SQL it generates
  (`dotnet ef migrations script`), because Dustin reviews the schema as SQL.
- **D9: The conventions are written down.** A short `docs/code-layout.md` describes D4 to
  D8 with one worked example from sign-in, and `AGENTS.md` points to it. When the code
  and that document disagree, one of them gets fixed in the same pull request.

## Consequences

- Cross-module rules become visible, reviewable code: Off-season is one application
  service that calls Pickups' purge and Access's link ending in one transaction. Which
  module owns that service is settled when it is built (probably wherever the phase lives,
  0011 D7).
- The modules need a shared unit of work: one `NpgsqlConnection` and transaction per
  request, handed to each module's `DbContext`. Row-level security (0001) sets the food
  drive on that transaction (`SET LOCAL`), once for all modules.
- Schemas cost nothing at query time: Postgres joins across schemas as cheaply as within
  one. The cost of the boundary is the rule that code doesn't join on another module's
  tables. D7 handles that with batch lookups and published read views.
- Dustin is new to EF Core (he knows Dapper). The places it can surprise: when
  `SaveChanges` writes, change tracking, and the SQL LINQ generates. The harness (0013)
  catches wrong behaviour; the migration SQL in each pull request shows the schema.
- Sign-in's pull requests set the template. Dustin reviews their structure more closely
  than he usually reviews code, once.
- Turning a module into its own service later (0007) would replace a direct call with a
  network call and the shared transaction with the outbox. D4 and D5 keep that move
  mechanical, but we accept that it would be real work. We don't pay for it up front.
- More `.csproj` files than a single project would need. That is the price of boundaries
  the compiler enforces.
