# 0024: The Access module's tables, isolation, and the order it is built in

Date: 2026-12-21. Status: proposed.
Settles how `spec/access.qnt` is stored and how food drives are kept apart in Postgres (0001,
0014, 0018). Builds on 0016 (module layout) and 0017 D9 (platform admins create food drives).

## Context

Creating food drives, invites and roles is the next slice (0017 D11). It brings the first
tables that belong to a food drive, and with them row-level security. Four things were open:

- Some questions reach across food drives, so row-level security must not hide their answers:
  is this email invited (sign-in), does this person already belong to another food drive
  (`OtherFoodDrive`), what are the platform's food drives.
- Every request names its food drive in the URL (0014), but nothing says how.
- Platform admins come from configuration (0017 D9), yet the spec lets them be added and
  removed.
- Invites go out by email, and an email Mailjet accepts can still go missing (PLAN.md).

## Decision

- **D1: Tables, in the schema `access`.**

  | Table | Holds | Row-level security |
  |---|---|---|
  | `food_drives` | id, name, URL name, phase | no |
  | `platform_admins` | email | no |
  | `members` | email, food drive | no |
  | `assignments` | food drive, email, role, staff active flag; later region or area | yes |

  `members` has one row per invited person, with the email as its key, so Postgres itself
  enforces one person, one food drive (0001). `assignments` refers to `members` by email and
  food drive together, so nobody can hold a role in a food drive that isn't theirs. When a
  person's last role goes, their `members` row goes in the same transaction, and they can
  then be invited elsewhere, as in the spec. Regions, areas and drivers later get row-level
  security too.
- **D2: Row-level security.** The app sets the food drive for the length of a transaction
  (`set_config('app.food_drive_id', ..., true)`), and the policies show and accept only that
  food drive's rows. With nothing set, no row is visible. The food drive comes from the URL.
  The permission rule in the code is the first line; this is the second.
  The three tables without it say who exists and where, never what they may do there. An
  operation reads them only by email or by food drive, except the platform admins' list.
- **D3: The URL names the food drive:** `/d/<url name>/...`, for example `/d/calgary/people`.
  The app makes the URL name from the food drive's name and adds a number when it is taken,
  so creating never fails on a clash and the spec needs no new refusal. It never changes,
  even if the food drive is renamed. An unknown one gets the same answer as one you have no
  role in.
- **D4: The first platform admins.** At startup, if there is no platform admin in the
  database, the app adds those in `Access:PlatformAdmins`. If there is at least one, it ignores
  the setting, so someone removed in the app doesn't come back at the next restart.
- **D5: Access holds the phase** (Upcoming, Open, Closed or Off-season) on the food drive's row,
  because it belongs to the food drive (0004 D1) and both Access and Pickups need it. Pickups
  will own events, their dates and the purge, and changes the phase by calling Access in the
  same transaction (0016 D2). Access's own spec tells only Off-season from the rest.
- **D6: Invites.** Someone's first role sends them one email with a link to the sign-in page;
  further roles send nothing. The people page shows "never signed in", and whoever could
  give that person their role can send the invite again. That is how a lost invite gets
  noticed for now; taking Mailjet's bounce reports waits until driver emails. Sending again
  is a new operation, so `spec/access.qnt` gets it first, with its own review. Emails with no
  expiry retry for about a day instead of 10 minutes (0021).
- **D7: Built in stages, each replayed in full.** A spec instance without regions, areas and
  drivers (`access_people`) never takes their steps, so the first stage can be replayed
  without skipping any action. The pull requests:
  1. The module: tables, row-level security, the operations on food drives, roles and staff,
     trace replay; sign-in and the "me" page read real roles.
  2. Pages to create a food drive, and to see, add and remove its people.
  3. Invite emails (D6), spec first.
  4. Regions and areas, with their coordinators, replayed on an instance with them.

  Drivers and their links follow with the late-pickup port.

## Alternatives

- Row-level security on every table, with the cross-food-drive questions answered by
  `SECURITY DEFINER` functions. Tighter, but it puts rules in database functions, where the
  replay and reviewers are less likely to look.
- The food drive's random id in the URL. Nothing to generate, but links are unreadable.
- Always adding the configured platform admins at startup. A way back in if everyone is locked
  out, but removing one in the app would quietly not last. `LastPlatformAdmin` already
  keeps one; losing that person's mailbox would need a fix in the database.

## Consequences

- Tests check that the app's user, with one food drive set, can't read or write another's rows,
  and sees none with nothing set.
- The setting must be made inside the transaction, so every operation on a food drive goes
  through one helper that starts the transaction and sets it.
- `ConfiguredPlatformAdmins`, the stand-in from sign-in, goes away.
- Showing a person their roles on the "me" page finds their food drive from `members`. It is the
  one place the app looks a food drive up from the person, and only to show links to it.
