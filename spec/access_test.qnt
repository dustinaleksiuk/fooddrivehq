// -*- mode: Bluespec; -*-
// Scenario tests for access.qnt.
// Run: quint test access_test.qnt --main=access_test
module access_test {
  import access(
    FOOD_DRIVES = Set("fd1", "fd2"),
    SLUGS = Set("north", "south"),
    REGIONS = Set("r1", "r2", "r3"),
    AREAS = Set("a1", "a2", "a3", "a4"),
    GROUPS = Set("g1", "g2"),
    USERS = Set("pat", "olive", "rita", "ann", "vic", "sam", "gus"),
    DRIVERS = Set("dana", "eli", "fay"),
    PLATFORM_ADMINS = Set("pat")
  ).* from "./access"

  pure def asg(u: UserId, role: Role, sc: Scope): Assignment = { user: u, role: role, scope: sc }

  // Requests always happen (0013 D5). A step that must go ahead uses actOk or confirmOk,
  // which fail when the request is refused; a refusal is checked with refusedWith.
  action actOk(u: UserId, op: Op): bool = all { refusal(s, u, op) == None, act(u, op) }
  action confirmOk(t: Token): bool = all { linkResult(s, t) == Ok, driverConfirms(t) }

  def refusedWith(r: Reason): bool =
    lastResult == Refused(r) and match lastOp { | Some(rec) => not(rec.changed) | None => true }
  def okUnchanged: bool =
    lastResult == Ok and match lastOp { | Some(rec) => not(rec.changed) | None => false }

  // Food drive fd1 has regions r1 (areas a1, a2) and r2 (area a3); fd2 has r3 (area a4).
  // olive: fd1 admin. rita: r1 coordinator. ann: a1 coordinator. vic: fd1 viewer. sam: fd1 staff.
  // Both food drives are in an event.
  run setup =
    init
      .then(actOk("pat", CreateFoodDrive(("fd1", "north"))))
      .then(actOk("pat", CreateFoodDrive(("fd2", "south"))))
      .then(actOk("pat", CreateRegion(("r1", "fd1"))))
      .then(actOk("pat", CreateRegion(("r2", "fd1"))))
      .then(actOk("pat", CreateRegion(("r3", "fd2"))))
      .then(actOk("pat", CreateArea(("a1", "r1"))))
      .then(actOk("pat", CreateArea(("a2", "r1"))))
      .then(actOk("pat", CreateArea(("a3", "r2"))))
      .then(actOk("pat", CreateArea(("a4", "r3"))))
      .then(actOk("pat", Assign(asg("olive", FoodDriveAdmin, FoodDriveScope("fd1")))))
      .then(actOk("olive", Assign(asg("rita", RegionCoordinator, RegionScope("r1")))))
      .then(actOk("rita", Assign(asg("ann", AreaCoordinator, AreaScope("a1")))))
      .then(actOk("olive", Assign(asg("vic", FoodDriveViewer, FoodDriveScope("fd1")))))
      .then(actOk("olive", Assign(asg("sam", Staff, FoodDriveScope("fd1")))))
      .then(actOk("olive", StartEvent("fd1")))
      .then(actOk("pat", StartEvent("fd2")))

  // --- Roles and scopes

  run areaCoordManagesOwnAreaTest =
    setup
      .then(actOk("ann", AddDriver(("dana", "a1"))))
      .expect(s.drivers.get("dana").area == "a1" and s.drivers.get("dana").link == Some(0))

  run areaCoordCannotManageOtherAreaTest =
    setup.then(act("ann", AddDriver(("dana", "a2")))).expect(refusedWith(Forbidden))

  run regionCoordManagesEveryAreaInRegionTest =
    setup
      .then(actOk("rita", AddDriver(("dana", "a2"))))
      .then(actOk("rita", AddDriver(("eli", "a1"))))
      .expect(s.drivers.get("eli").area == "a1")

  run regionCoordCannotManageOtherRegionTest =
    setup.then(act("rita", AddDriver(("dana", "a3")))).expect(refusedWith(Forbidden))

  run areaCoordCannotAppointAreaCoordTest =
    setup.then(act("ann", Assign(asg("vic", AreaCoordinator, AreaScope("a1"))))).expect(refusedWith(Forbidden))

