// -*- mode: Bluespec; -*-
// Scenario tests for pickups.qnt (the new system).
// Run: quint test pickups_test.qnt --main=pickups_test
module pickups_test {
  import pickups(
    PICKUPS = Set(1, 2, 3),
    AREAS = Set("north", "south"),
    DRIVER_AREA = Map("dana" -> "north", "eli" -> "north", "fay" -> "south"),
    STAFF = Set("sam", "kim"),
    TEXT_CREATES_PICKUP = true,
    EVENTS = Set(1, 2),
    LAST_DAY = 6
  ).* from "./pickups"

  // An organization with its first event (Upcoming).
  action begin = init.then(createEvent(1))

  // An inbound call goes to the active staff member with the least outstanding work.
  run callGoesToLeastLoadedStaffTest =
    begin
      .then(setPhase(Open))
      .then(toggleActive("sam"))
      .then(toggleActive("kim"))
      .then(receiveCall(1, Some("sam")))
      .expect(assigneeChoices(s) == Set(Some("kim")))   // sam now has more work
      .then(receiveCall(2, Some("kim")))
      .expect(s.pickups.get(2).staff == Some("kim"))

  // With nobody active, the pickup is created with no staff member.
  run callWithNoActiveStaffTest =
    begin
      .then(setPhase(Open))
      .then(receiveCall(1, None))
      .expect(s.pickups.get(1).staff == None and s.pickups.get(1).status == AwaitingArea)

  // Happy path: call -> staff assigns area -> driver claims -> driver picks up.
  run happyPathTest =
    begin
      .then(setPhase(Open))
      .then(receiveCall(1, None))
      .then(openForm("sam", 1, CallCentreForm))
      .then(saveForm("sam", ReadyForPickup, NoReason, Some("north"), true, None, None, false))
      .then(claim("dana", 1))
      .then(complete("dana", 1, PickedUp, NoReason))
      .expect(s.pickups.get(1).status == PickedUp and s.pickups.get(1).driver == Some("dana"))

  run claimIsExclusiveTest =
    begin
      .then(staffCreate(1, Some("north"), true))
      .then(claim("dana", 1))
      .then(claim("eli", 1).fail())

  run claimOnlyInOwnAreaTest =
    begin
      .then(staffCreate(1, Some("north"), true))
      .then(claim("fay", 1).fail())

  // D2: a finished pickup cannot be released...
  run cannotReleaseFinishedPickupTest =
    begin
      .then(staffCreate(1, Some("north"), true))
      .then(claim("dana", 1))
      .then(complete("dana", 1, PickedUp, NoReason))
      .then(unclaim("dana", 1).fail())

  // ...but the driver can undo the completion and then release it.
  run undoThenReleaseTest =
    begin
      .then(staffCreate(1, Some("north"), true))
      .then(claim("dana", 1))
      .then(complete("dana", 1, PickedUp, NoReason))
      .then(complete("dana", 1, ReadyForPickup, NoReason))
      .then(unclaim("dana", 1))
      .expect(s.pickups.get(1).driver == None and s.pickups.get(1).status == ReadyForPickup)

  // D2 + D3: staff record a pickup as picked up with no driver; drivers cannot claim it.
  run staffFinishedPickupNotClaimableTest =
    begin
      .then(staffCreate(1, Some("north"), true))
      .then(openForm("sam", 1, AdminForm))
      .then(saveForm("sam", PickedUp, NoReason, Some("north"), true, None, None, false))
      .expect(s.pickups.get(1).status == PickedUp and s.pickups.get(1).driver == None)
      .then(claim("dana", 1).fail())

  // D1: a stale admin save no longer removes a driver's claim; it is rejected.
  run staleAdminSaveRejectedTest =
    begin
      .then(staffCreate(1, Some("north"), true))
      .then(openForm("sam", 1, AdminForm))
      .then(claim("dana", 1))
      .then(saveForm("sam", ReadyForPickup, NoReason, Some("north"), true, None, None, false).fail())

  // D1: after reloading, the same edit succeeds and keeps the claim.
  run reloadThenSaveTest =
    begin
      .then(staffCreate(1, Some("north"), true))
      .then(openForm("sam", 1, AdminForm))
      .then(claim("dana", 1))
      .then(openForm("sam", 1, AdminForm))
      .then(saveForm("sam", ReadyForPickup, NoReason, Some("north"), true, Some("dana"), None, false))
      .expect(s.pickups.get(1).driver == Some("dana") and noLostUpdates)

