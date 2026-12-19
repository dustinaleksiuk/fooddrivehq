# 0015: "Organization" renamed to "food drive"

Date: 2026-12-18. Status: accepted (2026-12-18).

## Context

The tenant has been called an "organization" since 0001, with the glossary defining it as
"one food drive". The word doesn't describe what is going on. What actually exists is a
food drive that runs an event, usually once a year. A body such as a food bank that runs
two drives has two food drives (0014). The Rails app also calls the tenant a food drive.
No application code uses the word yet, so renaming it now costs little.

## Decision

- **D1: The tenant is a "food drive".** In prose: food drive, food drive admin, food drive
  viewer. In code and specs the name is spelled out, never shortened to "drive", so that it
  can't be misread next to "driver": `FoodDrive`, `FoodDriveId`, `FoodDriveScope`,
  `FoodDriveAdmin`, `FoodDriveViewer`, `FOOD_DRIVES`.
- **D2: Accepted decisions stay as written.** In 0001-0014, "organization" (and `Org...` in
  names) means a food drive. The glossary in `AGENTS.md` says so. Specs, `spec/README.md`,
  `PLAN.md` and `AGENTS.md` use the new word.
- **D3: Renamed in the specs** (`access.qnt` and tests; comments in `pickups.qnt`). For
  example `OrgAdmin` → `FoodDriveAdmin`, `OrgScope` → `FoodDriveScope`, `ORGS` →
  `FOOD_DRIVES`, `OtherOrganization` → `OtherFoodDrive`, `LastOrgAdmin` →
  `LastFoodDriveAdmin`, `oneOrgPerUser` → `oneFoodDrivePerUser`, `otherOrgsOnlyForbidden` →
  `otherFoodDrivesOnlyForbidden`. Behaviour is unchanged.
- **D4: "Event" stays.** A food drive runs one event at a time (0004 D1). Nothing limits it
  to one a year: an event is named by its own name or dates, not by its year.

## Consequences

- "Food Drive HQ" names the product; a "food drive" is a tenant in it.
- AWS Organizations (0008) is unrelated and keeps its name.
