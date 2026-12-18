// -*- mode: Bluespec; -*-
/**
 * Late-pickup system for Food Drive HQ: the behaviour the NEW system must have.
 *
 * Derived from legacy/rails_pickups.qnt (a model of the current Rails app) with:
 *   0002 D1  a save from a stale edit page is rejected (optimistic concurrency)
 *   0002 D2  drivers can only claim or release a pickup while it is ReadyForPickup
 *   0002 D3  staff may record a pickup as finished without a driver (allowed)
 *   0002 D4  calls and texts only create pickups while the organization is Open
 *   0004     the organization owns the phase (Upcoming, Open, Closed, Off-season); events
 *            carry optional dates that always win; Off-season ends the event and purges
 *   0005 D16 a pickup may have a driver but no area only through a confirmed save
 *   0011     staff create pickups by hand in Upcoming (for testing) and Open; purged
 *            pickups are frozen; changed dates must lie in the future
 *
 * Vocabulary: area = Rails "ward", staff = call-centre user. One organization; its events
 * follow one another. Time is counted in whole days (`today`).
 */
module pickups {
  type Option[a] = Some(a) | None

  type PickupId = int
  type AreaId = str
  type DriverId = str
  type StaffId = str
  type EventId = int
  type Day = int

  const PICKUPS: Set[PickupId]
  const AREAS: Set[AreaId]
  const DRIVER_AREA: DriverId -> AreaId  // a driver record belongs to one area (0010 D1)
  const STAFF: Set[StaffId]               // users with call-centre or admin access
  const TEXT_CREATES_PICKUP: bool         // CallResponse#create_pickup_from_text_message
  const EVENTS: Set[EventId]              // ids available for new events
  const LAST_DAY: Day                     // the simulation's days run from 0 to LAST_DAY

  // 0004 D1: the organization's phase. Upcoming, Open and Closed have a current event;
  // Off-season has none.
  type Phase = Upcoming | Open | Closed | OffSeason

  // 0004 D4: the current event's optional dates.
  type Dates = { openAt: Option[Day], closedAt: Option[Day], offSeasonAt: Option[Day] }

  // NotCreated / Deleted are modelling slots, not Rails statuses.
  type Status =
    | NotCreated
    | AwaitingArea     // ready_for_ward_assignment
    | Ignored          // ignored_by_call_centre_staff
    | ReadyForPickup   // ready_for_pickup
    | PickedUp         // picked_up
    | WillNotPickUp    // will_not_pick_up
    | Deleted

  type Reason =
    | NoReason
    // call-centre reasons
    | EmptyMessage | Duplicate | CouldNotUnderstand | CallCentreOther
    // driver reasons
    | AddressNotFound | FoodNotFound | WrongArea | DriverOther

  type Source = Call | Text | Manual

  // The call-centre workflow form does not post driver or staff; the admin form does.
  type Workflow = CallCentreForm | AdminForm

  type Pickup = {
    event: EventId,
    status: Status,
    reason: Reason,
    area: Option[AreaId],
    driver: Option[DriverId],
    staff: Option[StaffId],   // call_centre_user: who must assign the area
    hasLocation: bool,        // address typed in (the address text itself is abstracted)
    source: Source,
    // 0004 D8: donor data (address, phone number, recording, text) removed. Status, area,
    // driver and reason stay for stats.
    purged: bool,
  }

  // An open edit page: what the staff member loaded, which is what the form will re-post.
  type Form = { pickup: PickupId, workflow: Workflow, snapshot: Pickup }

  type State = {
    phase: Phase,
    current: Option[EventId],
    usedEvents: Set[EventId],
    dates: Dates,                       // of the current event; all None in Off-season
    today: Day,
    pickups: PickupId -> Pickup,
    activeStaff: Set[StaffId],          // users.active_call_centre_person
    forms: StaffId -> Option[Form],
  }

  // Ghost state: observation only, it never influences behaviour.
  type Ghost = {
    lostUpdates: Set[PickupId],         // a form save silently reverted someone else's change
    badCreates: Set[PickupId],          // created in a phase that doesn't allow it, or off the current event
    purgedWhileRunning: bool,           // a pickup was purged while Upcoming or Open
    frozenChanged: Set[PickupId],       // a purged pickup changed afterwards
    unconfirmedNoArea: Set[PickupId],   // driver without area reached without confirmation
    missedDate: bool,                   // a date arrived and its phase was not set
  }

