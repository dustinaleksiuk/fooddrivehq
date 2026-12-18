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
 * Not modelled: how sign-in works (Google, Microsoft, emailed code). A user IS their
 * verified email, so signing in grants exactly that email's assignments.
 */
module access {
  type Option[a] = Some(a) | None

  // ------------------------------------------------------------------ identities

  type OrgId = str
  type RegionId = str
  type AreaId = str
  type UserId = str      // the user's email: inviting someone creates their user (0005 D5)
  type DriverId = str
  type Token = int       // a secret link; issued from a counter, never reused

  // ------------------------------------------------------------------ roles and scopes

  // Scopes nest: Platform > Org > Region > Area (0005 D1).
  type Scope =
    | Platform
    | OrgScope(OrgId)
    | RegionScope(RegionId)
    | AreaScope(AreaId)

  type Role =
    | PlatformAdmin       // scope Platform only; the only role that crosses organizations
    | OrgAdmin            // scope OrgScope
    | OrgViewer           // scope OrgScope; read-only stats; not part of the nesting chain
    | RegionCoordinator   // scope RegionScope
    | AreaCoordinator     // scope AreaScope; carries over between events (0010 D5)
    | Staff               // scope OrgScope; call centre; has an active flag (0005 D12)

  type Assignment = { user: UserId, role: Role, scope: Scope }

  // ------------------------------------------------------------------ structure

  // Regions and areas are finite slots so the model stays small.
  type Slot = NotCreated | Live | Deleted

  type Region = { status: Slot, org: OrgId }        // a region never changes organization
  type Area = { status: Slot, region: RegionId }    // an area can move region (0005 D3)

  // An organization is in an event (Upcoming, Open or Closed) or in Off-season (0004).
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
  // allowed(state, user, op), used as the guard of every action.
  type Op =
    // people
    | Assign(Assignment)                 // also how invites happen
    | Unassign(Assignment)
    | SetStaffActive((UserId, OrgId, bool))
    // structure
    | CreateRegion((RegionId, OrgId))
    | DeleteRegion(RegionId)
    | CreateArea((AreaId, RegionId))
    | DeleteArea(AreaId)                 // also deletes the area's drivers (0010 D6)
    | MoveArea((AreaId, RegionId))
    // drivers (all managed from the driver's area, 0010 D2)
    | AddDriver((DriverId, AreaId))      // a new record in the area, taking part
    | UseAgain(DriverId)                 // an area's driver takes part again, fresh link
    | DeleteDriver(DriverId)
    | ReplaceLink(DriverId)              // old link stops working; confirm again (0010 D10)
    | SendConfirmations(AreaId)          // batch: every driver in the area not yet sent
    | ResendConfirmation(DriverId)       // the same link again, e.g. a lost email
    // reading
    | ViewArea(AreaId)                   // its pickups and the driver confirmation report
    | ViewStats(Scope)                   // an organization's, region's or area's stats
    | UseCallCentre(OrgId)
    // events
    | StartEvent(OrgId)                  // Off-season -> Upcoming
    | EnterOffSeason(OrgId)              // by hand; ends the event, driver links end (0010 D4)


  // ------------------------------------------------------------------ state

  const ORGS: Set[OrgId]
  const REGIONS: Set[RegionId]
  const AREAS: Set[AreaId]
  const USERS: Set[UserId]
  const DRIVERS: Set[DriverId]
  const PLATFORM_ADMINS: Set[UserId]   // initial platform admins; at least one

  type State = {
    assignments: Set[Assignment],
    inactiveStaff: Set[(UserId, OrgId)],
    phases: OrgId -> Phase,
    regions: RegionId -> Region,
    areas: AreaId -> Area,
    drivers: DriverId -> Driver,
    nextToken: Token,
  }

  var s: State

  // Ghost variables: observation only, they do not influence behaviour.
  // What the last successful operation was, and facts about its actor BEFORE it ran.
  type OpRecord = {
    actor: UserId,
    op: Op,
    actorRoles: Set[Role],
    actorOrgs: Set[OrgId],      // organizations of the actor's non-platform assignments
    actorAreas: Set[AreaId],    // areas the actor coordinates directly
    actorRegions: Set[RegionId],// regions the actor coordinates directly
    targetOrgs: Set[OrgId],     // organizations the operation reads or changes
    opAreas: Set[AreaId],       // the area(s) the operation is about, if any
    opRegions: Set[RegionId],   // the region(s) the operation is about, if any
    changed: bool,              // did the operation change the state?
    linksEnded: bool,           // did it revoke or replace some link?
  }
  var lastOp: Option[OpRecord]
  var revokedTokens: Set[Token]   // every link that was ever revoked or replaced
  var confirmedVia: Set[(DriverId, Token)]  // each confirmation, with the link it came through
  var lastAction: str

