// -*- mode: Bluespec; -*-
/**
 * Access control for Food Drive HQ: who may do what, where.
 *
 * Sources: docs/decisions/0001 (roles, secret links, isolation), 0005 (access rules) and
 * 0010 (one area per driver record, links end at Off-season, coordinators carry over).
 * Phases (0004) are abstracted to two: in an event (Upcoming, Open or Closed) and
 * Off-season. Pickups themselves live in pickups.qnt; here an area's pickup list is just
 * "what a link or a coordinator can see". These rules cover the whole system, late pickups
 * and routes alike.
 *
 * Rules agreed with Dustin beyond 0005 and 0010:
 *   - region coordinators (and above) assign area coordinators; area coordinators can't
 *     (2026-12-13)
 *   - a region with live areas can't be deleted (2026-12-13)
 *   - the last platform admin can't be removed (nobody could fix that) (2026-12-13)
 *   - only platform admins create food drives (2026-12-18, decision 0017)
 *   - a food drive's slug, its name in the URL, is unique and never changes (2026-12-21,
 *     decision 0024)
 *   - removing a role never deletes a person: their only role can't be removed; removing the
 *     person is an operation of its own (2026-12-21, decision 0024)
 *   - whoever runs a food drive, region or area sees who has a role in it; platform admins
 *     see every food drive (2026-12-22, decision 0025)
 *   - a region can also have groups: they borrow routes from areas and may have
 *     coordinators, but have no boundary, drivers or late pickups (2026-12-22, decision 0026)
 * How someone proves they own an email (Google, Microsoft, emailed code) and sessions are
 * in signin.qnt (0017). Here a user IS their verified email, so signing in grants exactly
 * that email's assignments.
 *
 * Requests from outside (signed-in users, drivers on their links, signing in) always happen
 * and record an outcome, Ok or Refused(reason); a refused request changes nothing
 * (0013 D5, 0014). Steps the system triggers itself (Off-season by date) stay guarded.
 */
module access {
  type Option[a] = Some(a) | None

  // ------------------------------------------------------------------ identities

  type FoodDriveId = str
  type Slug = str        // names a food drive in the URL (0024 D4); the id stays its key
  type RegionId = str
  type AreaId = str
  type GroupId = str     // borrows routes; what it borrows is in routes.qnt (0026)
  type UserId = str      // the user's email: inviting someone creates their user (0005 D5)
  type DriverId = str
  type Token = int       // a secret link; issued from a counter, never reused

  // ------------------------------------------------------------------ roles and scopes

  // Scopes nest: Platform > FoodDrive > Region > Area or Group (0005 D1, 0026).
  type Scope =
    | Platform
    | FoodDriveScope(FoodDriveId)
    | RegionScope(RegionId)
    | AreaScope(AreaId)
    | GroupScope(GroupId)

  type Role =
    | PlatformAdmin       // scope Platform only; the only role that crosses food drives
    | FoodDriveAdmin            // scope FoodDriveScope
    | FoodDriveViewer           // scope FoodDriveScope; read-only stats; not part of the nesting chain
    | RegionCoordinator   // scope RegionScope
    | AreaCoordinator     // scope AreaScope; carries over between events (0010 D5)
    | GroupCoordinator    // scope GroupScope; optional, a group may have none (0026)
    | Staff               // scope FoodDriveScope; call centre; has an active flag (0005 D12)

  type Assignment = { user: UserId, role: Role, scope: Scope }

  // ------------------------------------------------------------------ structure

  // Regions and areas are finite slots so the model stays small.
  type Slot = NotCreated | Live | Deleted

  type Region = { status: Slot, foodDrive: FoodDriveId }  // a region never changes food drive
  type Area = { status: Slot, region: RegionId }    // an area can move region (0005 D3)
  type Group = { status: Slot, region: RegionId }   // a group stays in its region (0026)

  // A food drive is in an event (Upcoming, Open or Closed) or in Off-season (0004).
  type Phase = InEvent | OffSeason

  // ------------------------------------------------------------------ drivers

  // A driver record belongs to one area for good (0010 D1). It takes part in the current
  // event exactly when it has a link (D3). The link stays the same all event unless it is
  // replaced, the driver is deleted, or Off-season starts (D10).
  type Driver = {
    status: Slot,
    area: AreaId,
    link: Option[Token],     // the one live link; None when not taking part this event
    emailSent: bool,         // confirmation email sent for this event
    confirmed: bool,         // driver confirmed for this event, via their link
  }

  // ------------------------------------------------------------------ operations

  // Everything a signed-in user can attempt. The permission rule is one pure function,
  // allowed(state, user, op); refusal(state, user, op) adds the state rules and decides
  // the outcome of every request.
  type Op =
    // food drives (0017 D9): platform admins only; a new food drive starts in Off-season
    | CreateFoodDrive((FoodDriveId, Slug))
    // people
    | Assign(Assignment)                 // also how invites happen
    | Unassign(Assignment)               // never someone's only role (0024 D3)
    | RemoveUser((UserId, FoodDriveId))  // all their roles in the food drive (0024 D3)
    | SetStaffActive((UserId, FoodDriveId, bool))
    // structure
    | CreateRegion((RegionId, FoodDriveId))
    | DeleteRegion(RegionId)
    | CreateArea((AreaId, RegionId))
    | DeleteArea(AreaId)                 // also deletes the area's drivers (0010 D6)
    | MoveArea((AreaId, RegionId))
    | CreateGroup((GroupId, RegionId))   // (0026)
    | DeleteGroup(GroupId)               // the routes it borrowed go back: routes.qnt
    // drivers (all managed from the driver's area, 0010 D2)
    | AddDriver((DriverId, AreaId))      // a new record in the area, taking part
    | UseAgain(DriverId)                 // an area's driver takes part again, fresh link
    | DeleteDriver(DriverId)
    | ReplaceLink(DriverId)              // old link stops working; confirm again (0010 D10)
    | SendConfirmations(AreaId)          // batch: every driver in the area not yet sent
    | ResendConfirmation(DriverId)       // the same link again, e.g. a lost email
    // reading
    | ViewArea(AreaId)                   // its pickups and the driver confirmation report
    | ViewGroup(GroupId)                 // the routes it borrows (0026)
    | ViewStats(Scope)                   // a food drive's, region's or area's stats
    | UseCallCentre(FoodDriveId)
    | ViewFoodDrives                     // the platform's food drives (0025)
    | ViewPeople(Scope)                  // who has a role on that scope or inside it (0025)
    // events
    | StartEvent(FoodDriveId)                  // Off-season -> Upcoming
    | EnterOffSeason(FoodDriveId)              // by hand; ends the event, driver links end (0010 D4)

  // ------------------------------------------------------------------ outcomes (0013 D5, 0014)

  // Why a request was refused. Checked in this order: Forbidden, LastFoodDriveAdmin, NotFound,
  // then the rest, so someone outside their reach never learns whether a thing exists.
  type Reason =
    | Forbidden           // outside the actor's reach, or the actor holds no fitting role
    | NotFound            // the food drive, region, area, driver or staff role doesn't exist (any more)
    | LastPlatformAdmin   // removing the last platform admin
    | LastFoodDriveAdmin  // the last food drive admin removing their own role (0010 D8)
    | RegionHasAreas      // deleting a region that still has live areas
    | RegionHasGroups     // deleting a region that still has live groups (0026)
    | InOffSeason         // drivers can't take part in Off-season (0010 D4)
    | NotTakingPart       // the driver has no link this event
    | OtherFoodDrive      // the user is in another food drive, or the region is (0001)
    | LinkInvalid         // the token is nobody's current link (never issued, replaced, ended)
    | NotInvited          // signing in with an email that holds no assignment
    | EventAlreadyStarted // starting an event while one is running (Dustin, 2026-12-18)
    | NoEventRunning      // entering Off-season when already in it (Dustin, 2026-12-18)
    | LastRole            // removing someone's only role: remove the person instead (0024 D3)
    | SlugTaken           // creating a food drive with another one's slug (0024 D4)

  // Asking for what is already true (a repeat, a double-click) is Ok and changes nothing.
  type Result = Ok | Refused(Reason)


  // ------------------------------------------------------------------ state

  const FOOD_DRIVES: Set[FoodDriveId]
  const SLUGS: Set[Slug]
  const REGIONS: Set[RegionId]
  const AREAS: Set[AreaId]
  const GROUPS: Set[GroupId]
  const USERS: Set[UserId]
  const DRIVERS: Set[DriverId]
  const PLATFORM_ADMINS: Set[UserId]   // initial platform admins; at least one

