# 0013: Testing that the code follows the specs

Date: 2026-12-18. Status: accepted (2026-12-18).
Settles how the "model-based tests replaying Quint traces" gate named in 0001 works.

## Context

AI agents write all of the code. Dustin reviews the specs and decisions closely and skims the
code, so the tests have to show that the code does what the Quint specs say. 0001 named
model-based tests that replay Quint traces against the real service and Postgres as a CI
gate, without saying how they work.

Facts that shape the design (2026-12-18):

- The specs hold 36 invariants: `access.qnt` 17, `pickups.qnt` 13, `messaging.qnt` 6. Some
  check the current state (e.g. `driverMatchesArea`, `linksUnique`, `attemptsBounded`).
  Others check history or the last operation through variables that exist only in the
  spec (e.g. `noLostUpdates`, `isolation`, `noLateSends`).
- A request the spec refuses is a disabled action: no step happens, so it never appears in
  a trace. Replaying traces as they are now never checks that the app refuses anything.
  Refusals are tested only in the hand-written `.fail()` cases in the `*_test.qnt` files.
- Generating traces is slow: about 6 minutes for 5000 `pickups.qnt` traces.
- The repo is public, so GitHub-hosted runners cost nothing (check the billing page).
  GitHub advises against self-hosted runners on public repos: pull requests from forks
  could run code on them.

## Decision

- **D1: Trace replay with a full-state comparison.** `quint run --out-itf` writes traces.
  Use `--mbt` so each step records its action and `nondet` choices; check that Quint 0.35
  has it, and if not, add a spec variable that records the last action and its arguments.
  A C# harness reads each trace:
  - a **driver** maps each spec action to one call on the real application service;
  - an **abstraction function** reads Postgres, and the records kept by the fakes (D4),
    into the spec's state;
  - after every step the harness compares that state with the trace's state, field by
    field. A mismatch fails the test and reports the step, the action and the difference.
- **D2: Built with sign-in.** D1 and D3 are built together with sign-in (step 4), so the
  first feature is tested this way from the start. The refusal model for `access.qnt` (D5)
  comes with them because sign-in is built against that spec. D6 to D8's long run follow
  after sign-in.
- **D3: Spec drift fails the build.** A trace action with no driver mapping fails the run.
  So does a run in which some action never occurs. CI also replays a fixed set of seeds,
  so a failure can be reproduced.
- **D4: The harness controls time, IDs and outside services.**
  - The app reads time only through `TimeProvider`; the harness sets it from the trace
    (phases by date, leases, expiry).
  - The harness maps the spec's IDs and link tokens to the real ones, so the app keeps
    generating its own.
  - Twilio and Mailjet are fakes in the harness. They record what was sent and give the
    answers the trace chose, including lost answers and crashes. Real Twilio is used only
    in the Twilio contract tests.
- **D5: Refusals are modelled as outcomes for requests from outside.** These are requests
  from signed-in users, drivers on their links, donors, and Twilio webhooks. Such a
  request becomes an action that always happens and records
  `lastResult = Ok | Refused(reason)`. When it is refused, the state does not change. The
  harness checks that the app refused too, for the same reason where the spec names one,
  and that nothing changed. Witnesses cover each refusal reason that matters. Steps the
  system triggers itself (phase changes by date, workers, leases) stay as they are. This
  is done spec by spec, as each is implemented: `access.qnt` with sign-in and
  `pickups.qnt` when the port begins. `messaging.qnt` probably needs none.
- **D6: Invariants as checks in the app.** Invariants on the current state become SQL
  checks that the harness runs after every step, and Postgres constraints where possible,
  so production enforces them too. Invariants on history or the last operation are covered
  by the full-state comparison.
- **D7: Mutation testing (Stryker.NET), not a pull-request gate.** It is run by hand once
  the harness covers sign-in, to see how good the harness is. After that, it runs in the
  weekly long run (D8) and before releases. Each surviving mutant becomes a task: fix a
  hole in the harness, or tighten the spec.
- **D8: Where the tests run: never against AWS.**
  - Postgres 16 runs in a throwaway container, started once per test run and reset between
    traces (by copying a template database or rolling back a transaction).
  - The app runs in the test process (`WebApplicationFactory` or the services directly).
    One Compose or Aspire smoke test checks the real image.
  - Every pull request replays the fixed seeds (D3) plus a few hundred new random traces.
  - A weekly scheduled workflow on GitHub-hosted runners runs thousands of traces and
    Stryker. GitHub limits a job to 6 hours. If a run outgrows that, it moves to Dustin's
    server, run by cron outside GitHub.
  - No self-hosted runner is registered on this repo.
- **D9: What Dustin reviews.** Dustin closely reviews the spec, the mapping from actions to
  driver methods, and the abstraction function. A bug repeated consistently across the code
  and the harness would otherwise pass. He skims the rest.

## Consequences

- Before sign-in code: `spec/access.qnt` is changed to model outside requests with outcomes
  (D5), and Dustin agrees the change. The same happens later for `pickups.qnt`.
- Rules for the app's design: application services can be called without HTTP; time comes
  only from `TimeProvider`; Twilio and Mailjet sit behind interfaces. Sign-in's HTTP edge
  (Google and Microsoft redirects, the code form) is covered by Playwright, not by replay.
- CI installs Quint, pinned to the version used here (0.35.0), and generates traces. A C#
  reader for the ITF format is written.
- Tests get their own throwaway database. This settles the small follow-up in `PLAN.md`
  about tests sharing the development database.
- A weekly scheduled workflow is added once there is something to run in it.
