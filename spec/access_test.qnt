// -*- mode: Bluespec; -*-
// Scenario tests for access.qnt.
// Run: quint test access_test.qnt --main=access_test
module access_test {
  import access(
    ORGS = Set("o1", "o2"),
    REGIONS = Set("r1", "r2", "r3"),
    AREAS = Set("a1", "a2", "a3", "a4"),
    USERS = Set("pat", "olive", "rita", "ann", "vic", "sam"),
    DRIVERS = Set("dana", "eli", "fay"),
    PLATFORM_ADMINS = Set("pat")
  ).* from "./access"

  pure def asg(u: UserId, role: Role, sc: Scope): Assignment = { user: u, role: role, scope: sc }

  // Organization o1 has regions r1 (areas a1, a2) and r2 (area a3); o2 has r3 (area a4).
  // olive: o1 admin. rita: r1 coordinator. ann: a1 coordinator. vic: o1 viewer. sam: o1 staff.
  // Both organizations are in an event.
  run setup =
    init
      .then(act("pat", CreateRegion(("r1", "o1"))))
      .then(act("pat", CreateRegion(("r2", "o1"))))
      .then(act("pat", CreateRegion(("r3", "o2"))))
      .then(act("pat", CreateArea(("a1", "r1"))))
      .then(act("pat", CreateArea(("a2", "r1"))))
      .then(act("pat", CreateArea(("a3", "r2"))))
      .then(act("pat", CreateArea(("a4", "r3"))))
      .then(act("pat", Assign(asg("olive", OrgAdmin, OrgScope("o1")))))
      .then(act("olive", Assign(asg("rita", RegionCoordinator, RegionScope("r1")))))
      .then(act("rita", Assign(asg("ann", AreaCoordinator, AreaScope("a1")))))
      .then(act("olive", Assign(asg("vic", OrgViewer, OrgScope("o1")))))
      .then(act("olive", Assign(asg("sam", Staff, OrgScope("o1")))))
      .then(act("olive", StartEvent("o1")))
      .then(act("pat", StartEvent("o2")))

  // --- Roles and scopes

  run areaCoordManagesOwnAreaTest =
    setup
      .then(act("ann", AddDriver(("dana", "a1"))))
      .expect(s.drivers.get("dana").area == "a1" and s.drivers.get("dana").link == Some(0))

  run areaCoordCannotManageOtherAreaTest =
    setup.then(act("ann", AddDriver(("dana", "a2"))).fail())

  run regionCoordManagesEveryAreaInRegionTest =
    setup
      .then(act("rita", AddDriver(("dana", "a2"))))
      .then(act("rita", AddDriver(("eli", "a1"))))
      .expect(s.drivers.get("eli").area == "a1")

  run regionCoordCannotManageOtherRegionTest =
    setup.then(act("rita", AddDriver(("dana", "a3"))).fail())

  run areaCoordCannotAppointAreaCoordTest =
    setup.then(act("ann", Assign(asg("vic", AreaCoordinator, AreaScope("a1")))).fail())

  run regionCoordAppointsInOwnRegionTest =
    setup
      .then(act("rita", Assign(asg("vic", AreaCoordinator, AreaScope("a2")))))
      .then(act("rita", Assign(asg("vic", AreaCoordinator, AreaScope("a3")))).fail())

  run regionCoordCannotAppointOrgAdminTest =
    setup.then(act("rita", Assign(asg("vic", OrgAdmin, OrgScope("o1")))).fail())

  run orgAdminAppointsOrgAdminTest =
    setup.then(act("olive", Assign(asg("rita", OrgAdmin, OrgScope("o1")))))

  run onlyPlatformAdminAppointsPlatformAdminTest =
    setup.then(act("olive", Assign(asg("vic", PlatformAdmin, Platform))).fail())

  run lastPlatformAdminStaysTest =
    setup.then(act("pat", Unassign(asg("pat", PlatformAdmin, Platform))).fail())

  // 0010 D8
  run lastOrgAdminCannotRemoveSelfTest =
    setup.then(act("olive", Unassign(asg("olive", OrgAdmin, OrgScope("o1")))).fail())

  run lastOrgAdminRemovedByPlatformAdminTest =
    setup.then(act("pat", Unassign(asg("olive", OrgAdmin, OrgScope("o1")))))

  run orgAdminLeavesWhenAnotherExistsTest =
    setup
      .then(act("olive", Assign(asg("rita", OrgAdmin, OrgScope("o1")))))
      .then(act("olive", Unassign(asg("olive", OrgAdmin, OrgScope("o1")))))

  // --- Isolation

  run orgAdminCannotSeeOtherOrgTest =
    setup.then(act("olive", ViewArea("a4")).fail())

  run orgAdminCannotChangeOtherOrgTest =
    setup.then(act("olive", AddDriver(("dana", "a4"))).fail())

