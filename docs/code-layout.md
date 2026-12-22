# Code layout

How the code is organized, from decision 0016 (D4 to D8). When the code and this file
disagree, fix one of them in the same pull request. The worked example is the sign-in
module.

## Projects

| Project | What it holds |
|---|---|
| `src/FoodDriveHQ.Web` | The app: startup, pages, htmx endpoints, webhooks, emails' HTML. Calls modules' public APIs only. |
| `src/FoodDriveHQ.SignIn` | The sign-in module (`spec/signin.qnt`, 0017). |
| `src/FoodDriveHQ.FoodDrives` | Food drives, their people and roles, who may do what (`spec/access.qnt`, 0024). The app asks it who may sign in and what roles they have, and shows its food drives and people. |
| `src/FoodDriveHQ.Messaging` | The outbox, its worker and the email sender (`spec/messaging.qnt`, 0012, 0021). |
| `src/FoodDriveHQ.ServiceDefaults` | Health checks, telemetry, the container health probe. |
| `src/FoodDriveHQ.AppHost` | Aspire, local development only (0006). |
| `tests/FoodDriveHQ.Tests` | All tests. Sees modules' internals (`InternalsVisibleTo`). |

Later modules follow the same pattern: `FoodDriveHQ.LatePickups`, `FoodDriveHQ.Routes`.

Where two modules meet, the app wires them: sign-in declares `ISignInCodeOutbox`, and
`FoodDriveHQ.Web/SignInCodeOutbox.cs` implements it by calling Messaging's `RequestMessage`,
so neither module references the other.

## The Web project (0022, 0023)

```
src/FoodDriveHQ.Web/
  Program.cs             startup: modules, Razor components (static only), antiforgery, Data Protection
  DatabaseMigrator.cs    `--migrate`: applies every module's migrations and exits (0018)
  SignInEndpoints.cs     one endpoint per page or form; each calls one operation and picks a page
  FoodDriveEndpoints.cs  /food-drives: the platform's food drives, and creating one (0017 D9, 0025)
  PeopleEndpoints.cs     /d/<slug>/people: a food drive's people and their roles (0024 D3, 0025)
  CurrentUser.cs         who is signed in, from the session cookie
  RoleNames.cs           what the pages call each role
  PageResults.cs         Page<TPage>(...): the page inside Shell, or the page alone for htmx;
                         NotFound(...): the one answer for "doesn't exist" and "not yours" (0024 D5)
  SessionCookie.cs       the session cookie (0017 D7)
  PlatformAdmins.cs      the first platform admins, from configuration, added at startup (0024 D6)
  InvitedEmails.cs       answers sign-in's "is this email invited?" with FoodDrives' CheckInvited
  EmailInput.cs          checks a typed email before a module sees it
  EmailRenderer.cs       renders an email's HTML component (HtmlRenderer)
  SignInCodeOutbox.cs    sign-in's code email, text and HTML, into the outbox
  Pages/                 Shell.razor (the document around every page) and one component per page
  Components/            the shared components (Button, TextField, SelectField, Form, Card, Alert, Badge): the only
                         place daisyUI's component classes appear (0023 D4)
  Emails/                email components: EmailLayout and one per email; inline styles only
  Styles/app.css         Tailwind's input; Styles/Tailwind.targets builds wwwroot/css/app.css
  wwwroot/lib/           htmx, pinned and checked in (htmx-<version>.min.js)
```

- An endpoint is a static method in an `...Endpoints` class: it binds the form with
  `[FromForm]`, calls one module operation, and returns `PageResults.Page<SomePage>(...)` with
  the outcome as the page's parameters, or a redirect. No rule lives in an endpoint or a
  component (0022 D7). Checking that typed text is an email address is input parsing, not a rule.
- Every form is the `Form` component: a real `<form method="post">` with the antiforgery token.
  `Shell` puts `hx-boost:inherited` on `<body>`, so with JavaScript htmx sends forms and links
  and swaps the body; without it they work as plain HTML. A POST that succeeds redirects.
- A page below a food drive never puts an email in a URL, since URLs end up in logs: it names a person by id.
- `PageResults.Page` answers `HX-Request-Type: partial` with the page component alone (a
  fragment) and everything else with the whole document, and sets `Vary` and `no-store`.
- No interactive render mode, no `@page`, no `MapRazorComponents`, no `@onclick`-style
  handlers, and no Blazor scripts (`RequiresAspNetWebAssets` is false).
  `StaticRenderingOnlyTests` fails the build otherwise.
- htmx 4: attributes reach the elements inside only with `:inherited`, `hx-disable` disables
  elements during a request, and error responses (4xx, 5xx) are swapped in, so an error answer
  is a page fit to show.

### Styling

