# 0017: How people sign in

Date: 2026-12-18. Status: accepted (2026-12-18).
Settles how sign-in works. 0001 chose the methods (Google, Microsoft, an emailed one-time code;
invite-only), and 0014 D7 says who may sign in (an email that holds an assignment).

## Context

`access.qnt` assumes a user is a verified email and stops there. Nothing said how the
emailed code works, how sessions work, or how food drives come to exist. These are security
rules, so they go into a spec before code (`spec/signin.qnt`).

Dustin's answers (2026-12-18) settled the questions below. He will enter everyone himself
at first, as platform admin, and run his own test food drive beside the real one, using
plus addresses (for example `daleksiuk+demo-region@…`) for test people.

A hosted identity service (Auth0, AWS Cognito) was considered. Their free tiers would likely
cover our few hundred users, so cost isn't the reason against them. Their main value is
storing passwords, MFA and account recovery, and we have no passwords. Google and Microsoft
do the hard part, through ASP.NET Core's own sign-in handlers.

## Decision

- **D1: A code lasts 10 minutes and works once.** Six random digits from a cryptographic
  random generator.
- **D2: Five wrong tries kill a code.** The person asks for a new one.
- **D3: A new code cancels the earlier one.** Only the newest code works, so an email that
  arrives late can't bring an old code back. The page says to use the newest code.
- **D4: At most 5 code requests per email address per hour.** Requests for uninvited
  emails count too, so the limit says nothing about who is invited. A refused request is
  not counted, so nobody can keep an address locked out past the hour. There is also a
  limit per IP address (about 20 an hour), kept in the same Postgres table (0007 D3). It
  isn't in the spec: it guards against abuse rather than being a rule about one person.
- **D5: The forms don't reveal who is invited.** Asking for a code always shows the same
  "check your email" page; an uninvited email is sent nothing. Every failed code entry
  gets the same answer ("wrong or expired code"), whatever the reason. Only someone who
  typed the right code, and so owns the mailbox, can learn that the email is no longer
  invited.
- **D6: Google and Microsoft, any account.** A sign-in matches an invited user by email,
  ignoring case. The provider must vouch for the email: Google's `email_verified`; for
  Microsoft, personal accounts, and work or school accounts whose organization has proven
  it owns the email's domain (checked against Microsoft's documentation when built). Anyone
  refused is told to use the emailed code. Order of work: the emailed code first, then
  Google, then Microsoft. Dustin registers the app with Google and with Microsoft; the
  client secrets go into Parameter Store.
  Plus addresses are separate users (`a+test@x` is not `a@x`). Google and Microsoft give
  the plain address, so a plus-address test account signs in by code.
- **D7: Sessions live in Postgres and last 90 days unused.** A long random session ID in a
  cookie (HttpOnly, Secure, SameSite=Lax); one row per session. Each use renews it; after
  90 days without use it stops working. Signing out ends it for good. A session only says
  who someone is: roles are read on every request (0014 D7). No shared computers are
  expected (Dustin), so sessions are long. ASP.NET Core's Data Protection keys (used for
  the sign-in redirects and form tokens) are kept in Postgres too.
- **D8: No hosted identity service.** No Auth0, Cognito or similar. A new decision would
  be needed to add one, for example if passwords or MFA were ever wanted.
- **D9: Platform admins create food drives.** `CreateFoodDrive` is added to `access.qnt`:
  only a platform admin may do it, and a new food drive starts in Off-season. Requests
  naming a food drive that doesn't exist are `NotFound`. The first platform admins come
  from configuration at startup (`PLATFORM_ADMINS` in the spec). Self-service sign-up
  stays in the backlog.
- **D10: Email.** The code email goes through the outbox (0012), carrying the code's
  expiry. Mailpit (a fake mail server in a container) locally and in the Playwright tests;
  the harness fakes the provider (0013 D4); Mailjet on the demo and in production, using
  Dustin's existing Mailjet account (it already serves two other apps). The SPF and DKIM
  records for `citywidefooddrive.org` are added in Terraform (`infra/account`).
- **D11: The first slice.** Sign in with a code, sign out, and a "me" page listing your
  roles, with platform admins from configuration. Then Google, then Microsoft. Creating
  food drives, inviting and assigning roles come in the next slice.

## Consequences

- `spec/signin.qnt` models codes, the request limit, Google and Microsoft, and sessions,
  with `invited` changing at any time. `spec/access.qnt` gains `CreateFoodDrive`; tests
  and the simulation start with no food drive.
- The harness (0013) replays `signin.qnt` traces. The app's limits (code lifetime, tries,
  requests per hour, session idle time) are settings, so the harness can run the small
  instance's values as well as the real ones.
- Sign-in's HTTP edge (redirects to Google and Microsoft, cookies, the forms) is covered by
  Playwright, not by replay (0013).
- Dustin: Mailjet API keys into Parameter Store before the demo sends email; later, the
  Google and Microsoft app registrations (steps to be written).
