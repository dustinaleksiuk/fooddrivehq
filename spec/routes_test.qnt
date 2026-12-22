// -*- mode: Bluespec; -*-
// Scenario tests for routes.qnt.
// Run: quint test routes_test.qnt --main=routes_test
module routes_test {
  import routes(
    ROUTES = Set("r1", "r2", "r3"),
    AREA_REGION = Map("a1" -> "north", "a2" -> "north", "a3" -> "south"),
    GROUP_REGION = Map("g1" -> "north", "g2" -> "south"),
    VOLUNTEERS = Set("vera", "walt"),
    ADMINS = Set("olive"),
    REGION_COORDS = Set(("rita", "north")),
    AREA_COORDS = Set(("ann", "a1")),
    GROUP_COORDS = Set(("gus", "g1")),
    OUTSIDERS = Set("sam"),
    MAX_IMPORTS = 9
  ).* from "./routes"

  pure def at(a: AreaId, n: int): RouteData = { home: a, shape: n }
  action actOk(u: UserId, op: Op): bool = all { refusal(s, u, op) == None, act(u, op) }
  action fileOk(f: RouteId -> RouteData, whole: bool): bool =
    actOk("olive", ImportRoutes({ file: f, replaceAll: whole }))
  def no(r: Reason): bool = lastResult == Refused(r) and s == prev

  // Version 1: r1 in a1, r2 in a2, r3 in a3. An event is on.
  run setup = init
    .then(fileOk(Map("r1" -> at("a1", 1), "r2" -> at("a2", 1), "r3" -> at("a3", 1)), true))
    .then(startEvent)

  // --- Giving out routes

  run volunteerOpensTheirRouteTest = setup
    .then(actOk("ann", AssignVolunteer(("r1", "vera"))))
    .then(openLink(0)).expect(lastResult == Ok and shown == Set("r1"))
    .then(openLink(1)).expect(no(LinkInvalid))

  run areaCoordOnlyOwnAreaTest = setup
    .then(act("ann", AssignVolunteer(("r2", "vera")))).expect(no(Forbidden))
    .then(act("ann", ViewRoute("r2"))).expect(no(Forbidden))
    .then(actOk("rita", AssignVolunteer(("r2", "vera"))))
    .then(act("rita", AssignVolunteer(("r3", "vera")))).expect(no(Forbidden))

  run takenRouteIsNotSwappedTest = setup
    .then(actOk("ann", AssignVolunteer(("r1", "vera"))))
    .then(act("ann", AssignVolunteer(("r1", "walt")))).expect(no(HasVolunteer))
    .then(actOk("ann", AssignVolunteer(("r1", "vera")))).expect(s == prev)   // a double-click
    .then(actOk("ann", TakeBack("r1")))
    .then(actOk("ann", AssignVolunteer(("r1", "walt"))))
    .then(openLink(0)).expect(no(LinkInvalid))
    .then(openLink(1)).expect(shown == Set("r1"))

  run oneVolunteerTwoRoutesTwoLinksTest = setup
    .then(actOk("rita", AssignVolunteer(("r1", "vera"))))
    .then(actOk("rita", AssignVolunteer(("r2", "vera"))))
    .then(openLink(0)).expect(shown == Set("r1"))
    .then(openLink(1)).expect(shown == Set("r2"))

  run replacedLinkStopsTest = setup
    .then(act("ann", ReplaceLink("r1"))).expect(no(NoVolunteer))
    .then(actOk("ann", AssignVolunteer(("r1", "vera"))))
    .then(actOk("ann", ReplaceLink("r1"))).expect(s.routes.get("r1").volunteer == Some("vera"))
    .then(openLink(0)).expect(no(LinkInvalid))
    .then(openLink(1)).expect(lastResult == Ok)

  // --- Year to year

  run offSeasonEndsLinksAndRemembersTest = setup
    .then(actOk("ann", AssignVolunteer(("r1", "vera"))))
    .then(actOk("rita", LendRoute(("r2", "g1"))))
    .then(enterOffSeason)
    .expect(s.routes.get("r1").volunteer == None and s.routes.get("r1").lastVolunteer == Some("vera"))
    .expect(s.routes.get("r2").loan == Some("g1"))                           // loans carry over
    .then(openLink(0)).expect(no(LinkInvalid))
    .then(act("ann", AssignVolunteer(("r1", "vera")))).expect(no(InOffSeason))
    .then(actOk("ann", ViewRoute("r1")))                                     // coordinators still see it
    .then(startEvent)
    .then(actOk("ann", AssignVolunteer(("r1", "vera"))))
    .then(openLink(0)).expect(no(LinkInvalid))                               // last year's link stays dead
    .then(openLink(1)).expect(lastResult == Ok)

  // --- Loans

  run lentRouteTest = setup
    .then(act("ann", LendRoute(("r1", "g1")))).expect(no(Forbidden))
    .then(act("gus", ViewRoute("r1"))).expect(no(Forbidden))
    .then(actOk("rita", LendRoute(("r1", "g1"))))
    .then(actOk("ann", ViewRoute("r1")))                                     // still sees it
    .then(act("ann", AssignVolunteer(("r1", "vera")))).expect(no(Forbidden)) // but can't give it out
    .then(actOk("gus", AssignVolunteer(("r1", "vera"))))
    .then(act("gus", EndLoan("r1"))).expect(no(Forbidden))
    .then(actOk("rita", TakeBack("r1")))
    .then(actOk("rita", EndLoan("r1")))
    .then(act("gus", ViewRoute("r1"))).expect(no(Forbidden))
    .then(actOk("ann", AssignVolunteer(("r1", "walt"))))

