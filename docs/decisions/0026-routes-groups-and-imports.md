# 0026: Routes: importing them, lending them to groups, and giving them to volunteers

Date: 2026-12-22. Status: accepted (2026-12-22).
Builds on 0001 (one secret link per route), 0010 (links end at Off-season), 0014 (outcomes) and
0024 (modules). Replaces 0001's term "route contact" with "route volunteer". Specs:
`spec/routes.qnt` (new) and the groups in `spec/access.qnt`.

## Context

Route boundaries are drawn by a volunteer in ArcGIS and exported as a GeoJSON file, once or
twice a year. Routes hardly change; area boundaries may change every year. A sample export
showed old and current routes in one file, one part of the city not finished yet, and names that
are not unique. The final file will look somewhat different.

Some teams of volunteers have no area of their own and no late-pickup drivers, but take on
routes to help out.

## Decision

### Terms

- **D1: Route volunteer:** the person, usually for a family, who delivers a route's flyers and
  collects its food. Not a driver (late pickups). "Route assignment" is a volunteer having a
  route for one event, to keep it apart from role assignments and drivers' areas.
- **D2: Group:** a team in a region that borrows routes. It may have coordinators, and has no
  boundary, drivers or late pickups. Groups are not a kind of area, so no driver or pickup rule
  needs an exception. Region coordinators and above create and delete them and appoint their
  coordinators. Groups live in the `FoodDrives` module, next to areas.

### Areas and loans

- **D3: Every route has a home area,** worked out from the boundaries, again whenever routes or
  area boundaries are imported. When the file also names an area by its external code, the
  preview shows any that differ. A route whose area can't be worked out is seen only by food
  drive admins until that is fixed. Areas have our own key and an optional external code.
- **D4: A route can be lent to one group,** any in the food drive, by whoever runs the route's
  home region: its region coordinators and food drive admins. Several regions may lend to the
  same group. So region coordinators can pick from the names of every group. While it is lent:
  - the group's coordinators, and the region coordinators of either region, give it out, so a group
    without a coordinator works;
  - the home area's coordinators still see it, clearly marked as lent, but don't give it out;
  - late pickups on it still belong to the home area.
- **D5: A loan lasts until someone ends it** (the same people who may lend) or the group is
  deleted, also from year to year. It starts, moves or ends only while the route has no volunteer
  (`HasVolunteer`); last year's doesn't count. Lending comes before giving out routes, so a loan
  of a route someone has is a mistake.
- **D5a: Deleting a group asks whether to clear its routes' volunteers.** Clearing is the default:
  they aren't from the home area. The routes go back to their home areas either way.

### Volunteers and links

- **D6: One route, one volunteer,** who may share the link. A person with several routes gets a
  link for each. Name required; email optional, with a "copy link" button. A volunteer from
  outside the organization can be marked as external.
- **D7: A route that someone has is not given to someone else** until it is taken back
  (`HasVolunteer`), so two coordinators can't silently undo each other.
- **D8: Links end** when the route is taken back, the link is replaced, the route is removed, or
  Off-season starts. The previous volunteer is remembered, so the route is easily assigned again
  next year, with a new link. Text opt-in, when built, ends with the link.
- **D9: Coordinators have their own route pages,** signed in, at a different URL from the
  volunteer's: a list of the routes they may see, assigned or not, and each on a map.

### Imports

- **D10: The route's external id identifies it** (`ROUTEID` in today's file). Our own key is
  separate. Names are stored but needn't be unique. A file with the same id twice is refused.
- **D11: What the file's fields mean is data, not code:** which field is the id, the name, the
  area code, and which rows to take. The mapping is saved with the food drive, so a changed file
  needs no new code, and other organizations' vocabulary stays out of ours.
- **D12: A preview first:** new, changed and removed routes, those with a volunteer that would
  be removed, and those without a clear area. Nothing is saved until it is confirmed.
- **D13: The admin says whether the file is the whole set.** If so, routes missing from it are
  removed; if not, they stay. Removed routes keep their record, out of sight.
- **D14: Every import is kept as a version** of all the live routes. An admin can go back to a
  version, and forward again. Routes keep their volunteers and links if they are in both; a route
  that comes back has its loan but no volunteer. Old versions can be deleted, except the one in use.
- **D14a: No extra phase for route maintenance.** Volunteers can be given routes only from Upcoming
  on, so areas, routes and loans are settled in Off-season and the event is started after that.
  An import is still possible later; the preview then warns that volunteers may already have
  routes.
- **D15: Boundaries are stored as GeoJSON,** one value per route or area. The app finds the
  route or area around a point itself, without PostGIS.
- **D16: The real files never go in the repository.** Tests use invented ones.

### Order

- **D17:** regions, areas and groups; the import; the coordinators' list of routes with the map;
  giving out routes and the link; the volunteer's page (name and map). Then emailing links, cell
  numbers with opt-in, and finding a route by address, all before the app goes live.

## Not decided yet

- **Maps and address lookup.** To be settled before any map code; nothing above depends on it.
  - Showing the map: Google Maps, Mapbox, or MapLibre with a background map of our choice.
  - Looking up addresses: Google or Mapbox (work anywhere, forgive variations, can be called
    from the server), or the City of Calgary's open address list (421,093 rows with coordinates,
    many condo units included; free and private, but Calgary only and we match variations
    ourselves), or both.
  - A constraint: Google's terms want its address results shown only on a Google map. The city's
    list can be shown on any.
- **Missed food:** texting the volunteer first and offering the pickup to drivers after about 30
  minutes without an answer is the leading idea. It gets its own decision.
- **Drop-off locations** per region, shown on the route page.

## Consequences

- `access.qnt` gains groups, their coordinators, and `RegionHasGroups` (a region with groups
  can't be deleted).
- `Routes` must do its part when `FoodDrives` enters Off-season or deletes a group, through
  interfaces that `FoodDrives` declares (0024 D1).
- Area and region coordinators, and pages for them, can come after the import: until then a
  platform admin does everything, and adding coordinators later only adds roles.
