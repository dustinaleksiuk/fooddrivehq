// -*- mode: Bluespec; -*-
/**
 * The food drive's routes: importing them, lending them to groups, and giving each one to a
 * route volunteer, who opens it with a secret link.
 *
 * Source: docs/decisions/0026 (and 0001, 0010, 0024 D1). One food drive; isolation between
 * food drives is in access.qnt. Who coordinates what comes from there too: here it is fixed
 * by constants, and the rule for each request is written out in `allowed`.
 *
 * Boundaries are abstract: a route's `shape` is just a version number, and `home` is the
 * area the import worked out from the boundaries. The geometry itself is covered by
 * ordinary tests, as are the route page, the map and the preview before an import.
 *
 * Like access.qnt (0014), requests from outside always happen and record an outcome; a
 * refused request changes nothing. Steps other modules trigger are guarded.
 *
 * Not here yet: text messages to volunteers and their opt-in, emailing the link, late
 * pickups on a route, drop-off locations.
 */
module routes {
  type Option[a] = Some(a) | None

  type UserId = str
  type RouteId = str       // the import's own id for a route (ROUTEID): stable between files
  type RegionId = str
  type AreaId = str
  type GroupId = str
  type VolunteerId = str
  type Token = int         // a secret link; issued from a counter, never reused
  type ImportId = int

  // What an import says about a route.
  type RouteData = {
    home: AreaId,          // NO_AREA when no area could be worked out
    shape: int,            // stands for the name and boundary
  }

  type Status = NotImported | Live | Removed   // Removed: missing from the last import, kept so
                                               // that a revert brings the same record back
  type Route = {
    status: Status,
    data: RouteData,
    loan: Option[GroupId],             // borrowed by this group until someone ends it
    volunteer: Option[VolunteerId],    // has the route this event
    link: Option[Token],               // the volunteer's link; there is one exactly while there's a volunteer
    lastVolunteer: Option[VolunteerId],// who had it before, offered for "assign again"
  }

  type Op =
    // imports. A file is a whole map; with replaceAll, routes missing from it are removed,
    // otherwise they stay as they are (a file covering only some regions).
    | ImportRoutes({ file: RouteId -> RouteData, replaceAll: bool })
    | RevertTo(ImportId)               // make the routes what they were right after that import
    | DeleteImport(ImportId)           // forget an old version
    // loans
    | LendRoute((RouteId, GroupId))    // also moves a loan from one group to another
    | EndLoan(RouteId)
    // the route's volunteer
    | AssignVolunteer((RouteId, VolunteerId))
    | TakeBack(RouteId)
    | ReplaceLink(RouteId)
    // reading
    | ViewRoute(RouteId)               // the coordinators' own page, not the volunteer's

  type Reason =
    | Forbidden
    | NotFound        // no such route, group or saved import (any more)
    | InOffSeason     // nobody gets a route in Off-season
    | HasVolunteer    // giving a route someone has to someone else, or changing its loan: take it back first
    | NoVolunteer     // replacing the link of a route nobody has
    | CurrentImport   // forgetting the version in use
    | LinkInvalid

  type Result = Ok | Refused(Reason)

  // ------------------------------------------------------------------ state

  const ROUTES: Set[RouteId]
  const AREA_REGION: AreaId -> RegionId
  const GROUP_REGION: GroupId -> RegionId
  const VOLUNTEERS: Set[VolunteerId]
  // Who coordinates what (access.qnt decides; here it never changes).
  const ADMINS: Set[UserId]                      // food drive and platform admins
  const REGION_COORDS: Set[(UserId, RegionId)]
  const AREA_COORDS: Set[(UserId, AreaId)]
  const GROUP_COORDS: Set[(UserId, GroupId)]
  const OUTSIDERS: Set[UserId]                   // signed in, with no role that reaches a route
  const MAX_IMPORTS: int                         // bounds the simulation only

  type State = {
    routes: RouteId -> Route,
    groups: Set[GroupId],                        // the live ones
    inEvent: bool,                               // Upcoming, Open or Closed; false in Off-season
    imports: ImportId -> (RouteId -> RouteData), // every live route right after that import
    current: ImportId,
    nextImport: ImportId,
    nextToken: Token,
  }

