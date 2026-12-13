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

  // --- Roles and scopes

  run areaCoordManagesOwnAreaTest =
    setup
      .then(act("ann", AddDriver(("dana", "a1"))))
      .expect(s.drivers.get("dana").areas == Set("a1") and isSome(s.drivers.get("dana").link))

  run areaCoordCannotManageOtherAreaTest =
    setup.then(act("ann", AddDriver(("dana", "a2"))).fail())

  run regionCoordManagesEveryAreaInRegionTest =
    setup
      .then(act("rita", AddDriver(("dana", "a2"))))
      .then(act("rita", AddDriver(("eli", "a1"))))
      .expect(s.drivers.get("eli").areas == Set("a1"))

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

  run lastOrgAdminCanBeRemovedTest =
    setup.then(act("pat", Unassign(asg("olive", OrgAdmin, OrgScope("o1")))))

  // --- Isolation

  run orgAdminCannotSeeOtherOrgTest =
    setup.then(act("olive", ViewArea("a4")).fail())

  run orgAdminCannotChangeOtherOrgTest =
    setup.then(act("olive", AddDriver(("dana", "a4"))).fail())

  run userStaysInOneOrgTest =
    setup.then(act("pat", Assign(asg("ann", OrgViewer, OrgScope("o2")))).fail())

  run platformAdminSeesEveryOrgTest =
    setup.then(act("pat", ViewArea("a4"))).then(act("pat", ViewStats("o2")))

  run driverStaysInOneOrgTest =
    setup
      .then(act("ann", AddDriver(("dana", "a1"))))
      .then(act("pat", AddDriver(("dana", "a4"))).fail())

  // --- Viewers and staff

  run viewerSeesStatsOnlyTest =
    setup
      .then(act("vic", ViewStats("o1")))
      .then(act("vic", ViewArea("a1")).fail())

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

  run deletingLastAreaRevokesLinkTest =
    setup
      .then(act("ann", AddDriver(("dana", "a1"))))
      .then(act("rita", DeleteArea("a1")))
      .expect(s.drivers.get("dana").link == None and revokedTokens == Set(0))

  // --- Drivers in several areas (D6, D8)

  // dana drives in a1 (ann's) and a2 (vic's).
  run twoAreaDriver =
    setup
      .then(act("rita", Assign(asg("vic", AreaCoordinator, AreaScope("a2")))))
      .then(act("ann", AddDriver(("dana", "a1"))))
      .then(act("vic", AddDriver(("dana", "a2"))))

  run oneLinkForTwoAreasTest =
    twoAreaDriver
      .expect(s.drivers.get("dana").link == Some(0) and linkView(s, 0) == Set("a1", "a2"))

  run areaCoordCannotDeleteSharedDriverTest =
    twoAreaDriver.then(act("ann", DeleteDriver("dana")).fail())

  run areaCoordRemovesSharedDriverFromOwnAreaTest =
    twoAreaDriver
      .then(act("ann", RemoveDriverFromArea(("dana", "a1"))))
      .expect(s.drivers.get("dana").areas == Set("a2") and s.drivers.get("dana").link == Some(0))

  run regionCoordDeletesSharedDriverTest =
    twoAreaDriver
      .then(act("rita", DeleteDriver("dana")))
      .expect(s.drivers.get("dana").status == Deleted and linkView(s, 0) == Set())

  run eitherAreaCoordReissuesLinkTest =
    twoAreaDriver
      .then(act("vic", ReissueLink("dana")))
      .expect(s.drivers.get("dana").link == Some(1) and linkView(s, 0) == Set()
              and revokedTokens == Set(0))

  // --- Confirmation (backlog item, modelled here)

  run batchSendThenConfirmTest =
    setup
      .then(act("ann", AddDriver(("dana", "a1"))))
      .then(act("ann", AddDriver(("eli", "a1"))))
      .then(act("ann", SendConfirmations("a1")))
      .expect(s.drivers.get("dana").emailSent and s.drivers.get("eli").emailSent)
      .then(act("ann", ResendConfirmation("dana")))
      .then(driverConfirms("dana", 0))
      .expect(s.drivers.get("dana").confirmed and not(s.drivers.get("eli").confirmed))

  run wrongTokenCannotConfirmTest =
    setup
      .then(act("ann", AddDriver(("dana", "a1"))))
      .then(act("ann", AddDriver(("eli", "a1"))))
      .then(driverConfirms("dana", 1).fail())

  // --- New event: carry-over (D11)

  run newEvent =
    setup
      .then(act("ann", AddDriver(("dana", "a1"))))
      .then(driverConfirms("dana", 0))
      .then(act("olive", StartEvent("o1")))

  run newEventEndsAreaLevelAccessTest =
    newEvent
      .expect(not(s.assignments.contains(asg("ann", AreaCoordinator, AreaScope("a1")))))
      .expect(s.assignments.contains(asg("rita", RegionCoordinator, RegionScope("r1"))))
      .expect(s.assignments.contains(asg("sam", Staff, OrgScope("o1"))))
      .then(act("ann", ViewArea("a1")).fail())

  run newEventResetsDriversTest =
    newEvent
      .expect({
        val d = s.drivers.get("dana")
        d.areas == Set() and d.lastAreas == Set("a1") and d.link == None and not(d.confirmed)
      })

  run oldLinkDeadAfterNewEventTest =
    newEvent.then(driverConfirms("dana", 0).fail())

  run useAgainIssuesFreshLinkTest =
    newEvent
      .then(act("rita", AddDriver(("dana", "a1"))))
      .expect(s.drivers.get("dana").link == Some(1) and linkView(s, 0) == Set()
              and not(s.drivers.get("dana").confirmed))

  run lastYearDriverDeletedByRegionCoordTest =
    newEvent.then(act("rita", DeleteDriver("dana")))

  // Unused for two events: no areas at all, so only an organization admin can delete.
  run longUnusedDriverNeedsOrgAdminTest =
    newEvent
      .then(act("olive", StartEvent("o1")))
      .then(act("rita", DeleteDriver("dana")).fail())

  run longUnusedDriverDeletedByOrgAdminTest =
    newEvent
      .then(act("olive", StartEvent("o1")))
      .then(act("olive", DeleteDriver("dana")))
}
