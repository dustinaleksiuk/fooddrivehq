# 0025: Who sees a food drive's people, and the list of food drives

Date: 2026-12-22. Status: accepted (2026-12-22).
Adds two reads to `spec/access.qnt` that the pages of 0024 D9's second stage need.

## Context

0024 says who may add and remove people, but not who may see them. The people page shows
volunteers' email addresses, and the platform admins' page shows every food drive. Both can be
refused, so both belong in the spec.

## Decision

- **D1: You see the people at any level you run (`ViewPeople`).** Platform admins and food drive
  admins see everyone with a role in the food drive. Region coordinators will see their region's
  people and area coordinators their area's, when regions and areas are built (0024 D9). It is the
  same rule as for stats (0010 D7), except that viewers don't see people. Neither do call-centre
  staff.
- **D2: Only platform admins see the list of food drives (`ViewFoodDrives`).**
- **D3: No "change role" action for now.** To change someone's only role, add the new one, then
  remove the old one (0024 D3). Decide again with regions and areas, when changing a role can also
  mean moving a coordinator to another area.

## Consequences

- Easy to change later: one line of the permission rule in the spec, and `MayViewPeople` in the
  module. Nothing stored depends on it.
- The people page shows roles only. Drivers and route contacts have none, so they aren't on it;
  whether a wider directory shows them is still open (the Rolodex in PLAN.md's backlog). Admins
  will rarely need to see them, and care most about the region coordinators.
- The people page doesn't say who is also a platform admin.