  type State = {
    foodDrives: FoodDriveId -> Slot,   // never Deleted yet: closing a food drive is backlog
    slugs: FoodDriveId -> Slug,        // set when created; no operation changes it (0024 D4)
    assignments: Set[Assignment],
    inactiveStaff: Set[(UserId, FoodDriveId)],
    phases: FoodDriveId -> Phase,
    regions: RegionId -> Region,
    areas: AreaId -> Area,
    groups: GroupId -> Group,
    drivers: DriverId -> Driver,
    nextToken: Token,
  }

  var s: State

  // The outcome of the last request (Ok for steps the system triggers).
  var lastResult: Result

  // Ghost variables: observation only, they do not influence behaviour.
  // The last signed-in user's request (its outcome is lastResult), and facts about its
  // actor BEFORE it ran. None after any other step.
  type OpRecord = {
    actor: UserId,
    op: Op,
    actorRoles: Set[Role],
    actorFoodDrives: Set[FoodDriveId],  // food drives of the actor's non-platform assignments
    actorAreas: Set[AreaId],    // areas the actor coordinates directly
    actorRegions: Set[RegionId],// regions the actor coordinates directly
    targetFoodDrives: Set[FoodDriveId], // food drives the operation reads or changes
    actorGroups: Set[GroupId],  // groups the actor coordinates directly
    opAreas: Set[AreaId],       // the area(s) the operation is about, if any
    opGroups: Set[GroupId],     // the group the operation is about, if any
    opRegions: Set[RegionId],   // the region(s) the operation is about, if any
    changed: bool,              // did the operation change the state?
    linksEnded: bool,           // did it revoke or replace some link?
    rolesEnded: Set[Assignment],// the assignments it removed
  }
  var lastOp: Option[OpRecord]
  var revokedTokens: Set[Token]   // every link that was ever revoked or replaced
  var confirmedVia: Set[(DriverId, Token)]  // each confirmation, with the link it came through
  var lastAction: str
  // Who made the last request without being signed in: a secret link, or an email signing in.
  type Caller = Link(Token) | Email(UserId) | NoCaller
  var lastCaller: Caller

  // ------------------------------------------------------------------ functional layer

  pure val NO_FOOD_DRIVE: FoodDriveId = ""
  pure val NO_SLUG: Slug = ""
  pure val NO_REGION: RegionId = ""
  pure val NO_AREA: AreaId = ""

  pure def isSome(o: Option[a]): bool = match o { | Some(_) => true | None => false }

  pure def foodDriveLive(st: State, o: FoodDriveId): bool =
    st.foodDrives.keys().contains(o) and st.foodDrives.get(o) == Live
  pure def regionLive(st: State, r: RegionId): bool = st.regions.get(r).status == Live
  pure def areaLive(st: State, a: AreaId): bool = st.areas.get(a).status == Live

  pure def groupLive(st: State, g: GroupId): bool = st.groups.get(g).status == Live

  pure def regionFoodDrive(st: State, r: RegionId): FoodDriveId =
    if (st.regions.keys().contains(r)) st.regions.get(r).foodDrive else NO_FOOD_DRIVE
  pure def areaRegion(st: State, a: AreaId): RegionId =
    if (st.areas.keys().contains(a)) st.areas.get(a).region else NO_REGION
  pure def groupRegion(st: State, g: GroupId): RegionId =
    if (st.groups.keys().contains(g)) st.groups.get(g).region else NO_REGION
  pure def groupFoodDrive(st: State, g: GroupId): FoodDriveId = regionFoodDrive(st, groupRegion(st, g))
  pure def areaFoodDrive(st: State, a: AreaId): FoodDriveId = regionFoodDrive(st, areaRegion(st, a))
  pure def driverFoodDrive(st: State, id: DriverId): FoodDriveId = areaFoodDrive(st, st.drivers.get(id).area)

  pure def inEvent(st: State, o: FoodDriveId): bool = st.phases.get(o) == InEvent

  pure def scopeFoodDrive(st: State, sc: Scope): FoodDriveId = match sc {
    | Platform => NO_FOOD_DRIVE
    | FoodDriveScope(o) => o
    | RegionScope(r) => regionFoodDrive(st, r)
    | AreaScope(a) => areaFoodDrive(st, a)
    | GroupScope(g) => groupFoodDrive(st, g)
  }

  pure def scopeLive(st: State, sc: Scope): bool = match sc {
    | Platform => true
    | FoodDriveScope(o) => foodDriveLive(st, o)
    | RegionScope(r) => regionLive(st, r)
    | AreaScope(a) => areaLive(st, a)
    | GroupScope(g) => groupLive(st, g)
  }

  // 0005 D1: does `outer` contain `target`? Platform > FoodDrive > Region > Area or Group.
  pure def covers(st: State, outer: Scope, target: Scope): bool = match outer {
    | Platform => true
    | FoodDriveScope(o) => scopeFoodDrive(st, target) == o
    | RegionScope(r) => match target {
        | RegionScope(r2) => r2 == r
        | AreaScope(a) => areaRegion(st, a) == r
        | GroupScope(g) => groupRegion(st, g) == r
        | _ => false
      }
    | AreaScope(a) => target == AreaScope(a)
    | GroupScope(g) => target == GroupScope(g)
  }

  // The administrative chain. FoodDriveViewer and Staff are other kinds of access (0005 D1).
  pure def isChain(role: Role): bool =
    Set(PlatformAdmin, FoodDriveAdmin, RegionCoordinator, AreaCoordinator, GroupCoordinator).contains(role)

  // u administers `target`: some chain role of theirs sits on a scope containing it.
  pure def governs(st: State, u: UserId, target: Scope): bool =
    st.assignments.exists(x => x.user == u and isChain(x.role) and covers(st, x.scope, target))

  pure def hasRoleOn(st: State, u: UserId, role: Role, sc: Scope): bool =
    st.assignments.contains({ user: u, role: role, scope: sc })

  pure def rolesOf(st: State, u: UserId): Set[Role] =
    st.assignments.filter(x => x.user == u).map(x => x.role)

  pure def userFoodDrives(st: State, u: UserId): Set[FoodDriveId] =
    st.assignments.filter(x => x.user == u and x.role != PlatformAdmin)
                  .map(x => scopeFoodDrive(st, x.scope))

  pure def coordAreas(st: State, u: UserId): Set[AreaId] =
    st.assignments.fold(Set(), (acc, x) =>
      if (x.user == u) match x.scope { | AreaScope(a) => acc.union(Set(a)) | _ => acc }
      else acc)

  pure def coordGroups(st: State, u: UserId): Set[GroupId] =
    st.assignments.fold(Set(), (acc, x) =>
      if (x.user == u) match x.scope { | GroupScope(g) => acc.union(Set(g)) | _ => acc }
      else acc)

  pure def coordRegions(st: State, u: UserId): Set[RegionId] =
    st.assignments.fold(Set(), (acc, x) =>
      if (x.user == u) match x.scope { | RegionScope(r) => acc.union(Set(r)) | _ => acc }
      else acc)

  pure def staffActive(st: State, u: UserId, o: FoodDriveId): bool =
    hasRoleOn(st, u, Staff, FoodDriveScope(o)) and not(st.inactiveStaff.contains((u, o)))

  // A role only fits one kind of scope.
  pure def wellFormed(x: Assignment): bool = match x.scope {
    | Platform => x.role == PlatformAdmin
    | FoodDriveScope(_) => Set(FoodDriveAdmin, FoodDriveViewer, Staff).contains(x.role)
    | RegionScope(_) => x.role == RegionCoordinator
    | AreaScope(_) => x.role == AreaCoordinator
    | GroupScope(_) => x.role == GroupCoordinator
  }

  pure def parentScope(st: State, sc: Scope): Scope = match sc {
    | RegionScope(r) => FoodDriveScope(regionFoodDrive(st, r))
    | AreaScope(a) => RegionScope(areaRegion(st, a))
    | GroupScope(g) => RegionScope(groupRegion(st, g))
    | _ => sc
  }

  // Where you must govern to grant or remove an assignment (0005 D3): coordinators are
  // appointed from one level up; food-drive-level roles by a food drive admin;
  // platform admins by a platform admin.
  pure def requiredScope(st: State, x: Assignment): Scope =
    if (Set(RegionCoordinator, AreaCoordinator, GroupCoordinator).contains(x.role)) parentScope(st, x.scope)
    else x.scope

  // Someone's roles in one food drive. Never their platform admin role.
  pure def rolesIn(st: State, u: UserId, o: FoodDriveId): Set[Assignment] =
    st.assignments.filter(x => x.user == u and x.role != PlatformAdmin and scopeFoodDrive(st, x.scope) == o)

  pure def platformAdmins(st: State): Set[UserId] =
    st.assignments.filter(x => x.role == PlatformAdmin).map(x => x.user)

  pure def foodDriveAdmins(st: State, o: FoodDriveId): Set[UserId] =
    st.assignments.filter(x => x.role == FoodDriveAdmin and x.scope == FoodDriveScope(o)).map(x => x.user)