  run regionCoordAppointsInOwnRegionTest =
    setup
      .then(actOk("rita", Assign(asg("vic", AreaCoordinator, AreaScope("a2")))))
      .then(act("rita", Assign(asg("vic", AreaCoordinator, AreaScope("a3"))))).expect(refusedWith(Forbidden))

  run regionCoordCannotAppointFoodDriveAdminTest =
    setup.then(act("rita", Assign(asg("vic", FoodDriveAdmin, FoodDriveScope("fd1"))))).expect(refusedWith(Forbidden))

  run foodDriveAdminAppointsFoodDriveAdminTest =
    setup.then(actOk("olive", Assign(asg("rita", FoodDriveAdmin, FoodDriveScope("fd1")))))

  run onlyPlatformAdminAppointsPlatformAdminTest =
    setup.then(act("olive", Assign(asg("vic", PlatformAdmin, Platform)))).expect(refusedWith(Forbidden))

  run lastPlatformAdminStaysTest =
    setup.then(act("pat", Unassign(asg("pat", PlatformAdmin, Platform)))).expect(refusedWith(LastPlatformAdmin))

  // 0010 D8
  run lastFoodDriveAdminCannotRemoveSelfTest =
    setup.then(act("olive", Unassign(asg("olive", FoodDriveAdmin, FoodDriveScope("fd1"))))).expect(refusedWith(LastFoodDriveAdmin))

  run lastFoodDriveAdminRemovedByPlatformAdminTest =
    setup.then(actOk("pat", RemoveUser(("olive", "fd1"))))

  run foodDriveAdminLeavesWhenAnotherExistsTest =
    setup
      .then(actOk("olive", Assign(asg("rita", FoodDriveAdmin, FoodDriveScope("fd1")))))
      .then(actOk("olive", RemoveUser(("olive", "fd1"))))

  // --- Removing roles and people (0024 D3)

  run onlyRoleCannotBeRemovedTest =
    setup
      .then(act("olive", Unassign(asg("vic", FoodDriveViewer, FoodDriveScope("fd1"))))).expect(refusedWith(LastRole))
      .then(actOk("olive", Assign(asg("vic", Staff, FoodDriveScope("fd1")))))
      .then(actOk("olive", Unassign(asg("vic", FoodDriveViewer, FoodDriveScope("fd1")))))
      .expect(rolesOf(s, "vic") == Set(Staff))

  // A platform admin stays a user when their food drive roles go.
  run platformAdminKeepsPlatformRoleTest =
    setup
      .then(actOk("pat", Assign(asg("pat", Staff, FoodDriveScope("fd1")))))
      .then(actOk("pat", Unassign(asg("pat", Staff, FoodDriveScope("fd1")))))
      .then(actOk("pat", Assign(asg("pat", Staff, FoodDriveScope("fd1")))))
      .then(actOk("olive", RemoveUser(("pat", "fd1"))))
      .expect(rolesOf(s, "pat") == Set(PlatformAdmin))

  run removedPersonCanJoinAnotherFoodDriveTest =
    setup
      .then(actOk("olive", Assign(asg("vic", Staff, FoodDriveScope("fd1")))))
      .then(actOk("olive", RemoveUser(("vic", "fd1"))))
      .expect(rolesOf(s, "vic") == Set())
      .then(act("olive", RemoveUser(("vic", "fd1")))).expect(okUnchanged)
      .then(actOk("pat", Assign(asg("vic", FoodDriveViewer, FoodDriveScope("fd2")))))

  // Whoever removes a person must be able to remove every role they hold there.
  run regionCoordRemovesOnlyOwnAreaCoordsTest =
    setup
      .then(act("rita", RemoveUser(("vic", "fd1")))).expect(refusedWith(Forbidden))
      .then(actOk("olive", Assign(asg("ann", Staff, FoodDriveScope("fd1")))))
      .then(act("rita", RemoveUser(("ann", "fd1")))).expect(refusedWith(Forbidden))
      .then(actOk("olive", Unassign(asg("ann", Staff, FoodDriveScope("fd1")))))
      .then(actOk("rita", RemoveUser(("ann", "fd1"))))

  run lastFoodDriveAdminCannotRemoveThemselfAsPersonTest =
    setup.then(act("olive", RemoveUser(("olive", "fd1")))).expect(refusedWith(LastFoodDriveAdmin))

  // --- Food drives (0017 D9)

