// -*- mode: Bluespec; -*-
/**
 * Late-pickup system for Food Drive HQ: the behaviour the NEW system must have.
 *
 * Derived from legacy/rails_pickups.qnt (a model of the current Rails app) with the
 * behaviour changes in docs/decisions/0002-late-pickup-behaviour-changes.md:
 *   D1  a save from a stale edit page is rejected (optimistic concurrency)
 *   D2  drivers can only claim or release a pickup while it is ReadyForPickup
 *   D3  staff may record a pickup as finished without a driver (unchanged; allowed)
 *   D4  calls and texts only create pickups while the event is Open
 *
 * Vocabulary: area = Rails "ward", staff = call-centre user. One organization, one event.
 */
module pickups {
  type Option[a] = Some(a) | None

  type PickupId = int
  type AreaId = str
  type DriverId = str
  type StaffId = str

  const PICKUPS: Set[PickupId]
  const AREAS: Set[AreaId]
  const DRIVER_AREA: DriverId -> AreaId  // Driver belongs_to :ward
  const STAFF: Set[StaffId]               // users with call-centre or admin access
  const TEXT_CREATES_PICKUP: bool         // CallResponse#create_pickup_from_text_message

  type EventStatus = Upcoming | Open | Closed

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
    status: Status,
    reason: Reason,
    area: Option[AreaId],
    driver: Option[DriverId],
    staff: Option[StaffId],   // call_centre_user: who must assign the area
    hasLocation: bool,        // address typed in (the address text itself is abstracted)
    source: Source,
  }

  // An open edit page: what the staff member loaded, which is what the form will re-post.
  type Form = { pickup: PickupId, workflow: Workflow, snapshot: Pickup }

  type State = {
    event: EventStatus,
    pickups: PickupId -> Pickup,
    activeStaff: Set[StaffId],          // users.active_call_centre_person
    forms: StaffId -> Option[Form],
  }

  var s: State

  // Ghost variables: observation only, they do not influence behaviour.
  var lostUpdates: Set[PickupId]        // a form save silently reverted someone else's change
  var createdWhileClosed: Set[PickupId] // pickup created while the event was closed
  var lastAction: str

  // ---------------------------------------------------------------- functional layer

  pure val ALL_STATUSES = Set(AwaitingArea, Ignored, ReadyForPickup, PickedUp, WillNotPickUp)
  pure val CC_REASONS = Set(EmptyMessage, Duplicate, CouldNotUnderstand, CallCentreOther)
  pure val DRIVER_REASONS = Set(AddressNotFound, FoodNotFound, WrongArea, DriverOther)
  pure val ALL_REASONS = Set(NoReason).union(CC_REASONS).union(DRIVER_REASONS)

  pure val EMPTY_PICKUP: Pickup = {
    status: NotCreated, reason: NoReason, area: None, driver: None, staff: None,
    hasLocation: false, source: Manual,
  }

  pure def isLive(p: Pickup): bool = p.status != NotCreated and p.status != Deleted

  pure def isSome(o: Option[a]): bool = match o { | Some(_) => true | None => false }

  pure def reasonOk(status: Status, reason: Reason): bool = match status {
    | Ignored => CC_REASONS.contains(reason)
    | WillNotPickUp => DRIVER_REASONS.contains(reason)
    | _ => reason == NoReason
  }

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

  pure def newInbound(source: Source, assignee: Option[StaffId]): Pickup =
    { ...EMPTY_PICKUP, status: AwaitingArea, staff: assignee, source: source }

  // A form save posts every field shown on the page. Fields the user did not touch are
  // re-posted with the values they had when the page was LOADED (no optimistic locking).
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

  // ---------------------------------------------------------------- state machine

  action init = all {
    s' = {
      event: Upcoming,
      pickups: PICKUPS.mapBy(_ => EMPTY_PICKUP),
      activeStaff: Set(),
      forms: STAFF.mapBy(_ => None),
    },
    lostUpdates' = Set(),
    createdWhileClosed' = Set(),
    lastAction' = "init",
  }

  action create(id: PickupId, p: Pickup, label: str): bool = all {
    s' = { ...s, pickups: s.pickups.set(id, p) },
    lostUpdates' = lostUpdates,
    createdWhileClosed' =
      if (s.event == Closed) createdWhileClosed.union(Set(id)) else createdWhileClosed,
    lastAction' = label,
  }

  action update(id: PickupId, p: Pickup, label: str): bool = all {
    s' = { ...s, pickups: s.pickups.set(id, p) },
    lostUpdates' = lostUpdates,
    createdWhileClosed' = createdWhileClosed,
    lastAction' = label,
  }

  // --- Admin

  // Admin changes the event status (single event modelled).
  action setEventStatus(e: EventStatus): bool = all {
    e != s.event,
    s' = { ...s, event: e },
    lostUpdates' = lostUpdates,
    createdWhileClosed' = createdWhileClosed,
    lastAction' = "setEventStatus",
  }

  action toggleActive(x: StaffId): bool = all {
    s' = { ...s, activeStaff:
      if (s.activeStaff.contains(x)) s.activeStaff.exclude(Set(x))
      else s.activeStaff.union(Set(x)) },
    lostUpdates' = lostUpdates,
    createdWhileClosed' = createdWhileClosed,
    lastAction' = "toggleActive",
  }

  // --- Twilio webhooks. D4: only while the event is Open; otherwise the caller hears a
  // "the food drive is over" response (not modelled) and nothing is recorded.

  action receiveCall(id: PickupId, assignee: Option[StaffId]): bool = all {
    s.event == Open,
    s.pickups.get(id).status == NotCreated,
    assigneeChoices(s).contains(assignee),
    create(id, newInbound(Call, assignee), "receiveCall"),
  }

  action receiveText(id: PickupId, assignee: Option[StaffId]): bool = all {
    TEXT_CREATES_PICKUP,
    s.event == Open,
    s.pickups.get(id).status == NotCreated,
    assigneeChoices(s).contains(assignee),
    create(id, newInbound(Text, assignee), "receiveText"),
  }

  // --- Staff

  // Staff create: blocked when the event is closed; status derived from whether an area is set.
  action staffCreate(id: PickupId, area: Option[AreaId], hasLocation: bool): bool = {
    val p = { ...EMPTY_PICKUP, area: area, hasLocation: hasLocation, source: Manual,
              status: if (isSome(area)) ReadyForPickup else AwaitingArea }
    all {
      s.event != Closed,
      s.pickups.get(id).status == NotCreated,
      isValid(p),
      create(id, p, "staffCreate"),
    }
  }

  // Load the edit page; the save happens later.
  action openForm(x: StaffId, id: PickupId, wf: Workflow): bool = all {
    isLive(s.pickups.get(id)),
    s' = { ...s, forms: s.forms.set(x, Some({ pickup: id, workflow: wf,
                                                snapshot: s.pickups.get(id) })) },
    lostUpdates' = lostUpdates,
    createdWhileClosed' = createdWhileClosed,
    lastAction' = "openForm",
  }

  // Save the edit page. The posted values are free choices of the user.
  action saveForm(x: StaffId, status: Status, reason: Reason, area: Option[AreaId],
                  hasLocation: bool, driver: Option[DriverId],
                  staff: Option[StaffId]): bool = {
    val f = formOrDummy(s.forms.get(x))
    val current = s.pickups.get(f.pickup)
    val saved = applyFormSave(current, f, status, reason, area, hasLocation, driver, staff)
    all {
      isSome(s.forms.get(x)),
      isLive(current),
      // D1: the pickup must be unchanged since the page was loaded, else the save is
      // rejected and the user reloads (openForm again).
      current == f.snapshot,
      // call-centre form only offers these statuses (plus the current one)
      f.workflow == CallCentreForm implies
        Set(AwaitingArea, Ignored, ReadyForPickup, f.snapshot.status).contains(status),
      f.workflow == CallCentreForm implies
        Set(NoReason).union(CC_REASONS).contains(reason),
      isValid(saved),
      s' = { ...s, pickups: s.pickups.set(f.pickup, saved),
                   forms: s.forms.set(x, None) },
      lostUpdates' = if (revertsConcurrentChange(current, f, saved))
                       lostUpdates.union(Set(f.pickup)) else lostUpdates,
      createdWhileClosed' = createdWhileClosed,
      lastAction' = "saveForm",
    }
  }

  // Staff delete
  action staffDelete(id: PickupId): bool = all {
    isLive(s.pickups.get(id)),
    update(id, { ...s.pickups.get(id), status: Deleted }, "staffDelete"),
  }

  // --- Drivers (secret link; no event or status checks)

  // Claim must be atomic (one winner). D2: only ReadyForPickup pickups can be claimed.
  action claim(d: DriverId, id: PickupId): bool = {
    val p = s.pickups.get(id)
    val claimed = { ...p, driver: Some(d) }
    all {
      isLive(p),
      p.status == ReadyForPickup,
      p.area == Some(DRIVER_AREA.get(d)),
      p.driver == None,
      isValid(claimed),
      update(id, claimed, "claim"),
    }
  }

  // D2: a driver can only release a pickup that is still ReadyForPickup (to release a
  // finished one, undo the completion first).
  action unclaim(d: DriverId, id: PickupId): bool = {
    val p = s.pickups.get(id)
    val released = { ...p, driver: None }
    all {
      isLive(p),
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
      isLive(p),
      p.driver == Some(d),
      isValid(done),
      update(id, done, "complete"),
    }
  }

  // ---------------------------------------------------------------- step

  action step = {
    nondet id = PICKUPS.oneOf()
    nondet x = STAFF.oneOf()
    nondet d = DRIVER_AREA.keys().oneOf()
    nondet status = ALL_STATUSES.oneOf()
    nondet reason = ALL_REASONS.oneOf()
    nondet area = Set(None).union(AREAS.map(a => Some(a))).oneOf()
    nondet hasLocation = Set(true, false).oneOf()
    nondet driver = Set(None).union(DRIVER_AREA.keys().map(k => Some(k))).oneOf()
    nondet staff = Set(None).union(STAFF.map(k => Some(k))).oneOf()
    nondet assignee = assigneeChoices(s).oneOf()
    nondet e = Set(Upcoming, Open, Closed).oneOf()
    nondet wf = Set(CallCentreForm, AdminForm).oneOf()
    any {
      setEventStatus(e),
      toggleActive(x),
      receiveCall(id, assignee),
      receiveText(id, assignee),
      staffCreate(id, area, hasLocation),
      openForm(x, id, wf),
      saveForm(x, status, reason, area, hasLocation, driver, staff),
      staffDelete(id),
      claim(d, id),
      unclaim(d, id),
      complete(d, id, status, reason),
    }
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

  // Inbound pickups only go to staff (and only when someone is active, else unassigned).
  val awaitingHasNoArea = allPickups(p => p.status == AwaitingArea implies not(isSome(p.area)))

  // --- Rules decided for the new system

  // D1: no save ever silently reverts someone else's change.
  val noLostUpdates = lostUpdates.size() == 0
  // D4: nothing is created while the event is closed.
  val noPickupsWhileClosed = createdWhileClosed.size() == 0
  // D2 is checked by scenario tests in pickups_test.qnt.

  // --- Witnesses (reachability; each should be reached in > 0 traces)

  val wCall = lastAction == "receiveCall"
  val wText = lastAction == "receiveText"
  val wStaffCreate = lastAction == "staffCreate"
  val wSave = lastAction == "saveForm"
  val wDelete = lastAction == "staffDelete"
  val wClaim = lastAction == "claim"
  val wUnclaim = lastAction == "unclaim"
  val wComplete = lastAction == "complete"
  val wPickedUp =
    PICKUPS.exists(id => s.pickups.get(id).status == PickedUp)
  val wWillNot = PICKUPS.exists(id => s.pickups.get(id).status == WillNotPickUp)
  val wIgnored = PICKUPS.exists(id => s.pickups.get(id).status == Ignored)
  val wAssignedToStaff = PICKUPS.exists(id => isSome(s.pickups.get(id).staff))
}

// A small concrete instance to run.
module pickups_small {
  import pickups(
    PICKUPS = Set(1, 2, 3),
    AREAS = Set("north", "south"),
    DRIVER_AREA = Map("dana" -> "north", "eli" -> "north", "fay" -> "south"),
    STAFF = Set("sam", "kim"),
    TEXT_CREATES_PICKUP = true
  ).*
}