  // 0010 D8: the last food drive admin removing their own role. A platform admin may.
  pure def selfLockout(st: State, u: UserId, x: Assignment): bool = and {
    x.role == FoodDriveAdmin,
    x.user == u,
    not(hasRoleOn(st, u, PlatformAdmin, Platform)),
    foodDriveAdmins(st, scopeFoodDrive(st, x.scope)) == Set(u),
  }

  // --- drivers

  pure val EMPTY_DRIVER: Driver = {
    status: NotCreated, area: NO_AREA, link: None, emailSent: false, confirmed: false,
  }

  // No longer taking part this event: the link dies and confirmation starts over.
  pure def endParticipation(d: Driver): Driver =
    { ...d, link: None, emailSent: false, confirmed: false }

  // Give a driver a fresh link (keeps whatever else they have).
  pure def issueLink(st: State, id: DriverId): State =
    { ...st, drivers: st.drivers.set(id, { ...st.drivers.get(id), link: Some(st.nextToken) }),
             nextToken: st.nextToken + 1 }

  pure def driverArea(st: State, id: DriverId): AreaId = st.drivers.get(id).area

  pure def liveLinks(st: State): Set[Token] =
    st.drivers.keys().fold(Set(), (acc, id) =>
      match st.drivers.get(id).link { | Some(t) => acc.union(Set(t)) | None => acc })

  // What a secret link shows: the area of the driver it currently belongs to, or nothing.
  pure def linkView(st: State, t: Token): Set[AreaId] =
    st.drivers.keys().fold(Set(), (acc, id) => {
      val d = st.drivers.get(id)
      if (d.link == Some(t)) acc.union(Set(d.area)) else acc
    })

  // --- operations: requests the app cannot express. The app generates IDs (0013 D4), so
  // "create with an ID in use" can't be sent; its command types fit each role to its kind
  // of scope, and stats exist only per food drive, region or area. These are left out of
  // the spec (decision 0014), not refused.

  pure def expressible(st: State, op: Op): bool = match op {
    | CreateFoodDrive(x) => st.foodDrives.get(x._1) == NotCreated
    | Assign(x) => wellFormed(x)
    | Unassign(x) => wellFormed(x)
    | CreateRegion(x) => st.regions.get(x._1).status == NotCreated
    | CreateArea(x) => st.areas.get(x._1).status == NotCreated
    | CreateGroup(x) => st.groups.get(x._1).status == NotCreated
    | AddDriver(x) => st.drivers.get(x._1).status == NotCreated
    | ViewStats(sc) => sc != Platform
    | ViewPeople(sc) => sc != Platform
    | _ => true
  }

  // --- operations: the state rules (who is asking does not matter here). None means the
  // request goes ahead; for a repeat that changes nothing.

  pure def liveDriver(st: State, id: DriverId): Option[Reason] =
    if (st.drivers.get(id).status == Live) None else Some(NotFound)

  pure def driverWithLink(st: State, id: DriverId): Option[Reason] =
    if (st.drivers.get(id).status != Live) Some(NotFound)
    else if (not(isSome(st.drivers.get(id).link))) Some(NotTakingPart)
    else None

  pure def liveArea(st: State, a: AreaId): Option[Reason] =
    if (areaLive(st, a)) None else Some(NotFound)

  pure def liveFoodDrive(st: State, o: FoodDriveId): Option[Reason] =
    if (foodDriveLive(st, o)) None else Some(NotFound)

  pure def stateRefusal(st: State, op: Op): Option[Reason] = match op {
    | CreateFoodDrive(x) =>
        if (st.foodDrives.keys().exists(o => foodDriveLive(st, o) and st.slugs.get(o) == x._2)) Some(SlugTaken)
        else None
    | Assign(x) =>
        if (not(scopeLive(st, x.scope))) Some(NotFound)
        // a user works within one food drive (0001)
        else if (x.role != PlatformAdmin and
                 userFoodDrives(st, x.user).exists(o => o != scopeFoodDrive(st, x.scope))) Some(OtherFoodDrive)
        else None
    | Unassign(x) =>
        if (x.role == PlatformAdmin and st.assignments.contains(x) and platformAdmins(st).size() == 1)
          Some(LastPlatformAdmin)
        // 0024 D3: a platform admin stays a user without food drive roles; anyone else doesn't
        else if (x.role != PlatformAdmin and st.assignments.filter(y => y.user == x.user) == Set(x))
          Some(LastRole)
        else None
    | RemoveUser(x) => liveFoodDrive(st, x._2)         // no role there: a repeat
    | SetStaffActive(x) => if (hasRoleOn(st, x._1, Staff, FoodDriveScope(x._2))) None else Some(NotFound)
    | CreateRegion(x) => liveFoodDrive(st, x._2)
    | DeleteRegion(r) =>
        if (not(regionLive(st, r))) Some(NotFound)
        else if (AREAS.exists(a => areaLive(st, a) and areaRegion(st, a) == r)) Some(RegionHasAreas)
        else if (GROUPS.exists(g => groupLive(st, g) and groupRegion(st, g) == r)) Some(RegionHasGroups)
        else None
    | CreateArea(x) => if (regionLive(st, x._2)) None else Some(NotFound)
    | DeleteArea(a) => liveArea(st, a)
    | CreateGroup(x) => if (regionLive(st, x._2)) None else Some(NotFound)
    | DeleteGroup(g) => if (groupLive(st, g)) None else Some(NotFound)
    | ViewGroup(g) => if (groupLive(st, g)) None else Some(NotFound)
    | MoveArea(x) =>
        if (not(areaLive(st, x._1) and regionLive(st, x._2))) Some(NotFound)
        else if (regionFoodDrive(st, x._2) != areaFoodDrive(st, x._1)) Some(OtherFoodDrive)
        else None
    // No driver takes part in Off-season (0010 D4).
    | AddDriver(x) =>
        if (not(areaLive(st, x._2))) Some(NotFound)
        else if (not(inEvent(st, areaFoodDrive(st, x._2)))) Some(InOffSeason)
        else None
    | UseAgain(id) =>
        if (st.drivers.get(id).status != Live) Some(NotFound)
        else if (isSome(st.drivers.get(id).link)) None    // already taking part: a repeat
        else if (not(inEvent(st, driverFoodDrive(st, id)))) Some(InOffSeason)
        else None
    | DeleteDriver(id) => liveDriver(st, id)
    | ReplaceLink(id) => driverWithLink(st, id)
    | SendConfirmations(a) => liveArea(st, a)          // nobody left to send to: a repeat
    | ResendConfirmation(id) => driverWithLink(st, id)
    | ViewArea(a) => liveArea(st, a)
    | ViewStats(sc) => if (scopeLive(st, sc)) None else Some(NotFound)
    | UseCallCentre(o) => liveFoodDrive(st, o)
    | ViewFoodDrives => None
    | ViewPeople(sc) => if (scopeLive(st, sc)) None else Some(NotFound)
    // An event starts once, from Off-season (Off-season -> Upcoming); not a repeat.
    | StartEvent(o) =>
        if (not(foodDriveLive(st, o))) Some(NotFound)
        else if (inEvent(st, o)) Some(EventAlreadyStarted) else None
    | EnterOffSeason(o) =>
        if (not(foodDriveLive(st, o))) Some(NotFound)
        else if (inEvent(st, o)) None else Some(NoEventRunning)
  }

  // --- operations: the permission rule (0005 D1-D4, 0010)