  run onlyPlatformAdminCreatesFoodDriveTest =
    init
      .then(actOk("pat", CreateFoodDrive(("fd1", "north"))))
      .expect(s.foodDrives.get("fd1") == Live and s.phases.get("fd1") == OffSeason)
      .then(actOk("pat", Assign(asg("olive", FoodDriveAdmin, FoodDriveScope("fd1")))))
      .then(act("olive", CreateFoodDrive(("fd2", "south")))).expect(refusedWith(Forbidden))

  // 0024 D4: only a platform admin can learn that a slug is taken.
  run slugTakenTest =
    init
      .then(actOk("pat", CreateFoodDrive(("fd1", "north"))))
      .expect(s.slugs.get("fd1") == "north")
      .then(act("pat", CreateFoodDrive(("fd2", "north")))).expect(refusedWith(SlugTaken))
      .then(act("olive", CreateFoodDrive(("fd2", "north")))).expect(refusedWith(Forbidden))
      .then(actOk("pat", CreateFoodDrive(("fd2", "south"))))

  run uncreatedFoodDriveNotFoundTest =
    init
      .then(act("pat", StartEvent("fd1"))).expect(refusedWith(NotFound))
      .then(act("pat", CreateRegion(("r1", "fd1")))).expect(refusedWith(NotFound))
      .then(act("pat", Assign(asg("olive", FoodDriveAdmin, FoodDriveScope("fd1"))))).expect(refusedWith(NotFound))
      .then(act("pat", UseCallCentre("fd1"))).expect(refusedWith(NotFound))

  // --- Isolation

  run foodDriveAdminCannotSeeOtherFoodDriveTest =
    setup.then(act("olive", ViewArea("a4"))).expect(refusedWith(Forbidden))

  run foodDriveAdminCannotChangeOtherFoodDriveTest =
    setup.then(act("olive", AddDriver(("dana", "a4")))).expect(refusedWith(Forbidden))

  run userStaysInOneFoodDriveTest =
    setup.then(act("pat", Assign(asg("ann", FoodDriveViewer, FoodDriveScope("fd2"))))).expect(refusedWith(OtherFoodDrive))

  run platformAdminSeesEveryFoodDriveTest =
    setup.then(actOk("pat", ViewArea("a4"))).then(actOk("pat", ViewStats(FoodDriveScope("fd2"))))

  // --- Stats by scope (0010 D7)

  run viewerSeesStatsAtEveryLevelTest =
    setup
      .then(actOk("vic", ViewStats(FoodDriveScope("fd1"))))
      .then(actOk("vic", ViewStats(RegionScope("r2"))))
      .then(actOk("vic", ViewStats(AreaScope("a1"))))
      .then(act("vic", ViewArea("a1"))).expect(refusedWith(Forbidden))

  run viewerCannotSeeOtherFoodDriveStatsTest =
    setup.then(act("vic", ViewStats(AreaScope("a4")))).expect(refusedWith(Forbidden))

  run regionCoordSeesOwnRegionStatsTest =
    setup
      .then(actOk("rita", ViewStats(RegionScope("r1"))))
      .then(actOk("rita", ViewStats(AreaScope("a2"))))
      .then(act("rita", ViewStats(RegionScope("r2")))).expect(refusedWith(Forbidden))

  run regionCoordCannotSeeFoodDriveStatsTest =
    setup.then(act("rita", ViewStats(FoodDriveScope("fd1")))).expect(refusedWith(Forbidden))

  run areaCoordSeesOwnAreaStatsTest =
    setup
      .then(actOk("ann", ViewStats(AreaScope("a1"))))
      .then(act("ann", ViewStats(AreaScope("a2")))).expect(refusedWith(Forbidden))

  run areaCoordCannotSeeRegionStatsTest =
    setup.then(act("ann", ViewStats(RegionScope("r1")))).expect(refusedWith(Forbidden))

  run staffSeeNoStatsTest =
    setup.then(act("sam", ViewStats(FoodDriveScope("fd1")))).expect(refusedWith(Forbidden))

  // --- Seeing people, and the platform's food drives (0025)

  run foodDriveAdminSeesPeopleAtEveryLevelTest =
    setup
      .then(actOk("olive", ViewPeople(FoodDriveScope("fd1"))))
      .then(actOk("olive", ViewPeople(RegionScope("r2"))))
      .then(actOk("olive", ViewPeople(AreaScope("a1"))))
      .then(act("olive", ViewPeople(FoodDriveScope("fd2")))).expect(refusedWith(Forbidden))