  // ------------------------------------------------------------------ functional layer

  pure val NO_ORG: OrgId = ""
  pure val NO_REGION: RegionId = ""
  pure val NO_AREA: AreaId = ""

  pure def isSome(o: Option[a]): bool = match o { | Some(_) => true | None => false }

  pure def regionLive(st: State, r: RegionId): bool = st.regions.get(r).status == Live
  pure def areaLive(st: State, a: AreaId): bool = st.areas.get(a).status == Live

  pure def regionOrg(st: State, r: RegionId): OrgId =
    if (st.regions.keys().contains(r)) st.regions.get(r).org else NO_ORG
  pure def areaRegion(st: State, a: AreaId): RegionId =
    if (st.areas.keys().contains(a)) st.areas.get(a).region else NO_REGION
  pure def areaOrg(st: State, a: AreaId): OrgId = regionOrg(st, areaRegion(st, a))
  pure def driverOrg(st: State, id: DriverId): OrgId = areaOrg(st, st.drivers.get(id).area)

  pure def inEvent(st: State, o: OrgId): bool = st.phases.get(o) == InEvent

  pure def scopeOrg(st: State, sc: Scope): OrgId = match sc {
    | Platform => NO_ORG
    | OrgScope(o) => o
    | RegionScope(r) => regionOrg(st, r)
    | AreaScope(a) => areaOrg(st, a)
  }

  pure def scopeLive(st: State, sc: Scope): bool = match sc {
    | Platform => true
    | OrgScope(_) => true
    | RegionScope(r) => regionLive(st, r)
    | AreaScope(a) => areaLive(st, a)
  }

  // 0005 D1: does `outer` contain `target`? Platform > Org > Region > Area.
  pure def covers(st: State, outer: Scope, target: Scope): bool = match outer {
    | Platform => true
    | OrgScope(o) => scopeOrg(st, target) == o
    | RegionScope(r) => match target {
        | RegionScope(r2) => r2 == r
        | AreaScope(a) => areaRegion(st, a) == r
        | _ => false
      }
    | AreaScope(a) => target == AreaScope(a)
  }

  // The administrative chain. OrgViewer and Staff are other kinds of access (0005 D1).
  pure def isChain(role: Role): bool =
    Set(PlatformAdmin, OrgAdmin, RegionCoordinator, AreaCoordinator).contains(role)

  // u administers `target`: some chain role of theirs sits on a scope containing it.
  pure def governs(st: State, u: UserId, target: Scope): bool =
    st.assignments.exists(x => x.user == u and isChain(x.role) and covers(st, x.scope, target))

  pure def hasRoleOn(st: State, u: UserId, role: Role, sc: Scope): bool =
    st.assignments.contains({ user: u, role: role, scope: sc })

  pure def rolesOf(st: State, u: UserId): Set[Role] =
    st.assignments.filter(x => x.user == u).map(x => x.role)

  pure def userOrgs(st: State, u: UserId): Set[OrgId] =
    st.assignments.filter(x => x.user == u and x.role != PlatformAdmin)
                  .map(x => scopeOrg(st, x.scope))

  pure def coordAreas(st: State, u: UserId): Set[AreaId] =
    st.assignments.fold(Set(), (acc, x) =>
      if (x.user == u) match x.scope { | AreaScope(a) => acc.union(Set(a)) | _ => acc }
      else acc)

  pure def coordRegions(st: State, u: UserId): Set[RegionId] =
    st.assignments.fold(Set(), (acc, x) =>
      if (x.user == u) match x.scope { | RegionScope(r) => acc.union(Set(r)) | _ => acc }
      else acc)

  pure def staffActive(st: State, u: UserId, o: OrgId): bool =
    hasRoleOn(st, u, Staff, OrgScope(o)) and not(st.inactiveStaff.contains((u, o)))

  // A role only fits one kind of scope.
  pure def wellFormed(x: Assignment): bool = match x.scope {
    | Platform => x.role == PlatformAdmin
    | OrgScope(_) => Set(OrgAdmin, OrgViewer, Staff).contains(x.role)
    | RegionScope(_) => x.role == RegionCoordinator
    | AreaScope(_) => x.role == AreaCoordinator
  }