  pure def allowed(st: State, u: UserId, op: Op): bool = match op {
    | CreateFoodDrive(_) => governs(st, u, Platform)
    | Assign(x) => governs(st, u, requiredScope(st, x))
    | Unassign(x) => governs(st, u, requiredScope(st, x))
    // 0024 D3: whoever could remove each of the person's roles there, one by one
    | RemoveUser(x) => or {
        governs(st, u, FoodDriveScope(x._2)),
        rolesIn(st, x._1, x._2) != Set() and
          rolesIn(st, x._1, x._2).forall(y => governs(st, u, requiredScope(st, y))),
      }
    | SetStaffActive(x) => governs(st, u, FoodDriveScope(x._2))
    | CreateRegion(x) => governs(st, u, FoodDriveScope(x._2))
    | DeleteRegion(r) => governs(st, u, FoodDriveScope(regionFoodDrive(st, r)))
    | CreateArea(x) => governs(st, u, RegionScope(x._2))
    | DeleteArea(a) => governs(st, u, RegionScope(areaRegion(st, a)))
    // 0026: like areas, groups are made and removed from their region
    | CreateGroup(x) => governs(st, u, RegionScope(x._2))
    | DeleteGroup(g) => governs(st, u, RegionScope(groupRegion(st, g)))
    | ViewGroup(g) => governs(st, u, GroupScope(g))
    // both the region it leaves and the region it joins
    | MoveArea(x) =>
        governs(st, u, RegionScope(areaRegion(st, x._1))) and governs(st, u, RegionScope(x._2))
    | AddDriver(x) => governs(st, u, AreaScope(x._2))
    | UseAgain(id) => governs(st, u, AreaScope(driverArea(st, id)))
    | DeleteDriver(id) => governs(st, u, AreaScope(driverArea(st, id)))
    | ReplaceLink(id) => governs(st, u, AreaScope(driverArea(st, id)))
    | SendConfirmations(a) => governs(st, u, AreaScope(a))
    | ResendConfirmation(id) => governs(st, u, AreaScope(driverArea(st, id)))
    | ViewArea(a) => governs(st, u, AreaScope(a))
    // 0010 D7: stats at any level you govern; viewers see every level of their food drive
    | ViewStats(sc) =>
        governs(st, u, sc) or hasRoleOn(st, u, FoodDriveViewer, FoodDriveScope(scopeFoodDrive(st, sc)))
    | UseCallCentre(o) => governs(st, u, FoodDriveScope(o)) or staffActive(st, u, o)
    | ViewFoodDrives => governs(st, u, Platform)
    // 0025: people at any level you govern; viewers and staff see nobody
    | ViewPeople(sc) => governs(st, u, sc)
    | StartEvent(o) => governs(st, u, FoodDriveScope(o))
    | EnterOffSeason(o) => governs(st, u, FoodDriveScope(o))
  }

  // The outcome of a signed-in user's request: permission first, then the last-admin
  // rule, then the state rules.
  pure def refusal(st: State, u: UserId, op: Op): Option[Reason] =
    if (not(allowed(st, u, op))) Some(Forbidden)
    else match op {
      | Unassign(x) => if (selfLockout(st, u, x)) Some(LastFoodDriveAdmin) else stateRefusal(st, op)
      | RemoveUser(x) =>
          if (rolesIn(st, x._1, x._2).exists(y => selfLockout(st, u, y))) Some(LastFoodDriveAdmin)
          else stateRefusal(st, op)
      | _ => stateRefusal(st, op)
    }

  pure def outcome(r: Option[Reason]): Result = match r { | Some(x) => Refused(x) | None => Ok }

  // --- operations: effects (only for requests that go ahead; repeats change nothing)

  pure def deleteArea(st: State, a: AreaId): State = { ...st,
    areas: st.areas.set(a, { ...st.areas.get(a), status: Deleted }),
    assignments: st.assignments.filter(x => x.scope != AreaScope(a)),
    drivers: st.drivers.keys().mapBy(id => {
      val d = st.drivers.get(id)
      if (d.status == Live and d.area == a) { ...endParticipation(d), status: Deleted } else d
    }),
  }

  // 0010 D4: Off-season ends every driver's participation in the food drive.
  pure def enterOffSeason(st: State, o: FoodDriveId): State = { ...st,
    phases: st.phases.set(o, OffSeason),
    drivers: st.drivers.keys().mapBy(id => {
      val d = st.drivers.get(id)
      if (d.status == Live and areaFoodDrive(st, d.area) == o) endParticipation(d) else d
    }),
  }

  pure def apply(st: State, op: Op): State = match op {
    // phases start as Off-season (init), so a new food drive has no event yet (0004)
    | CreateFoodDrive(x) => { ...st,
        foodDrives: st.foodDrives.set(x._1, Live), slugs: st.slugs.set(x._1, x._2) }
    | Assign(x) => { ...st, assignments: st.assignments.union(Set(x)) }
    | Unassign(x) => { ...st,
        assignments: st.assignments.exclude(Set(x)),
        inactiveStaff: if (x.role == Staff) st.inactiveStaff.exclude(Set((x.user, scopeFoodDrive(st, x.scope))))
                       else st.inactiveStaff,
      }
    | RemoveUser(x) => { ...st,
        assignments: st.assignments.exclude(rolesIn(st, x._1, x._2)),
        inactiveStaff: st.inactiveStaff.exclude(Set(x)),
      }
    | SetStaffActive(x) => { ...st,
        inactiveStaff: if (x._3) st.inactiveStaff.exclude(Set((x._1, x._2)))
                       else st.inactiveStaff.union(Set((x._1, x._2))),
      }
    | CreateRegion(x) => { ...st, regions: st.regions.set(x._1, { status: Live, foodDrive: x._2 }) }
    | DeleteRegion(r) => { ...st,
        regions: st.regions.set(r, { ...st.regions.get(r), status: Deleted }),
        assignments: st.assignments.filter(x => x.scope != RegionScope(r)),
      }
    | CreateArea(x) => { ...st, areas: st.areas.set(x._1, { status: Live, region: x._2 }) }
    | DeleteArea(a) => deleteArea(st, a)
    | CreateGroup(x) => { ...st, groups: st.groups.set(x._1, { status: Live, region: x._2 }) }
    | DeleteGroup(g) => { ...st,
        groups: st.groups.set(g, { ...st.groups.get(g), status: Deleted }),
        assignments: st.assignments.filter(x => x.scope != GroupScope(g)),
      }
    | ViewGroup(_) => st
    | MoveArea(x) => { ...st, areas: st.areas.set(x._1, { ...st.areas.get(x._1), region: x._2 }) }
    | AddDriver(x) =>
        issueLink({ ...st, drivers: st.drivers.set(x._1, { ...EMPTY_DRIVER, status: Live, area: x._2 }) },
                  x._1)
    | UseAgain(id) => if (isSome(st.drivers.get(id).link)) st else issueLink(st, id)
    | DeleteDriver(id) => { ...st, drivers: st.drivers.set(id,
        { ...endParticipation(st.drivers.get(id)), status: Deleted }) }
    // 0010 D10: whoever had the old link may have confirmed, so the driver confirms again
    | ReplaceLink(id) =>
        issueLink({ ...st, drivers: st.drivers.set(id, endParticipation(st.drivers.get(id))) }, id)
    | SendConfirmations(a) => { ...st,
        drivers: st.drivers.keys().mapBy(id => {
          val d = st.drivers.get(id)
          if (d.area == a and isSome(d.link)) { ...d, emailSent: true } else d
        }),
      }
    // 0010 D9: sending (again) never changes confirmation
    | ResendConfirmation(id) =>
        { ...st, drivers: st.drivers.set(id, { ...st.drivers.get(id), emailSent: true }) }
    | ViewArea(_) => st
    | ViewStats(_) => st
    | UseCallCentre(_) => st
    | ViewFoodDrives => st
    | ViewPeople(_) => st
    // 0010 D5: a new event changes no assignment and no driver
    | StartEvent(o) => { ...st, phases: st.phases.set(o, InEvent) }
    | EnterOffSeason(o) => enterOffSeason(st, o)
  }

  // --- facts recorded in the ghost variable

  pure def targetFoodDrives(st: State, op: Op): Set[FoodDriveId] = match op {
    | CreateFoodDrive(x) => Set(x._1)
    | Assign(x) => Set(scopeFoodDrive(st, x.scope)).exclude(Set(NO_FOOD_DRIVE))
    | Unassign(x) => Set(scopeFoodDrive(st, x.scope)).exclude(Set(NO_FOOD_DRIVE))
    | RemoveUser(x) => Set(x._2)
    | SetStaffActive(x) => Set(x._2)
    | CreateRegion(x) => Set(x._2)
    | DeleteRegion(r) => Set(regionFoodDrive(st, r))
    | CreateArea(x) => Set(regionFoodDrive(st, x._2))
    | DeleteArea(a) => Set(areaFoodDrive(st, a))
    | CreateGroup(x) => Set(regionFoodDrive(st, x._2))
    | DeleteGroup(g) => Set(groupFoodDrive(st, g))
    | ViewGroup(g) => Set(groupFoodDrive(st, g))
    | MoveArea(x) => Set(areaFoodDrive(st, x._1), regionFoodDrive(st, x._2))
    | AddDriver(x) => Set(areaFoodDrive(st, x._2))
    | UseAgain(id) => Set(driverFoodDrive(st, id))
    | DeleteDriver(id) => Set(driverFoodDrive(st, id))
    | ReplaceLink(id) => Set(driverFoodDrive(st, id))
    | SendConfirmations(a) => Set(areaFoodDrive(st, a))
    | ResendConfirmation(id) => Set(driverFoodDrive(st, id))
    | ViewArea(a) => Set(areaFoodDrive(st, a))
    | ViewStats(sc) => Set(scopeFoodDrive(st, sc))
    | UseCallCentre(o) => Set(o)
    | ViewFoodDrives => st.foodDrives.keys().filter(o => foodDriveLive(st, o))
    | ViewPeople(sc) => Set(scopeFoodDrive(st, sc))
    | StartEvent(o) => Set(o)
    | EnterOffSeason(o) => Set(o)
  }