  run regionCoordSeesOwnRegionPeopleTest =
    setup
      .then(actOk("rita", ViewPeople(RegionScope("r1"))))
      .then(actOk("rita", ViewPeople(AreaScope("a2"))))
      .then(act("rita", ViewPeople(RegionScope("r2")))).expect(refusedWith(Forbidden))
      .then(act("rita", ViewPeople(FoodDriveScope("fd1")))).expect(refusedWith(Forbidden))

  run areaCoordSeesOwnAreaPeopleTest =
    setup
      .then(actOk("ann", ViewPeople(AreaScope("a1"))))
      .then(act("ann", ViewPeople(AreaScope("a2")))).expect(refusedWith(Forbidden))
      .then(act("ann", ViewPeople(RegionScope("r1")))).expect(refusedWith(Forbidden))

  run viewersAndStaffSeeNoPeopleTest =
    setup
      .then(act("vic", ViewPeople(FoodDriveScope("fd1")))).expect(refusedWith(Forbidden))
      .then(act("vic", ViewPeople(AreaScope("a1")))).expect(refusedWith(Forbidden))
      .then(act("sam", ViewPeople(FoodDriveScope("fd1")))).expect(refusedWith(Forbidden))

  run onlyPlatformAdminsSeeTheFoodDrivesTest =
    setup
      .then(actOk("pat", ViewFoodDrives))
      .then(actOk("pat", ViewPeople(FoodDriveScope("fd2"))))
      .then(act("olive", ViewFoodDrives)).expect(refusedWith(Forbidden))

  run peopleOfAFoodDriveThatDoesNotExistTest =
    init
      .then(actOk("pat", ViewFoodDrives))
      .then(act("pat", ViewPeople(FoodDriveScope("fd1")))).expect(refusedWith(NotFound))
      .then(act("olive", ViewPeople(FoodDriveScope("fd1")))).expect(refusedWith(Forbidden))

  // --- Staff

  run inactiveStaffCannotUseCallCentreTest =
    setup
      .then(actOk("sam", UseCallCentre("fd1")))
      .then(actOk("olive", SetStaffActive(("sam", "fd1", false))))
      .then(act("sam", UseCallCentre("fd1"))).expect(refusedWith(Forbidden))

  // --- Regions and areas

  run regionWithAreasCannotBeDeletedTest =
    setup.then(act("olive", DeleteRegion("r1"))).expect(refusedWith(RegionHasAreas))

  run emptyRegionCanBeDeletedTest =
    setup
      .then(actOk("rita", DeleteArea("a1")))
      .then(actOk("rita", DeleteArea("a2")))
      .then(actOk("olive", DeleteRegion("r1")))
      .expect(s.assignments.forall(x => x.scope != RegionScope("r1")))

  run moveAreaNeedsBothRegionsTest =
    setup.then(act("rita", MoveArea(("a1", "r2")))).expect(refusedWith(Forbidden))

  run moveAreaWithBothRegionsTest =
    setup
      .then(actOk("olive", Assign(asg("rita", RegionCoordinator, RegionScope("r2")))))
      .then(actOk("rita", MoveArea(("a1", "r2"))))
      .expect(s.areas.get("a1").region == "r2")

  run areaCannotMoveToOtherFoodDriveTest =
    setup.then(act("pat", MoveArea(("a1", "r3")))).expect(refusedWith(OtherFoodDrive))

  // 0010 D6
  run deletingAreaDeletesItsDriversTest =
    setup
      .then(actOk("ann", AddDriver(("dana", "a1"))))
      .then(actOk("rita", AddDriver(("eli", "a2"))))
      .then(actOk("rita", DeleteArea("a1")))
      .expect(s.drivers.get("dana").status == Deleted and s.drivers.get("dana").link == None)
      .expect(s.drivers.get("eli").status == Live and revokedTokens == Set(0))

  // --- Drivers: one area per record (0010 D1, D2)

  // The same person drives for a1 and a2: two records, dana (a1) and eli (a2).
  run samePersonTwoAreas =
    setup
      .then(actOk("rita", Assign(asg("vic", AreaCoordinator, AreaScope("a2")))))
      .then(actOk("ann", AddDriver(("dana", "a1"))))
      .then(actOk("vic", AddDriver(("eli", "a2"))))

