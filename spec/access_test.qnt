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

  // Requests always happen (0013 D5). A step that must go ahead uses actOk or confirmOk,
  // which fail when the request is refused; a refusal is checked with refusedWith.
  action actOk(u: UserId, op: Op): bool = all { refusal(s, u, op) == None, act(u, op) }
  action confirmOk(t: Token): bool = all { linkResult(s, t) == Ok, driverConfirms(t) }

  def refusedWith(r: Reason): bool =
    lastResult == Refused(r) and match lastOp { | Some(rec) => not(rec.changed) | None => true }
  def okUnchanged: bool =
    lastResult == Ok and match lastOp { | Some(rec) => not(rec.changed) | None => false }

  // Organization o1 has regions r1 (areas a1, a2) and r2 (area a3); o2 has r3 (area a4).
  // olive: o1 admin. rita: r1 coordinator. ann: a1 coordinator. vic: o1 viewer. sam: o1 staff.
  // Both organizations are in an event.
  run setup =
    init
      .then(actOk("pat", CreateRegion(("r1", "o1"))))
      .then(actOk("pat", CreateRegion(("r2", "o1"))))
      .then(actOk("pat", CreateRegion(("r3", "o2"))))
      .then(actOk("pat", CreateArea(("a1", "r1"))))
      .then(actOk("pat", CreateArea(("a2", "r1"))))
      .then(actOk("pat", CreateArea(("a3", "r2"))))
      .then(actOk("pat", CreateArea(("a4", "r3"))))
      .then(actOk("pat", Assign(asg("olive", OrgAdmin, OrgScope("o1")))))
      .then(actOk("olive", Assign(asg("rita", RegionCoordinator, RegionScope("r1")))))
      .then(actOk("rita", Assign(asg("ann", AreaCoordinator, AreaScope("a1")))))
      .then(actOk("olive", Assign(asg("vic", OrgViewer, OrgScope("o1")))))
      .then(actOk("olive", Assign(asg("sam", Staff, OrgScope("o1")))))
      .then(actOk("olive", StartEvent("o1")))
      .then(actOk("pat", StartEvent("o2")))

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

  run regionCoordCannotAppointOrgAdminTest =
    setup.then(act("rita", Assign(asg("vic", OrgAdmin, OrgScope("o1"))))).expect(refusedWith(Forbidden))

  run orgAdminAppointsOrgAdminTest =
    setup.then(actOk("olive", Assign(asg("rita", OrgAdmin, OrgScope("o1")))))

  run onlyPlatformAdminAppointsPlatformAdminTest =
    setup.then(act("olive", Assign(asg("vic", PlatformAdmin, Platform)))).expect(refusedWith(Forbidden))

  run lastPlatformAdminStaysTest =
    setup.then(act("pat", Unassign(asg("pat", PlatformAdmin, Platform)))).expect(refusedWith(LastPlatformAdmin))

  // 0010 D8
  run lastOrgAdminCannotRemoveSelfTest =
    setup.then(act("olive", Unassign(asg("olive", OrgAdmin, OrgScope("o1"))))).expect(refusedWith(LastOrgAdmin))

  run lastOrgAdminRemovedByPlatformAdminTest =
    setup.then(actOk("pat", Unassign(asg("olive", OrgAdmin, OrgScope("o1")))))

  run orgAdminLeavesWhenAnotherExistsTest =
    setup
      .then(actOk("olive", Assign(asg("rita", OrgAdmin, OrgScope("o1")))))
      .then(actOk("olive", Unassign(asg("olive", OrgAdmin, OrgScope("o1")))))

  // --- Isolation

  run orgAdminCannotSeeOtherOrgTest =
    setup.then(act("olive", ViewArea("a4"))).expect(refusedWith(Forbidden))

  run orgAdminCannotChangeOtherOrgTest =
    setup.then(act("olive", AddDriver(("dana", "a4")))).expect(refusedWith(Forbidden))

  run userStaysInOneOrgTest =
    setup.then(act("pat", Assign(asg("ann", OrgViewer, OrgScope("o2"))))).expect(refusedWith(OtherOrganization))

  run platformAdminSeesEveryOrgTest =
    setup.then(actOk("pat", ViewArea("a4"))).then(actOk("pat", ViewStats(OrgScope("o2"))))

  // --- Stats by scope (0010 D7)

  run viewerSeesStatsAtEveryLevelTest =
    setup
      .then(actOk("vic", ViewStats(OrgScope("o1"))))
      .then(actOk("vic", ViewStats(RegionScope("r2"))))
      .then(actOk("vic", ViewStats(AreaScope("a1"))))
      .then(act("vic", ViewArea("a1"))).expect(refusedWith(Forbidden))

  run viewerCannotSeeOtherOrgStatsTest =
    setup.then(act("vic", ViewStats(AreaScope("a4")))).expect(refusedWith(Forbidden))

  run regionCoordSeesOwnRegionStatsTest =
    setup
      .then(actOk("rita", ViewStats(RegionScope("r1"))))
      .then(actOk("rita", ViewStats(AreaScope("a2"))))
      .then(act("rita", ViewStats(RegionScope("r2")))).expect(refusedWith(Forbidden))

  run regionCoordCannotSeeOrgStatsTest =
    setup.then(act("rita", ViewStats(OrgScope("o1")))).expect(refusedWith(Forbidden))

  run areaCoordSeesOwnAreaStatsTest =
    setup
      .then(actOk("ann", ViewStats(AreaScope("a1"))))
      .then(act("ann", ViewStats(AreaScope("a2")))).expect(refusedWith(Forbidden))

  run areaCoordCannotSeeRegionStatsTest =
    setup.then(act("ann", ViewStats(RegionScope("r1")))).expect(refusedWith(Forbidden))

  run staffSeeNoStatsTest =
    setup.then(act("sam", ViewStats(OrgScope("o1")))).expect(refusedWith(Forbidden))

  // --- Staff

  run inactiveStaffCannotUseCallCentreTest =
    setup
      .then(actOk("sam", UseCallCentre("o1")))
      .then(actOk("olive", SetStaffActive(("sam", "o1", false))))
      .then(act("sam", UseCallCentre("o1"))).expect(refusedWith(Forbidden))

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

  run areaCannotMoveToOtherOrgTest =
    setup.then(act("pat", MoveArea(("a1", "r3")))).expect(refusedWith(OtherOrganization))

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
      .then(actOk("olive", EnterOffSeason("o1")))

  run offSeasonEndsLinksTest =
    offSeason
      .expect({
        val d = s.drivers.get("dana")
        d.status == Live and d.area == "a1" and d.link == None and not(d.confirmed)
      })
      .expect(revokedTokens == Set(0))

  run oldLinkDeadInOffSeasonTest =
    offSeason.then(driverConfirms(0)).expect(refusedWith(LinkInvalid))

  run offSeasonOnlyForItsOrgTest =
    offSeason.expect(s.drivers.get("fay").link == Some(1))

  run noDriverAddedInOffSeasonTest =
    offSeason.then(act("ann", AddDriver(("eli", "a1")))).expect(refusedWith(InOffSeason))

  run noUseAgainInOffSeasonTest =
    offSeason.then(act("ann", UseAgain("dana"))).expect(refusedWith(InOffSeason))

  run onlyOrgAdminEndsEventTest =
    setup.then(act("rita", EnterOffSeason("o1"))).expect(refusedWith(Forbidden))

  // An event starts once, from Off-season; starting it again is refused.
  run eventStartsOnlyFromOffSeasonTest =
    setup.then(act("olive", StartEvent("o1"))).expect(refusedWith(EventAlreadyStarted))

  run lastYearDriverDeletedByAreaCoordTest =
    offSeason.then(actOk("ann", DeleteDriver("dana")))

  run nextEvent = offSeason.then(actOk("olive", StartEvent("o1")))

  run coordinatorsCarryOverTest =
    nextEvent
      .expect(s.assignments.contains(asg("ann", AreaCoordinator, AreaScope("a1"))))
      .expect(s.assignments.contains(asg("rita", RegionCoordinator, RegionScope("r1"))))
      .expect(s.assignments.contains(asg("sam", Staff, OrgScope("o1"))))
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
      .then(offSeasonByDate("o1"))
      .expect(s.phases.get("o1") == OffSeason and s.drivers.get("dana").link == None)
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
      .then(act("olive", SetStaffActive(("vic", "o1", false)))).expect(refusedWith(NotFound))

  run driverWithoutLinkNotTakingPartTest =
    offSeason
      .then(actOk("olive", StartEvent("o1")))
      .then(act("ann", ReplaceLink("dana"))).expect(refusedWith(NotTakingPart))
      .then(act("ann", ResendConfirmation("dana"))).expect(refusedWith(NotTakingPart))

  run repeatsChangeNothingTest =
    setup
      .then(act("olive", Assign(asg("vic", OrgViewer, OrgScope("o1"))))).expect(okUnchanged)
      .then(act("olive", Unassign(asg("vic", OrgAdmin, OrgScope("o1"))))).expect(okUnchanged)
      .then(act("olive", SetStaffActive(("sam", "o1", true)))).expect(okUnchanged)
      .then(act("rita", MoveArea(("a1", "r1")))).expect(okUnchanged)
      .then(actOk("ann", AddDriver(("dana", "a1"))))
      .then(act("ann", UseAgain("dana"))).expect(okUnchanged and s.drivers.get("dana").link == Some(0))
      .then(actOk("ann", SendConfirmations("a1")))
      .then(act("ann", SendConfirmations("a1"))).expect(okUnchanged)
      .then(actOk("olive", EnterOffSeason("o1")))
      .then(act("olive", EnterOffSeason("o1"))).expect(refusedWith(NoEventRunning))

  // --- Signing in and secret links

  run uninvitedCannotSignInTest =
    init.then(signIn("olive")).expect(lastResult == Refused(NotInvited))
      .then(signIn("pat")).expect(lastResult == Ok)

  // Removing someone's last role stops them at once: no session keeps old roles.
  run removedRoleStopsAtOnceTest =
    setup
      .then(signIn("vic")).expect(lastResult == Ok)
      .then(actOk("olive", Unassign(asg("vic", OrgViewer, OrgScope("o1")))))
      .then(act("vic", ViewStats(OrgScope("o1")))).expect(refusedWith(Forbidden))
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