  // The area an operation is about: the driver's area for driver operations.
  pure def opAreas(st: State, op: Op): Set[AreaId] = match op {
    | Assign(x) => match x.scope { | AreaScope(a) => Set(a) | _ => Set() }
    | Unassign(x) => match x.scope { | AreaScope(a) => Set(a) | _ => Set() }
    | DeleteArea(a) => Set(a)
    | MoveArea(x) => Set(x._1)
    | AddDriver(x) => Set(x._2)
    | UseAgain(id) => Set(driverArea(st, id))
    | DeleteDriver(id) => Set(driverArea(st, id))
    | ReplaceLink(id) => Set(driverArea(st, id))
    | SendConfirmations(a) => Set(a)
    | ResendConfirmation(id) => Set(driverArea(st, id))
    | ViewArea(a) => Set(a)
    | ViewStats(sc) => match sc { | AreaScope(a) => Set(a) | _ => Set() }
    | ViewPeople(sc) => match sc { | AreaScope(a) => Set(a) | _ => Set() }
    | _ => Set()
  }

  // The group an operation is about.
  pure def opGroups(op: Op): Set[GroupId] = {
    pure def named(sc: Scope): Set[GroupId] = match sc { | GroupScope(g) => Set(g) | _ => Set() }
    match op {
      | Assign(x) => named(x.scope)
      | Unassign(x) => named(x.scope)
      | DeleteGroup(g) => Set(g)
      | ViewGroup(g) => Set(g)
      | ViewStats(sc) => named(sc)
      | ViewPeople(sc) => named(sc)
      | _ => Set()
    }
  }

  // The regions an operation is about: those of its areas and groups, plus any named directly.
  pure def opRegions(st: State, op: Op): Set[RegionId] = {
    val named = match op {
      | CreateArea(x) => Set(x._2)
      | CreateGroup(x) => Set(x._2)
      | MoveArea(x) => Set(x._2)
      | ViewStats(sc) => match sc { | RegionScope(r) => Set(r) | _ => Set() }
      | ViewPeople(sc) => match sc { | RegionScope(r) => Set(r) | _ => Set() }
      | _ => Set()
    }
    named.union(opAreas(st, op).map(a => areaRegion(st, a)))
         .union(opGroups(op).map(g => groupRegion(st, g)))
  }

  pure def opName(op: Op): str = match op {
    | CreateFoodDrive(_) => "CreateFoodDrive"
    | Assign(_) => "Assign" | Unassign(_) => "Unassign" | SetStaffActive(_) => "SetStaffActive"
    | RemoveUser(_) => "RemoveUser"
    | CreateRegion(_) => "CreateRegion" | DeleteRegion(_) => "DeleteRegion"
    | CreateArea(_) => "CreateArea" | DeleteArea(_) => "DeleteArea" | MoveArea(_) => "MoveArea"
    | CreateGroup(_) => "CreateGroup" | DeleteGroup(_) => "DeleteGroup" | ViewGroup(_) => "ViewGroup"
    | AddDriver(_) => "AddDriver" | UseAgain(_) => "UseAgain"
    | DeleteDriver(_) => "DeleteDriver" | ReplaceLink(_) => "ReplaceLink"
    | SendConfirmations(_) => "SendConfirmations" | ResendConfirmation(_) => "ResendConfirmation"
    | ViewArea(_) => "ViewArea" | ViewStats(_) => "ViewStats" | UseCallCentre(_) => "UseCallCentre"
    | ViewFoodDrives => "ViewFoodDrives" | ViewPeople(_) => "ViewPeople"
    | StartEvent(_) => "StartEvent" | EnterOffSeason(_) => "EnterOffSeason"
  }

  // ------------------------------------------------------------------ state machine