  run twoRecordsTwoLinksTest =
    samePersonTwoAreas
      .expect(linkView(s, 0) == Set("a1") and linkView(s, 1) == Set("a2"))

  run recordCannotJoinSecondAreaTest =
    // A request can't even say this: adding a driver always makes a new record (0014).
    samePersonTwoAreas.then(act("vic", AddDriver(("dana", "a2"))).fail())

  run otherAreaCoordCannotTouchDriverTest =
    samePersonTwoAreas
      .then(act("vic", ReplaceLink("dana"))).expect(refusedWith(Forbidden))

  run otherAreaCoordCannotDeleteDriverTest =
    samePersonTwoAreas
      .then(act("vic", DeleteDriver("dana"))).expect(refusedWith(Forbidden))

  // Answer 1 of the 2026-12-17 review: the coordinator who added a driver by mistake.
  run areaCoordDeletesOwnDriverTest =
    setup
      .then(actOk("ann", AddDriver(("dana", "a1"))))
      .then(actOk("ann", DeleteDriver("dana")))
      .expect(s.drivers.get("dana").status == Deleted)

  run regionCoordDeletesDriverTest =
    setup
      .then(actOk("ann", AddDriver(("dana", "a1"))))
      .then(actOk("rita", DeleteDriver("dana")))
      .expect(s.drivers.get("dana").status == Deleted and linkView(s, 0) == Set())

  // 0010 D10: replacing the link (sent to the wrong person, or leaked) means confirming again
  run replaceLinkResetsConfirmationTest =
    setup
      .then(actOk("ann", AddDriver(("dana", "a1"))))
      .then(actOk("ann", SendConfirmations("a1")))
      .then(confirmOk(0))
      .then(actOk("ann", ReplaceLink("dana")))
      .expect({
        val d = s.drivers.get("dana")
        d.link == Some(1) and not(d.confirmed) and not(d.emailSent)
      })
      .expect(linkView(s, 0) == Set() and revokedTokens == Set(0))
      .then(driverConfirms(0)).expect(refusedWith(LinkInvalid))

  run replacedLinkConfirmsTest =
    setup
      .then(actOk("ann", AddDriver(("dana", "a1"))))
      .then(actOk("ann", ReplaceLink("dana")))
      .then(confirmOk(1))
      .expect(s.drivers.get("dana").confirmed)

  // --- Confirmation

  run batchSendThenConfirmTest =
    setup
      .then(actOk("ann", AddDriver(("dana", "a1"))))
      .then(actOk("ann", AddDriver(("eli", "a1"))))
      .then(actOk("ann", SendConfirmations("a1")))
      .expect(s.drivers.get("dana").emailSent and s.drivers.get("eli").emailSent)
      .then(confirmOk(0))
      .expect(s.drivers.get("dana").confirmed and not(s.drivers.get("eli").confirmed))

  run wrongTokenCannotConfirmTest =
    setup
      .then(actOk("ann", AddDriver(("dana", "a1"))))
      .then(actOk("ann", AddDriver(("eli", "a1"))))
      .then(driverConfirms(2)).expect(refusedWith(LinkInvalid))   // never issued
      .then(confirmOk(1))
      .expect(s.drivers.get("eli").confirmed and not(s.drivers.get("dana").confirmed))

  // 0010 D9
  run resendKeepsConfirmationTest =
    setup
      .then(actOk("ann", AddDriver(("dana", "a1"))))
      .then(confirmOk(0))
      .then(actOk("ann", ResendConfirmation("dana")))
      .expect(s.drivers.get("dana").confirmed and s.drivers.get("dana").link == Some(0))

  run confirmingTwiceChangesNothingTest =
    setup
      .then(actOk("ann", AddDriver(("dana", "a1"))))
      .then(confirmOk(0))
      .then(driverConfirms(0)).expect(lastResult == Ok and s.drivers.get("dana").confirmed)

  // --- Off-season and the next event (0010 D4, D5)

  run offSeason =
    setup
      .then(actOk("ann", AddDriver(("dana", "a1"))))
      .then(actOk("pat", AddDriver(("fay", "a4"))))
      .then(confirmOk(0))
      .then(actOk("olive", EnterOffSeason("fd1")))