  run userStaysInOneOrgTest =
    setup.then(act("pat", Assign(asg("ann", OrgViewer, OrgScope("o2")))).fail())

  run platformAdminSeesEveryOrgTest =
    setup.then(act("pat", ViewArea("a4"))).then(act("pat", ViewStats(OrgScope("o2"))))

  // --- Stats by scope (0010 D7)

  run viewerSeesStatsAtEveryLevelTest =
    setup
      .then(act("vic", ViewStats(OrgScope("o1"))))
      .then(act("vic", ViewStats(RegionScope("r2"))))
      .then(act("vic", ViewStats(AreaScope("a1"))))
      .then(act("vic", ViewArea("a1")).fail())

  run viewerCannotSeeOtherOrgStatsTest =
    setup.then(act("vic", ViewStats(AreaScope("a4"))).fail())

  run regionCoordSeesOwnRegionStatsTest =
    setup
      .then(act("rita", ViewStats(RegionScope("r1"))))
      .then(act("rita", ViewStats(AreaScope("a2"))))
      .then(act("rita", ViewStats(RegionScope("r2"))).fail())

  run regionCoordCannotSeeOrgStatsTest =
    setup.then(act("rita", ViewStats(OrgScope("o1"))).fail())

  run areaCoordSeesOwnAreaStatsTest =
    setup
      .then(act("ann", ViewStats(AreaScope("a1"))))
      .then(act("ann", ViewStats(AreaScope("a2"))).fail())

  run areaCoordCannotSeeRegionStatsTest =
    setup.then(act("ann", ViewStats(RegionScope("r1"))).fail())

  run staffSeeNoStatsTest =
    setup.then(act("sam", ViewStats(OrgScope("o1"))).fail())

  // --- Staff

  run inactiveStaffCannotUseCallCentreTest =
    setup
      .then(act("sam", UseCallCentre("o1")))
      .then(act("olive", SetStaffActive(("sam", "o1", false))))
      .then(act("sam", UseCallCentre("o1")).fail())

  // --- Regions and areas

  run regionWithAreasCannotBeDeletedTest =
    setup.then(act("olive", DeleteRegion("r1")).fail())

  run emptyRegionCanBeDeletedTest =
    setup
      .then(act("rita", DeleteArea("a1")))
      .then(act("rita", DeleteArea("a2")))
      .then(act("olive", DeleteRegion("r1")))
      .expect(s.assignments.forall(x => x.scope != RegionScope("r1")))

  run moveAreaNeedsBothRegionsTest =
    setup.then(act("rita", MoveArea(("a1", "r2"))).fail())

  run moveAreaWithBothRegionsTest =
    setup
      .then(act("olive", Assign(asg("rita", RegionCoordinator, RegionScope("r2")))))
      .then(act("rita", MoveArea(("a1", "r2"))))
      .expect(s.areas.get("a1").region == "r2")

  run areaCannotMoveToOtherOrgTest =
    setup.then(act("pat", MoveArea(("a1", "r3"))).fail())

  // 0010 D6
  run deletingAreaDeletesItsDriversTest =
    setup
      .then(act("ann", AddDriver(("dana", "a1"))))
      .then(act("rita", AddDriver(("eli", "a2"))))
      .then(act("rita", DeleteArea("a1")))
      .expect(s.drivers.get("dana").status == Deleted and s.drivers.get("dana").link == None)
      .expect(s.drivers.get("eli").status == Live and revokedTokens == Set(0))

  // --- Drivers: one area per record (0010 D1, D2)

  // The same person drives for a1 and a2: two records, dana (a1) and eli (a2).
  run samePersonTwoAreas =
    setup
      .then(act("rita", Assign(asg("vic", AreaCoordinator, AreaScope("a2")))))
      .then(act("ann", AddDriver(("dana", "a1"))))
      .then(act("vic", AddDriver(("eli", "a2"))))

  run twoRecordsTwoLinksTest =
    samePersonTwoAreas
      .expect(linkView(s, 0) == Set("a1") and linkView(s, 1) == Set("a2"))

  run recordCannotJoinSecondAreaTest =
    samePersonTwoAreas.then(act("vic", AddDriver(("dana", "a2"))).fail())

  run otherAreaCoordCannotTouchDriverTest =
    samePersonTwoAreas
      .then(act("vic", ReplaceLink("dana")).fail())

  run otherAreaCoordCannotDeleteDriverTest =
    samePersonTwoAreas
      .then(act("vic", DeleteDriver("dana")).fail())

  // Answer 1 of the 2026-12-17 review: the coordinator who added a driver by mistake.
  run areaCoordDeletesOwnDriverTest =
    setup
      .then(act("ann", AddDriver(("dana", "a1"))))
      .then(act("ann", DeleteDriver("dana")))
      .expect(s.drivers.get("dana").status == Deleted)

  run regionCoordDeletesDriverTest =
    setup
      .then(act("ann", AddDriver(("dana", "a1"))))
      .then(act("rita", DeleteDriver("dana")))
      .expect(s.drivers.get("dana").status == Deleted and linkView(s, 0) == Set())

