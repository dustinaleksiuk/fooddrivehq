// -*- mode: Bluespec; -*-
/**
 * Access control for Food Drive HQ: who may do what, where.
 *
 * Sources: docs/decisions/0001 (roles, secret links, isolation) and 0005 (access rules,
 * drivers, carry-over). Phases (0004) are abstracted to one action, startEvent, which is
 * where carry-over happens. Pickups themselves live in pickups.qnt; here an area's pickup
 * list is just "what a link or a coordinator can see".
 *
 * Decisions encoded here, beyond 0005, agreed with Dustin on 2026-12-13:
 *   - region coordinators (and above) assign area coordinators; area coordinators can't
 *   - a region with live areas can't be deleted
 *   - deleting a driver with no areas this event needs rights over last event's areas;
 *     with none at all, only an organization admin (or platform admin) can
 *   - anyone managing any of a driver's areas can reissue their link or resend the email
 *   - the last organization admin may be removed (a platform admin can fix it), but the
 *     last platform admin may not (nobody could fix that)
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
    | AreaCoordinator     // scope AreaScope; belongs to the current event (0005 D11)
    | Staff               // scope OrgScope; call centre; has an active flag (0005 D12)

  type Assignment = { user: UserId, role: Role, scope: Scope }

  // ------------------------------------------------------------------ structure

  // Regions and areas are finite slots so the model stays small.
  type Slot = NotCreated | Live | Deleted

  type Region = { status: Slot, org: OrgId }        // a region never changes organization
  type Area = { status: Slot, region: RegionId }    // an area can move region (0005 D3)

  // ------------------------------------------------------------------ drivers

  type Driver = {
    status: Slot,
    org: OrgId,
    areas: Set[AreaId],      // this event's areas (0005 D6, D11)
    lastAreas: Set[AreaId],  // last event's areas: drives "use again" and cleanup (D11, D15)
    link: Option[Token],     // the one live link; None when revoked (D9)
    emailSent: bool,         // confirmation email sent for this event (backlog: confirmation)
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
    | DeleteArea(AreaId)
    | MoveArea((AreaId, RegionId))
    // drivers
    | AddDriver((DriverId, AreaId))        // new driver, or an existing one found by phone (D7)
    | RemoveDriverFromArea((DriverId, AreaId))
    | DeleteDriver(DriverId)
    | ReissueLink(DriverId)
    | SendConfirmations(AreaId)          // batch: every driver in the area not yet sent
    | ResendConfirmation(DriverId)
    // reading
    | ViewArea(AreaId)                   // its pickups and the driver confirmation report
    | ViewStats(OrgId)
    | UseCallCentre(OrgId)
    // events
    | StartEvent(OrgId)                  // Off-season -> Upcoming; carry-over happens here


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
    driverAreas: Set[AreaId],   // for driver operations: the driver's areas it relied on
    opRegions: Set[RegionId],   // for area operations: the regions involved
    changed: bool,              // did the operation change the state?
  }
  var lastOp: Option[OpRecord]
  var revokedTokens: Set[Token]   // every link that was ever revoked or replaced
  var lastAction: str

  // ------------------------------------------------------------------ functional layer

  pure val NO_ORG: OrgId = ""
  pure val NO_REGION: RegionId = ""

  pure def isSome(o: Option[a]): bool = match o { | Some(_) => true | None => false }

  pure def regionLive(st: State, r: RegionId): bool = st.regions.get(r).status == Live
  pure def areaLive(st: State, a: AreaId): bool = st.areas.get(a).status == Live

  pure def regionOrg(st: State, r: RegionId): OrgId =
    if (st.regions.keys().contains(r)) st.regions.get(r).org else NO_ORG
  pure def areaRegion(st: State, a: AreaId): RegionId = st.areas.get(a).region
  pure def areaOrg(st: State, a: AreaId): OrgId = regionOrg(st, areaRegion(st, a))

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

  // D1: does `outer` contain `target`? Platform > Org > Region > Area.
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

  // The administrative chain. OrgViewer and Staff are other kinds of access (D1).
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

  // Where you must govern to grant or remove an assignment (D3): coordinators are appointed
  // from one level up; organization-level roles by an organization admin; platform admins
  // by a platform admin.
  pure def requiredScope(st: State, x: Assignment): Scope =
    if (x.role == RegionCoordinator or x.role == AreaCoordinator) parentScope(st, x.scope)
    else x.scope

  pure def platformAdmins(st: State): Set[UserId] =
    st.assignments.filter(x => x.role == PlatformAdmin).map(x => x.user)

  // --- drivers

  pure val EMPTY_DRIVER: Driver = {
    status: NotCreated, org: NO_ORG, areas: Set(), lastAreas: Set(), link: None,
    emailSent: false, confirmed: false,
  }

  // No areas left this event: the link dies and confirmation starts over (D9).
  pure def endParticipation(d: Driver): Driver =
    { ...d, areas: Set(), link: None, emailSent: false, confirmed: false }

  // Set a driver's areas, issuing a fresh link when they get their first area and revoking
  // it when they lose their last one.
  pure def setDriverAreas(st: State, id: DriverId, newAreas: Set[AreaId]): State = {
    val d = st.drivers.get(id)
    if (newAreas.size() == 0)
      { ...st, drivers: st.drivers.set(id, endParticipation(d)) }
    else if (d.link == None)
      { ...st, drivers: st.drivers.set(id, { ...d, areas: newAreas, link: Some(st.nextToken) }),
               nextToken: st.nextToken + 1 }
    else
      { ...st, drivers: st.drivers.set(id, { ...d, areas: newAreas }) }
  }

  // The areas whose managers may delete a driver (D8; last event's when none this event).
  pure def deletionAreas(d: Driver): Set[AreaId] =
    if (d.areas.size() > 0) d.areas else d.lastAreas

  pure def liveLinks(st: State): Set[Token] =
    st.drivers.keys().fold(Set(), (acc, id) =>
      match st.drivers.get(id).link { | Some(t) => acc.union(Set(t)) | None => acc })

  // What a secret link shows: the areas of the driver it currently belongs to, or nothing.
  pure def linkView(st: State, t: Token): Set[AreaId] =
    st.drivers.keys().fold(Set(), (acc, id) => {
      val d = st.drivers.get(id)
      if (d.link == Some(t)) acc.union(d.areas) else acc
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
    | AddDriver(x) => {
        val d = st.drivers.get(x._1)
        and {
          areaLive(st, x._2),
          or {
            d.status == NotCreated,
            d.status == Live and d.org == areaOrg(st, x._2) and not(d.areas.contains(x._2)),
          },
        }
      }
    | RemoveDriverFromArea(x) => st.drivers.get(x._1).areas.contains(x._2)
    | DeleteDriver(id) => st.drivers.get(id).status == Live
    | ReissueLink(id) => isSome(st.drivers.get(id).link)
    | SendConfirmations(a) => areaLive(st, a) and st.drivers.keys().exists(id => {
        val d = st.drivers.get(id)
        d.areas.contains(a) and not(d.emailSent)
      })
    | ResendConfirmation(id) => isSome(st.drivers.get(id).link)
    | ViewArea(a) => areaLive(st, a)
    | ViewStats(_) => true
    | UseCallCentre(_) => true
    | StartEvent(_) => true
  }

  // --- operations: the permission rule (0005 D1-D4, D8)

  pure def allowed(st: State, u: UserId, op: Op): bool = match op {
    | Assign(x) => governs(st, u, requiredScope(st, x))
    | Unassign(x) => governs(st, u, requiredScope(st, x))
    | SetStaffActive(x) => governs(st, u, OrgScope(x._2))
    | CreateRegion(x) => governs(st, u, OrgScope(x._2))
    | DeleteRegion(r) => governs(st, u, OrgScope(regionOrg(st, r)))
    | CreateArea(x) => governs(st, u, RegionScope(x._2))
    | DeleteArea(a) => governs(st, u, RegionScope(areaRegion(st, a)))
    // both the region it leaves and the region it joins
    | MoveArea(x) =>
        governs(st, u, RegionScope(areaRegion(st, x._1))) and governs(st, u, RegionScope(x._2))
    | AddDriver(x) => governs(st, u, AreaScope(x._2))
    | RemoveDriverFromArea(x) => governs(st, u, AreaScope(x._2))
    | DeleteDriver(id) => {
        val d = st.drivers.get(id)
        val t = deletionAreas(d)
        if (t.size() == 0) governs(st, u, OrgScope(d.org))
        else t.forall(a => governs(st, u, AreaScope(a)))
      }
    | ReissueLink(id) => st.drivers.get(id).areas.exists(a => governs(st, u, AreaScope(a)))
    | SendConfirmations(a) => governs(st, u, AreaScope(a))
    | ResendConfirmation(id) =>
        st.drivers.get(id).areas.exists(a => governs(st, u, AreaScope(a)))
    | ViewArea(a) => governs(st, u, AreaScope(a))
    | ViewStats(o) => governs(st, u, OrgScope(o)) or hasRoleOn(st, u, OrgViewer, OrgScope(o))
    | UseCallCentre(o) => governs(st, u, OrgScope(o)) or staffActive(st, u, o)
    | StartEvent(o) => governs(st, u, OrgScope(o))
  }

  // --- operations: effects

  pure def deleteArea(st: State, a: AreaId): State = {
    val st1 = { ...st,
      areas: st.areas.set(a, { ...st.areas.get(a), status: Deleted }),
      assignments: st.assignments.filter(x => x.scope != AreaScope(a)),
    }
    st1.drivers.keys().fold(st1, (acc, id) => {
      val d = acc.drivers.get(id)
      val acc2 = { ...acc, drivers: acc.drivers.set(id, { ...d, lastAreas: d.lastAreas.exclude(Set(a)) }) }
      if (d.areas.contains(a)) setDriverAreas(acc2, id, d.areas.exclude(Set(a))) else acc2
    })
  }

  pure def addDriver(st: State, id: DriverId, a: AreaId): State = {
    val d0 = st.drivers.get(id)
    val d = if (d0.status == NotCreated) { ...EMPTY_DRIVER, status: Live, org: areaOrg(st, a) } else d0
    setDriverAreas({ ...st, drivers: st.drivers.set(id, d) }, id, d.areas.union(Set(a)))
  }

  // D11: a new event ends last year's area-level assignments.
  pure def startEvent(st: State, o: OrgId): State = { ...st,
    drivers: st.drivers.keys().mapBy(id => {
      val d = st.drivers.get(id)
      if (d.status == Live and d.org == o) { ...endParticipation(d), lastAreas: d.areas } else d
    }),
    assignments: st.assignments.filter(x => not(x.role == AreaCoordinator and scopeOrg(st, x.scope) == o)),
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
    | AddDriver(x) => addDriver(st, x._1, x._2)
    | RemoveDriverFromArea(x) =>
        setDriverAreas(st, x._1, st.drivers.get(x._1).areas.exclude(Set(x._2)))
    | DeleteDriver(id) => { ...st, drivers: st.drivers.set(id,
        { ...endParticipation(st.drivers.get(id)), status: Deleted, lastAreas: Set() }) }
    | ReissueLink(id) => { ...st,
        drivers: st.drivers.set(id, { ...st.drivers.get(id), link: Some(st.nextToken) }),
        nextToken: st.nextToken + 1,
      }
    | SendConfirmations(a) => { ...st,
        drivers: st.drivers.keys().mapBy(id => {
          val d = st.drivers.get(id)
          if (d.areas.contains(a)) { ...d, emailSent: true } else d
        }),
      }
    | ResendConfirmation(id) =>
        { ...st, drivers: st.drivers.set(id, { ...st.drivers.get(id), emailSent: true }) }
    | ViewArea(_) => st
    | ViewStats(_) => st
    | UseCallCentre(_) => st
    | StartEvent(o) => startEvent(st, o)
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
    | AddDriver(x) => {
        val d = st.drivers.get(x._1)
        if (d.status == Live) Set(areaOrg(st, x._2), d.org) else Set(areaOrg(st, x._2))
      }
    | RemoveDriverFromArea(x) => Set(st.drivers.get(x._1).org, areaOrg(st, x._2))
    | DeleteDriver(id) => Set(st.drivers.get(id).org)
    | ReissueLink(id) => Set(st.drivers.get(id).org)
    | SendConfirmations(a) => Set(areaOrg(st, a))
    | ResendConfirmation(id) => Set(st.drivers.get(id).org)
    | ViewArea(a) => Set(areaOrg(st, a))
    | ViewStats(o) => Set(o)
    | UseCallCentre(o) => Set(o)
    | StartEvent(o) => Set(o)
  }

  pure def opDriverAreas(st: State, op: Op): Set[AreaId] = match op {
    | DeleteDriver(id) => deletionAreas(st.drivers.get(id))
    | ReissueLink(id) => st.drivers.get(id).areas
    | ResendConfirmation(id) => st.drivers.get(id).areas
    | _ => Set()
  }

  pure def opRegions(st: State, op: Op): Set[RegionId] = match op {
    | Assign(x) => match x.scope { | AreaScope(a) => Set(areaRegion(st, a)) | _ => Set() }
    | Unassign(x) => match x.scope { | AreaScope(a) => Set(areaRegion(st, a)) | _ => Set() }
    | CreateArea(x) => Set(x._2)
    | DeleteArea(a) => Set(areaRegion(st, a))
    | MoveArea(x) => Set(areaRegion(st, x._1), x._2)
    | _ => Set()
  }

  pure def opName(op: Op): str = match op {
    | Assign(_) => "Assign" | Unassign(_) => "Unassign" | SetStaffActive(_) => "SetStaffActive"
    | CreateRegion(_) => "CreateRegion" | DeleteRegion(_) => "DeleteRegion"
    | CreateArea(_) => "CreateArea" | DeleteArea(_) => "DeleteArea" | MoveArea(_) => "MoveArea"
    | AddDriver(_) => "AddDriver" | RemoveDriverFromArea(_) => "RemoveDriverFromArea"
    | DeleteDriver(_) => "DeleteDriver" | ReissueLink(_) => "ReissueLink"
    | SendConfirmations(_) => "SendConfirmations" | ResendConfirmation(_) => "ResendConfirmation"
    | ViewArea(_) => "ViewArea" | ViewStats(_) => "ViewStats" | UseCallCentre(_) => "UseCallCentre"
    | StartEvent(_) => "StartEvent"
  }

  // ------------------------------------------------------------------ state machine

  action init = all {
    s' = {
      assignments: PLATFORM_ADMINS.map(u => { user: u, role: PlatformAdmin, scope: Platform }),
      inactiveStaff: Set(),
      regions: REGIONS.mapBy(_ => { status: NotCreated, org: NO_ORG }),
      areas: AREAS.mapBy(_ => { status: NotCreated, region: NO_REGION }),
      drivers: DRIVERS.mapBy(_ => EMPTY_DRIVER),
      nextToken: 0,
    },
    lastOp' = None,
    revokedTokens' = Set(),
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
        targetOrgs: targetOrgs(s, op), driverAreas: opDriverAreas(s, op),
        opRegions: opRegions(s, op),
        changed: after != s,
      }),
      revokedTokens' = revokedTokens.union(liveLinks(s).exclude(liveLinks(after))),
      lastAction' = opName(op),
    }
  }

  // A driver confirms for this event through their secret link (no sign-in). Any token can
  // be tried, including old ones; only the driver's current link works.
  action driverConfirms(id: DriverId, t: Token): bool = {
    val d = s.drivers.get(id)
    all {
      d.status == Live,
      d.link == Some(t),
      not(d.confirmed),
      s' = { ...s, drivers: s.drivers.set(id, { ...d, confirmed: true }) },
      lastOp' = None,
      revokedTokens' = revokedTokens,
      lastAction' = "driverConfirms",
    }
  }

  val ALL_ASSIGNMENTS: Set[Assignment] =
    USERS.map(u => { user: u, role: PlatformAdmin, scope: Platform })
      .union(tuples(USERS, Set(OrgAdmin, OrgViewer, Staff), ORGS)
               .map(p => { user: p._1, role: p._2, scope: OrgScope(p._3) }))
      .union(tuples(USERS, REGIONS).map(p => { user: p._1, role: RegionCoordinator, scope: RegionScope(p._2) }))
      .union(tuples(USERS, AREAS).map(p => { user: p._1, role: AreaCoordinator, scope: AreaScope(p._2) }))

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
    { nondet u = actors.oneOf()  nondet d = DRIVERS.oneOf()  nondet a = AREAS.oneOf()
      act(u, RemoveDriverFromArea((d, a))) },
    { nondet u = actors.oneOf()  nondet d = DRIVERS.oneOf()  act(u, DeleteDriver(d)) },
    { nondet u = actors.oneOf()  nondet d = DRIVERS.oneOf()  act(u, ReissueLink(d)) },
    { nondet u = actors.oneOf()  nondet a = AREAS.oneOf()  act(u, SendConfirmations(a)) },
    { nondet u = actors.oneOf()  nondet d = DRIVERS.oneOf()  act(u, ResendConfirmation(d)) },
    { nondet u = actors.oneOf()  nondet a = AREAS.oneOf()  act(u, ViewArea(a)) },
    { nondet u = actors.oneOf()  nondet o = ORGS.oneOf()  act(u, ViewStats(o)) },
    { nondet u = actors.oneOf()  nondet o = ORGS.oneOf()  act(u, UseCallCentre(o)) },
    { nondet u = actors.oneOf()  nondet o = ORGS.oneOf()  act(u, StartEvent(o)) },
    { nondet d = DRIVERS.oneOf()  nondet t = 0.to(s.nextToken).oneOf()  driverConfirms(d, t) },
  }

  // ------------------------------------------------------------------ properties

  // --- State invariants

  // Every assignment pairs a role with its kind of scope.
  val assignmentsWellFormed = s.assignments.forall(x => wellFormed(x))

  // A user's non-platform assignments are all in one organization (0001).
  val oneOrgPerUser = USERS.forall(u => userOrgs(s, u).size() <= 1)

  // There is always someone who can fix things.
  val platformAdminExists = platformAdmins(s).size() >= 1

  // Nothing points at a region or area that isn't live.
  val structureConsistent = and {
    AREAS.forall(a => areaLive(s, a) implies regionLive(s, areaRegion(s, a))),
    s.assignments.forall(x => scopeLive(s, x.scope)),
    DRIVERS.forall(id => {
      val d = s.drivers.get(id)
      d.areas.union(d.lastAreas).forall(a => areaLive(s, a))
    }),
  }

  // A driver only ever works in areas of their own organization.
  val driverAreasInOrg = DRIVERS.forall(id => {
    val d = s.drivers.get(id)
    d.areas.union(d.lastAreas).forall(a => areaOrg(s, a) == d.org)
  })

  // D9: a driver has a link exactly when they have an area this event.
  val linkIffAreas = DRIVERS.forall(id => {
    val d = s.drivers.get(id)
    isSome(d.link) iff d.areas.size() > 0
  })

  // No two drivers share a link, so a link never shows someone else's areas.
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

  // Someone who is at most an area coordinator only manages drivers in their own areas.
  val areaCoordConfined = lastOpOk(rec =>
    (rec.actorRoles.intersect(ABOVE_AREA) == Set()) implies match rec.op {
      | AddDriver(x) => rec.actorAreas.contains(x._2)
      | RemoveDriverFromArea(x) => rec.actorAreas.contains(x._2)
      | SendConfirmations(a) => rec.actorAreas.contains(a)
      | ViewArea(a) => rec.actorAreas.contains(a)
      | DeleteDriver(_) => rec.driverAreas != Set() and rec.driverAreas.subseteq(rec.actorAreas)
      | ReissueLink(_) => rec.driverAreas.intersect(rec.actorAreas) != Set()
      | ResendConfirmation(_) => rec.driverAreas.intersect(rec.actorAreas) != Set()
      | ViewStats(_) => true
      | UseCallCentre(_) => true
      | _ => false
    })

  // Someone who is at most a region coordinator only changes areas, and appoints area
  // coordinators, within regions they coordinate; moving an area needs both regions.
  val regionCoordConfined = lastOpOk(rec =>
    (rec.actorRoles.intersect(Set(PlatformAdmin, OrgAdmin)) == Set() and
     rec.actorRoles.contains(RegionCoordinator)) implies match rec.op {
      | CreateArea(_) => rec.opRegions.subseteq(rec.actorRegions)
      | DeleteArea(_) => rec.opRegions.subseteq(rec.actorRegions)
      | MoveArea(_) => rec.opRegions.subseteq(rec.actorRegions)
      | Assign(x) => x.role == AreaCoordinator and rec.opRegions.subseteq(rec.actorRegions)
      | Unassign(x) => x.role == AreaCoordinator and rec.opRegions.subseteq(rec.actorRegions)
      | CreateRegion(_) => false
      | DeleteRegion(_) => false
      | SetStaffActive(_) => false
      | StartEvent(_) => false
      | _ => true   // driver operations are covered by the nesting and areaCoordConfined
    })

  // D11: right after a new event starts, the organization has no area coordinators and
  // no driver has an area or a link.
  val newEventClearsAreaLevel = lastOpOk(rec => match rec.op {
    | StartEvent(o) => and {
        s.assignments.forall(x => not(x.role == AreaCoordinator and scopeOrg(s, x.scope) == o)),
        DRIVERS.forall(id => s.drivers.get(id).org == o implies s.drivers.get(id).areas == Set()),
      }
    | _ => true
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
  val wRemoveDriver = lastAction == "RemoveDriverFromArea"
  val wDeleteDriver = lastAction == "DeleteDriver"
  val wReissueLink = lastAction == "ReissueLink"
  val wSendConfirmations = lastAction == "SendConfirmations"
  val wResendConfirmation = lastAction == "ResendConfirmation"
  val wViewArea = lastAction == "ViewArea"
  val wViewStats = lastAction == "ViewStats"
  val wUseCallCentre = lastAction == "UseCallCentre"
  val wStartEvent = lastAction == "StartEvent"
  val wDriverConfirms = lastAction == "driverConfirms"

  // Interesting situations
  def lastBy(roles: Set[Role], name: str): bool =
    lastOpOk(rec => rec.actorRoles == roles) and lastAction == name and isSome(lastOp)
  val wAreaCoordAddsDriver = lastBy(Set(AreaCoordinator), "AddDriver")
  val wRegionCoordAssigns = lastBy(Set(RegionCoordinator), "Assign")
  val wOrgAdminActs = lastOpOk(rec => rec.actorRoles == Set(OrgAdmin)) and isSome(lastOp)
  val wViewerViewsStats = lastBy(Set(OrgViewer), "ViewStats")
  val wStaffUsesCallCentre = lastBy(Set(Staff), "UseCallCentre")
  val wDriverInTwoAreas = DRIVERS.exists(id => s.drivers.get(id).areas.size() >= 2)
  val wDriverUsedAgain = DRIVERS.exists(id => {
    val d = s.drivers.get(id)
    d.areas.size() > 0 and d.lastAreas.size() > 0
  })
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