`dotnet build` downloads Tailwind's standalone CLI and daisyUI into
`src/FoodDriveHQ.Web/obj/tailwind/` (once, checked against the sums in `Tailwind.targets`)
and builds `wwwroot/css/app.css` when a `.razor` file or `app.css` changed. To rebuild the CSS
on every save while the app runs, from the repository root:

```bash
src/FoodDriveHQ.Web/obj/tailwind/tailwindcss-4.3.5-linux-x64 --watch \
  -i src/FoodDriveHQ.Web/Styles/app.css -o src/FoodDriveHQ.Web/wwwroot/css/app.css
```

Tailwind writes only the classes it finds in `Pages/` and `Components/`, so a class is always
written out whole (`"btn btn-primary"`, never `"btn-" + kind`).

### Signing in locally

Only people with a role can sign in. Make yourself the first platform admin once, then run the
AppHost; the code email lands in Mailpit (linked from the Aspire dashboard). The setting counts only
while the database has no platform admins (0024 D6), so changing it later does nothing:

```bash
dotnet user-secrets set "Access:PlatformAdmins:0" "you@example.org" --project src/FoodDriveHQ.AppHost
```

## Inside a module

Using sign-in as the example:

```
src/FoodDriveHQ.SignIn/
  SignInModule.cs        public: AddSignInModule (services, settings, operations), MigrateSignInDatabaseAsync (--migrate only)
  SignInOptions.cs       public: the module's settings, with a validator
  Outcome.cs             public: Outcome, Outcome<T>, RefusalReason (the spec's Result and Reason)
  Dependencies.cs        public: what the app must supply (IInvitedEmails, ISignInCodeOutbox)
  Support.cs             internal: helpers shared by the operations
  Data/                  internal: the DbContext, the entities, the design-time factory
  Migrations/            generated by `dotnet ef`; not checked by analyzers
  Operations/            public: one file per spec action (RequestCode.cs, EnterCode.cs, ...)
```

## Operations

