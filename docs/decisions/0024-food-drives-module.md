# 0024: The FoodDrives module: what it owns, its tables and isolation

Date: 2026-12-21. Status: proposed (written from Dustin's answers, 2026-12-21).
Settles how `spec/access.qnt` is stored and how food drives are kept apart in Postgres (0001,
0014, 0018). Builds on 0016 (module layout) and 0017 D9 (platform admins create food drives).
Supersedes the module names Access and Pickups in 0007 D2 and 0016 D4-D5.

## Context

Creating food drives, invites and roles is the next slice (0017 D11). It brings the first
tables that belong to a food drive, and with them row-level security. These were open:

- Some questions reach across food drives, so row-level security must not hide their answers:
  is this email invited (sign-in), does this person already belong to another food drive
  (`OtherFoodDrive`), what are the platform's food drives.
- Every request names its food drive in the URL (0014), but nothing says how.
- Platform admins come from configuration (0017 D9), yet the spec lets them be added and
  removed.
- Invites go out by email, and an email Mailjet accepts can still go missing (PLAN.md).
- Which module owns the phase and the events (0011 D7, 0016). A food drive is the overall
  event, in which volunteers deliver flyers on their routes and pick up the food. Late
  pickups is the system that dispatches drivers to food put out late or missed by the
  volunteers. The phase matters to both: the volunteers' route pages close in Off-season.

## Decision

- **D1: Three modules for the food drive.**
  - `FoodDrives` (schema `fooddrives`): the food drive, its phase, its events and their
    dates, regions, areas, users and roles, drivers and their links. It was to be called
    Access.
  - `LatePickups` (schema `latepickups`): dispatching drivers to late pickups. It was to be
    called Pickups.
  - `Routes`: the volunteers' routes, as before.

  `LatePickups` and `Routes` depend on `FoodDrives`, and never on each other. The specs keep
  their names: `access.qnt` is about who may do what. The phase is stored once, on the food
  drive's row; `access.qnt` tells only Off-season from the rest.
  Entering Off-season is one operation of `FoodDrives`, in one transaction: it ends driver
  links, and calls an interface it declares, which the app connects to the other modules so
  each does its part (late pickups purges donor data). So `FoodDrives` references neither.
- **D2: Tables.** Every table has an id as its key.

  | Table | Holds | Row-level security |
  |---|---|---|
  | `food_drives` | name, slug (unique), phase | no |
  | `users` | email (unique), food drive (may be empty) | no |
  | `platform_admins` | user | no |
  | `assignments` | user, food drive, role, staff active flag; later region or area | yes |

  - The email is stored once in this module, so changing it changes one row. Sign-in's codes
    and sessions keep the email they were made with: after a change, the person signs in
    again and so proves the new mailbox. Changing an email is not in the spec yet.
  - `assignments` refers to `users` by user and food drive together, so Postgres enforces one
    person, one food drive (0001).
  - **Only a row in `platform_admins` makes someone a platform admin.** An empty food drive in
    `users` means nothing by itself, and no code may read it that way. The role has a table of
    its own because it belongs to no food drive.
- **D3: Roles, and removing people.**
  - Only roles someone was explicitly given are stored. What a role covers below it (a region
    coordinator in the region's areas) comes from the permission rule (0005 D1), not from rows.
  - A person may hold several roles, as before (0005 D2). Most will have one, so the pages are
    designed for one, with "add another role" as a secondary action.
  - Removing a role never deletes anyone. A person's only role can't be removed (`LastRole`);
    the message says to remove the person instead. To change someone's only role, give the new
    one first.
  - Removing a person (`RemoveUser`) is an operation of its own, with a confirmation. It ends
    all their roles in the food drive and deletes their `users` row; they can then be invited
    elsewhere. It needs the right to remove every role they hold there, so a region
    coordinator can't remove someone who is also call-centre staff. The last food drive admin
    can't remove themselves (0010 D8).
  - A platform admin stays a user without any food drive role, so all of theirs may go, and
    removing them from a food drive keeps their platform admin role (their food drive is
    emptied). Someone whose only role is platform admin is deleted when it is removed.
  - Deleting a region or an area ends its coordinators' roles, as in the spec. People left
    with no role are deleted too; the confirmation lists them first.
- **D4: The URL names the food drive by its slug:** `/d/<slug>/...`, for example
  `/d/calgary/people`. The prefix keeps slugs apart from the app's own pages. The form
  suggests a slug made from the name, and the platform admin may edit it. A slug already in
  use is refused (`SlugTaken`, new in `access.qnt`); the unique index decides when two
  requests race. The slug never changes. It is only looked up to find the food drive's id,
  which is what everything else refers to, so changing slugs could be allowed later, at the
  cost of breaking old links.
- **D5: Every request on a food drive is checked, then isolated.** In one transaction the app:
  1. finds the food drive by its slug;
  2. sets it for the transaction (`set_config('app.food_drive_id', ..., true)`), so the
     row-level security policies show and accept only its rows;
  3. loads the person's roles there and applies the permission rule.

  Row-level security doesn't replace step 3: it shows whichever food drive the URL names, to
  anyone. It guards against a query that forgets its food drive. With nothing set, no row is
  visible. An unknown slug and a food drive the person has no role in get the same answer.
  The tables without row-level security are read across food drives, so a bug there could show
  one food drive's emails to another. Those lookups are kept few, and tested.
- **D6: The first platform admins.** At startup, if `platform_admins` is empty, the app adds
  the emails in `Access:PlatformAdmins`. Otherwise it ignores the setting, so someone removed
  in the app doesn't come back at the next restart. The setting keeps its name, so the demo's
  configuration doesn't change.
- **D7: Invites.** Someone's first role sends them one email with a link to the sign-in page;
  further roles send nothing.
- **D8: Lost invites.** The people page shows "never signed in", and whoever could give that
  person their role can send the invite again. The app doesn't take Mailjet's bounce reports for
  now; they can be read in Mailjet. Sending again is a new operation, so `access.qnt` gets it
  first, with its own review. Emails with no expiry retry for about a day instead of 10
  minutes (0021).
- **D9: Built in stages, each replayed in full.** A spec instance without regions, areas and
  drivers (`access_people`) never takes their steps, so the first stage can be replayed
  without skipping any action. The pull requests:
  1. The module: tables, row-level security, the operations on food drives, roles and staff,
     trace replay; sign-in and the "me" page read real roles.
  2. Pages to create a food drive, and to see, add and remove its people.
  3. Invite emails (D7, D8), spec first.
  4. Regions and areas, with their coordinators, replayed on an instance with them.

  Drivers and their links follow with the late-pickup port, and so do events and their dates,
  which are in `pickups.qnt` today; moving them is a spec change of its own.

## Alternatives

- The email as the key of `users`. Changing an email would then touch several tables.
- Row-level security on every table, with the cross-food-drive questions answered by
  `SECURITY DEFINER` functions. Tighter, but it puts rules in database functions, where the
  replay and reviewers are less likely to look.
- Adding a number to a slug that is taken. No refusal needed, but nobody chose the result.
- Always adding the configured platform admins at startup. A way back in if everyone is locked
  out, but removing one in the app would quietly not last.
- Late pickups owning events, with routes asking it whether the drive is on; or an events
  module of its own, which would split Off-season and its permissions over one more boundary.

## Consequences

- `FoodDrives` is the biggest module and the others depend on it. It can be split later.
- Tests check: the app's user, with one food drive set, can't read or write another's rows, and
  sees none with nothing set; a user with no food drive and no `platform_admins` row has no
  access; a signed-in person gets the same answer for an unknown slug as for a food drive they
  have no role in.
- Every operation on a food drive goes through one helper that starts the transaction and does
  D5's steps 1 and 2.
- If the only platform admin loses their mailbox, the fix is by hand in the database.
- `ConfiguredPlatformAdmins`, the stand-in from sign-in, goes away.
- The "me" page finds a person's food drive from `users`. It is the one place the app looks a
  food drive up from the person, and only to show links to it.