  var s: State
  var ghost: Ghost
  var lastAction: str

  // ---------------------------------------------------------------- functional layer

  pure val ALL_STATUSES = Set(AwaitingArea, Ignored, ReadyForPickup, PickedUp, WillNotPickUp)
  pure val CC_REASONS = Set(EmptyMessage, Duplicate, CouldNotUnderstand, CallCentreOther)
  pure val DRIVER_REASONS = Set(AddressNotFound, FoodNotFound, WrongArea, DriverOther)
  pure val ALL_REASONS = Set(NoReason).union(CC_REASONS).union(DRIVER_REASONS)
  pure val NO_DATES: Dates = { openAt: None, closedAt: None, offSeasonAt: None }

  pure val EMPTY_PICKUP: Pickup = {
    event: 0, status: NotCreated, reason: NoReason, area: None, driver: None, staff: None,
    hasLocation: false, source: Manual, purged: false,
  }

  pure def isLive(p: Pickup): bool = p.status != NotCreated and p.status != Deleted

  pure def isSome(o: Option[a]): bool = match o { | Some(_) => true | None => false }

  pure def reasonOk(status: Status, reason: Reason): bool = match status {
    | Ignored => CC_REASONS.contains(reason)
    | WillNotPickUp => DRIVER_REASONS.contains(reason)
    | _ => reason == NoReason
  }

  pure def driverWithoutArea(p: Pickup): bool = isSome(p.driver) and not(isSome(p.area))

  // Pickup validity (carried over from app/models/pickup.rb). A save is rejected unless these hold.
  def isValid(p: Pickup): bool = and {
    p.status == ReadyForPickup implies isSome(p.area),
    p.status == AwaitingArea implies not(isSome(p.area)),
    (p.status == AwaitingArea or p.status == Ignored) implies not(isSome(p.driver)),
    reasonOk(p.status, p.reason),
    isSome(p.area) implies p.hasLocation,
    match p.driver {
      | Some(d) => match p.area { | Some(a) => DRIVER_AREA.get(d) == a | None => true }
      | None => true
    },
  }

  // Anyone may act on a pickup only while it is live, unpurged and on the current event.
  pure def actionable(st: State, p: Pickup): bool =
    isLive(p) and not(p.purged) and st.current == Some(p.event)

  // 0004 D4: the dates that are set must be in order (strictly increasing).
  pure def before(a: Option[Day], b: Option[Day]): bool = match a {
    | Some(x) => match b { | Some(y) => x < y | None => true }
    | None => true
  }
  pure def datesInOrderOf(d: Dates): bool =
    before(d.openAt, d.closedAt) and before(d.closedAt, d.offSeasonAt)
      and before(d.openAt, d.offSeasonAt)

  // 0011: a date that is set or changed must lie in the future; clearing is always allowed.
  pure def dateChangeOk(today: Day, old: Option[Day], new: Option[Day]): bool =
    new == old or match new { | Some(d) => d > today | None => true }

  // 0004 D8: purge every pickup of event e (deleted ones too).
  pure def purgeEvent(ps: PickupId -> Pickup, e: EventId): PickupId -> Pickup =
    ps.keys().mapBy(id => {
      val p = ps.get(id)
      if (p.status != NotCreated and p.event == e) { ...p, purged: true } else p
    })

  // 0004 D7: Off-season ends the current event and purges its donor data.
  pure def enterOffSeason(st: State): State = match st.current {
    | Some(e) => { ...st, phase: OffSeason, current: None, dates: NO_DATES,
                   pickups: purgeEvent(st.pickups, e) }
    | None => st
  }

  // Number of pickups a staff member still has to assign an area to.
  pure def workload(st: State, staff: StaffId): int =
    st.pickups.keys().filter(id => {
      val p = st.pickups.get(id)
      p.status == AwaitingArea and p.staff == Some(staff)
    }).size()