  var s: State
  var lastResult: Result
  // Ghost variables: observation only.
  var prev: State                                // the state before the last step
  type Caller = User((UserId, Op)) | Link(Token) | System
  var lastCaller: Caller
  var lastAction: str
  var shown: Set[RouteId]                        // what the last opened link showed

  // ------------------------------------------------------------------ helpers

  pure val NO_AREA: AreaId = ""
  pure val NO_DATA: RouteData = { home: NO_AREA, shape: 0 }
  pure val NEW_ROUTE: Route = {
    status: NotImported, data: NO_DATA, loan: None, volunteer: None, link: None, lastVolunteer: None,
  }

  pure def isSome(o: Option[a]): bool = match o { | Some(_) => true | None => false }

  pure def live(st: State, r: RouteId): bool = st.routes.get(r).status == Live
  pure def liveRoutes(st: State): Set[RouteId] = st.routes.keys().filter(r => live(st, r))
  pure def liveData(st: State): RouteId -> RouteData = liveRoutes(st).mapBy(r => st.routes.get(r).data)
  pure def liveLinks(st: State): Set[Token] =
    st.routes.keys().fold(Set(), (acc, r) =>
      match st.routes.get(r).link { | Some(t) => acc.union(Set(t)) | None => acc })
  pure def linkedRoutes(st: State, t: Token): Set[RouteId] =
    st.routes.keys().filter(r => st.routes.get(r).link == Some(t))

  // ------------------------------------------------------------------ who may do what

  def runsRegion(u: UserId, reg: RegionId): bool = ADMINS.contains(u) or REGION_COORDS.contains((u, reg))
  // A route with no home area is nobody's but the admins'.
  def runsHomeRegion(u: UserId, a: AreaId): bool =
    if (AREA_REGION.keys().contains(a)) runsRegion(u, AREA_REGION.get(a)) else ADMINS.contains(u)
  def runsArea(u: UserId, a: AreaId): bool = runsHomeRegion(u, a) or AREA_COORDS.contains((u, a))
  def runsGroup(u: UserId, g: GroupId): bool =
    runsRegion(u, GROUP_REGION.get(g)) or GROUP_COORDS.contains((u, g))

  // The home area always sees its route, lent or not; so does the group borrowing it.
  def maySee(u: UserId, route: Route): bool =
    runsArea(u, route.data.home) or match route.loan { | Some(g) => runsGroup(u, g) | None => false }

  // While a route is lent, its area's coordinators see it but only the group, and whoever
  // coordinates either region, gives it out.
  def mayGiveOut(u: UserId, route: Route): bool = match route.loan {
    | Some(g) => runsGroup(u, g) or runsHomeRegion(u, route.data.home)
    | None => runsArea(u, route.data.home)
  }

  def allowed(st: State, u: UserId, op: Op): bool = match op {
    | ImportRoutes(_) => ADMINS.contains(u)
    | RevertTo(_) => ADMINS.contains(u)
    | DeleteImport(_) => ADMINS.contains(u)
    // the route's own region decides, whichever region the group is in
    | LendRoute(x) => runsHomeRegion(u, st.routes.get(x._1).data.home)
    | EndLoan(r) => runsHomeRegion(u, st.routes.get(r).data.home)
    | AssignVolunteer(x) => mayGiveOut(u, st.routes.get(x._1))
    | TakeBack(r) => mayGiveOut(u, st.routes.get(r))
    | ReplaceLink(r) => mayGiveOut(u, st.routes.get(r))
    | ViewRoute(r) => maySee(u, st.routes.get(r))
  }