  // No food drive exists yet; each starts in Off-season when created (0004).
  action init = all {
    s' = {
      foodDrives: FOOD_DRIVES.mapBy(_ => NotCreated),
      slugs: FOOD_DRIVES.mapBy(_ => NO_SLUG),
      assignments: PLATFORM_ADMINS.map(u => { user: u, role: PlatformAdmin, scope: Platform }),
      inactiveStaff: Set(),
      phases: FOOD_DRIVES.mapBy(_ => OffSeason),
      regions: REGIONS.mapBy(_ => { status: NotCreated, foodDrive: NO_FOOD_DRIVE }),
      areas: AREAS.mapBy(_ => { status: NotCreated, region: NO_REGION }),
      groups: GROUPS.mapBy(_ => { status: NotCreated, region: NO_REGION }),
      drivers: DRIVERS.mapBy(_ => EMPTY_DRIVER),
      nextToken: 0,
    },
    lastResult' = Ok,
    lastOp' = None,
    revokedTokens' = Set(),
    confirmedVia' = Set(),
    lastAction' = "init",
    lastCaller' = NoCaller,
  }

  // A signed-in user asks for an operation. It always happens; a refusal changes nothing.
  action act(u: UserId, op: Op): bool = {
    val result = outcome(refusal(s, u, op))
    val after = if (result == Ok) apply(s, op) else s
    all {
      expressible(s, op),
      s' = after,
      lastResult' = result,
      lastOp' = Some({
        actor: u, op: op,
        actorRoles: rolesOf(s, u), actorFoodDrives: userFoodDrives(s, u),
        actorAreas: coordAreas(s, u), actorRegions: coordRegions(s, u),
        actorGroups: coordGroups(s, u), opGroups: opGroups(op),
        targetFoodDrives: targetFoodDrives(s, op), opAreas: opAreas(s, op), opRegions: opRegions(s, op),
        changed: after != s,
        linksEnded: liveLinks(s).exclude(liveLinks(after)) != Set(),
        rolesEnded: s.assignments.exclude(after.assignments),
      }),
      revokedTokens' = revokedTokens.union(liveLinks(s).exclude(liveLinks(after))),
      confirmedVia' = confirmedVia,
      lastAction' = opName(op),
      lastCaller' = NoCaller,
    }
  }

  // The live driver whose current link is t (at most one, by linksUnique).
  pure def linkHolders(st: State, t: Token): Set[DriverId] =
    st.drivers.keys().filter(id => st.drivers.get(id).status == Live and st.drivers.get(id).link == Some(t))

  pure def linkResult(st: State, t: Token): Result =
    if (linkHolders(st, t) == Set()) Refused(LinkInvalid) else Ok

  // A request on a secret link, which changes nothing but the outcome. No sign-in.
  action linkRequest(t: Token, st2: State, name: str): bool = all {
    s' = st2,
    lastResult' = linkResult(s, t),
    lastOp' = None,
    revokedTokens' = revokedTokens,
    confirmedVia' = confirmedVia.union(
      if (st2 != s) linkHolders(s, t).map(id => (id, t)) else Set()),
    lastAction' = name,
    lastCaller' = Link(t),
  }

  // A driver confirms for this event through their secret link. The request carries only
  // the token; any token can be tried, including old ones. Confirming again is Ok and
  // changes nothing (0010 D9).
  action driverConfirms(t: Token): bool = {
    val holders = linkHolders(s, t)
    linkRequest(t, { ...s, drivers: s.drivers.keys().mapBy(id =>
      if (holders.contains(id)) { ...s.drivers.get(id), confirmed: true } else s.drivers.get(id)) },
      "driverConfirms")
  }

  // A driver opens their secret link: Ok shows their area's page; anything else is refused.
  action openLink(t: Token): bool = linkRequest(t, s, "openLink")

  // Someone signs in with a verified email. Invite-only: the email must hold an assignment.
  // Signing in changes no state: every request is checked against the assignments as they
  // are at that moment, so a removed role stops working at once.
  action signIn(u: UserId): bool = all {
    s' = s,
    lastResult' = if (s.assignments.exists(x => x.user == u)) Ok else Refused(NotInvited),
    lastOp' = None,
    revokedTokens' = revokedTokens,
    confirmedVia' = confirmedVia,
    lastAction' = "signIn",
    lastCaller' = Email(u),
  }

  // The food drive's optional "Off-season at" date arrives (0004): the same effect as an
  // admin entering Off-season by hand, with nobody signed in. A system step: still guarded.
  action offSeasonByDate(o: FoodDriveId): bool = {
    val after = enterOffSeason(s, o)
    all {
      inEvent(s, o),
      s' = after,
      lastResult' = Ok,
      lastOp' = None,
      revokedTokens' = revokedTokens.union(liveLinks(s).exclude(liveLinks(after))),
      confirmedVia' = confirmedVia,
      lastAction' = "offSeasonByDate",
      lastCaller' = NoCaller,
    }
  }

  val ALL_ASSIGNMENTS: Set[Assignment] =
    USERS.map(u => { user: u, role: PlatformAdmin, scope: Platform })
      .union(tuples(USERS, Set(FoodDriveAdmin, FoodDriveViewer, Staff), FOOD_DRIVES)
               .map(p => { user: p._1, role: p._2, scope: FoodDriveScope(p._3) }))
      .union(tuples(USERS, REGIONS).map(p => { user: p._1, role: RegionCoordinator, scope: RegionScope(p._2) }))
      .union(tuples(USERS, AREAS).map(p => { user: p._1, role: AreaCoordinator, scope: AreaScope(p._2) }))
      .union(tuples(USERS, GROUPS).map(p => { user: p._1, role: GroupCoordinator, scope: GroupScope(p._2) }))

  // What stats and people can be asked for: anything but the platform.
  val VIEW_SCOPES: Set[Scope] =
    FOOD_DRIVES.map(o => FoodDriveScope(o)).union(REGIONS.map(r => RegionScope(r))).union(AREAS.map(a => AreaScope(a)))
      .union(GROUPS.map(g => GroupScope(g)))

  // Each branch draws only the choices it needs: the simulator searches the choices of a
  // disabled step, so shared choices across all branches make every step very slow.
  // The actor is any user, including one who holds no assignment (never invited, or their
  // roles were removed while signed in).
  def actors: Set[UserId] = USERS

  // Simulation only (decision 0014). Random requests are mostly refused, so on their own
  // they rarely build up the state that deeper successes need. With ahead = true a branch
  // only takes choices whose request goes ahead (the simulator searches for them).
  action request(u: UserId, op: Op, ahead: bool): bool = all {
    ahead implies refusal(s, u, op) == None,
    act(u, op),
  }

  action requests(ahead: bool): bool = any {
    { nondet u = actors.oneOf()  nondet o = FOOD_DRIVES.oneOf()  nondet g = SLUGS.oneOf()
      request(u, CreateFoodDrive((o, g)), ahead) },
    { nondet u = actors.oneOf()  nondet x = ALL_ASSIGNMENTS.oneOf()  request(u, Assign(x), ahead) },
    { nondet u = actors.oneOf()  nondet x = s.assignments.oneOf()  request(u, Unassign(x), ahead) },
    { nondet u = actors.oneOf()  nondet u2 = USERS.oneOf()  nondet o = FOOD_DRIVES.oneOf()
      request(u, RemoveUser((u2, o)), ahead) },
    { nondet u = actors.oneOf()  nondet u2 = USERS.oneOf()  nondet o = FOOD_DRIVES.oneOf()
      nondet b = Set(true, false).oneOf()
      request(u, SetStaffActive((u2, o, b)), ahead) },
    { nondet u = actors.oneOf()  nondet r = REGIONS.oneOf()  nondet o = FOOD_DRIVES.oneOf()
      request(u, CreateRegion((r, o)), ahead) },
    { nondet u = actors.oneOf()  nondet r = REGIONS.oneOf()  request(u, DeleteRegion(r), ahead) },
    { nondet u = actors.oneOf()  nondet a = AREAS.oneOf()  nondet r = REGIONS.oneOf()
      request(u, CreateArea((a, r)), ahead) },
    { nondet u = actors.oneOf()  nondet a = AREAS.oneOf()  request(u, DeleteArea(a), ahead) },
    { nondet u = actors.oneOf()  nondet a = AREAS.oneOf()  nondet r = REGIONS.oneOf()
      request(u, MoveArea((a, r)), ahead) },
    // one branch for all three, for the same reason as ViewPeople below
    { nondet u = actors.oneOf()
      nondet op = tuples(GROUPS, REGIONS).map(p => CreateGroup(p))
                    .union(GROUPS.map(g => DeleteGroup(g))).union(GROUPS.map(g => ViewGroup(g))).oneOf()
      request(u, op, ahead) },
    { nondet u = actors.oneOf()  nondet d = DRIVERS.oneOf()  nondet a = AREAS.oneOf()
      request(u, AddDriver((d, a)), ahead) },
    { nondet u = actors.oneOf()  nondet d = DRIVERS.oneOf()  request(u, UseAgain(d), ahead) },
    { nondet u = actors.oneOf()  nondet d = DRIVERS.oneOf()  request(u, DeleteDriver(d), ahead) },
    { nondet u = actors.oneOf()  nondet d = DRIVERS.oneOf()  request(u, ReplaceLink(d), ahead) },
    { nondet u = actors.oneOf()  nondet a = AREAS.oneOf()  request(u, SendConfirmations(a), ahead) },
    { nondet u = actors.oneOf()  nondet d = DRIVERS.oneOf()  request(u, ResendConfirmation(d), ahead) },
    { nondet u = actors.oneOf()  nondet a = AREAS.oneOf()  request(u, ViewArea(a), ahead) },
    { nondet u = actors.oneOf()  nondet sc = VIEW_SCOPES.oneOf()  request(u, ViewStats(sc), ahead) },
    // one branch for both: each branch more makes the rare, deep states rarer
    { nondet u = actors.oneOf()
      nondet op = VIEW_SCOPES.map(sc => ViewPeople(sc)).union(Set(ViewFoodDrives)).oneOf()
      request(u, op, ahead) },
    { nondet u = actors.oneOf()  nondet o = FOOD_DRIVES.oneOf()  request(u, UseCallCentre(o), ahead) },
    { nondet u = actors.oneOf()  nondet o = FOOD_DRIVES.oneOf()  request(u, StartEvent(o), ahead) },
    { nondet u = actors.oneOf()  nondet o = FOOD_DRIVES.oneOf()  request(u, EnterOffSeason(o), ahead) },
    // links and sign-in: when going ahead, only current links and invited users
    { nondet t = (if (ahead) liveLinks(s) else 0.to(s.nextToken)).oneOf()  driverConfirms(t) },
    { nondet t = (if (ahead) liveLinks(s) else 0.to(s.nextToken)).oneOf()  openLink(t) },
    { nondet u = (if (ahead) actorsWithRoles else USERS).oneOf()  signIn(u) },
    // the system's own step, here so that it is as rare as any one request
    { nondet o = FOOD_DRIVES.oneOf()  offSeasonByDate(o) },
  }

  def actorsWithRoles: Set[UserId] = s.assignments.map(x => x.user)

  // Two to one in favour of requests that go ahead, so deeper states (drivers in areas
  // with coordinators) are reached often enough.
  action step = any {
    requests(true),
    requests(true),
    requests(false),
  }

  // ------------------------------------------------------------------ properties

  // --- State invariants

  // Every assignment pairs a role with its kind of scope.
  val assignmentsWellFormed = s.assignments.forall(x => wellFormed(x))

  // A user's non-platform assignments are all in one food drive (0001).
  val oneFoodDrivePerUser = USERS.forall(u => userFoodDrives(s, u).size() <= 1)

  // There is always someone who can fix things.
  val platformAdminExists = platformAdmins(s).size() >= 1

  // A slug in the URL names one food drive (0024 D4).
  val slugsUnique = tuples(FOOD_DRIVES, FOOD_DRIVES).forall(p =>
    (p._1 != p._2 and foodDriveLive(s, p._1) and foodDriveLive(s, p._2)) implies
      s.slugs.get(p._1) != s.slugs.get(p._2))

  // Every food drive that exists has a slug, and only those.
  val slugsOnlyForFoodDrives = FOOD_DRIVES.forall(o =>
    if (foodDriveLive(s, o)) SLUGS.contains(s.slugs.get(o)) else s.slugs.get(o) == NO_SLUG)

  // Nothing live points at a region or area that isn't live.
  val structureConsistent = and {
    REGIONS.forall(r => regionLive(s, r) implies foodDriveLive(s, regionFoodDrive(s, r))),
    FOOD_DRIVES.forall(o => inEvent(s, o) implies foodDriveLive(s, o)),
    s.assignments.forall(x => x.role != PlatformAdmin implies
      s.foodDrives.get(scopeFoodDrive(s, x.scope)) == Live),
    AREAS.forall(a => areaLive(s, a) implies regionLive(s, areaRegion(s, a))),
    GROUPS.forall(g => groupLive(s, g) implies regionLive(s, groupRegion(s, g))),
    s.assignments.forall(x => scopeLive(s, x.scope)),
    DRIVERS.forall(id => s.drivers.get(id).status == Live implies areaLive(s, driverArea(s, id))),
  }

  // Only a live driver has a link.
  val linkOnlyForLiveDrivers = DRIVERS.forall(id =>
    isSome(s.drivers.get(id).link) implies s.drivers.get(id).status == Live)

  // 0010 D4: no driver link exists while the food drive is in Off-season.
  val noLinksInOffSeason = DRIVERS.forall(id =>
    isSome(s.drivers.get(id).link) implies inEvent(s, driverFoodDrive(s, id)))

  // No two drivers share a link, so a link never shows someone else's area.
  val linksUnique = tuples(DRIVERS, DRIVERS).forall(p =>
    (p._1 != p._2 and isSome(s.drivers.get(p._1).link)) implies
      s.drivers.get(p._1).link != s.drivers.get(p._2).link)

  // A revoked or replaced link shows nothing, ever again.
  val revokedLinkSeesNothing = revokedTokens.forall(t => linkView(s, t) == Set())

  // Confirmation is per event and needs a live link.
  val confirmedHasLink = DRIVERS.forall(id => {
    val d = s.drivers.get(id)
    (d.confirmed or d.emailSent) implies isSome(d.link)
  })

  // 0010 D10: a driver counts as confirmed only through the link they hold now. Whoever had
  // a replaced link may have confirmed with it.
  val confirmedOnCurrentLink = DRIVERS.forall(id => {
    val d = s.drivers.get(id)
    d.confirmed implies match d.link {
      | Some(t) => confirmedVia.contains((id, t))
      | None => false
    }
  })

  // Every non-platform assignment is in its holder's one food drive: a food drive's
  // coordinators never hold a scope in another food drive, even after areas move.
  val coordinatorsInOwnFoodDrive = s.assignments.forall(x =>
    x.role != PlatformAdmin implies userFoodDrives(s, x.user) == Set(scopeFoodDrive(s, x.scope)))

  // --- Cross-checks on the last operation. Written independently of `allowed`, so a mistake
  // in the permission rule shows up as a violation here. They apply to requests that went
  // ahead (Ok); the outcome checks below cover refusals.

  def lastOpOk(pred: OpRecord => bool): bool =
    match lastOp { | Some(rec) => lastResult == Ok implies pred(rec) | None => true }

  // Any request by a signed-in user, whatever its outcome.
  def lastRequest(pred: OpRecord => bool): bool =
    match lastOp { | Some(rec) => pred(rec) | None => true }

  pure val READ_ONLY_ROLES = Set(FoodDriveViewer, Staff)
  pure val ABOVE_AREA = Set(PlatformAdmin, FoodDriveAdmin, RegionCoordinator)

  // The operations on one area's drivers, its page and its confirmations.
  pure def isAreaWork(op: Op): bool = Set(
    "AddDriver", "UseAgain", "DeleteDriver", "ReplaceLink",
    "SendConfirmations", "ResendConfirmation", "ViewArea").contains(opName(op))

  // Isolation: anyone but a platform admin only reads or changes their own food drive.
  val isolation = lastOpOk(rec =>
    not(rec.actorRoles.contains(PlatformAdmin)) implies rec.targetFoodDrives.subseteq(rec.actorFoodDrives))

  // Viewers only see stats; staff only use the call centre.
  val readOnlyRolesStayReadOnly = lastOpOk(rec =>
    rec.actorRoles.subseteq(READ_ONLY_ROLES) implies
      Set("ViewStats", "UseCallCentre").contains(opName(rec.op)))

  // Nobody grants or removes a role above their own reach.
  val noEscalation = lastOpOk(rec => {
    val rolesChanged = match rec.op {
      | Assign(x) => Set(x.role) | Unassign(x) => Set(x.role)
      | RemoveUser(_) => rec.rolesEnded.map(x => x.role)
      | _ => Set()
    }
    rolesChanged.forall(role =>
      if (role == PlatformAdmin) rec.actorRoles.contains(PlatformAdmin)
      else if (role == AreaCoordinator or role == GroupCoordinator) rec.actorRoles.intersect(ABOVE_AREA) != Set()
      else rec.actorRoles.intersect(Set(PlatformAdmin, FoodDriveAdmin)) != Set())
  })

  // 0010 D8: a food drive admin who isn't a platform admin never removes their own role
  // and leaves the food drive with no admin.
  val noSelfLockout = lastOpOk(rec => match rec.op {
    | Unassign(x) =>
        (x.role == FoodDriveAdmin and x.user == rec.actor and not(rec.actorRoles.contains(PlatformAdmin)))
          implies s.assignments.exists(y => y.role == FoodDriveAdmin and y.scope == x.scope)
    | RemoveUser(x) =>
        (x._1 == rec.actor and rec.actorRoles.contains(FoodDriveAdmin) and not(rec.actorRoles.contains(PlatformAdmin)))
          implies s.assignments.exists(y => y.role == FoodDriveAdmin and y.scope == FoodDriveScope(x._2))
    | _ => true
  })

  // 0024 D3: removing a food drive role leaves the person at least one role.
  val unassignKeepsPerson = lastOpOk(rec => match rec.op {
    | Unassign(x) => (rec.changed and x.role != PlatformAdmin) implies s.assignments.exists(y => y.user == x.user)
    | _ => true
  })

  // 0024 D3: removing a person ends all their roles in that food drive, nobody else's, and
  // never a platform admin role.
  val removeUserExact = lastOpOk(rec => match rec.op {
    | RemoveUser(x) => and {
        not(userFoodDrives(s, x._1).contains(x._2)),
        rec.rolesEnded.forall(y => y.user == x._1 and y.role != PlatformAdmin),
        not(s.inactiveStaff.contains(x)),
      }
    | _ => true
  })

  // Someone who is at most an area or group coordinator only works in their own areas and
  // groups. Coordinating a group gives nothing in any area, and the other way round (0026).
  val areaCoordConfined = lastOpOk(rec => {
    val inOwnArea = rec.opAreas != Set() and rec.opAreas.subseteq(rec.actorAreas)
    val inOwnGroup = rec.opGroups != Set() and rec.opGroups.subseteq(rec.actorGroups)
    (rec.actorRoles.intersect(ABOVE_AREA) == Set()) implies (
      if (isAreaWork(rec.op)) inOwnArea
      else match rec.op {
        | ViewStats(sc) => rec.actorRoles.contains(FoodDriveViewer) or
            match sc { | AreaScope(_) => inOwnArea | GroupScope(_) => inOwnGroup | _ => false }
        | ViewPeople(sc) => match sc { | AreaScope(_) => inOwnArea | GroupScope(_) => inOwnGroup | _ => false }
        | ViewGroup(_) => inOwnGroup
        | UseCallCentre(_) => true
        | _ => false
      })
  })

  // Someone who is at most a region coordinator only works within regions they coordinate
  // (or areas and groups they coordinate); moving an area needs both regions; never above a region.
  val regionCoordConfined = lastOpOk(rec => {
    val inOwnRegions = rec.opRegions != Set() and rec.opRegions.subseteq(rec.actorRegions)
    val inReach = inOwnRegions or (rec.opAreas != Set() and rec.opAreas.subseteq(rec.actorAreas))
      or (rec.opGroups != Set() and rec.opGroups.subseteq(rec.actorGroups))
    (rec.actorRoles.intersect(Set(PlatformAdmin, FoodDriveAdmin)) == Set() and
     rec.actorRoles.contains(RegionCoordinator)) implies match rec.op {
      | Assign(x) => Set(AreaCoordinator, GroupCoordinator).contains(x.role) and inOwnRegions
      | Unassign(x) => Set(AreaCoordinator, GroupCoordinator).contains(x.role) and inOwnRegions
      // only someone whose every role there is area or group coordinator in regions they coordinate
      | RemoveUser(_) => rec.rolesEnded != Set() and rec.rolesEnded.forall(x => match x.scope {
          | AreaScope(a) => rec.actorRegions.contains(areaRegion(s, a))
          | GroupScope(g) => rec.actorRegions.contains(groupRegion(s, g))
          | _ => false
        })
      | CreateFoodDrive(_) => false
      | SetStaffActive(_) => false
      | CreateRegion(_) => false
      | DeleteRegion(_) => false
      | CreateArea(_) => inOwnRegions
      | DeleteArea(_) => inOwnRegions
      | CreateGroup(_) => inOwnRegions
      | DeleteGroup(_) => inOwnRegions
      | ViewGroup(_) => inReach
      // opRegions holds the region it leaves and the one it joins: both must be theirs.
      // (Both are the same region for a repeat, which changes nothing.)
      | MoveArea(_) => inOwnRegions
      | AddDriver(_) => inReach
      | UseAgain(_) => inReach
      | DeleteDriver(_) => inReach
      | ReplaceLink(_) => inReach
      | SendConfirmations(_) => inReach
      | ResendConfirmation(_) => inReach
      | ViewArea(_) => inReach
      | ViewStats(sc) => rec.actorRoles.contains(FoodDriveViewer) or
          (inReach and match sc { | FoodDriveScope(_) => false | _ => true })
      | ViewPeople(sc) => inReach and match sc { | FoodDriveScope(_) => false | _ => true }
      | ViewFoodDrives => false
      | UseCallCentre(_) => true
      | StartEvent(_) => false
      | EnterOffSeason(_) => false
    }
  })

  // Only platform admins create food drives (0017 D9).
  val onlyPlatformAdminsCreateFoodDrives = lastOpOk(rec => match rec.op {
    | CreateFoodDrive(_) => rec.actorRoles.contains(PlatformAdmin)
    | _ => true
  })

  // Only platform admins see the list of food drives (0025).
  val onlyPlatformAdminsSeeAllFoodDrives = lastOpOk(rec => match rec.op {
    | ViewFoodDrives => rec.actorRoles.contains(PlatformAdmin)
    | _ => true
  })

  // --- Outcomes (0013 D5)

  // A refused request changes nothing.
  val refusedChangesNothing = lastRequest(rec => lastResult != Ok implies not(rec.changed))

  // A platform admin is never forbidden anything.
  val platformAdminNeverForbidden = lastRequest(rec =>
    rec.actorRoles.contains(PlatformAdmin) implies lastResult != Refused(Forbidden))

  // Outside your own food drive the answer is always Forbidden, never a reason that would
  // say whether the thing exists or what state it is in. Stronger than `isolation`.
  val otherFoodDrivesOnlyForbidden = lastRequest(rec =>
    (not(rec.actorRoles.contains(PlatformAdmin)) and not(rec.targetFoodDrives.subseteq(rec.actorFoodDrives)))
      implies lastResult == Refused(Forbidden))

  // A revoked or replaced link is refused, whatever is asked of it.
  val revokedLinkRefused = match lastCaller {
    | Link(t) => revokedTokens.contains(t) implies lastResult == Refused(LinkInvalid)
    | _ => true
  }

  // Invite-only: only an email that holds an assignment signs in (signing in changes no state).
  val onlyInvitedSignIn = match lastCaller {
    | Email(u) => lastResult == Ok implies s.assignments.exists(x => x.user == u)
    | _ => true
  }

  // --- Witnesses (each should be reached in > 0 traces)

  def done(name: str): bool = lastAction == name and lastResult == Ok
  val wCreateFoodDrive = done("CreateFoodDrive")
  val wAssign = done("Assign")
  val wUnassign = done("Unassign")
  val wRemoveUser = done("RemoveUser") and lastOpOk(rec => rec.rolesEnded != Set())
  val wSetStaffActive = done("SetStaffActive")
  val wCreateRegion = done("CreateRegion")
  val wDeleteRegion = done("DeleteRegion")
  val wCreateArea = done("CreateArea")
  val wDeleteArea = done("DeleteArea")
  val wMoveArea = done("MoveArea")
  val wCreateGroup = done("CreateGroup")
  val wDeleteGroup = done("DeleteGroup")
  val wViewGroup = done("ViewGroup")
  val wAddDriver = done("AddDriver")
  val wUseAgain = done("UseAgain")
  val wDeleteDriver = done("DeleteDriver")
  val wReplaceLink = done("ReplaceLink")
  val wSendConfirmations = done("SendConfirmations")
  val wResendConfirmation = done("ResendConfirmation")
  val wViewArea = done("ViewArea")
  val wViewStats = done("ViewStats")
  val wUseCallCentre = done("UseCallCentre")
  val wViewFoodDrives = done("ViewFoodDrives")
  val wViewPeople = done("ViewPeople")
  val wStartEvent = done("StartEvent")
  val wEnterOffSeason = done("EnterOffSeason")
  val wDriverConfirms = done("driverConfirms")
  val wOpenLink = done("openLink")
  val wSignIn = done("signIn")
  val wOffSeasonByDate = done("offSeasonByDate")

  // Each refusal reason
  val wForbidden = lastResult == Refused(Forbidden)
  val wNotFound = lastResult == Refused(NotFound)
  val wLastPlatformAdmin = lastResult == Refused(LastPlatformAdmin)
  val wLastFoodDriveAdmin = lastResult == Refused(LastFoodDriveAdmin)
  val wRegionHasAreas = lastResult == Refused(RegionHasAreas)
  val wRegionHasGroups = lastResult == Refused(RegionHasGroups)
  val wInOffSeason = lastResult == Refused(InOffSeason)
  val wNotTakingPart = lastResult == Refused(NotTakingPart)
  val wOtherFoodDrive = lastResult == Refused(OtherFoodDrive)
  val wLinkInvalid = lastResult == Refused(LinkInvalid)
  val wNotInvited = lastResult == Refused(NotInvited)
  val wEventAlreadyStarted = lastResult == Refused(EventAlreadyStarted)
  val wNoEventRunning = lastResult == Refused(NoEventRunning)
  val wLastRole = lastResult == Refused(LastRole)
  val wSlugTaken = lastResult == Refused(SlugTaken)
  // Forbidden for someone in another food drive, and for someone with no role at all
  val wForbiddenOtherFoodDrive = wForbidden and lastRequest(rec =>
    rec.actorFoodDrives != Set() and not(rec.targetFoodDrives.subseteq(rec.actorFoodDrives)))
  val wForbiddenNoRole = wForbidden and lastRequest(rec => rec.actorRoles == Set())
  // A link that once worked, refused
  val wRevokedLinkRefused = wLinkInvalid and match lastCaller {
    | Link(t) => revokedTokens.contains(t) | _ => false
  }
  // A repeat: a changing operation that went ahead and changed nothing
  pure val READ_OPS = Set("ViewArea", "ViewGroup", "ViewStats", "UseCallCentre", "ViewFoodDrives", "ViewPeople")
  val wRepeat = lastResult == Ok and isSome(lastOp) and lastRequest(rec =>
    not(rec.changed) and not(READ_OPS.contains(opName(rec.op))))

  // Interesting situations
  def lastBy(roles: Set[Role], name: str): bool =
    lastOpOk(rec => rec.actorRoles == roles) and done(name) and isSome(lastOp)
  val wAreaCoordAddsDriver = lastBy(Set(AreaCoordinator), "AddDriver")
  val wAreaCoordDeletesDriver = lastBy(Set(AreaCoordinator), "DeleteDriver")
  val wGroupCoordViewsGroup = lastBy(Set(GroupCoordinator), "ViewGroup")
  val wAreaCoordViewsStats = lastBy(Set(AreaCoordinator), "ViewStats")
  val wAreaCoordViewsPeople = lastBy(Set(AreaCoordinator), "ViewPeople")
  val wRegionCoordViewsPeople = lastBy(Set(RegionCoordinator), "ViewPeople")
  val wRegionCoordAssigns = lastBy(Set(RegionCoordinator), "Assign")
  val wRegionCoordRemovesUser = lastBy(Set(RegionCoordinator), "RemoveUser")
  val wRegionCoordViewsStats = lastBy(Set(RegionCoordinator), "ViewStats")
  val wFoodDriveAdminActs = lastOpOk(rec => rec.actorRoles == Set(FoodDriveAdmin)) and isSome(lastOp) and lastResult == Ok
  val wViewerViewsAreaStats = lastBy(Set(FoodDriveViewer), "ViewStats") and
    lastOpOk(rec => rec.opAreas != Set())
  val wStaffUsesCallCentre = lastBy(Set(Staff), "UseCallCentre")
  // A new event starts with area coordinators carried over.
  val wCoordinatorCarriedOver = lastOpOk(rec => match rec.op {
    | StartEvent(o) => s.assignments.exists(x => x.role == AreaCoordinator and scopeFoodDrive(s, x.scope) == o)
    | _ => false
  }) and isSome(lastOp) and lastResult == Ok and lastOpOk(rec => rec.changed)
  // Off-season ended a driver's link.
  val wOffSeasonRevokes =
    done("EnterOffSeason") and isSome(lastOp) and lastOpOk(rec => rec.linksEnded)
  val wRevokedLink = revokedTokens.size() > 0
}

// A small concrete instance to run.
module access_small {
  import access(
    FOOD_DRIVES = Set("fd1", "fd2"),
    SLUGS = Set("north", "south"),
    REGIONS = Set("r1", "r2", "r3"),
    AREAS = Set("a1", "a2", "a3", "a4"),
    GROUPS = Set("g1", "g2"),
    USERS = Set("pat", "olive", "rita", "ann", "vic", "sam"),
    DRIVERS = Set("dana", "eli", "fay"),
    PLATFORM_ADMINS = Set("pat")
  ).*
}

// Only people and roles: no regions, areas, groups or drivers, so their operations never occur
// (0024 D9). The same rules as access_small; the FoodDrives module replays its traces until
// it has regions, areas and drivers.
module access_people {
  import access(
    FOOD_DRIVES = Set("fd1", "fd2"),
    SLUGS = Set("north", "south"),
    REGIONS = Set(),
    AREAS = Set(),
    GROUPS = Set(),
    USERS = Set("pat", "olive", "rita", "ann", "vic", "sam"),
    DRIVERS = Set(),
    PLATFORM_ADMINS = Set("pat")
  ).*
}
