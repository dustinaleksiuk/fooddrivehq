#!/usr/bin/env python3
"""Mutation check for routes.qnt: break a rule on purpose, confirm an invariant catches it.

The same kind of script as mutate_access.py; four mutations run at a time (a few minutes).
The real spec is never changed.

    python3 spec/mutate_routes.py            # all mutations
    python3 spec/mutate_routes.py 3 9        # only mutations 3 and 9
"""
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
SAMPLES = os.environ.get("SAMPLES", "2000")
# The invariant list lives in check.sh only.
CHECK = open(os.path.join(HERE, "check.sh")).read()
INVARIANTS = re.search(r"routes_small \d+ \d+ \\\n(.*?)\n    -- ", CHECK, re.S).group(1).replace("\\", "").split()

# (number, what the mistake is, exact text in routes.qnt, replacement)
MUTATIONS = [
    (1, "Off-season leaves the links alive",
     "endAssignment(s.routes.get(r), true)) }),", "s.routes.get(r)) }),"),
    (2, "a removed route keeps its volunteer and link",
     "{ ...endAssignment(route, true), status: Removed }", "{ ...route, status: Removed }"),
    (3, "a file covering some regions removes the other routes",
     "val kept = if (x.replaceAll) Set() else", "val kept = if (true) Set() else"),
    (4, "the file is saved as the version, not the resulting routes",
     "imports: st.imports.put(st.nextImport, target),", "imports: st.imports.put(st.nextImport, x.file),"),
    (5, "a revert doesn't say which version is in use",
     "st.imports.get(i)), current: i }", "st.imports.get(i)) }"),
    (6, "the version in use may be deleted",
     "else if (i == st.current) Some(CurrentImport)", "else if (false) Some(CurrentImport)"),
    (7, "an import takes the route from its volunteer",
     "{ ...route, status: Live, data: target.get(r) }",
     "{ ...endAssignment(route, true), status: Live, data: target.get(r) }"),
    (8, "an import ends the loans",
     "{ ...route, status: Live, data: target.get(r) }",
     "{ ...route, status: Live, data: target.get(r), loan: None }"),
    (9, "assigning swaps the volunteer silently",
     "if (v == x._2) None else Some(HasVolunteer)", "None"),
    (10, "routes given out in Off-season",
     "else if (not(st.inEvent)) Some(InOffSeason)", "else if (false) Some(InOffSeason)"),
    (11, "a link token used again",
     "    nextToken: st.nextToken + 1,", "    nextToken: st.nextToken,"),
    (12, "the home area still gives out a lent route",
     "    | Some(g) => runsGroup(u, g) or runsHomeRegion(u, route.data.home)",
     "    | Some(g) => runsGroup(u, g) or runsArea(u, route.data.home)"),
    (13, "the home area can't see a lent route",
     "    runsArea(u, route.data.home) or match route.loan { | Some(g) => runsGroup(u, g) | None => false }",
     "    match route.loan { | Some(g) => runsGroup(u, g) | None => runsArea(u, route.data.home) }"),
    (14, "an area coordinator lends their routes",
     "    | EndLoan(r) => runsHomeRegion(u, st.routes.get(r).data.home)",
     "    | EndLoan(r) => runsArea(u, st.routes.get(r).data.home)"),
    (15, "a region coordinator lends another region's routes to their own group",
     "    | LendRoute(x) => runsHomeRegion(u, st.routes.get(x._1).data.home)",
     "    | LendRoute(x) => runsHomeRegion(u, st.routes.get(x._1).data.home) or runsRegion(u, GROUP_REGION.get(x._2))"),
    (16, "a loan ended while someone has the route",
     "isSome(st.routes.get(r).loan) and isSome(st.routes.get(r).volunteer)", "false"),
    (17, "a deleted group keeps its routes",
     "        else { ...s.routes.get(r), loan: None }) }),", "        else s.routes.get(r)) }),"),
    (18, "region coordinators import",
     "    | ImportRoutes(_) => ADMINS.contains(u)",
     "    | ImportRoutes(_) => ADMINS.contains(u) or REGION_COORDS.exists(p => p._1 == u)"),
    (19, "a route with no home area is open to everyone",
     "else ADMINS.contains(u)\n  def runsArea", "else true\n  def runsArea"),
    (20, "a route lent to a group that is gone",
     "if (not(live(st, x._1) and st.groups.contains(x._2)))", "if (not(live(st, x._1)))"),
    # only for one reason: applying e.g. a revert to a version that doesn't exist is a runtime error
    (21, "a request refused in Off-season is applied",
     "s' = if (result == Ok) apply(s, op) else s,",
     "s' = if (result == Ok or result == Refused(InOffSeason)) apply(s, op) else s,"),
    (22, "a route lent while someone has it",
     "          else if (isSome(st.routes.get(x._1).volunteer)) Some(HasVolunteer)\n", ""),
    (23, "deleting a group leaves the volunteers it was told to clear",
     "        else if (clear) {", "        else if (false) {"),
    (24, "a region coordinator ends the loans to their group",
     "    | EndLoan(r) => runsHomeRegion(u, st.routes.get(r).data.home)",
     "    | EndLoan(r) => mayGiveOut(u, st.routes.get(r)) and (ADMINS.contains(u) or REGION_COORDS.exists(p => p._1 == u))"),
]


def run(text):
    with tempfile.TemporaryDirectory() as tmp:
        copy = os.path.join(tmp, "routes.qnt")
        with open(copy, "w") as f:
            f.write(text)
        out = subprocess.run(
            ["quint", "run", copy, "--main=routes_small", f"--max-samples={SAMPLES}", "--max-steps=40",
             "--invariants", *INVARIANTS], capture_output=True, text=True)
    text = out.stdout + out.stderr
    failed = [line.strip().lstrip("❌ ").strip() for line in text.splitlines() if "❌" in line]
    if failed:
        return "caught", ", ".join(failed)
    if "No violation found" in text:
        return "not caught", ""
    return "error", text.strip()[-300:]


def main():
    wanted = {int(a) for a in sys.argv[1:]}
    original = open(os.path.join(HERE, "routes.qnt")).read()
    if not wanted:
        result, detail = run(original)
        if result != "not caught":
            print(f"The unchanged spec must pass first: {result} {detail}")
            return 1
        print("baseline (unchanged spec): passes", flush=True)

    def check(m):
        number, what, old, new = m
        if original.count(old) != 1:
            return number, what, "STALE (text not found once in routes.qnt)", ""
        return number, what, *run(original.replace(old, new))

    bad = 0
    with ThreadPoolExecutor(4) as pool:
        for number, what, result, detail in pool.map(check, [m for m in MUTATIONS if not wanted or m[0] in wanted]):
            bad += result != "caught"
            print(f"{number:2} {what}: {result} {detail}", flush=True)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