  run offSeasonEndsLinksTest =
    offSeason
      .expect({
        val d = s.drivers.get("dana")
        d.status == Live and d.area == "a1" and d.link == None and not(d.confirmed)
      })
      .expect(revokedTokens == Set(0))

  run oldLinkDeadInOffSeasonTest =
    offSeason.then(driverConfirms(0)).expect(refusedWith(LinkInvalid))

  run offSeasonOnlyForItsFoodDriveTest =
    offSeason.expect(s.drivers.get("fay").link == Some(1))

  run noDriverAddedInOffSeasonTest =
    offSeason.then(act("ann", AddDriver(("eli", "a1")))).expect(refusedWith(InOffSeason))

  run noUseAgainInOffSeasonTest =
    offSeason.then(act("ann", UseAgain("dana"))).expect(refusedWith(InOffSeason))

  run onlyFoodDriveAdminEndsEventTest =
    setup.then(act("rita", EnterOffSeason("fd1"))).expect(refusedWith(Forbidden))

  // An event starts once, from Off-season; starting it again is refused.
  run eventStartsOnlyFromOffSeasonTest =
    setup.then(act("olive", StartEvent("fd1"))).expect(refusedWith(EventAlreadyStarted))

  run lastYearDriverDeletedByAreaCoordTest =
    offSeason.then(actOk("ann", DeleteDriver("dana")))

  run nextEvent = offSeason.then(actOk("olive", StartEvent("fd1")))

  run coordinatorsCarryOverTest =
    nextEvent
      .expect(s.assignments.contains(asg("ann", AreaCoordinator, AreaScope("a1"))))
      .expect(s.assignments.contains(asg("rita", RegionCoordinator, RegionScope("r1"))))
      .expect(s.assignments.contains(asg("sam", Staff, FoodDriveScope("fd1"))))
      .then(actOk("ann", ViewArea("a1")))

  run useAgainIssuesFreshLinkTest =
    nextEvent
      .then(actOk("ann", UseAgain("dana")))
      .expect({
        val d = s.drivers.get("dana")
        d.link == Some(2) and not(d.confirmed) and not(d.emailSent)
      })
      .expect(linkView(s, 0) == Set())

  run offSeasonByDateEndsLinksTest =
    setup
      .then(actOk("ann", AddDriver(("dana", "a1"))))
      .then(offSeasonByDate("fd1"))
      .expect(s.phases.get("fd1") == OffSeason and s.drivers.get("dana").link == None)
      .then(driverConfirms(0)).expect(refusedWith(LinkInvalid))

  // --- Outcomes (0013 D5, 0014)

  // Permission is checked first: outside your reach the answer is Forbidden, even for
  // something that no longer exists.
  run notFoundOnlyWithinReachTest =
    setup
      .then(actOk("pat", DeleteArea("a4")))
      .then(act("olive", ViewArea("a4"))).expect(refusedWith(Forbidden))
      .then(act("pat", ViewArea("a4"))).expect(refusedWith(NotFound))

  run deletedThingsNotFoundTest =
    setup
      .then(actOk("ann", AddDriver(("dana", "a1"))))
      .then(actOk("ann", DeleteDriver("dana")))
      .then(act("ann", DeleteDriver("dana"))).expect(refusedWith(NotFound))
      .then(act("ann", ReplaceLink("dana"))).expect(refusedWith(NotFound))
      .then(actOk("rita", DeleteArea("a2")))
      .then(act("rita", ViewArea("a2"))).expect(refusedWith(NotFound))
      .then(act("rita", AddDriver(("eli", "a2")))).expect(refusedWith(NotFound))
      .then(act("olive", SetStaffActive(("vic", "fd1", false)))).expect(refusedWith(NotFound))

  run driverWithoutLinkNotTakingPartTest =
    offSeason
      .then(actOk("olive", StartEvent("fd1")))
      .then(act("ann", ReplaceLink("dana"))).expect(refusedWith(NotTakingPart))
      .then(act("ann", ResendConfirmation("dana"))).expect(refusedWith(NotTakingPart))