  // An active staff member with the least
  // outstanding work (random among ties). Empty when nobody is active.
  pure def leastLoaded(st: State): Set[StaffId] = {
    val loads = st.activeStaff.map(x => workload(st, x))
    st.activeStaff.filter(x => loads.forall(l => workload(st, x) <= l))
  }

  pure def assigneeChoices(st: State): Set[Option[StaffId]] =
    if (st.activeStaff.size() == 0) Set(None) else leastLoaded(st).map(x => Some(x))

  pure def newInbound(e: EventId, source: Source, assignee: Option[StaffId]): Pickup =
    { ...EMPTY_PICKUP, event: e, status: AwaitingArea, staff: assignee, source: source }

  pure def eventOr0(o: Option[EventId]): EventId = match o { | Some(e) => e | None => 0 }

  // A form save posts every field shown on the page.
  pure def applyFormSave(current: Pickup, f: Form,
                         status: Status, reason: Reason, area: Option[AreaId],
                         hasLocation: bool, driver: Option[DriverId],
                         staff: Option[StaffId]): Pickup =
    // The posted status is authoritative.
    val base = { ...current, status: status, reason: reason, area: area,
                 hasLocation: hasLocation }
    match f.workflow {
      | CallCentreForm => base
      | AdminForm => { ...base, driver: driver, staff: staff }
    }

  // Only used behind an isSome guard; the dummy is never acted on.
  def formOrDummy(o: Option[Form]): Form = match o {
    | Some(f) => f
    | None => { pickup: PICKUPS.fold(0, (acc, i) => i), workflow: CallCentreForm,
                snapshot: EMPTY_PICKUP }
  }

  // Did the save overwrite a concurrent change with the stale value from the page?
  pure def revertsConcurrentChange(current: Pickup, f: Form, saved: Pickup): bool = or {
    current.status != f.snapshot.status and saved.status == f.snapshot.status,
    current.reason != f.snapshot.reason and saved.reason == f.snapshot.reason,
    current.area != f.snapshot.area and saved.area == f.snapshot.area,
    current.driver != f.snapshot.driver and saved.driver == f.snapshot.driver,
    current.staff != f.snapshot.staff and saved.staff == f.snapshot.staff,
  }

  // --- Ghost bookkeeping, written independently of the guards so that a wrong guard shows up.

  // Phases in which a pickup from this source may be created (0002 D4, 0011).
  pure def phaseAllowsCreate(ph: Phase, src: Source): bool = match src {
    | Manual => ph == Upcoming or ph == Open
    | _ => ph == Open
  }

  def frozenChanges(before: PickupId -> Pickup, after: PickupId -> Pickup): Set[PickupId] =
    PICKUPS.filter(id => before.get(id).purged and after.get(id) != before.get(id))

  def newlyPurged(before: PickupId -> Pickup, after: PickupId -> Pickup): bool =
    PICKUPS.exists(id => not(before.get(id).purged) and after.get(id).purged)

  // ---------------------------------------------------------------- state machine