  pure def stateRefusal(st: State, op: Op): Option[Reason] = {
    pure def liveRoute(r: RouteId): Option[Reason] = if (live(st, r)) None else Some(NotFound)
    match op {
      | ImportRoutes(_) => None
      | RevertTo(i) => if (st.imports.keys().contains(i)) None else Some(NotFound)
      | DeleteImport(i) =>
          if (not(st.imports.keys().contains(i))) Some(NotFound)
          else if (i == st.current) Some(CurrentImport)
          else None
      // A loan starts, moves or ends only while nobody has the route.
      | LendRoute(x) =>
          if (not(live(st, x._1) and st.groups.contains(x._2))) Some(NotFound)
          else if (st.routes.get(x._1).loan == Some(x._2)) None            // a repeat
          else if (isSome(st.routes.get(x._1).volunteer)) Some(HasVolunteer)
          else None
      | EndLoan(r) =>
          if (not(live(st, r))) Some(NotFound)
          else if (isSome(st.routes.get(r).loan) and isSome(st.routes.get(r).volunteer)) Some(HasVolunteer)
          else None                                                        // not lent: a repeat
      | AssignVolunteer(x) =>
          if (not(live(st, x._1))) Some(NotFound)
          else if (not(st.inEvent)) Some(InOffSeason)
          else match st.routes.get(x._1).volunteer {
            | Some(v) => if (v == x._2) None else Some(HasVolunteer)   // the same one: a repeat
            | None => None
          }
      | TakeBack(r) => liveRoute(r)             // nobody has it: a repeat
      | ReplaceLink(r) =>
          if (not(live(st, r))) Some(NotFound)
          else if (isSome(st.routes.get(r).volunteer)) None else Some(NoVolunteer)
      | ViewRoute(r) => liveRoute(r)
    }
  }

  // Permission first, so nobody learns whether something outside their reach exists (0014).
  def refusal(st: State, u: UserId, op: Op): Option[Reason] =
    if (not(allowed(st, u, op))) Some(Forbidden) else stateRefusal(st, op)

  // ------------------------------------------------------------------ effects

  // The route has no volunteer any more; whoever had it is remembered when `remember`.
  pure def endAssignment(route: Route, remember: bool): Route = { ...route,
    volunteer: None, link: None,
    lastVolunteer: if (remember and isSome(route.volunteer)) route.volunteer else route.lastVolunteer,
  }

  // Make the live routes exactly `target`. A route that stays or comes back keeps its loan;
  // one that stays keeps its volunteer and link too. One that goes loses them.
  pure def applyRoutes(st: State, target: RouteId -> RouteData): State = { ...st,
    routes: st.routes.keys().mapBy(r => {
      val route = st.routes.get(r)
      if (target.keys().contains(r)) { ...route, status: Live, data: target.get(r) }
      else if (route.status == Live) { ...endAssignment(route, true), status: Removed }
      else route
    }),
  }

  pure def issueLink(st: State, r: RouteId, v: VolunteerId): State = { ...st,
    routes: st.routes.set(r, { ...st.routes.get(r), volunteer: Some(v), link: Some(st.nextToken) }),
    nextToken: st.nextToken + 1,
  }

  pure def apply(st: State, op: Op): State = match op {
    | ImportRoutes(x) => {
        val kept = if (x.replaceAll) Set() else liveRoutes(st).exclude(x.file.keys())
        val target = x.file.keys().union(kept).mapBy(r =>
          if (x.file.keys().contains(r)) x.file.get(r) else st.routes.get(r).data)
        { ...applyRoutes(st, target),
          // the whole result is saved, not the file, so a revert is exact for either kind
          imports: st.imports.put(st.nextImport, target),
          current: st.nextImport, nextImport: st.nextImport + 1 }
      }
    // The later versions stay, so a revert can itself be undone.
    | RevertTo(i) => { ...applyRoutes(st, st.imports.get(i)), current: i }
    | DeleteImport(i) => { ...st,
        imports: st.imports.keys().exclude(Set(i)).mapBy(k => st.imports.get(k)) }
    | LendRoute(x) => { ...st, routes: st.routes.set(x._1, { ...st.routes.get(x._1), loan: Some(x._2) }) }
    | EndLoan(r) => { ...st, routes: st.routes.set(r, { ...st.routes.get(r), loan: None }) }
    | AssignVolunteer(x) =>
        if (st.routes.get(x._1).volunteer == Some(x._2)) st else issueLink(st, x._1, x._2)
    | TakeBack(r) => { ...st, routes: st.routes.set(r, endAssignment(st.routes.get(r), false)) }
    | ReplaceLink(r) => match st.routes.get(r).volunteer {
        | Some(v) => issueLink(st, r, v)
        | None => st
      }
    | ViewRoute(_) => st
  }