  // 0010 D10: replacing the link (sent to the wrong person, or leaked) means confirming again
  run replaceLinkResetsConfirmationTest =
    setup
      .then(act("ann", AddDriver(("dana", "a1"))))
      .then(act("ann", SendConfirmations("a1")))
      .then(driverConfirms("dana", 0))
      .then(act("ann", ReplaceLink("dana")))
      .expect({
        val d = s.drivers.get("dana")
        d.link == Some(1) and not(d.confirmed) and not(d.emailSent)
      })
      .expect(linkView(s, 0) == Set() and revokedTokens == Set(0))
      .then(driverConfirms("dana", 0).fail())

  run replacedLinkConfirmsTest =
    setup
      .then(act("ann", AddDriver(("dana", "a1"))))
      .then(act("ann", ReplaceLink("dana")))
      .then(driverConfirms("dana", 1))
      .expect(s.drivers.get("dana").confirmed)

  // --- Confirmation

  run batchSendThenConfirmTest =
    setup
      .then(act("ann", AddDriver(("dana", "a1"))))
      .then(act("ann", AddDriver(("eli", "a1"))))
      .then(act("ann", SendConfirmations("a1")))
      .expect(s.drivers.get("dana").emailSent and s.drivers.get("eli").emailSent)
      .then(driverConfirms("dana", 0))
      .expect(s.drivers.get("dana").confirmed and not(s.drivers.get("eli").confirmed))

  run wrongTokenCannotConfirmTest =
    setup
      .then(act("ann", AddDriver(("dana", "a1"))))
      .then(act("ann", AddDriver(("eli", "a1"))))
      .then(driverConfirms("dana", 1).fail())

  // 0010 D9
  run resendKeepsConfirmationTest =
    setup
      .then(act("ann", AddDriver(("dana", "a1"))))
      .then(driverConfirms("dana", 0))
      .then(act("ann", ResendConfirmation("dana")))
      .expect(s.drivers.get("dana").confirmed and s.drivers.get("dana").link == Some(0))

  run confirmingTwiceChangesNothingTest =
    setup
      .then(act("ann", AddDriver(("dana", "a1"))))
      .then(driverConfirms("dana", 0))
      .then(driverConfirms("dana", 0).fail())

  // --- Off-season and the next event (0010 D4, D5)

  run offSeason =
    setup
      .then(act("ann", AddDriver(("dana", "a1"))))
      .then(act("pat", AddDriver(("fay", "a4"))))
      .then(driverConfirms("dana", 0))
      .then(act("olive", EnterOffSeason("o1")))

  run offSeasonEndsLinksTest =
    offSeason
      .expect({
        val d = s.drivers.get("dana")
        d.status == Live and d.area == "a1" and d.link == None and not(d.confirmed)
      })
      .expect(revokedTokens == Set(0))

  run oldLinkDeadInOffSeasonTest =
    offSeason.then(driverConfirms("dana", 0).fail())

  run offSeasonOnlyForItsOrgTest =
    offSeason.expect(s.drivers.get("fay").link == Some(1))

  run noDriverAddedInOffSeasonTest =
    offSeason.then(act("ann", AddDriver(("eli", "a1"))).fail())

  run noUseAgainInOffSeasonTest =
    offSeason.then(act("ann", UseAgain("dana")).fail())

  run onlyOrgAdminEndsEventTest =
    setup.then(act("rita", EnterOffSeason("o1")).fail())

  run eventStartsOnlyFromOffSeasonTest =
    setup.then(act("olive", StartEvent("o1")).fail())

  run lastYearDriverDeletedByAreaCoordTest =
    offSeason.then(act("ann", DeleteDriver("dana")))

  run nextEvent = offSeason.then(act("olive", StartEvent("o1")))

  run coordinatorsCarryOverTest =
    nextEvent
      .expect(s.assignments.contains(asg("ann", AreaCoordinator, AreaScope("a1"))))
      .expect(s.assignments.contains(asg("rita", RegionCoordinator, RegionScope("r1"))))
      .expect(s.assignments.contains(asg("sam", Staff, OrgScope("o1"))))
      .then(act("ann", ViewArea("a1")))

  run useAgainIssuesFreshLinkTest =
    nextEvent
      .then(act("ann", UseAgain("dana")))
      .expect({
        val d = s.drivers.get("dana")
        d.link == Some(2) and not(d.confirmed) and not(d.emailSent)
      })
      .expect(linkView(s, 0) == Set())

  run offSeasonByDateEndsLinksTest =
    setup
      .then(act("ann", AddDriver(("dana", "a1"))))
      .then(offSeasonByDate("o1"))
      .expect(s.phases.get("o1") == OffSeason and s.drivers.get("dana").link == None)
      .then(driverConfirms("dana", 0).fail())
}