  pure def parentScope(st: State, sc: Scope): Scope = match sc {
    | RegionScope(r) => OrgScope(regionOrg(st, r))
    | AreaScope(a) => RegionScope(areaRegion(st, a))
    | _ => sc
  }

  // Where you must govern to grant or remove an assignment (0005 D3): coordinators are
  // appointed from one level up; organization-level roles by an organization admin;
  // platform admins by a platform admin.
  pure def requiredScope(st: State, x: Assignment): Scope =
    if (x.role == RegionCoordinator or x.role == AreaCoordinator) parentScope(st, x.scope)
    else x.scope

  pure def platformAdmins(st: State): Set[UserId] =
    st.assignments.filter(x => x.role == PlatformAdmin).map(x => x.user)

  pure def orgAdmins(st: State, o: OrgId): Set[UserId] =
    st.assignments.filter(x => x.role == OrgAdmin and x.scope == OrgScope(o)).map(x => x.user)

  // 0010 D8: the last organization admin removing their own role. A platform admin may.
  pure def selfLockout(st: State, u: UserId, x: Assignment): bool = and {
    x.role == OrgAdmin,
    x.user == u,
    not(hasRoleOn(st, u, PlatformAdmin, Platform)),
    orgAdmins(st, scopeOrg(st, x.scope)) == Set(u),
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

  // --- operations: state preconditions (who is asking does not matter here). The name
  // `enabled` is a Quint built-in.

  pure def canRun(st: State, op: Op): bool = match op {
    | Assign(x) => and {
        wellFormed(x),
        scopeLive(st, x.scope),
        not(st.assignments.contains(x)),
        // a user works within one organization (0001)
        x.role == PlatformAdmin or userOrgs(st, x.user).forall(o => o == scopeOrg(st, x.scope)),
      }
    | Unassign(x) => and {
        st.assignments.contains(x),
        x.role == PlatformAdmin implies platformAdmins(st).size() > 1,
      }
    | SetStaffActive(x) =>
        hasRoleOn(st, x._1, Staff, OrgScope(x._2)) and staffActive(st, x._1, x._2) != x._3
    | CreateRegion(x) => st.regions.get(x._1).status == NotCreated
    | DeleteRegion(r) =>
        regionLive(st, r) and AREAS.forall(a => not(areaLive(st, a) and areaRegion(st, a) == r))
    | CreateArea(x) => st.areas.get(x._1).status == NotCreated and regionLive(st, x._2)
    | DeleteArea(a) => areaLive(st, a)
    | MoveArea(x) => and {
        areaLive(st, x._1),
        regionLive(st, x._2),
        areaRegion(st, x._1) != x._2,
        regionOrg(st, x._2) == areaOrg(st, x._1),
      }
    // No driver takes part in Off-season (0010 D4).
    | AddDriver(x) => and {
        st.drivers.get(x._1).status == NotCreated,
        areaLive(st, x._2),
        inEvent(st, areaOrg(st, x._2)),
      }
    | UseAgain(id) => and {
        st.drivers.get(id).status == Live,
        st.drivers.get(id).link == None,
        inEvent(st, driverOrg(st, id)),
      }
    | DeleteDriver(id) => st.drivers.get(id).status == Live
    | ReplaceLink(id) => isSome(st.drivers.get(id).link)
    | SendConfirmations(a) => areaLive(st, a) and st.drivers.keys().exists(id => {
        val d = st.drivers.get(id)
        d.area == a and isSome(d.link) and not(d.emailSent)
      })
    | ResendConfirmation(id) => isSome(st.drivers.get(id).link)
    | ViewArea(a) => areaLive(st, a)
    | ViewStats(sc) => sc != Platform and scopeLive(st, sc)
    | UseCallCentre(_) => true
    | StartEvent(o) => not(inEvent(st, o))
    | EnterOffSeason(o) => inEvent(st, o)
  }

  // --- operations: the permission rule (0005 D1-D4, 0010)

  pure def allowed(st: State, u: UserId, op: Op): bool = match op {
    | Assign(x) => governs(st, u, requiredScope(st, x))
    | Unassign(x) => governs(st, u, requiredScope(st, x)) and not(selfLockout(st, u, x))
    | SetStaffActive(x) => governs(st, u, OrgScope(x._2))
    | CreateRegion(x) => governs(st, u, OrgScope(x._2))
    | DeleteRegion(r) => governs(st, u, OrgScope(regionOrg(st, r)))
    | CreateArea(x) => governs(st, u, RegionScope(x._2))
    | DeleteArea(a) => governs(st, u, RegionScope(areaRegion(st, a)))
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
    // 0010 D7: stats at any level you govern; viewers see every level of their organization
    | ViewStats(sc) =>
        governs(st, u, sc) or hasRoleOn(st, u, OrgViewer, OrgScope(scopeOrg(st, sc)))
    | UseCallCentre(o) => governs(st, u, OrgScope(o)) or staffActive(st, u, o)
    | StartEvent(o) => governs(st, u, OrgScope(o))
    | EnterOffSeason(o) => governs(st, u, OrgScope(o))
  }

  // --- operations: effects

  pure def deleteArea(st: State, a: AreaId): State = { ...st,
    areas: st.areas.set(a, { ...st.areas.get(a), status: Deleted }),
    assignments: st.assignments.filter(x => x.scope != AreaScope(a)),
    drivers: st.drivers.keys().mapBy(id => {
      val d = st.drivers.get(id)
      if (d.status == Live and d.area == a) { ...endParticipation(d), status: Deleted } else d
    }),
  }

  // 0010 D4: Off-season ends every driver's participation in the organization.
  pure def enterOffSeason(st: State, o: OrgId): State = { ...st,
    phases: st.phases.set(o, OffSeason),
    drivers: st.drivers.keys().mapBy(id => {
      val d = st.drivers.get(id)
      if (d.status == Live and areaOrg(st, d.area) == o) endParticipation(d) else d
    }),
  }

  pure def apply(st: State, op: Op): State = match op {
    | Assign(x) => { ...st, assignments: st.assignments.union(Set(x)) }
    | Unassign(x) => { ...st,
        assignments: st.assignments.exclude(Set(x)),
        inactiveStaff: if (x.role == Staff) st.inactiveStaff.exclude(Set((x.user, scopeOrg(st, x.scope))))
                       else st.inactiveStaff,
      }
    | SetStaffActive(x) => { ...st,
        inactiveStaff: if (x._3) st.inactiveStaff.exclude(Set((x._1, x._2)))
                       else st.inactiveStaff.union(Set((x._1, x._2))),
      }
    | CreateRegion(x) => { ...st, regions: st.regions.set(x._1, { status: Live, org: x._2 }) }
    | DeleteRegion(r) => { ...st,
        regions: st.regions.set(r, { ...st.regions.get(r), status: Deleted }),
        assignments: st.assignments.filter(x => x.scope != RegionScope(r)),
      }
    | CreateArea(x) => { ...st, areas: st.areas.set(x._1, { status: Live, region: x._2 }) }
    | DeleteArea(a) => deleteArea(st, a)
    | MoveArea(x) => { ...st, areas: st.areas.set(x._1, { ...st.areas.get(x._1), region: x._2 }) }
    | AddDriver(x) =>
        issueLink({ ...st, drivers: st.drivers.set(x._1, { ...EMPTY_DRIVER, status: Live, area: x._2 }) },
                  x._1)
    | UseAgain(id) => issueLink(st, id)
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
    // 0010 D5: a new event changes no assignment and no driver
    | StartEvent(o) => { ...st, phases: st.phases.set(o, InEvent) }
    | EnterOffSeason(o) => enterOffSeason(st, o)
  }

  // --- facts recorded in the ghost variable

  pure def targetOrgs(st: State, op: Op): Set[OrgId] = match op {
    | Assign(x) => Set(scopeOrg(st, x.scope)).exclude(Set(NO_ORG))
    | Unassign(x) => Set(scopeOrg(st, x.scope)).exclude(Set(NO_ORG))
    | SetStaffActive(x) => Set(x._2)
    | CreateRegion(x) => Set(x._2)
    | DeleteRegion(r) => Set(regionOrg(st, r))
    | CreateArea(x) => Set(regionOrg(st, x._2))
    | DeleteArea(a) => Set(areaOrg(st, a))
    | MoveArea(x) => Set(areaOrg(st, x._1), regionOrg(st, x._2))
    | AddDriver(x) => Set(areaOrg(st, x._2))
    | UseAgain(id) => Set(driverOrg(st, id))
    | DeleteDriver(id) => Set(driverOrg(st, id))
    | ReplaceLink(id) => Set(driverOrg(st, id))
    | SendConfirmations(a) => Set(areaOrg(st, a))
    | ResendConfirmation(id) => Set(driverOrg(st, id))
    | ViewArea(a) => Set(areaOrg(st, a))
    | ViewStats(sc) => Set(scopeOrg(st, sc))
    | UseCallCentre(o) => Set(o)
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
    | _ => Set()
  }

  // The regions an operation is about: those of its areas, plus any named directly.
  pure def opRegions(st: State, op: Op): Set[RegionId] = {
    val named = match op {
      | CreateArea(x) => Set(x._2)
      | MoveArea(x) => Set(x._2)
      | ViewStats(sc) => match sc { | RegionScope(r) => Set(r) | _ => Set() }
      | _ => Set()
    }
    named.union(opAreas(st, op).map(a => areaRegion(st, a)))
  }

  pure def opName(op: Op): str = match op {
    | Assign(_) => "Assign" | Unassign(_) => "Unassign" | SetStaffActive(_) => "SetStaffActive"
    | CreateRegion(_) => "CreateRegion" | DeleteRegion(_) => "DeleteRegion"
    | CreateArea(_) => "CreateArea" | DeleteArea(_) => "DeleteArea" | MoveArea(_) => "MoveArea"
    | AddDriver(_) => "AddDriver" | UseAgain(_) => "UseAgain"
    | DeleteDriver(_) => "DeleteDriver" | ReplaceLink(_) => "ReplaceLink"
    | SendConfirmations(_) => "SendConfirmations" | ResendConfirmation(_) => "ResendConfirmation"
    | ViewArea(_) => "ViewArea" | ViewStats(_) => "ViewStats" | UseCallCentre(_) => "UseCallCentre"
    | StartEvent(_) => "StartEvent" | EnterOffSeason(_) => "EnterOffSeason"
  }

  // ------------------------------------------------------------------ state machine

  // Every organization starts in Off-season: it has no current event yet (0004).
  action init = all {
    s' = {
      assignments: PLATFORM_ADMINS.map(u => { user: u, role: PlatformAdmin, scope: Platform }),
      inactiveStaff: Set(),
      phases: ORGS.mapBy(_ => OffSeason),
      regions: REGIONS.mapBy(_ => { status: NotCreated, org: NO_ORG }),
      areas: AREAS.mapBy(_ => { status: NotCreated, region: NO_REGION }),
      drivers: DRIVERS.mapBy(_ => EMPTY_DRIVER),
      nextToken: 0,
    },
    lastOp' = None,
    revokedTokens' = Set(),
    confirmedVia' = Set(),
    lastAction' = "init",
  }