- One class per spec action, named after it, with one `HandleAsync` method. It returns the
  spec's outcome: `Outcome` (Ok or `Refused(reason)`), or `Outcome<T>` when success carries
  a value (a new session's token). Refusals are values, not exceptions; exceptions are for
  bugs and outages.
- The handler uses the `DbContext` directly and runs in one transaction (0016 D3). Rows that
  two requests could change at once are protected: sign-in takes a Postgres advisory lock on
  the email for the length of the transaction.
- Constructors are `internal`; `AddSignInModule` registers each operation by hand.
- Time comes only from `TimeProvider`. What another module owns (who is invited, the
  outbox) is an interface the module declares and the app supplies, called inside the same
  transaction (0016 D2). An operation another module calls that way (Messaging's
  `RequestMessage`) joins the caller's transaction instead of starting its own.
- Background work (Messaging's outbox worker) is a hosted service the module registers with
  its own `Add...Worker` method, so tests can wire the module without it. Each step it runs
  is an operation, in its own scope and transaction.
- A step the spec lets happen to any item (claim message m, take back m's lease) has an
  internal overload for one id, which the replay drives; the worker calls the version that
  picks the item (oldest ready, leases that ran out). Both share their query.
- Operations that only the module itself runs are `internal`: Messaging's worker steps
  (claim, send, record, ...) are called by its worker and the tests, never by the app.
- A read that answers a page and isn't a spec step (FoodDrives' `ViewOwnRoles`) is an operation
  class too. It returns its value instead of an `Outcome` when there is nothing to refuse.
- Everything is `internal` unless another project needs it. The public API is what the app's
  startup and other modules call.
- Settings live in a configuration section named after the module (`SignIn`), except the first
  platform admins, which stay in `Access:PlatformAdmins` (0024 D6). Their
  defaults are the values the decisions chose, each commented with the spec constant it
  maps to. A validator refuses values that would switch a rule off, and the app doesn't start
  with them.

### Operations on a food drive (0024 D5)

- Every one goes through `Requests` in the FoodDrives module, which does the same steps in one
  transaction: find the food drive by its slug, set `app.food_drive_id` for the transaction, load
  the person's roles, check the permission rule (`Actor`), then run the operation's work.
- An operation that shows something (`ViewPeople`) uses `Requests.ReadAsync` and returns
  `Outcome<T>`; it takes no lock. Its replay also compares what it showed with the spec's state.
- Queries still name their food drive (`a.FoodDriveId == drive.Id`). Row-level security is the
  second line, for the query that forgets.
- Operations that change something lock the food drive (or the platform admins), then the
  person, in that order, so rules such as "never the last admin" hold for requests at the
  same moment.

## Database

- One schema per module (`signin`), set as the `DbContext`'s default schema. Its migrations
  history table is in that schema too (`signin.__ef_migrations_history`).
- Tables and columns are snake_case, mapped by hand in `OnModelCreating`, and constraints
  and indexes are named (`pk_`, `ck_`, `ix_`, `ux_`) so errors and SQL are readable.
- Rules that can be checked row by row, or by a unique index, are constraints (0013 D6). A
  rule that depends on a setting (such as the number of tries) is enforced in code.
- Every module's `DbContext` uses the request's one `NpgsqlConnection`, which the app
  registers as a scoped service, so a spec step that touches several modules runs in one
  transaction (0016 D3).
- A table whose rows belong to a food drive has a `food_drive_id` and a row-level security
  policy that compares it with `app.food_drive_id`, written by hand in the migration.
  `DatabaseUsersTests` fails for a table without one; `fooddrives.users` is the only exception.
- Optimistic concurrency uses Postgres's `xmin` (`IsRowVersion()`) on rows that two
  requests may change at once.
- Two database users (0018). `fooddrivehq_migrator` owns the schemas and runs the migrations;
  `fooddrivehq_app` is the app, owns nothing, and may do only what migrations grant it.
  `deploy/database-users.sql` makes both, on the server, locally and in tests.
- The app never migrates. The same program started with `--migrate` does, as a step before it:
  `database-users`, then `migrate`, then the app, in `deploy/compose.yaml` and in the AppHost.

## Migrations

```bash
dotnet tool restore                                   # once: installs dotnet-ef from .config/dotnet-tools.json
dotnet ef migrations add <Name> --project src/FoodDriveHQ.SignIn --output-dir Migrations
dotnet ef migrations script --project src/FoodDriveHQ.SignIn   # the SQL, for the pull request
```

A migration that creates a table or a sequence also grants the app its use, by hand (0018 D2),
and a new module's first migration grants the schema:

```csharp
migrationBuilder.Sql("""
    GRANT USAGE ON SCHEMA fooddrives TO fooddrivehq_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON fooddrives.food_drives TO fooddrivehq_app;
    """);
```

`DatabaseUsersTests` fails for a table or sequence without its grant, or with more than that.
Add a new module's migration to `DatabaseMigrator` too.

The pull request that adds a migration includes the SQL that `migrations script` prints
(0016 D8). A test fails if the model changes without a migration.

## Trace replay (0013)

```
tests/FoodDriveHQ.Tests/
  Conformance/           any spec: the ITF reader, `quint run` from the tests
  SignIn/Replay/         sign-in's driver, abstraction function, state and replay test
  SignIn/SignInTestServices.cs   the module wired with fakes (time, invitations, outbox, digits)
  FoodDrives/Replay/     the same for access.qnt (its people-only instance, for now)
  Messaging/Replay/      the same for messaging.qnt
  Messaging/MessagingTestServices.cs   the module wired with a fake provider and clock
  Web/                   the pages over plain HTTP (PageClient), in a browser (Playwright),
                         the static-rendering guard, the code email end to end
  RunningApp.cs          the stack through Aspire, with the test platform admins
  TestSupport.cs         the manual clock, a database per test class
  DatabaseUsersTests.cs  what the app's database user may and may not do (0018)
  Mailpit.cs             reads the emails Mailpit caught
```

- `SignInDriver` maps each spec call to one operation; `SignInAbstraction` reads the tables
  with plain SQL (not through EF Core) into the spec's state; the test compares that with the
  trace's state after every step. These two files are what Dustin reviews (0013 D9).
- A spec that records its calls (`lastCall` in `signin.qnt`) is replayed from them. One that
  records only the action's name (`messaging.qnt`) is generated with `quint run --mbt`, which
  adds each step's action and `nondet` choices (`mbt::actionTaken`, `mbt::nondetPicks`).
- A spec whose steps have guards (system steps such as messaging's claim and send, as
  opposed to outside requests, which always happen and record a refusal, 0013 D5) also gets
  probes: after each step, the driver tries each step the spec doesn't allow in that state,
  and the app must refuse it. Replaying only the steps a trace takes can't catch a missing
  guard; a mutation check found six that survived without the probes. The probes' guards are
  written in the harness from the spec, like the abstraction function, and reviewed with it.
- The spec instance's constants are read from the `.qnt` file, so settings can't drift.
- Each run replays a fixed seed and a new random one. A failure prints the step, the call,
  each field that differs, and the `quint run` command that regenerates the traces.
- Quint must be installed (CI installs 0.35.0); without it the test fails rather than skips.
- Random traces rarely land exactly on a time limit's edge, so each edge also has a
  hand-written test (`SignInOperationsTests`).

## Acceptance tests (Playwright)

`SignInInBrowserTests` runs each flow in headless Chromium against the stack Aspire starts, once
with JavaScript (htmx) and once without (0022 D4), and fails on a script error or an unexpected
failed response. The first run on a machine downloads Chromium into `~/.cache/ms-playwright`;
CI also installs its system libraries. `PeopleInBrowserTests` does the same for the food drive and
people pages. Each test that asks for a code signs in as its own
platform admin (`RunningApp.PlatformAdmins`), because a new code cancels the address's earlier
one.
