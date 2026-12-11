# 0001: Initial direction for Food Drive HQ

Date: 2026-12-11. Status: accepted.

## Context

The Rails late-pickup app (`../fooddrive`) works but has manual password resets, an
admin/not-admin permission model, church-specific terms, and no support for food-collection
routes or other food drives. The rewrite is also an exercise in building software from formal
specs with AI doing the implementation.

## Decisions

- **Process:** spec first (Quint), AI implements. Small reviewable changes; every real choice
  gets a decision record. CI gates: compiler (warnings as errors), unit tests, model-based tests
  replaying Quint traces, Playwright acceptance tests, Twilio contract tests.
- **Stack:** C# / ASP.NET Core, server-rendered pages with htmx where needed, PostgreSQL,
  deployed with Docker. Email via Mailjet; calls and SMS via Twilio. Canada only for now.
- **Deployment:** a walking skeleton goes live early on a new domain, and features ship
  incrementally. Target: fully ready for the September 2027 food drive.
- **Terms:** Organization (the whole food drive; the tenant), Region (was stake), Area (was
  ward), Event, Route (a flyer drop and food-collection route run by a family or individual).
  Drivers' area pickup lists are not "routes".
- **Sign-in:** Google, Microsoft, and an emailed one-time code. No passwords, no Facebook.
  Invite-only: signing in proves who you are; access comes only from role assignments.
- **Roles:** scoped assignments (user, role, scope). Platform admin, organization admin,
  organization viewer (read-only stats for sponsors and leadership), region coordinator
  (creates areas, invites area coordinators, assigns drivers to areas), area coordinator
  (creates routes, assigns route contacts), call-centre staff. A user may hold several
  assignments, within one organization.
- **Secret links** (no sign-in): one per driver (drivers in an area share its pickups and
  claim them); one per route, shareable by the route contact. Links are long random tokens,
  revocable and reissuable. Route contacts manage their text numbers through the link; each
  number must reply YES before it gets alerts, and STOP opts out. Alerts come from a separate
  Twilio number from the donor hotline.
- **Isolation:** organization data is isolated, checked in the spec and enforced in Postgres
  with row-level security.
- **Retention:** after each drive, keep summary stats, purge donor personal data (addresses,
  phone numbers, recordings, texts), and carry routes and route contacts over to next year.
  No historical data is migrated from Rails.
- **Scope of release 1:** the late-pickup flow with today's behaviour (except decision 0002),
  plus sign-in, roles, new terms, and routes with contacts. Wanted by September but dependent
  on the ArcGIS work: address-to-route lookup and missed-food texts. Not in release 1:
  self-service onboarding.