  pure def opName(op: Op): str = match op {
    | ImportRoutes(_) => "ImportRoutes" | RevertTo(_) => "RevertTo" | DeleteImport(_) => "DeleteImport"
    | LendRoute(_) => "LendRoute" | EndLoan(_) => "EndLoan"
    | AssignVolunteer(_) => "AssignVolunteer" | TakeBack(_) => "TakeBack" | ReplaceLink(_) => "ReplaceLink"
    | ViewRoute(_) => "ViewRoute"
  }

  // ------------------------------------------------------------------ state machine

  // Version 0 is "no routes yet".
  pure def start(routeIds: Set[RouteId], groupIds: Set[GroupId]): State = {
    routes: routeIds.mapBy(_ => NEW_ROUTE), groups: groupIds, inEvent: false,
    imports: Map(0 -> Map()), current: 0, nextImport: 1, nextToken: 0,
  }

  action init = all {
    s' = start(ROUTES, GROUP_REGION.keys()),
    prev' = start(ROUTES, GROUP_REGION.keys()),
    lastResult' = Ok, lastCaller' = System, lastAction' = "init", shown' = Set(),
  }

  action act(u: UserId, op: Op): bool = {
    val result = match refusal(s, u, op) { | Some(x) => Refused(x) | None => Ok }
    all {
      s' = if (result == Ok) apply(s, op) else s,
      prev' = s,
      lastResult' = result,
      lastCaller' = User((u, op)),
      lastAction' = opName(op),
      shown' = Set(),
    }
  }

  // A volunteer, or anyone the link was shared with, opens the route's page. Any token can
  // be tried, old ones included.
  action openLink(t: Token): bool = all {
    s' = s, prev' = s,
    lastResult' = if (linkedRoutes(s, t) == Set()) Refused(LinkInvalid) else Ok,
    lastCaller' = Link(t),
    lastAction' = "openLink",
    shown' = linkedRoutes(s, t),
  }

  action system(name: str, after: State): bool = all {
    s' = after, prev' = s, lastResult' = Ok, lastCaller' = System, lastAction' = name, shown' = Set(),
  }

  // The FoodDrives module starts and ends events, and deletes groups (0024 D1).
  action startEvent = all { not(s.inEvent), system("startEvent", { ...s, inEvent: true }) }

  action enterOffSeason = all {
    s.inEvent,
    system("enterOffSeason", { ...s, inEvent: false,
      routes: s.routes.keys().mapBy(r => endAssignment(s.routes.get(r), true)) }),
  }

  // The routes it borrowed go back to their home areas. Whoever deletes the group chooses
  // whether their volunteers are cleared (the usual choice) or keep them.
  action deleteGroup(g: GroupId, clear: bool): bool = all {
    s.groups.contains(g),
    system(if (clear) "deleteGroupClearing" else "deleteGroupKeeping", { ...s, groups: s.groups.exclude(Set(g)),
      routes: s.routes.keys().mapBy(r =>
        if (s.routes.get(r).loan != Some(g)) s.routes.get(r)
        else if (clear) { ...endAssignment(s.routes.get(r), false), loan: None }
        else { ...s.routes.get(r), loan: None }) }),
  }

  val USERS: Set[UserId] = ADMINS.union(OUTSIDERS)
    .union(REGION_COORDS.map(p => p._1)).union(AREA_COORDS.map(p => p._1)).union(GROUP_COORDS.map(p => p._1))

  // Simulation only (0014 D8): with ahead, take only requests that go ahead.
  action request(u: UserId, op: Op, ahead: bool): bool = all {
    ahead implies refusal(s, u, op) == None,
    act(u, op),
  }

  action requests(ahead: bool): bool = any {
    { nondet u = (if (ahead) ADMINS else USERS).oneOf()
      nondet ids = ROUTES.powerset().oneOf()
      nondet home = ROUTES.setOfMaps(AREA_REGION.keys().union(Set(NO_AREA))).oneOf()
      nondet shape = 1.to(2).oneOf()
      nondet all_ = Set(true, false).oneOf()
      all {
        s.nextImport <= MAX_IMPORTS,
        request(u, ImportRoutes({ file: ids.mapBy(r => { home: home.get(r), shape: shape }), replaceAll: all_ }), ahead),
      } },
    { nondet u = USERS.oneOf()  nondet i = 0.to(MAX_IMPORTS).oneOf()
      nondet op = Set(RevertTo(i), DeleteImport(i)).oneOf()
      request(u, op, ahead) },
    { nondet u = USERS.oneOf()  nondet r = ROUTES.oneOf()  nondet g = GROUP_REGION.keys().oneOf()
      request(u, LendRoute((r, g)), ahead) },
    { nondet u = USERS.oneOf()  nondet r = ROUTES.oneOf()  nondet v = VOLUNTEERS.oneOf()
      request(u, AssignVolunteer((r, v)), ahead) },
    { nondet u = USERS.oneOf()  nondet r = ROUTES.oneOf()
      nondet op = Set(EndLoan(r), TakeBack(r), ReplaceLink(r), ViewRoute(r)).oneOf()
      request(u, op, ahead) },
    { nondet t = (if (ahead) liveLinks(s) else 0.to(s.nextToken)).oneOf()  openLink(t) },
  }

