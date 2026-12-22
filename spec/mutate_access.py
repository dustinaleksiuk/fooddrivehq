#!/usr/bin/env python3
"""Mutation check for access.qnt: break a rule on purpose, confirm an invariant catches it.

Each mutation replaces one exact piece of access.qnt in a temporary copy, then runs the
simulator with every invariant. A mutation counts as caught when some invariant fails.
The real spec is never changed.

Run from anywhere (takes a few minutes; Quint 0.35 on PATH):
    python3 spec/mutate_access.py            # all mutations
    python3 spec/mutate_access.py 3 9        # only mutations 3 and 9

When the spec changes, a mutation whose text no longer matches is reported as STALE:
update its text. When a rule is added, add a mutation for it. Exit status 1 if any
mutation is stale, or not caught without being marked as one that can't be caught.
"""
import os
import subprocess
import sys
import tempfile

SPEC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "access.qnt")
SAMPLES = os.environ.get("SAMPLES", "3000")

INVARIANTS = """
assignmentsWellFormed oneFoodDrivePerUser platformAdminExists structureConsistent
linkOnlyForLiveDrivers noLinksInOffSeason linksUnique revokedLinkSeesNothing
confirmedHasLink confirmedOnCurrentLink coordinatorsInOwnFoodDrive isolation
readOnlyRolesStayReadOnly noEscalation noSelfLockout areaCoordConfined regionCoordConfined
refusedChangesNothing platformAdminNeverForbidden otherFoodDrivesOnlyForbidden
revokedLinkRefused onlyInvitedSignIn onlyPlatformAdminsCreateFoodDrives
slugsUnique slugsOnlyForFoodDrives unassignKeepsPerson removeUserExact
onlyPlatformAdminsSeeAllFoodDrives
""".split()