  // D1: a stale call-centre save cannot revert a pickup the driver already picked up.
  run staleCallCentreSaveRejectedTest =
    begin
      .then(staffCreate(1, Some("north"), true))
      .then(openForm("sam", 1, CallCentreForm))
      .then(claim("dana", 1))
      .then(complete("dana", 1, PickedUp, NoReason))
      .then(saveForm("sam", ReadyForPickup, NoReason, Some("north"), true, None, None, false).fail())

  // D4: no calls or texts are recorded unless the event is open.
  run noCallBeforeOpenTest = begin.then(receiveCall(1, None).fail())

  run noTextAfterCloseTest =
    begin
      .then(setPhase(Closed))
      .then(receiveText(1, None).fail())

  run staffCannotCreateWhileClosedTest =
    begin
      .then(setPhase(Closed))
      .then(staffCreate(1, Some("north"), true).fail())

  run areaNeedsLocationTest =
    begin
      .then(setPhase(Open))
      .then(receiveCall(1, None))
      .then(openForm("sam", 1, CallCentreForm))
      .then(saveForm("sam", ReadyForPickup, NoReason, Some("north"), false, None, None, false).fail())

  // --- Phases (0004) and decision 0011

  run nothingBeforeFirstEventTest = init.then(staffCreate(1, Some("north"), true).fail())

  // 0011: staff may create test pickups in Upcoming; calls still aren't recorded.
  run staffCreatesInUpcomingTest =
    begin
      .then(staffCreate(1, Some("north"), true))
      .then(receiveCall(2, None).fail())

  run setPhaseFreelyTest =
    begin
      .then(setPhase(Open))
      .then(setPhase(Upcoming))
      .then(setPhase(Closed))
      .then(setPhase(Open))
      .expect(s.phase == Open)

  run cannotSetOffSeasonAsPhaseTest = begin.then(setPhase(OffSeason).fail())

  // D7: Off-season ends the event and purges it; nothing can act on its pickups afterwards.
  run offSeasonEndsAndPurgesTest =
    begin
      .then(setPhase(Open))
      .then(receiveCall(1, None))
      .then(staffCreate(2, Some("north"), true))
      .then(enterOffSeasonByHand)
      .expect(s.current == None and s.pickups.get(1).purged and s.pickups.get(2).purged)
      .then(claim("dana", 2).fail())

  // D7: the only way out of Off-season is a new event, starting in Upcoming.
  run newEventLeavesOffSeasonTest =
    begin
      .then(enterOffSeasonByHand)
      .then(setPhase(Upcoming).fail())

  run newEventStartsUpcomingTest =
    begin
      .then(enterOffSeasonByHand)
      .then(createEvent(2))
      .expect(s.phase == Upcoming and s.current == Some(2) and s.dates == NO_DATES)

  run eventIdNotReusedTest =
    begin
      .then(enterOffSeasonByHand)
      .then(createEvent(1).fail())

  run cannotCreateEventDuringEventTest = begin.then(createEvent(2).fail())

  // D8: manual purge only in Closed.
  run noManualPurgeWhileOpenTest =
    begin
      .then(setPhase(Open))
      .then(purgeByHand.fail())

  // D8: reopened after a manual purge, new pickups work and purged ones stay frozen.
  run reopenAfterPurgeTest =
    begin
      .then(staffCreate(1, Some("north"), true))
      .then(setPhase(Closed))
      .then(purgeByHand)
      .then(setPhase(Open))
      .then(staffCreate(2, Some("north"), true))
      .then(claim("dana", 2))
      .expect(s.pickups.get(1).purged and not(s.pickups.get(2).purged))

  run purgedNotClaimableAfterReopenTest =
    begin
      .then(staffCreate(1, Some("north"), true))
      .then(setPhase(Closed))
      .then(purgeByHand)
      .then(setPhase(Open))
      .then(claim("dana", 1).fail())

  run purgedPickupCannotBeEditedTest =
    begin
      .then(staffCreate(1, Some("north"), true))
      .then(setPhase(Closed))
      .then(purgeByHand)
      .then(openForm("sam", 1, AdminForm).fail())