  action step = any {
    requests(true), requests(true), requests(false),
    any { startEvent, enterOffSeason, 
      { nondet g = GROUP_REGION.keys().oneOf()  nondet clear = Set(true, false).oneOf()  deleteGroup(g, clear) } },
  }

  // ------------------------------------------------------------------ properties

  pure val DELETE_GROUP = Set("deleteGroupClearing", "deleteGroupKeeping")
  def route(r: RouteId): Route = s.routes.get(r)
  def before(r: RouteId): Route = prev.routes.get(r)

  // --- State invariants

  // A link exists exactly while someone has the route, and nobody has one that isn't live or
  // in Off-season.
  val linkMeansVolunteer = ROUTES.forall(r => and {
    isSome(route(r).link) == isSome(route(r).volunteer),
    isSome(route(r).link) implies (route(r).status == Live and s.inEvent),
  })

  val linksUnique = tuples(ROUTES, ROUTES).forall(p =>
    (p._1 != p._2 and isSome(route(p._1).link)) implies route(p._1).link != route(p._2).link)

  val loansToLiveGroups = ROUTES.forall(r =>
    match route(r).loan { | Some(g) => s.groups.contains(g) | None => true })

  // The routes in use are exactly the version that says it is current. With RevertTo this
  // makes a revert exact, whatever kinds of import came after it.
  val routesMatchCurrentImport =
    s.imports.keys().contains(s.current) and liveData(s) == s.imports.get(s.current)

  // --- What a step may change

  // Asked of the last step when a signed-in user's request went ahead.
  def okBy(pred: (UserId, Op) => bool): bool = match lastCaller {
    | User(x) => lastResult == Ok implies pred(x._1, x._2)
    | _ => true
  }

  val refusedChangesNothing = lastResult != Ok implies s == prev

  // A saved version never changes; only DeleteImport loses one.
  val savedImportsKept = prev.imports.keys().forall(i =>
    if (s.imports.keys().contains(i)) s.imports.get(i) == prev.imports.get(i)
    else lastAction == "DeleteImport")

  // An import or a revert leaves the volunteer and link of every route that stays alone.
  val importKeepsVolunteers = Set("ImportRoutes", "RevertTo").contains(lastAction) implies
    ROUTES.forall(r => (before(r).status == Live and route(r).status == Live) implies
      (route(r).volunteer == before(r).volunteer and route(r).link == before(r).link))

  // Only a file said to be the whole set removes routes.
  val partialImportRemovesNothing = okBy((_, op) => match op {
    | ImportRoutes(x) => not(x.replaceAll) implies liveRoutes(prev).subseteq(liveRoutes(s))
    | _ => true
  })

  // A loan lasts until someone ends or moves it, or the group goes: not at Off-season, not
  // by an import, not even while the route is gone.
  val loansChangeOnPurpose = ROUTES.forall(r => route(r).loan != before(r).loan implies
    Set("LendRoute", "EndLoan").union(DELETE_GROUP).contains(lastAction))

  // Someone's route is never lent, moved to another group or called back under them; only
  // deleting its group can do that.
  val loansChangeOnlyWhenFree = ROUTES.forall(r =>
    (route(r).loan != before(r).loan and not(DELETE_GROUP.contains(lastAction))) implies
      (before(r).volunteer == None and route(r).volunteer == None))