  run repeatsChangeNothingTest =
    setup
      .then(act("olive", Assign(asg("vic", FoodDriveViewer, FoodDriveScope("fd1"))))).expect(okUnchanged)
      .then(act("olive", Unassign(asg("vic", FoodDriveAdmin, FoodDriveScope("fd1"))))).expect(okUnchanged)
      .then(act("olive", SetStaffActive(("sam", "fd1", true)))).expect(okUnchanged)
      .then(act("rita", MoveArea(("a1", "r1")))).expect(okUnchanged)
      .then(actOk("ann", AddDriver(("dana", "a1"))))
      .then(act("ann", UseAgain("dana"))).expect(okUnchanged and s.drivers.get("dana").link == Some(0))
      .then(actOk("ann", SendConfirmations("a1")))
      .then(act("ann", SendConfirmations("a1"))).expect(okUnchanged)
      .then(actOk("olive", EnterOffSeason("fd1")))
      .then(act("olive", EnterOffSeason("fd1"))).expect(refusedWith(NoEventRunning))

  // --- Groups (0026)

  // g1 in r1 (rita's region), coordinated by gus.
  run withGroup =
    setup
      .then(actOk("rita", CreateGroup(("g1", "r1"))))
      .then(actOk("rita", Assign(asg("gus", GroupCoordinator, GroupScope("g1")))))

  run groupCoordSeesOnlyTheirGroupTest =
    withGroup
      .then(actOk("rita", CreateGroup(("g2", "r1"))))
      .then(actOk("gus", ViewGroup("g1")))
      .then(act("gus", ViewGroup("g2"))).expect(refusedWith(Forbidden))
      .then(act("gus", ViewArea("a1"))).expect(refusedWith(Forbidden))
      .then(act("gus", AddDriver(("dana", "a1")))).expect(refusedWith(Forbidden))
      .then(act("gus", DeleteGroup("g1"))).expect(refusedWith(Forbidden))

  run areaCoordDoesNotSeeGroupsTest =
    withGroup.then(act("ann", ViewGroup("g1"))).expect(refusedWith(Forbidden))

  run groupsAreMadeInOwnRegionTest =
    setup
      .then(act("rita", CreateGroup(("g1", "r2")))).expect(refusedWith(Forbidden))
      .then(act("ann", CreateGroup(("g1", "r1")))).expect(refusedWith(Forbidden))
      .then(actOk("olive", CreateGroup(("g1", "r2"))))
      .then(act("rita", Assign(asg("gus", GroupCoordinator, GroupScope("g1"))))).expect(refusedWith(Forbidden))

  run deletingGroupEndsItsCoordinatorsTest =
    withGroup
      .then(actOk("rita", DeleteGroup("g1")))
      .expect(rolesOf(s, "gus") == Set())
      .then(act("rita", ViewGroup("g1"))).expect(refusedWith(NotFound))

  run regionWithGroupsStaysTest =
    withGroup
      .then(actOk("rita", DeleteArea("a1")))
      .then(actOk("rita", DeleteArea("a2")))
      .then(act("olive", DeleteRegion("r1"))).expect(refusedWith(RegionHasGroups))
      .then(actOk("rita", DeleteGroup("g1")))
      .then(actOk("olive", DeleteRegion("r1")))

  // --- Signing in and secret links

  run uninvitedCannotSignInTest =
    init.then(signIn("olive")).expect(lastResult == Refused(NotInvited))
      .then(signIn("pat")).expect(lastResult == Ok)

  // Removing someone stops them at once: no session keeps old roles.
  run removedRoleStopsAtOnceTest =
    setup
      .then(signIn("vic")).expect(lastResult == Ok)
      .then(actOk("olive", RemoveUser(("vic", "fd1"))))
      .then(act("vic", ViewStats(FoodDriveScope("fd1")))).expect(refusedWith(Forbidden))
      .then(signIn("vic")).expect(lastResult == Refused(NotInvited))

  run openLinkTest =
    setup
      .then(actOk("ann", AddDriver(("dana", "a1"))))
      .then(openLink(0)).expect(lastResult == Ok)
      .then(openLink(1)).expect(lastResult == Refused(LinkInvalid))   // never issued
      .then(actOk("ann", ReplaceLink("dana")))
      .then(openLink(0)).expect(lastResult == Refused(LinkInvalid))
      .then(openLink(1)).expect(lastResult == Ok)
      .then(actOk("ann", DeleteDriver("dana")))
      .then(openLink(1)).expect(lastResult == Refused(LinkInvalid))
}