  run loanNeedsAFreeRouteTest = setup
    .then(actOk("ann", AssignVolunteer(("r1", "vera"))))
    .then(act("rita", LendRoute(("r1", "g1")))).expect(no(HasVolunteer))
    .then(enterOffSeason)
    .then(actOk("rita", LendRoute(("r1", "g1"))))                            // last year's volunteer doesn't count
    .then(startEvent)
    .then(actOk("gus", AssignVolunteer(("r1", "walt"))))
    .then(act("rita", EndLoan("r1"))).expect(no(HasVolunteer))
    .then(act("rita", LendRoute(("r1", "g2")))).expect(no(HasVolunteer))     // nor move it
    .then(actOk("rita", LendRoute(("r1", "g1")))).expect(s == prev)          // a double-click

  // The route's region decides, not the group's.
  run homeRegionLendsToAnyGroupTest = setup
    .then(actOk("rita", LendRoute(("r1", "g2"))))
    .then(act("rita", LendRoute(("r3", "g1")))).expect(no(Forbidden))
    .then(actOk("olive", LendRoute(("r3", "g1"))))
    .then(act("rita", EndLoan("r3"))).expect(no(Forbidden))
    .then(actOk("rita", AssignVolunteer(("r3", "vera"))))                    // but her group has it, so she gives it out

  run deletedGroupReturnsRoutesTest = setup
    .then(actOk("rita", LendRoute(("r1", "g1"))))
    .then(actOk("gus", AssignVolunteer(("r1", "vera"))))
    .then(deleteGroup("g1", false))
    .expect(s.routes.get("r1").loan == None and s.routes.get("r1").volunteer == Some("vera"))
    .then(openLink(0)).expect(lastResult == Ok)
    .then(actOk("ann", TakeBack("r1")))
    .then(act("rita", LendRoute(("r1", "g1")))).expect(no(NotFound))

  run deletedGroupClearsVolunteersTest = setup
    .then(actOk("rita", LendRoute(("r1", "g1"))))
    .then(actOk("gus", AssignVolunteer(("r1", "vera"))))
    .then(actOk("rita", AssignVolunteer(("r2", "walt"))))
    .then(deleteGroup("g1", true))
    .expect(s.routes.get("r1").volunteer == None and s.routes.get("r2").volunteer == Some("walt"))
    .then(openLink(0)).expect(no(LinkInvalid))
    .then(actOk("ann", AssignVolunteer(("r1", "walt"))))

  // --- Imports

  run missingRouteIsRemovedTest = setup
    .then(actOk("ann", AssignVolunteer(("r1", "vera"))))
    .then(fileOk(Map("r2" -> at("a2", 2)), true))
    .expect(liveRoutes(s) == Set("r2") and s.routes.get("r1").lastVolunteer == Some("vera"))
    .then(openLink(0)).expect(no(LinkInvalid))
    .then(act("olive", ViewRoute("r1"))).expect(no(NotFound))

  run partialFileKeepsTheRestTest = setup
    .then(actOk("ann", AssignVolunteer(("r1", "vera"))))
    .then(fileOk(Map("r2" -> at("a2", 2)), false))
    .expect(liveRoutes(s) == ROUTES and s.routes.get("r2").data.shape == 2)
    .then(openLink(0)).expect(shown == Set("r1"))

  run newBoundariesMoveARouteTest = setup
    .then(actOk("ann", AssignVolunteer(("r1", "vera"))))
    .then(fileOk(Map("r1" -> at("a2", 1)), false))
    .then(openLink(0)).expect(lastResult == Ok)                              // the volunteer notices nothing
    .then(act("ann", ViewRoute("r1"))).expect(no(Forbidden))

  run revertRestoresTest = setup
    .then(actOk("rita", LendRoute(("r1", "g1"))))
    .then(fileOk(Map("r2" -> at("a2", 2)), true))
    .then(fileOk(Map("r3" -> at("a3", 3)), false))
    .then(actOk("olive", RevertTo(1)))
    .expect(s.routes.get("r2").data.shape == 1 and s.routes.get("r1").loan == Some("g1"))
    .then(actOk("olive", RevertTo(3)))                                       // and undo the revert
    .expect(liveRoutes(s) == Set("r2", "r3") and s.routes.get("r3").data.shape == 3)

  run oldImportsCanBeDeletedTest = setup
    .then(fileOk(Map("r1" -> at("a1", 2)), false))
    .then(act("olive", DeleteImport(2))).expect(no(CurrentImport))
    .then(actOk("olive", DeleteImport(1)))
    .then(act("olive", RevertTo(1))).expect(no(NotFound))
    .then(act("rita", DeleteImport(0))).expect(no(Forbidden))

  // No area could be worked out: only an admin sees it until that is fixed.
  run routeWithoutAreaTest = setup
    .then(fileOk(Map("r1" -> at(NO_AREA, 1)), false))
    .then(act("rita", ViewRoute("r1"))).expect(no(Forbidden))
    .then(actOk("olive", ViewRoute("r1")))
}