  // An edit page opened before the purge can't be saved after it.
  run staleFormAfterPurgeTest =
    begin
      .then(staffCreate(1, Some("north"), true))
      .then(setPhase(Closed))
      .then(openForm("sam", 1, AdminForm))
      .then(purgeByHand)
      .then(saveForm("sam", PickedUp, NoReason, Some("north"), true, None, None, false).fail())

  // Drivers can still finish pickups after the phone lines close.
  run driverFinishesWhileClosedTest =
    begin
      .then(staffCreate(1, Some("north"), true))
      .then(claim("dana", 1))
      .then(setPhase(Closed))
      .then(complete("dana", 1, PickedUp, NoReason))
      .expect(s.pickups.get(1).status == PickedUp)

  // D4: dates must be in order.
  run datesOutOfOrderRejectedTest =
    begin
      .then(setDates({ openAt: Some(3), closedAt: Some(2), offSeasonAt: None }).fail())

  run equalDatesRejectedTest =
    begin
      .then(setDates({ openAt: Some(2), closedAt: Some(2), offSeasonAt: None }).fail())

  // 0011: a new or changed date must lie in the future.
  run pastDateRejectedTest =
    begin
      .then(tick)
      .then(tick)
      .then(setDates({ openAt: Some(2), closedAt: None, offSeasonAt: None }).fail())

  // D5: each date fires on its day and sets its phase.
  run datesFireTest =
    begin
      .then(setDates({ openAt: Some(1), closedAt: Some(2), offSeasonAt: Some(3) }))
      .then(tick)
      .expect(s.phase == Open)
      .then(tick)
      .expect(s.phase == Closed)
      .then(tick)
      .expect(s.phase == OffSeason and s.current == None)

  // D5: dates always win, even over a manual move.
  run dateWinsOverManualMoveTest =
    begin
      .then(setDates({ openAt: None, closedAt: Some(2), offSeasonAt: None }))
      .then(setPhase(Open))
      .then(tick)
      .then(setPhase(Upcoming))
      .then(tick)
      .expect(s.phase == Closed)

  // D5: a date fires once; after it has passed, a manual move stays.
  run dateFiresOnceTest =
    begin
      .then(setDates({ openAt: Some(1), closedAt: None, offSeasonAt: None }))
      .then(tick)
      .then(setPhase(Upcoming))
      .then(tick)
      .then(tick)
      .expect(s.phase == Upcoming)

  // D5: clearing a date stops it from firing.
  run clearedDateDoesNotFireTest =
    begin
      .then(setDates({ openAt: Some(2), closedAt: None, offSeasonAt: None }))
      .then(setDates(NO_DATES))
      .then(tick)
      .then(tick)
      .expect(s.phase == Upcoming)

  // A past date stays on the event and still counts for the order check.
  run pastDateKeptAndOrderedTest =
    begin
      .then(setDates({ openAt: Some(1), closedAt: None, offSeasonAt: None }))
      .then(tick)
      .then(tick)
      .then(setDates({ openAt: Some(1), closedAt: Some(4), offSeasonAt: None }))
      .expect(s.dates.closedAt == Some(4))

  // --- 0005 D16: driver without area, only on purpose

  run driverWithoutAreaNeedsConfirmationTest =
    begin
      .then(staffCreate(1, Some("north"), true))
      .then(claim("dana", 1))
      .then(complete("dana", 1, PickedUp, NoReason))
      .then(openForm("sam", 1, AdminForm))
      .then(saveForm("sam", PickedUp, NoReason, None, true, Some("dana"), None, false).fail())

  run driverWithoutAreaConfirmedTest =
    begin
      .then(staffCreate(1, Some("north"), true))
      .then(claim("dana", 1))
      .then(complete("dana", 1, PickedUp, NoReason))
      .then(openForm("sam", 1, AdminForm))
      .then(saveForm("sam", PickedUp, NoReason, None, true, Some("dana"), None, true))
      .expect(s.pickups.get(1).area == None and s.pickups.get(1).driver == Some("dana"))
      // Later saves that keep it that way don't ask again.
      .then(openForm("sam", 1, AdminForm))
      .then(saveForm("sam", PickedUp, NoReason, None, false, Some("dana"), None, false))
}