# (number, what the mistake is, exact text in access.qnt, replacement, can it be caught?)
# "equivalent" marks a mutation that changes nothing reachable, so no invariant can see it.
MUTATIONS = [
    (1, "state rules checked before permission (leaks existence)",
     """    if (not(allowed(st, u, op))) Some(Forbidden)
    else match op {
      | Unassign(x) => if (selfLockout(st, u, x)) Some(LastFoodDriveAdmin) else stateRefusal(st, op)
      | RemoveUser(x) =>
          if (rolesIn(st, x._1, x._2).exists(y => selfLockout(st, u, y))) Some(LastFoodDriveAdmin)
          else stateRefusal(st, op)
      | _ => stateRefusal(st, op)
    }""",
     """    if (isSome(stateRefusal(st, op))) stateRefusal(st, op)
    else if (not(allowed(st, u, op))) Some(Forbidden)
    else match op {
      | Unassign(x) => if (selfLockout(st, u, x)) Some(LastFoodDriveAdmin) else None
      | RemoveUser(x) =>
          if (rolesIn(st, x._1, x._2).exists(y => selfLockout(st, u, y))) Some(LastFoodDriveAdmin)
          else None
      | _ => None
    }""", "caught"),
    (2, "a request refused as NotFound is still applied",
     "    val after = if (result == Ok) apply(s, op) else s",
     "    val after = if (result == Ok or result == Refused(NotFound)) apply(s, op) else s",
     "caught"),
    (3, "any token ever issued is accepted as a link",
     "    if (linkHolders(st, t) == Set()) Refused(LinkInvalid) else Ok",
     "    if (t >= st.nextToken) Refused(LinkInvalid) else Ok", "caught"),
    (4, "the last food drive admin may remove their own role",
     "      | Unassign(x) => if (selfLockout(st, u, x)) Some(LastFoodDriveAdmin) else stateRefusal(st, op)",
     "      | Unassign(x) => stateRefusal(st, op)", "caught"),
    (5, "the last platform admin may be removed",
     "        if (x.role == PlatformAdmin and st.assignments.contains(x) and platformAdmins(st).size() == 1)",
     "        if (false)", "caught"),
    (6, "a user may hold roles in two food drives",
     """        else if (x.role != PlatformAdmin and
                 userFoodDrives(st, x.user).exists(o => o != scopeFoodDrive(st, x.scope))) Some(OtherFoodDrive)""",
     "        else if (false) Some(OtherFoodDrive)", "caught"),
    (7, "drivers added in Off-season",
     """        else if (not(inEvent(st, areaFoodDrive(st, x._2)))) Some(InOffSeason)
        else None
    | UseAgain""",
     """        else None
    | UseAgain""", "caught"),
    (8, "a repeated 'use again' issues a new link",
     "    | UseAgain(id) => if (isSome(st.drivers.get(id).link)) st else issueLink(st, id)",
     "    | UseAgain(id) => issueLink(st, id)", "caught"),
    (9, "the call centre is open to anyone",
     "    | UseCallCentre(o) => governs(st, u, FoodDriveScope(o)) or staffActive(st, u, o)",
     "    | UseCallCentre(o) => true", "caught"),
    (10, "a region with live areas may be deleted",
     "        else if (AREAS.exists(a => areaLive(st, a) and areaRegion(st, a) == r)) Some(RegionHasAreas)",
     "        else if (false) Some(RegionHasAreas)", "caught"),
    (11, "a link replaced for a driver not taking part",
     "    | ReplaceLink(id) => driverWithLink(st, id)",
     "    | ReplaceLink(id) => liveDriver(st, id)", "caught"),
    (12, "a driver's status ignored when matching a link (a deleted driver never has one)",
     "    st.drivers.keys().filter(id => st.drivers.get(id).status == Live and st.drivers.get(id).link == Some(t))",
     "    st.drivers.keys().filter(id => st.drivers.get(id).link == Some(t))", "equivalent"),
    (13, "an uninvited email signs in",
     "    lastResult' = if (s.assignments.exists(x => x.user == u)) Ok else Refused(NotInvited),",
     "    lastResult' = Ok,", "caught"),
    (14, "an event started while one is running",
     "        else if (inEvent(st, o)) Some(EventAlreadyStarted) else None",
     "        else None", "equivalent"),
    # Food drives created by platform admins (0017 D9)
    (15, "anyone may create a food drive",
     "    | CreateFoodDrive(_) => governs(st, u, Platform)",
     "    | CreateFoodDrive(_) => true", "caught"),
    (16, "a food drive admin may create a food drive (nobody holds a role in one not yet created)",
     "    | CreateFoodDrive(_) => governs(st, u, Platform)",
     "    | CreateFoodDrive(x) => governs(st, u, FoodDriveScope(x._1))", "equivalent"),
    (17, "a region created in a food drive that doesn't exist",
     "    | CreateRegion(x) => liveFoodDrive(st, x._2)",
     "    | CreateRegion(x) => None", "caught"),
    (18, "an event started in a food drive that doesn't exist",
     """        if (not(foodDriveLive(st, o))) Some(NotFound)
        else if (inEvent(st, o)) Some(EventAlreadyStarted) else None""",
     "        if (inEvent(st, o)) Some(EventAlreadyStarted) else None", "caught"),
    (19, "a role given in a food drive that doesn't exist",
     "    | FoodDriveScope(o) => foodDriveLive(st, o)",
     "    | FoodDriveScope(o) => true", "caught"),
    # Slugs (0024 D4)
    (20, "two food drives with the same slug",
     "        if (st.foodDrives.keys().exists(o => foodDriveLive(st, o) and st.slugs.get(o) == x._2)) Some(SlugTaken)",
     "        if (false) Some(SlugTaken)", "caught"),
    # Removing roles and people (0024 D3)
    (21, "someone's only role may be removed",
     "          Some(LastRole)", "          None", "caught"),
    (22, "a person removed by someone who may remove only some of their roles",
     "          rolesIn(st, x._1, x._2).forall(y => governs(st, u, requiredScope(st, y))),",
     "          rolesIn(st, x._1, x._2).exists(y => governs(st, u, requiredScope(st, y))),", "caught"),
    (23, "the last food drive admin may remove themselves as a person",
     "          if (rolesIn(st, x._1, x._2).exists(y => selfLockout(st, u, y))) Some(LastFoodDriveAdmin)",
     "          if (false) Some(LastFoodDriveAdmin)", "caught"),
    (24, "removing a person also ends their platform admin role",
     "        assignments: st.assignments.exclude(rolesIn(st, x._1, x._2)),",
     "        assignments: st.assignments.filter(y => y.user != x._1),", "caught"),
    # Seeing people and food drives (0025)
    (25, "viewers see a food drive's people",
     "    | ViewPeople(sc) => governs(st, u, sc)",
     "    | ViewPeople(sc) => governs(st, u, sc) or hasRoleOn(st, u, FoodDriveViewer, FoodDriveScope(scopeFoodDrive(st, sc)))",
     "caught"),
    (26, "coordinators see the people one level up",
     "    | ViewPeople(sc) => governs(st, u, sc)",
     "    | ViewPeople(sc) => governs(st, u, sc) or coordAreas(st, u).exists(a => sc == RegionScope(areaRegion(st, a)))"
     " or coordRegions(st, u).exists(r => sc == FoodDriveScope(regionFoodDrive(st, r)))",
     "caught"),
    (27, "a food drive admin sees every food drive",
     "    | ViewFoodDrives => governs(st, u, Platform)",
     "    | ViewFoodDrives => governs(st, u, Platform) or rolesOf(st, u).contains(FoodDriveAdmin)", "caught"),
    # Groups (0026)
    (28, "a group coordinator works in every area of the region",
     "    | GroupScope(g) => target == GroupScope(g)\n",
     "    | GroupScope(g) => target == GroupScope(g) or"
     " match target { | AreaScope(a) => areaRegion(st, a) == groupRegion(st, g) | _ => false }\n", "caught"),
    (29, "an area coordinator sees the region's groups",
     "    | ViewGroup(g) => governs(st, u, GroupScope(g))",
     "    | ViewGroup(g) => governs(st, u, GroupScope(g)) or"
     " coordAreas(st, u).exists(a => areaRegion(st, a) == groupRegion(st, g))", "caught"),
    (30, "a region with live groups may be deleted",
     "        else if (GROUPS.exists(g => groupLive(st, g) and groupRegion(st, g) == r)) Some(RegionHasGroups)",
     "        else if (false) Some(RegionHasGroups)", "caught"),
    (31, "a deleted group's coordinators keep their role",
     "        assignments: st.assignments.filter(x => x.scope != GroupScope(g)),",
     "        assignments: st.assignments,", "caught"),
    (32, "group coordinators appoint each other",
     "    if (Set(RegionCoordinator, AreaCoordinator, GroupCoordinator).contains(x.role)) parentScope",
     "    if (Set(RegionCoordinator, AreaCoordinator).contains(x.role)) parentScope", "caught"),
]