  // Deleting a group touches only the routes it borrowed, and clears their volunteers or
  // leaves them and their links alone, as chosen.
  val deleteGroupAsChosen = DELETE_GROUP.contains(lastAction) implies ROUTES.forall(r =>
    if (lentTo(r).exists(g => not(s.groups.contains(g))) and lastAction == "deleteGroupClearing")
      route(r).volunteer == None and route(r).link == None
    else route(r).volunteer == before(r).volunteer and route(r).link == before(r).link)

  // A new volunteer never gets a link that existed before, so an old link never opens a
  // route again (tokens below nextToken have all been issued).
  val newLinksAreNew = liveLinks(s).exclude(liveLinks(prev)).forall(t => t >= prev.nextToken)

  // Nobody's route is silently given to someone else.
  val volunteerNeverSwapped = ROUTES.forall(r =>
    (isSome(before(r).volunteer) and isSome(route(r).volunteer)) implies route(r).volunteer == before(r).volunteer)

  // A link shows its one route, and only while that route is the holder's.
  val linkShowsItsRoute = match lastCaller {
    | Link(t) => if (lastResult == Ok) shown.size() == 1 and shown.forall(r => route(r).link == Some(t) and live(s, r))
                 else shown == Set() and not(liveLinks(s).contains(t))
    | _ => true
  }

  // --- Cross-checks on who did it, written independently of `allowed`

  // The user's own areas, groups and regions, without the nesting `allowed` uses.
  def areasOf(u: UserId): Set[AreaId] = AREA_COORDS.filter(p => p._1 == u).map(p => p._2)
  def groupsOf(u: UserId): Set[GroupId] = GROUP_COORDS.filter(p => p._1 == u).map(p => p._2)
  def isAdmin(u: UserId): bool = ADMINS.contains(u)
  def isRegionCoord(u: UserId): bool = REGION_COORDS.exists(p => p._1 == u)
  def lentTo(r: RouteId): Set[GroupId] = match before(r).loan { | Some(g) => Set(g) | None => Set() }

  def givesOut(op: Op): Set[RouteId] = match op {
    | AssignVolunteer(x) => Set(x._1) | TakeBack(r) => Set(r) | ReplaceLink(r) => Set(r) | _ => Set()
  }

  val onlyAdminsImport = okBy((u, op) =>
    Set("ImportRoutes", "RevertTo", "DeleteImport").contains(opName(op)) implies isAdmin(u))

  // Area and group coordinators never lend routes or end loans.
  val onlyRegionsLend = okBy((u, op) =>
    Set("LendRoute", "EndLoan").contains(opName(op)) implies (isAdmin(u) or isRegionCoord(u)))

  // An area coordinator gives out their own area's routes while they are not lent; a group
  // coordinator the ones lent to their group.
  val giveOutConfined = okBy((u, op) => (not(isAdmin(u)) and not(isRegionCoord(u))) implies
    givesOut(op).forall(r =>
      if (lentTo(r) == Set()) areasOf(u).contains(before(r).data.home)
      else lentTo(r).subseteq(groupsOf(u))))

  // A region coordinator only touches routes that are in their region or lent into it, and
  // changes the loans only of those in their region.
  val regionConfined = okBy((u, op) => (not(isAdmin(u)) and isRegionCoord(u)) implies {
    val touched = givesOut(op).union(match op {
      | LendRoute(x) => Set(x._1) | EndLoan(r) => Set(r) | ViewRoute(r) => Set(r) | _ => Set() })
    touched.forall(r => REGION_COORDS.exists(p => p._1 == u and or {
      AREA_REGION.keys().exists(a => a == before(r).data.home and AREA_REGION.get(a) == p._2),
      lentTo(r).exists(g => GROUP_REGION.get(g) == p._2) and not(Set("LendRoute", "EndLoan").contains(opName(op))),
    }))
  })

  // The home area's coordinators can always see the route, above all when it is lent.
  val homeAlwaysSees = match lastCaller {
    | User(x) => match x._2 {
        | ViewRoute(r) => areasOf(x._1).contains(before(r).data.home) implies lastResult != Refused(Forbidden)
        | _ => true
      }
    | _ => true
  }

  val outsidersGetNothing = okBy((u, _) => not(OUTSIDERS.contains(u)))

  // --- Witnesses (each should be reached in > 0 traces)

