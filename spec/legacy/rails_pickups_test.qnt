// -*- mode: Bluespec; -*-
// Scenario tests for rails_pickups.qnt. Each documents a behaviour of the CURRENT Rails app.
// Run: quint test rails_pickups_test.qnt --main=rails_pickups_test
module rails_pickups_test {
  import rails_pickups(
    PICKUPS = Set(1, 2, 3),
    AREAS = Set("north", "south"),
    DRIVER_AREA = Map("dana" -> "north", "eli" -> "north", "fay" -> "south"),
    STAFF = Set("sam", "kim"),
    TEXT_CREATES_PICKUP = true
  ).* from "./rails_pickups"

  // An inbound call goes to the active staff member with the least outstanding work.
  run callGoesToLeastLoadedStaffTest =
    init
      .then(toggleActive("sam"))
      .then(toggleActive("kim"))
      .then(receiveCall(1, Some("sam")))
      .expect(assigneeChoices(s) == Set(Some("kim")))   // sam now has more work
      .then(receiveCall(2, Some("kim")))
      .expect(s.pickups.get(2).staff == Some("kim"))

  // With nobody active, the pickup is created with no staff member.
  run callWithNoActiveStaffTest =
    init
      .then(receiveCall(1, None))
      .expect(s.pickups.get(1).staff == None and s.pickups.get(1).status == AwaitingArea)

  // Happy path: call -> staff assigns area -> driver claims -> driver picks up.
  run happyPathTest =
    init
      .then(receiveCall(1, None))
      .then(openForm("sam", 1, CallCentreForm))
      .then(saveForm("sam", ReadyForPickup, NoReason, Some("north"), true, None, None))
      .then(claim("dana", 1))
      .then(complete("dana", 1, PickedUp, NoReason))
      .expect(s.pickups.get(1).status == PickedUp and s.pickups.get(1).driver == Some("dana"))

  // Claims are exclusive: a claimed pickup cannot be claimed by another driver.
  run claimIsExclusiveTest =
    init
      .then(staffCreate(1, Some("north"), true))
      .then(claim("dana", 1))
      .then(claim("eli", 1).fail())

  // Drivers can only claim pickups in their own area.
  run claimOnlyInOwnAreaTest =
    init
      .then(staffCreate(1, Some("north"), true))
      .then(claim("fay", 1).fail())

  // FINDING: a driver can release a pickup they already picked up. It stays PickedUp with
  // no driver, and shows up again in every driver's "unassigned" list for the area.
  run unclaimAfterPickupTest =
    init
      .then(staffCreate(1, Some("north"), true))
      .then(claim("dana", 1))
      .then(complete("dana", 1, PickedUp, NoReason))
      .then(unclaim("dana", 1))
      .expect(s.pickups.get(1).status == PickedUp and s.pickups.get(1).driver == None)
      .then(claim("eli", 1))                // another driver can claim a finished pickup
      .expect(s.pickups.get(1).driver == Some("eli"))

  // FINDING (lost update): staff open the edit page, a driver claims the pickup, staff fix
  // the address and save. The admin form re-posts driver = None, silently removing the claim.
  run adminSaveRemovesClaimTest =
    init
      .then(staffCreate(1, Some("north"), true))
      .then(openForm("sam", 1, AdminForm))
      .then(claim("dana", 1))
      .then(saveForm("sam", ReadyForPickup, NoReason, Some("north"), true, None, None))
      .expect(s.pickups.get(1).driver == None and not(noLostUpdates))

  // FINDING (lost update): the call-centre form re-posts the status it loaded, so saving a
  // stale page turns a picked-up pickup back into ReadyForPickup.
  run callCentreSaveRevertsPickupTest =
    init
      .then(staffCreate(1, Some("north"), true))
      .then(openForm("sam", 1, CallCentreForm))
      .then(claim("dana", 1))
      .then(complete("dana", 1, PickedUp, NoReason))
      .then(saveForm("sam", ReadyForPickup, NoReason, Some("north"), true, None, None))
      .expect(s.pickups.get(1).status == ReadyForPickup and not(noLostUpdates))

  // FINDING: Twilio webhooks create pickups even when the event is closed.
  run textWhileClosedTest =
    init
      .then(setEventStatus(Closed))
      .then(receiveText(1, None))
      .expect(not(noPickupsWhileClosed))

  // ...whereas staff cannot create pickups for a closed event.
  run staffCannotCreateWhileClosedTest =
    init
      .then(setEventStatus(Closed))
      .then(staffCreate(1, Some("north"), true).fail())

  // Validation: an area cannot be assigned without an address.
  run areaNeedsLocationTest =
    init
      .then(receiveCall(1, None))
      .then(openForm("sam", 1, CallCentreForm))
      .then(saveForm("sam", ReadyForPickup, NoReason, Some("north"), false, None, None).fail())
}