def run(spec_path):
    cmd = ["quint", "run", spec_path, "--main=access_small", f"--max-samples={SAMPLES}",
           "--max-steps=50", "--invariants", *INVARIANTS]
    out = subprocess.run(cmd, capture_output=True, text=True)
    text = out.stdout + out.stderr
    failed = [line.strip().lstrip("❌ ").strip() for line in text.splitlines() if "❌" in line]
    if failed:
        return "caught", failed
    if "No violation found" in text:
        return "not caught", []
    return "error", [text.strip().splitlines()[-1] if text.strip() else "no output"]


def main():
    wanted = {int(a) for a in sys.argv[1:]}
    original = open(SPEC).read()
    bad = 0
    with tempfile.TemporaryDirectory() as tmp:
        copy = os.path.join(tmp, "access.qnt")
        if not wanted:
            open(copy, "w").write(original)
            result, detail = run(copy)
            print("baseline (unchanged spec): " +
                  ("passes" if result == "not caught" else f"{result} {', '.join(detail)}"), flush=True)
            if result != "not caught":
                print("The unchanged spec must pass first.")
                return 1
        for number, what, old, new, expected in MUTATIONS:
            if wanted and number not in wanted:
                continue
            if original.count(old) != 1:
                print(f"{number:2} {what}: STALE (text not found once in access.qnt)", flush=True)
                bad += 1
                continue
            open(copy, "w").write(original.replace(old, new))
            result, detail = run(copy)
            note = ""
            if result == "not caught" and expected == "equivalent":
                note = " (expected: changes nothing reachable)"
            elif result != "caught":
                bad += 1
            print(f"{number:2} {what}: {result} {', '.join(detail)}{note}", flush=True)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