  action init = all {
    s' = {
      phase: OffSeason,
      current: None,
      usedEvents: Set(),
      dates: NO_DATES,
      today: 0,
      pickups: PICKUPS.mapBy(_ => EMPTY_PICKUP),
      activeStaff: Set(),
      forms: STAFF.mapBy(_ => None),
    },
    ghost' = { lostUpdates: Set(), badCreates: Set(), purgedWhileRunning: false,
               frozenChanged: Set(), unconfirmedNoArea: Set(), missedDate: false },
    lastAction' = "init",
  }

  // Every step goes through here, so the frozen and purge checks see every change.
  action commit(st: State, g: Ghost, label: str): bool = all {
    s' = st,
    ghost' = { ...g,
      frozenChanged: g.frozenChanged.union(frozenChanges(s.pickups, st.pickups)),
      purgedWhileRunning: g.purgedWhileRunning or
        ((st.phase == Upcoming or st.phase == Open) and newlyPurged(s.pickups, st.pickups)),
    },
    lastAction' = label,
  }

  action create(id: PickupId, p: Pickup, label: str): bool = commit(
    { ...s, pickups: s.pickups.set(id, p) },
    { ...ghost, badCreates:
        if (phaseAllowsCreate(s.phase, p.source) and s.current == Some(p.event))
          ghost.badCreates else ghost.badCreates.union(Set(id)) },
    label)

  action update(id: PickupId, p: Pickup, label: str): bool =
    commit({ ...s, pickups: s.pickups.set(id, p) }, ghost, label)

  // --- Organization admin: events, phases, dates, purge (0004)

  // The only way out of Off-season: a new event, which starts in Upcoming (D7).
  action createEvent(e: EventId): bool = all {
    s.phase == OffSeason,
    not(s.usedEvents.contains(e)),
    commit({ ...s, phase: Upcoming, current: Some(e), dates: NO_DATES,
                   usedEvents: s.usedEvents.union(Set(e)) }, ghost, "createEvent"),
  }

  // D6: manual moves are free among Upcoming, Open and Closed. (Offering to clear a date
  // that would undo the move, D5, is UI.)
  action setPhase(ph: Phase): bool = all {
    s.phase != OffSeason,
    ph != OffSeason,
    ph != s.phase,
    commit({ ...s, phase: ph }, ghost, "setPhase"),
  }

  // D7: by hand, after an "are you sure?".
  action enterOffSeasonByHand: bool = all {
    s.phase != OffSeason,
    commit(enterOffSeason(s), ghost, "enterOffSeasonByHand"),
  }

  // D8: an admin may purge by hand in Closed.
  action purgeByHand: bool = all {
    s.phase == Closed,
    commit({ ...s, pickups: purgeEvent(s.pickups, eventOr0(s.current)) }, ghost,
           "purgeByHand"),
  }

  // D4 + 0011: save the event's dates.
  action setDates(d: Dates): bool = all {
    s.phase != OffSeason,
    d != s.dates,
    dateChangeOk(s.today, s.dates.openAt, d.openAt),
    dateChangeOk(s.today, s.dates.closedAt, d.closedAt),
    dateChangeOk(s.today, s.dates.offSeasonAt, d.offSeasonAt),
    datesInOrderOf(d),
    commit({ ...s, dates: d }, ghost, "setDates"),
  }

  // A day passes. D5: a date that arrives sets its phase, whatever the phase is. Dates are
  // strictly ordered, so at most one arrives on a given day.
  action tick: bool = {
    val day = s.today + 1
    val d = s.dates
    val st1 = { ...s, today: day }
    val st2 =
      if (d.offSeasonAt == Some(day)) enterOffSeason(st1)
      else if (d.closedAt == Some(day)) { ...st1, phase: Closed }
      else if (d.openAt == Some(day)) { ...st1, phase: Open }
      else st1
    val label =
      if (d.offSeasonAt == Some(day)) "offSeasonByDate"
      else if (d.closedAt == Some(day)) "closedByDate"
      else if (d.openAt == Some(day)) "openByDate"
      else "tick"
    val missed = or {
      d.openAt == Some(day) and st2.phase != Open,
      d.closedAt == Some(day) and st2.phase != Closed,
      d.offSeasonAt == Some(day) and st2.phase != OffSeason,
    }
    all {
      s.today < LAST_DAY,
      commit(st2, { ...ghost, missedDate: ghost.missedDate or missed }, label),
    }
  }

  action toggleActive(x: StaffId): bool = commit(
    { ...s, activeStaff:
      if (s.activeStaff.contains(x)) s.activeStaff.exclude(Set(x))
      else s.activeStaff.union(Set(x)) },
    ghost, "toggleActive")

  // --- Twilio webhooks. 0002 D4: only while Open; otherwise the caller gets whatever the
  // phase is configured to say (0004 D3, not modelled) and nothing is recorded.

  action receiveCall(id: PickupId, assignee: Option[StaffId]): bool = all {
    s.phase == Open,
    s.pickups.get(id).status == NotCreated,
    assigneeChoices(s).contains(assignee),
    create(id, newInbound(eventOr0(s.current), Call, assignee), "receiveCall"),
  }

  action receiveText(id: PickupId, assignee: Option[StaffId]): bool = all {
    TEXT_CREATES_PICKUP,
    s.phase == Open,
    s.pickups.get(id).status == NotCreated,
    assigneeChoices(s).contains(assignee),
    create(id, newInbound(eventOr0(s.current), Text, assignee), "receiveText"),
  }

  // --- Staff

  // 0011: staff create by hand in Upcoming (for testing) and Open; status follows the area.
  action staffCreate(id: PickupId, area: Option[AreaId], hasLocation: bool): bool = {
    val p = { ...EMPTY_PICKUP, event: eventOr0(s.current), area: area,
              hasLocation: hasLocation, source: Manual,
              status: if (isSome(area)) ReadyForPickup else AwaitingArea }
    all {
      s.phase == Upcoming or s.phase == Open,
      s.pickups.get(id).status == NotCreated,
      isValid(p),
      create(id, p, "staffCreate"),
    }
  }

  // Load the edit page; the save happens later.
  action openForm(x: StaffId, id: PickupId, wf: Workflow): bool = all {
    actionable(s, s.pickups.get(id)),
    commit({ ...s, forms: s.forms.set(x, Some({ pickup: id, workflow: wf,
                                                  snapshot: s.pickups.get(id) })) },
           ghost, "openForm"),
  }

  // Save the edit page. The posted values are free choices of the user. `confirmed` is the
  // answer to "save with a driver but no area?" (0005 D16); the question is asked only when
  // the save would leave the pickup with a driver but no area and it didn't have that before.
  action saveForm(x: StaffId, status: Status, reason: Reason, area: Option[AreaId],
                  hasLocation: bool, driver: Option[DriverId],
                  staff: Option[StaffId], confirmed: bool): bool = {
    val f = formOrDummy(s.forms.get(x))
    val current = s.pickups.get(f.pickup)
    val saved = applyFormSave(current, f, status, reason, area, hasLocation, driver, staff)
    val introducesNoArea = driverWithoutArea(saved) and not(driverWithoutArea(current))
    all {
      isSome(s.forms.get(x)),
      actionable(s, current),
      // 0002 D1: the pickup must be unchanged since the page was loaded, else the save is
      // rejected and the user reloads (openForm again).
      current == f.snapshot,
      // call-centre form only offers these statuses (plus the current one)
      f.workflow == CallCentreForm implies
        Set(AwaitingArea, Ignored, ReadyForPickup, f.snapshot.status).contains(status),
      f.workflow == CallCentreForm implies
        Set(NoReason).union(CC_REASONS).contains(reason),
      isValid(saved),
      introducesNoArea implies confirmed,
      commit({ ...s, pickups: s.pickups.set(f.pickup, saved),
                     forms: s.forms.set(x, None) },
             { ...ghost,
               lostUpdates: if (revertsConcurrentChange(current, f, saved))
                              ghost.lostUpdates.union(Set(f.pickup)) else ghost.lostUpdates,
               unconfirmedNoArea: if (introducesNoArea and not(confirmed))
                                    ghost.unconfirmedNoArea.union(Set(f.pickup))
                                  else ghost.unconfirmedNoArea },
             "saveForm"),
    }
  }

  action staffDelete(id: PickupId): bool = all {
    actionable(s, s.pickups.get(id)),
    update(id, { ...s.pickups.get(id), status: Deleted }, "staffDelete"),
  }

  // --- Drivers (secret link). Drivers claim; coordinators don't assign (0011).

  // Claim must be atomic (one winner). 0002 D2: only ReadyForPickup pickups can be claimed.
  action claim(d: DriverId, id: PickupId): bool = {
    val p = s.pickups.get(id)
    val claimed = { ...p, driver: Some(d) }
    all {
      actionable(s, p),
      p.status == ReadyForPickup,
      p.area == Some(DRIVER_AREA.get(d)),
      p.driver == None,
      isValid(claimed),
      update(id, claimed, "claim"),
    }
  }

  // 0002 D2: a driver can only release a pickup that is still ReadyForPickup (to release a
  // finished one, undo the completion first).
  action unclaim(d: DriverId, id: PickupId): bool = {
    val p = s.pickups.get(id)
    val released = { ...p, driver: None }
    all {
      actionable(s, p),
      p.driver == Some(d),
      p.status == ReadyForPickup,
      isValid(released),
      update(id, released, "unclaim"),
    }
  }

  // Driver completes: picked up, will not pick up (with a driver reason), or undo to ready.
  action complete(d: DriverId, id: PickupId, status: Status, reason: Reason): bool = {
    val p = s.pickups.get(id)
    val done = { ...p, status: status, reason: reason }
    all {
      actionable(s, p),
      p.driver == Some(d),
      isValid(done),
      update(id, done, "complete"),
    }
  }

  // ---------------------------------------------------------------- step

  pure val DAYS = 1.to(LAST_DAY)
  pure val OPT_DAYS = Set(None).union(DAYS.map(x => Some(x)))
  val OPT_AREAS = Set(None).union(AREAS.map(a => Some(a)))

  // Each branch draws only the choices it uses (see spec/README.md, simulation note).
  action step = any {
    { nondet e = EVENTS.oneOf()  createEvent(e) },
    { nondet ph = Set(Upcoming, Open, Closed).oneOf()  setPhase(ph) },
    enterOffSeasonByHand,
    purgeByHand,
    { nondet o = OPT_DAYS.oneOf()  nondet c = OPT_DAYS.oneOf()  nondet x = OPT_DAYS.oneOf()
      setDates({ openAt: o, closedAt: c, offSeasonAt: x }) },
    tick,
    { nondet x = STAFF.oneOf()  toggleActive(x) },
    { nondet id = PICKUPS.oneOf()  nondet a = assigneeChoices(s).oneOf()  receiveCall(id, a) },
    { nondet id = PICKUPS.oneOf()  nondet a = assigneeChoices(s).oneOf()  receiveText(id, a) },
    { nondet id = PICKUPS.oneOf()  nondet area = OPT_AREAS.oneOf()
      nondet loc = Set(true, false).oneOf()  staffCreate(id, area, loc) },
    { nondet x = STAFF.oneOf()  nondet id = PICKUPS.oneOf()
      nondet wf = Set(CallCentreForm, AdminForm).oneOf()  openForm(x, id, wf) },
    { nondet x = STAFF.oneOf()
      nondet status = ALL_STATUSES.oneOf()
      nondet reason = ALL_REASONS.oneOf()
      nondet area = OPT_AREAS.oneOf()
      nondet loc = Set(true, false).oneOf()
      nondet driver = Set(None).union(DRIVER_AREA.keys().map(k => Some(k))).oneOf()
      nondet staff = Set(None).union(STAFF.map(k => Some(k))).oneOf()
      nondet confirmed = Set(true, false).oneOf()
      saveForm(x, status, reason, area, loc, driver, staff, confirmed) },
    { nondet id = PICKUPS.oneOf()  staffDelete(id) },
    { nondet d = DRIVER_AREA.keys().oneOf()  nondet id = PICKUPS.oneOf()  claim(d, id) },
    { nondet d = DRIVER_AREA.keys().oneOf()  nondet id = PICKUPS.oneOf()  unclaim(d, id) },
    { nondet d = DRIVER_AREA.keys().oneOf()  nondet id = PICKUPS.oneOf()
      nondet status = ALL_STATUSES.oneOf()  nondet reason = ALL_REASONS.oneOf()
      complete(d, id, status, reason) },
  }

  // ---------------------------------------------------------------- properties

  def allPickups(pred: Pickup => bool): bool =
    PICKUPS.forall(id => {
      val p = s.pickups.get(id)
      isLive(p) implies pred(p)
    })

  // --- Invariants carried over from the current system

  val validationsHold = allPickups(p => isValid(p))

  // A claimed pickup is never waiting for an area or ignored.
  val driverOnlyOnActionablePickups = allPickups(p =>
    isSome(p.driver) implies Set(ReadyForPickup, PickedUp, WillNotPickUp).contains(p.status))

  // A driver never holds a pickup in another area.
  val driverMatchesArea = allPickups(p =>
    match p.driver {
      | Some(d) => match p.area { | Some(a) => DRIVER_AREA.get(d) == a | None => true }
      | None => true
    })

  val awaitingHasNoArea = allPickups(p => p.status == AwaitingArea implies not(isSome(p.area)))

  // --- Rules decided for the new system

  // 0002 D1: no save ever silently reverts someone else's change.
  val noLostUpdates = ghost.lostUpdates.size() == 0

  // 0002 D4, 0004 consequences, 0011: pickups are created only in a phase that allows their
  // source, and only on the current event.
  val createdOnlyWhenAllowed = ghost.badCreates.size() == 0

  // 0004 D1: Off-season exactly when there is no current event; the current event is known.
  val phaseMatchesEvent = and {
    (s.phase == OffSeason) iff not(isSome(s.current)),
    match s.current { | Some(e) => s.usedEvents.contains(e) | None => true },
    s.phase == OffSeason implies s.dates == NO_DATES,
  }

  // 0004 D4: the current event's dates are in order.
  val datesInOrder = datesInOrderOf(s.dates)

  // 0004 D5: every date that arrives sets its phase.
  val datesAlwaysWin = not(ghost.missedDate)

  // 0004 consequences: no unpurged donor data on an ended event.
  val endedEventsPurged = PICKUPS.forall(id => {
    val p = s.pickups.get(id)
    (p.status != NotCreated and s.current != Some(p.event)) implies p.purged
  })

  // 0004 D8: the purge never runs in Upcoming or Open.
  val noPurgeWhileRunning = not(ghost.purgedWhileRunning)

  // 0011: a purged pickup never changes again.
  val purgedStayFrozen = ghost.frozenChanged.size() == 0

  // 0005 D16: a driver without an area only through a confirmed save.
  val noAreaOnlyConfirmed = ghost.unconfirmedNoArea.size() == 0

  // 0002 D2 is checked by scenario tests in pickups_test.qnt.

  // --- Witnesses (reachability; each should be reached in > 0 traces)

  val wCall = lastAction == "receiveCall"
  val wText = lastAction == "receiveText"
  val wStaffCreate = lastAction == "staffCreate"
  val wStaffCreateUpcoming = lastAction == "staffCreate" and s.phase == Upcoming
  val wSave = lastAction == "saveForm"
  val wDelete = lastAction == "staffDelete"
  val wClaim = lastAction == "claim"
  val wUnclaim = lastAction == "unclaim"
  val wComplete = lastAction == "complete"
  val wPickedUp = PICKUPS.exists(id => s.pickups.get(id).status == PickedUp)
  val wWillNot = PICKUPS.exists(id => s.pickups.get(id).status == WillNotPickUp)
  val wIgnored = PICKUPS.exists(id => s.pickups.get(id).status == Ignored)
  val wAssignedToStaff = PICKUPS.exists(id => isSome(s.pickups.get(id).staff))
  val wNoAreaConfirmed = lastAction == "saveForm" and
    PICKUPS.exists(id => isLive(s.pickups.get(id)) and driverWithoutArea(s.pickups.get(id)))
  val wCreateEvent = lastAction == "createEvent"
  val wSecondEvent = s.usedEvents.size() > 1
  val wSetPhase = lastAction == "setPhase"
  val wSetDates = lastAction == "setDates"
  val wOpenByDate = lastAction == "openByDate"
  val wClosedByDate = lastAction == "closedByDate"
  val wOffSeasonByDate = lastAction == "offSeasonByDate"
  val wOffSeasonByHand = lastAction == "enterOffSeasonByHand"
  val wPurgeByHand = lastAction == "purgeByHand" and
    PICKUPS.exists(id => s.pickups.get(id).purged)
  // Reopened after a manual purge, with a purged pickup and a new one side by side.
  val wReopenedAfterPurge = s.phase == Open and isSome(s.current) and
    PICKUPS.exists(id => s.pickups.get(id).purged and s.current == Some(s.pickups.get(id).event))
}

// A small concrete instance to run.
module pickups_small {
  import pickups(
    PICKUPS = Set(1, 2, 3, 4),
    AREAS = Set("north", "south"),
    DRIVER_AREA = Map("dana" -> "north", "eli" -> "north", "fay" -> "south"),
    STAFF = Set("sam", "kim"),
    TEXT_CREATES_PICKUP = true,
    EVENTS = Set(1, 2),
    LAST_DAY = 6
  ).*
}