  // A signed-in user attempts an operation.
  action act(u: UserId, op: Op): bool = {
    val after = apply(s, op)
    all {
      canRun(s, op),
      allowed(s, u, op),
      s' = after,
      lastOp' = Some({
        actor: u, op: op,
        actorRoles: rolesOf(s, u), actorOrgs: userOrgs(s, u),
        actorAreas: coordAreas(s, u), actorRegions: coordRegions(s, u),
        targetOrgs: targetOrgs(s, op), opAreas: opAreas(s, op), opRegions: opRegions(s, op),
        changed: after != s,
        linksEnded: liveLinks(s).exclude(liveLinks(after)) != Set(),
      }),
      revokedTokens' = revokedTokens.union(liveLinks(s).exclude(liveLinks(after))),
      confirmedVia' = confirmedVia,
      lastAction' = opName(op),
    }
  }

  // A driver confirms for this event through their secret link (no sign-in). Any token can
  // be tried, including old ones; only the driver's current link works. Confirming again
  // changes nothing (0010 D9), so it is not a step.
  action driverConfirms(id: DriverId, t: Token): bool = {
    val d = s.drivers.get(id)
    all {
      d.status == Live,
      d.link == Some(t),
      not(d.confirmed),
      s' = { ...s, drivers: s.drivers.set(id, { ...d, confirmed: true }) },
      lastOp' = None,
      revokedTokens' = revokedTokens,
      confirmedVia' = confirmedVia.union(Set((id, t))),
      lastAction' = "driverConfirms",
    }
  }

  // The organization's optional "Off-season at" date arrives (0004): the same effect as an
  // admin entering Off-season by hand, with nobody signed in.
  action offSeasonByDate(o: OrgId): bool = {
    val after = enterOffSeason(s, o)
    all {
      inEvent(s, o),
      s' = after,
      lastOp' = None,
      revokedTokens' = revokedTokens.union(liveLinks(s).exclude(liveLinks(after))),
      confirmedVia' = confirmedVia,
      lastAction' = "offSeasonByDate",
    }
  }

  val ALL_ASSIGNMENTS: Set[Assignment] =
    USERS.map(u => { user: u, role: PlatformAdmin, scope: Platform })
      .union(tuples(USERS, Set(OrgAdmin, OrgViewer, Staff), ORGS)
               .map(p => { user: p._1, role: p._2, scope: OrgScope(p._3) }))
      .union(tuples(USERS, REGIONS).map(p => { user: p._1, role: RegionCoordinator, scope: RegionScope(p._2) }))
      .union(tuples(USERS, AREAS).map(p => { user: p._1, role: AreaCoordinator, scope: AreaScope(p._2) }))

  val STATS_SCOPES: Set[Scope] =
    ORGS.map(o => OrgScope(o)).union(REGIONS.map(r => RegionScope(r))).union(AREAS.map(a => AreaScope(a)))

  // Each branch draws only the choices it needs: the simulator searches the choices of a
  // disabled step, so shared choices across all branches make every step very slow.
  // The actor is drawn from users who hold some assignment.
  def actors: Set[UserId] = s.assignments.map(x => x.user)

  action step = any {
    { nondet u = actors.oneOf()  nondet x = ALL_ASSIGNMENTS.oneOf()  act(u, Assign(x)) },
    { nondet u = actors.oneOf()  nondet x = s.assignments.oneOf()  act(u, Unassign(x)) },
    { nondet u = actors.oneOf()  nondet u2 = USERS.oneOf()  nondet o = ORGS.oneOf()
      nondet b = Set(true, false).oneOf()
      act(u, SetStaffActive((u2, o, b))) },
    { nondet u = actors.oneOf()  nondet r = REGIONS.oneOf()  nondet o = ORGS.oneOf()
      act(u, CreateRegion((r, o))) },
    { nondet u = actors.oneOf()  nondet r = REGIONS.oneOf()  act(u, DeleteRegion(r)) },
    { nondet u = actors.oneOf()  nondet a = AREAS.oneOf()  nondet r = REGIONS.oneOf()
      act(u, CreateArea((a, r))) },
    { nondet u = actors.oneOf()  nondet a = AREAS.oneOf()  act(u, DeleteArea(a)) },
    { nondet u = actors.oneOf()  nondet a = AREAS.oneOf()  nondet r = REGIONS.oneOf()
      act(u, MoveArea((a, r))) },
    { nondet u = actors.oneOf()  nondet d = DRIVERS.oneOf()  nondet a = AREAS.oneOf()
      act(u, AddDriver((d, a))) },
    { nondet u = actors.oneOf()  nondet d = DRIVERS.oneOf()  act(u, UseAgain(d)) },
    { nondet u = actors.oneOf()  nondet d = DRIVERS.oneOf()  act(u, DeleteDriver(d)) },
    { nondet u = actors.oneOf()  nondet d = DRIVERS.oneOf()  act(u, ReplaceLink(d)) },
    { nondet u = actors.oneOf()  nondet a = AREAS.oneOf()  act(u, SendConfirmations(a)) },
    { nondet u = actors.oneOf()  nondet d = DRIVERS.oneOf()  act(u, ResendConfirmation(d)) },
    { nondet u = actors.oneOf()  nondet a = AREAS.oneOf()  act(u, ViewArea(a)) },
    { nondet u = actors.oneOf()  nondet sc = STATS_SCOPES.oneOf()  act(u, ViewStats(sc)) },
    { nondet u = actors.oneOf()  nondet o = ORGS.oneOf()  act(u, UseCallCentre(o)) },
    { nondet u = actors.oneOf()  nondet o = ORGS.oneOf()  act(u, StartEvent(o)) },
    { nondet u = actors.oneOf()  nondet o = ORGS.oneOf()  act(u, EnterOffSeason(o)) },
    { nondet d = DRIVERS.oneOf()  nondet t = 0.to(s.nextToken).oneOf()  driverConfirms(d, t) },
    { nondet o = ORGS.oneOf()  offSeasonByDate(o) },
  }

  // ------------------------------------------------------------------ properties

  // --- State invariants

  // Every assignment pairs a role with its kind of scope.
  val assignmentsWellFormed = s.assignments.forall(x => wellFormed(x))

  // A user's non-platform assignments are all in one organization (0001).
  val oneOrgPerUser = USERS.forall(u => userOrgs(s, u).size() <= 1)

  // There is always someone who can fix things.
  val platformAdminExists = platformAdmins(s).size() >= 1

  // Nothing live points at a region or area that isn't live.
  val structureConsistent = and {
    AREAS.forall(a => areaLive(s, a) implies regionLive(s, areaRegion(s, a))),
    s.assignments.forall(x => scopeLive(s, x.scope)),
    DRIVERS.forall(id => s.drivers.get(id).status == Live implies areaLive(s, driverArea(s, id))),
  }

  // Only a live driver has a link.
  val linkOnlyForLiveDrivers = DRIVERS.forall(id =>
    isSome(s.drivers.get(id).link) implies s.drivers.get(id).status == Live)

  // 0010 D4: no driver link exists while the organization is in Off-season.
  val noLinksInOffSeason = DRIVERS.forall(id =>
    isSome(s.drivers.get(id).link) implies inEvent(s, driverOrg(s, id)))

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

  // Every non-platform assignment is in its holder's one organization: an organization's
  // coordinators never hold a scope in another organization, even after areas move.
  val coordinatorsInOwnOrg = s.assignments.forall(x =>
    x.role != PlatformAdmin implies userOrgs(s, x.user) == Set(scopeOrg(s, x.scope)))

  // --- Cross-checks on the last operation. Written independently of `allowed`, so a mistake
  // in the permission rule shows up as a violation here.

  def lastOpOk(pred: OpRecord => bool): bool =
    match lastOp { | Some(rec) => pred(rec) | None => true }

  pure val READ_ONLY_ROLES = Set(OrgViewer, Staff)
  pure val ABOVE_AREA = Set(PlatformAdmin, OrgAdmin, RegionCoordinator)

  // The operations on one area's drivers, its page and its confirmations.
  pure def isAreaWork(op: Op): bool = Set(
    "AddDriver", "UseAgain", "DeleteDriver", "ReplaceLink",
    "SendConfirmations", "ResendConfirmation", "ViewArea").contains(opName(op))

  // Isolation: anyone but a platform admin only reads or changes their own organization.
  val isolation = lastOpOk(rec =>
    not(rec.actorRoles.contains(PlatformAdmin)) implies rec.targetOrgs.subseteq(rec.actorOrgs))

  // Viewers only see stats; staff only use the call centre.
  val readOnlyRolesStayReadOnly = lastOpOk(rec =>
    rec.actorRoles.subseteq(READ_ONLY_ROLES) implies
      Set("ViewStats", "UseCallCentre").contains(opName(rec.op)))

  // Nobody grants or removes a role above their own reach.
  val noEscalation = lastOpOk(rec => {
    val roleChanged = match rec.op {
      | Assign(x) => Some(x.role) | Unassign(x) => Some(x.role) | _ => None
    }
    match roleChanged {
      | Some(role) =>
          if (role == PlatformAdmin) rec.actorRoles.contains(PlatformAdmin)
          else if (role == AreaCoordinator) rec.actorRoles.intersect(ABOVE_AREA) != Set()
          else rec.actorRoles.intersect(Set(PlatformAdmin, OrgAdmin)) != Set()
      | None => true
    }
  })

  // 0010 D8: an organization admin who isn't a platform admin never removes their own role
  // and leaves the organization with no admin.
  val noSelfLockout = lastOpOk(rec => match rec.op {
    | Unassign(x) =>
        (x.role == OrgAdmin and x.user == rec.actor and not(rec.actorRoles.contains(PlatformAdmin)))
          implies s.assignments.exists(y => y.role == OrgAdmin and y.scope == x.scope)
    | _ => true
  })

  // Someone who is at most an area coordinator only works in their own areas.
  val areaCoordConfined = lastOpOk(rec => {
    val inOwnArea = rec.opAreas != Set() and rec.opAreas.subseteq(rec.actorAreas)
    (rec.actorRoles.intersect(ABOVE_AREA) == Set()) implies (
      if (isAreaWork(rec.op)) inOwnArea
      else match rec.op {
        | ViewStats(sc) => rec.actorRoles.contains(OrgViewer) or
            (inOwnArea and match sc { | AreaScope(_) => true | _ => false })
        | UseCallCentre(_) => true
        | _ => false
      })
  })

  // Someone who is at most a region coordinator only works within regions they coordinate
  // (or areas they coordinate); moving an area needs both regions; never above a region.
  val regionCoordConfined = lastOpOk(rec => {
    val inOwnRegions = rec.opRegions != Set() and rec.opRegions.subseteq(rec.actorRegions)
    val inReach = inOwnRegions or (rec.opAreas != Set() and rec.opAreas.subseteq(rec.actorAreas))
    (rec.actorRoles.intersect(Set(PlatformAdmin, OrgAdmin)) == Set() and
     rec.actorRoles.contains(RegionCoordinator)) implies match rec.op {
      | Assign(x) => x.role == AreaCoordinator and inOwnRegions
      | Unassign(x) => x.role == AreaCoordinator and inOwnRegions
      | SetStaffActive(_) => false
      | CreateRegion(_) => false
      | DeleteRegion(_) => false
      | CreateArea(_) => inOwnRegions
      | DeleteArea(_) => inOwnRegions
      | MoveArea(_) => inOwnRegions and rec.opRegions.size() == 2
      | AddDriver(_) => inReach
      | UseAgain(_) => inReach
      | DeleteDriver(_) => inReach
      | ReplaceLink(_) => inReach
      | SendConfirmations(_) => inReach
      | ResendConfirmation(_) => inReach
      | ViewArea(_) => inReach
      | ViewStats(sc) => rec.actorRoles.contains(OrgViewer) or
          (inReach and match sc { | OrgScope(_) => false | _ => true })
      | UseCallCentre(_) => true
      | StartEvent(_) => false
      | EnterOffSeason(_) => false
    }
  })

  // --- Witnesses (each should be reached in > 0 traces)

  val wAssign = lastAction == "Assign"
  val wUnassign = lastAction == "Unassign"
  val wSetStaffActive = lastAction == "SetStaffActive"
  val wCreateRegion = lastAction == "CreateRegion"
  val wDeleteRegion = lastAction == "DeleteRegion"
  val wCreateArea = lastAction == "CreateArea"
  val wDeleteArea = lastAction == "DeleteArea"
  val wMoveArea = lastAction == "MoveArea"
  val wAddDriver = lastAction == "AddDriver"
  val wUseAgain = lastAction == "UseAgain"
  val wDeleteDriver = lastAction == "DeleteDriver"
  val wReplaceLink = lastAction == "ReplaceLink"
  val wSendConfirmations = lastAction == "SendConfirmations"
  val wResendConfirmation = lastAction == "ResendConfirmation"
  val wViewArea = lastAction == "ViewArea"
  val wViewStats = lastAction == "ViewStats"
  val wUseCallCentre = lastAction == "UseCallCentre"
  val wStartEvent = lastAction == "StartEvent"
  val wEnterOffSeason = lastAction == "EnterOffSeason"
  val wDriverConfirms = lastAction == "driverConfirms"
  val wOffSeasonByDate = lastAction == "offSeasonByDate"

  // Interesting situations
  def lastBy(roles: Set[Role], name: str): bool =
    lastOpOk(rec => rec.actorRoles == roles) and lastAction == name and isSome(lastOp)
  val wAreaCoordAddsDriver = lastBy(Set(AreaCoordinator), "AddDriver")
  val wAreaCoordDeletesDriver = lastBy(Set(AreaCoordinator), "DeleteDriver")
  val wAreaCoordViewsStats = lastBy(Set(AreaCoordinator), "ViewStats")
  val wRegionCoordAssigns = lastBy(Set(RegionCoordinator), "Assign")
  val wRegionCoordViewsStats = lastBy(Set(RegionCoordinator), "ViewStats")
  val wOrgAdminActs = lastOpOk(rec => rec.actorRoles == Set(OrgAdmin)) and isSome(lastOp)
  val wViewerViewsAreaStats = lastBy(Set(OrgViewer), "ViewStats") and
    lastOpOk(rec => rec.opAreas != Set())
  val wStaffUsesCallCentre = lastBy(Set(Staff), "UseCallCentre")
  // A new event starts with area coordinators carried over.
  val wCoordinatorCarriedOver = lastOpOk(rec => match rec.op {
    | StartEvent(o) => s.assignments.exists(x => x.role == AreaCoordinator and scopeOrg(s, x.scope) == o)
    | _ => false
  }) and isSome(lastOp)
  // Off-season ended a driver's link.
  val wOffSeasonRevokes =
    lastAction == "EnterOffSeason" and isSome(lastOp) and lastOpOk(rec => rec.linksEnded)
  val wRevokedLink = revokedTokens.size() > 0
}

// A small concrete instance to run.
module access_small {
  import access(
    ORGS = Set("o1", "o2"),
    REGIONS = Set("r1", "r2", "r3"),
    AREAS = Set("a1", "a2", "a3", "a4"),
    USERS = Set("pat", "olive", "rita", "ann", "vic", "sam"),
    DRIVERS = Set("dana", "eli", "fay"),
    PLATFORM_ADMINS = Set("pat")
  ).*
}
