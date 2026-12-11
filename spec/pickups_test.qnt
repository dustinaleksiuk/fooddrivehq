// -*- mode: Bluespec; -*-
// Scenario tests for pickups.qnt (the new system).
// Run: quint test pickups_test.qnt --main=pickups_test
module pickups_test {
  import pickups(
    PICKUPS = Set(1, 2, 3),
    AREAS = Set("north", "south"),
    DRIVER_AREA = Map("dana" -> "north", "eli" -> "north", "fay" -> "south"),
    STAFF = Set("sam", "kim"),
    TEXT_CREATES_PICKUP = true
  ).* from "./pickups"

  // An inbound call goes to the active staff member with the least outstanding work.
  run callGoesToLeastLoadedStaffTest =
    init
      .then(setEventStatus(Open))
      .then(toggleActive("sam"))
      .then(toggleActive("kim"))
      .then(receiveCall(1, Some("sam")))
      .expect(assigneeChoices(s) == Set(Some("kim")))   // sam now has more work
      .then(receiveCall(2, Some("kim")))
      .expect(s.pickups.get(2).staff == Some("kim"))

  // With nobody active, the pickup is created with no staff member.
  run callWithNoActiveStaffTest =
    init
      .then(setEventStatus(Open))
      .then(receiveCall(1, None))
      .expect(s.pickups.get(1).staff == None and s.pickups.get(1).status == AwaitingArea)

  // Happy path: call -> staff assigns area -> driver claims -> driver picks up.
  run happyPathTest =
    init
      .then(setEventStatus(Open))
      .then(receiveCall(1, None))
      .then(openForm("sam", 1, CallCentreForm))
      .then(saveForm("sam", ReadyForPickup, NoReason, Some("north"), true, None, None))
      .then(claim("dana", 1))
      .then(complete("dana", 1, PickedUp, NoReason))
      .expect(s.pickups.get(1).status == PickedUp and s.pickups.get(1).driver == Some("dana"))

  run claimIsExclusiveTest =
    init
      .then(staffCreate(1, Some("north"), true))
      .then(claim("dana", 1))
      .then(claim("eli", 1).fail())

  run claimOnlyInOwnAreaTest =
    init
      .then(staffCreate(1, Some("north"), true))
      .then(claim("fay", 1).fail())

  // D2: a finished pickup cannot be released...
  run cannotReleaseFinishedPickupTest =
    init
      .then(staffCreate(1, Some("north"), true))
      .then(claim("dana", 1))
      .then(complete("dana", 1, PickedUp, NoReason))
      .then(unclaim("dana", 1).fail())

  // ...but the driver can undo the completion and then release it.
  run undoThenReleaseTest =
    init
      .then(staffCreate(1, Some("north"), true))
      .then(claim("dana", 1))
      .then(complete("dana", 1, PickedUp, NoReason))
      .then(complete("dana", 1, ReadyForPickup, NoReason))
      .then(unclaim("dana", 1))
      .expect(s.pickups.get(1).driver == None and s.pickups.get(1).status == ReadyForPickup)

  // D2 + D3: staff record a pickup as picked up with no driver; drivers cannot claim it.
  run staffFinishedPickupNotClaimableTest =
    init
      .then(staffCreate(1, Some("north"), true))
      .then(openForm("sam", 1, AdminForm))
      .then(saveForm("sam", PickedUp, NoReason, Some("north"), true, None, None))
      .expect(s.pickups.get(1).status == PickedUp and s.pickups.get(1).driver == None)
      .then(claim("dana", 1).fail())

  // D1: a stale admin save no longer removes a driver's claim; it is rejected.
  run staleAdminSaveRejectedTest =
    init
      .then(staffCreate(1, Some("north"), true))
      .then(openForm("sam", 1, AdminForm))
      .then(claim("dana", 1))
      .then(saveForm("sam", ReadyForPickup, NoReason, Some("north"), true, None, None).fail())

  // D1: after reloading, the same edit succeeds and keeps the claim.
  run reloadThenSaveTest =
    init
      .then(staffCreate(1, Some("north"), true))
      .then(openForm("sam", 1, AdminForm))
      .then(claim("dana", 1))
      .then(openForm("sam", 1, AdminForm))
      .then(saveForm("sam", ReadyForPickup, NoReason, Some("north"), true, Some("dana"), None))
      .expect(s.pickups.get(1).driver == Some("dana") and noLostUpdates)

  // D1: a stale call-centre save cannot revert a pickup the driver already picked up.
  run staleCallCentreSaveRejectedTest =
    init
      .then(staffCreate(1, Some("north"), true))
      .then(openForm("sam", 1, CallCentreForm))
      .then(claim("dana", 1))
      .then(complete("dana", 1, PickedUp, NoReason))
      .then(saveForm("sam", ReadyForPickup, NoReason, Some("north"), true, None, None).fail())

  // D4: no calls or texts are recorded unless the event is open.
  run noCallBeforeOpenTest = init.then(receiveCall(1, None).fail())

  run noTextAfterCloseTest =
    init
      .then(setEventStatus(Closed))
      .then(receiveText(1, None).fail())

  run staffCannotCreateWhileClosedTest =
    init
      .then(setEventStatus(Closed))
      .then(staffCreate(1, Some("north"), true).fail())

  run areaNeedsLocationTest =
    init
      .then(setEventStatus(Open))
      .then(receiveCall(1, None))
      .then(openForm("sam", 1, CallCentreForm))
      .then(saveForm("sam", ReadyForPickup, NoReason, Some("north"), false, None, None).fail())
}