  def done(name: str): bool = lastAction == name and lastResult == Ok
  def refused(x: Reason): bool = lastResult == Refused(x)
  val wImport = done("ImportRoutes")
  val wImportRemovesAssigned = done("ImportRoutes") and
    ROUTES.exists(r => isSome(before(r).volunteer) and route(r).status == Removed)
  val wPartialImport = okBy((_, op) => match op {
    | ImportRoutes(x) => not(x.replaceAll) and liveRoutes(prev).exclude(x.file.keys()) != Set()
    | _ => false }) and done("ImportRoutes")
  val wHomeChangesWhileAssigned = done("ImportRoutes") and
    ROUTES.exists(r => isSome(route(r).volunteer) and route(r).data.home != before(r).data.home)
  val wRevert = done("RevertTo") and s != prev
  val wRevertRestoresRoute = done("RevertTo") and
    ROUTES.exists(r => before(r).status == Removed and route(r).status == Live and isSome(route(r).loan))
  val wDeleteImport = done("DeleteImport")
  val wLend = done("LendRoute")
  val wEndLoan = done("EndLoan") and s != prev
  val wAssign = done("AssignVolunteer") and s != prev
  val wAssignAgain = wAssign and ROUTES.exists(r =>
    isSome(before(r).lastVolunteer) and before(r).volunteer == None and route(r).volunteer == before(r).lastVolunteer)
  val wTakeBack = done("TakeBack") and s != prev
  val wReplaceLink = done("ReplaceLink")
  val wAreaAssigns = wAssign and okBy((u, _) => areasOf(u) != Set())
  val wGroupAssigns = wAssign and okBy((u, _) => groupsOf(u) != Set())
  val wAreaSeesLent = done("ViewRoute") and okBy((u, op) => match op {
    | ViewRoute(r) => lentTo(r) != Set() and areasOf(u) != Set() | _ => false })
  val wAreaCannotAssignLent = refused(Forbidden) and match lastCaller {
    | User(x) => match x._2 {
        | AssignVolunteer(y) => lentTo(y._1) != Set() and areasOf(x._1).contains(before(y._1).data.home)
        | _ => false }
    | _ => false }
  val wOpenLink = done("openLink")
  val wOldLinkRefused = refused(LinkInvalid) and match lastCaller {
    | Link(t) => t < s.nextToken | _ => false }
  val wStartEvent = done("startEvent")
  val wOffSeasonEndsLinks = done("enterOffSeason") and liveLinks(prev) != Set()
  val wDeleteGroupClears = done("deleteGroupClearing") and ROUTES.exists(r => route(r).volunteer != before(r).volunteer)
  val wDeleteGroupKeeps = done("deleteGroupKeeping") and
    ROUTES.exists(r => route(r).loan != before(r).loan and isSome(route(r).volunteer))
  // The home region lends to another region's group
  val wLendAcrossRegions = done("LendRoute") and okBy((u, op) => not(isAdmin(u)) and match op {
    | LendRoute(x) => not(REGION_COORDS.contains((u, GROUP_REGION.get(x._2)))) | _ => false })
  val wLoanNeedsFreeRoute = refused(HasVolunteer) and match lastCaller {
    | User(x) => Set("LendRoute", "EndLoan").contains(opName(x._2)) | _ => false }
  val wForbidden = refused(Forbidden)
  val wNotFound = refused(NotFound)
  val wInOffSeason = refused(InOffSeason)
  val wHasVolunteer = refused(HasVolunteer)
  val wNoVolunteer = refused(NoVolunteer)
  val wCurrentImport = refused(CurrentImport)
}

// Two regions: north (areas a1, a2, group g1) and south (area a3, group g2).
module routes_small {
  import routes(
    ROUTES = Set("r1", "r2", "r3"),
    AREA_REGION = Map("a1" -> "north", "a2" -> "north", "a3" -> "south"),
    GROUP_REGION = Map("g1" -> "north", "g2" -> "south"),
    VOLUNTEERS = Set("vera", "walt"),
    ADMINS = Set("olive"),
    REGION_COORDS = Set(("rita", "north")),
    AREA_COORDS = Set(("ann", "a1")),
    GROUP_COORDS = Set(("gus", "g1")),
    OUTSIDERS = Set("sam"),
    MAX_IMPORTS = 4
  ).*
}
