// -*- mode: Bluespec; -*-
/**
 * LEGACY REFERENCE: model of the CURRENT Rails app (github fooddrive repo), in the new vocabulary.
 *
 *   Rails term            Spec term
 *   ----------            ---------
 *   food drive            organization (not modelled here: one organization, one event)
 *   stake                 region       (not needed by this module)
 *   ward                  area
 *   call-centre user      staff
 *   driver (one per ward) driver; each driver record belongs to exactly one area
 *
 * The goal is fidelity to today's code, NOT the desired design. Business rules we may
 * want in the new system are written as "candidate" invariants at the bottom; some of
 * them are violated by the current behaviour on purpose, to surface decisions.
 *
 * Source correspondence:
 *   pickups.qnt  <->  app/models/pickup.rb (validations), app/models/user.rb
 *                     (find_next_active_call_centre_person), app/controllers/
 *                     twilio_controller.rb, pickups_controller.rb,
 *                     driver_pickup_reservations_controller.rb,
 *                     driver_pickup_completions_controller.rb, events_controller.rb,
 *                     app/views/pickups/_form.html.erb (which fields a staff form posts)
 */
module rails_pickups {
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

  // Pickup validations (app/models/pickup.rb). Every Rails save is rejected unless these hold.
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

  // find_next_active_call_centre_person: an active staff member with the least
  // outstanding work (Rails picks randomly among ties). Empty when nobody is active.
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
    // PickupsController#update first derives status from the area, but the form always
    // posts the status dropdown, which then overrides it; so the posted status wins.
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

  // EventsController#update permits any status; nothing enforces a single open event.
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

  // --- Twilio webhooks (no authentication, no check that the event is open)

  action receiveCall(id: PickupId, assignee: Option[StaffId]): bool = all {
    s.pickups.get(id).status == NotCreated,
    assigneeChoices(s).contains(assignee),
    create(id, newInbound(Call, assignee), "receiveCall"),
  }

  action receiveText(id: PickupId, assignee: Option[StaffId]): bool = all {
    TEXT_CREATES_PICKUP,
    s.pickups.get(id).status == NotCreated,
    assigneeChoices(s).contains(assignee),
    create(id, newInbound(Text, assignee), "receiveText"),
  }

  // --- Staff (PickupsController)

  // #create: blocked when the event is closed; status derived from whether an area is set.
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

  // #edit: no closed-event check. Loads the page; the save happens later.
  action openForm(x: StaffId, id: PickupId, wf: Workflow): bool = all {
    isLive(s.pickups.get(id)),
    s' = { ...s, forms: s.forms.set(x, Some({ pickup: id, workflow: wf,
                                                snapshot: s.pickups.get(id) })) },
    lostUpdates' = lostUpdates,
    createdWhileClosed' = createdWhileClosed,
    lastAction' = "openForm",
  }

  // #update. The posted values are free choices of the user, except that fields the user
  // leaves alone carry the snapshot values (that is one of the nondeterministic choices).
  action saveForm(x: StaffId, status: Status, reason: Reason, area: Option[AreaId],
                  hasLocation: bool, driver: Option[DriverId],
                  staff: Option[StaffId]): bool = {
    val f = formOrDummy(s.forms.get(x))
    val current = s.pickups.get(f.pickup)
    val saved = applyFormSave(current, f, status, reason, area, hasLocation, driver, staff)
    all {
      isSome(s.forms.get(x)),
      isLive(current),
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

  // #destroy
  action staffDelete(id: PickupId): bool = all {
    isLive(s.pickups.get(id)),
    update(id, { ...s.pickups.get(id), status: Deleted }, "staffDelete"),
  }

  // --- Drivers (secret link; no event or status checks)

  // DriverPickupReservationsController#create: row-locked, so atomic. Any pickup in the
  // driver's area with no driver can be claimed, whatever its status.
  action claim(d: DriverId, id: PickupId): bool = {
    val p = s.pickups.get(id)
    val claimed = { ...p, driver: Some(d) }
    all {
      isLive(p),
      p.area == Some(DRIVER_AREA.get(d)),
      p.driver == None,
      isValid(claimed),
      update(id, claimed, "claim"),
    }
  }

  // #destroy: a driver can release any pickup assigned to them, whatever its status.
  action unclaim(d: DriverId, id: PickupId): bool = {
    val p = s.pickups.get(id)
    val released = { ...p, driver: None }
    all {
      isLive(p),
      p.driver == Some(d),
      isValid(released),
      update(id, released, "unclaim"),
    }
  }

  // DriverPickupCompletionsController#create: posts status + reason (UI offers picked up,
  // will not pick up with a driver reason, and undo back to ready).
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

  // --- Invariants the current system DOES enforce (expected to hold)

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

  // --- Candidate rules for the NEW system (the current code may violate these)

  val pickedUpHasDriver = allPickups(p => p.status == PickedUp implies isSome(p.driver))
  val finishedHasDriver = allPickups(p => p.status == WillNotPickUp implies isSome(p.driver))
  val driverImpliesArea = allPickups(p => isSome(p.driver) implies isSome(p.area))
  val noLostUpdates = lostUpdates.size() == 0
  val noPickupsWhileClosed = createdWhileClosed.size() == 0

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
module rails_pickups_small {
  import rails_pickups(
    PICKUPS = Set(1, 2, 3),
    AREAS = Set("north", "south"),
    DRIVER_AREA = Map("dana" -> "north", "eli" -> "north", "fay" -> "south"),
    STAFF = Set("sam", "kim"),
    TEXT_CREATES_PICKUP = true
  ).*
}
