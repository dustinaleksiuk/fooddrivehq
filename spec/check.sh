#!/usr/bin/env bash
# Checks every spec: typecheck, scenario tests, and a random simulation with its invariants
# and witnesses. Fails if any check fails or any witness is never observed.
# Used by CI (the "Specs" job) and by hand:
#
#   spec/check.sh                  every spec
#   spec/check.sh signin access    only those (pickups, access, routes, signin, messaging, legacy)
#
# This file is the one place the invariant and witness lists live: add each new
# invariant and witness here.
set -euo pipefail
cd "$(dirname "$0")"

failed=()

# simulate <spec> <instance> <samples> <steps> <invariants...> -- <witnesses...>
simulate() {
  local spec=$1 main=$2 samples=$3 steps=$4
  shift 4
  local invariants=() witnesses=()
  while [[ $# -gt 0 && $1 != -- ]]; do invariants+=("$1"); shift; done
  shift
  witnesses=("$@")

  local out
  if ! out=$(quint run "$spec" --main="$main" --max-samples="$samples" --max-steps="$steps" \
      --invariants "${invariants[@]}" --witnesses "${witnesses[@]}" 2>&1); then
    echo "$out"
    echo "FAIL: $spec simulation found a violation"
    return 1
  fi
  echo "$out" | sed -n '/^\[ok\]/p; /^Observations:/,/^Use --seed/p'
  local w missing=()
  for w in "${witnesses[@]}"; do
    # A here-string, not a pipe: grep -q stops at its first match, and with pipefail an
    # echo still writing into the closed pipe would fail and count the witness as missing.
    if ! grep -qE "^$w was observed in [1-9][0-9]* trace" <<<"$out"; then missing+=("$w"); fi
  done
  if [[ ${#missing[@]} -gt 0 ]]; then
    echo "FAIL: $spec witnesses never observed: ${missing[*]}"
    return 1
  fi
}

# check <name> <spec> <test file> then simulate's arguments from the instance on
check() {
  local name=$1 spec=$2 test=$3
  shift 3
  echo "=== $name"
  quint typecheck "$spec" &&
    quint test "$test" --main="${test%.qnt}" &&
    simulate "$spec" "$@" ||
    failed+=("$name")
}

pickups() {
  check pickups pickups.qnt pickups_test.qnt pickups_small 5000 40 \
    validationsHold driverOnlyOnActionablePickups driverMatchesArea awaitingHasNoArea \
    noLostUpdates createdOnlyWhenAllowed phaseMatchesEvent datesInOrder datesAlwaysWin \
    endedEventsPurged noPurgeWhileRunning purgedStayFrozen noAreaOnlyConfirmed \
    -- \
    wCall wText wStaffCreate wStaffCreateUpcoming wSave wDelete wClaim wUnclaim wComplete \
    wPickedUp wWillNot wIgnored wAssignedToStaff wNoAreaConfirmed wCreateEvent wSecondEvent \
    wSetPhase wSetDates wOpenByDate wClosedByDate wOffSeasonByDate wOffSeasonByHand \
    wPurgeByHand wReopenedAfterPurge
}

access() {
  check access access.qnt access_test.qnt access_small 15000 50 \
    assignmentsWellFormed oneFoodDrivePerUser platformAdminExists structureConsistent \
    linkOnlyForLiveDrivers noLinksInOffSeason linksUnique revokedLinkSeesNothing \
    confirmedHasLink confirmedOnCurrentLink coordinatorsInOwnFoodDrive isolation \
    readOnlyRolesStayReadOnly noEscalation noSelfLockout areaCoordConfined \
    regionCoordConfined refusedChangesNothing platformAdminNeverForbidden \
    otherFoodDrivesOnlyForbidden revokedLinkRefused onlyInvitedSignIn \
    onlyPlatformAdminsCreateFoodDrives slugsUnique slugsOnlyForFoodDrives \
    unassignKeepsPerson removeUserExact onlyPlatformAdminsSeeAllFoodDrives \
    -- \
    wCreateFoodDrive wAssign wUnassign wSetStaffActive wCreateRegion wDeleteRegion wCreateArea \
    wDeleteArea wMoveArea wAddDriver wUseAgain wDeleteDriver wReplaceLink \
    wSendConfirmations wResendConfirmation wViewArea wViewStats wUseCallCentre \
    wStartEvent wEnterOffSeason wOffSeasonByDate wDriverConfirms wOpenLink wSignIn \
    wAreaCoordAddsDriver wAreaCoordDeletesDriver wAreaCoordViewsStats \
    wRegionCoordAssigns wRegionCoordViewsStats wFoodDriveAdminActs wViewerViewsAreaStats \
    wStaffUsesCallCentre wCoordinatorCarriedOver wOffSeasonRevokes wRevokedLink \
    wForbidden wNotFound wLastPlatformAdmin wLastFoodDriveAdmin wRegionHasAreas \
    wInOffSeason wNotTakingPart wOtherFoodDrive wLinkInvalid wNotInvited \
    wEventAlreadyStarted wNoEventRunning wForbiddenOtherFoodDrive wForbiddenNoRole \
    wRevokedLinkRefused wRepeat wSlugTaken wLastRole wRemoveUser wRegionCoordRemovesUser \
    wViewFoodDrives wViewPeople wRegionCoordViewsPeople wAreaCoordViewsPeople \
    wCreateGroup wDeleteGroup wViewGroup wRegionHasGroups wGroupCoordViewsGroup
  # The people-only instance (0024 D9): same rules, so only that its steps are all reached.
  echo "=== access (people only)"
  simulate access.qnt access_people 2000 40 \
    assignmentsWellFormed oneFoodDrivePerUser platformAdminExists structureConsistent \
    coordinatorsInOwnFoodDrive isolation noEscalation noSelfLockout refusedChangesNothing \
    otherFoodDrivesOnlyForbidden onlyInvitedSignIn slugsUnique slugsOnlyForFoodDrives \
    unassignKeepsPerson removeUserExact readOnlyRolesStayReadOnly onlyPlatformAdminsSeeAllFoodDrives \
    -- \
    wCreateFoodDrive wAssign wUnassign wSetStaffActive wViewStats wUseCallCentre \
    wStartEvent wEnterOffSeason wOffSeasonByDate wSignIn wForbidden wNotFound \
    wLastPlatformAdmin wLastFoodDriveAdmin wOtherFoodDrive wLinkInvalid wNotInvited \
    wEventAlreadyStarted wNoEventRunning wRepeat wSlugTaken wLastRole wRemoveUser \
    wViewFoodDrives wViewPeople ||
    failed+=("access (people only)")
}

routes() {
  check routes routes.qnt routes_test.qnt routes_small 5000 40 \
    linkMeansVolunteer linksUnique loansToLiveGroups routesMatchCurrentImport \
    refusedChangesNothing savedImportsKept importKeepsVolunteers partialImportRemovesNothing \
    loansChangeOnPurpose loansChangeOnlyWhenFree deleteGroupAsChosen newLinksAreNew volunteerNeverSwapped \
    linkShowsItsRoute onlyAdminsImport onlyRegionsLend giveOutConfined regionConfined \
    homeAlwaysSees outsidersGetNothing \
    -- \
    wImport wImportRemovesAssigned wPartialImport wHomeChangesWhileAssigned wRevert \
    wRevertRestoresRoute wDeleteImport wLend wEndLoan wAssign wAssignAgain wTakeBack \
    wReplaceLink wAreaAssigns wGroupAssigns wAreaSeesLent wAreaCannotAssignLent wOpenLink \
    wOldLinkRefused wStartEvent wOffSeasonEndsLinks wDeleteGroupClears wDeleteGroupKeeps wForbidden \
    wNotFound wInOffSeason wHasVolunteer wNoVolunteer wCurrentImport \
    wLendAcrossRegions wLoanNeedsFreeRoute
}

signin() {
  check signin signin.qnt signin_test.qnt signin_small 10000 40 \
    oneWaitingCodePerEmail triesBounded codesLimited messagesExpireWithCode \
    sameAnswerForEveryone codesOnlyToInvited codeSignInSound \
    sessionsOnlyForProvenInvited sessionUseSound signedOutStaysOut \
    wrongTryCounted sessionRenewed \
    -- \
    wCodeSent wUninvitedAsks wTooManyRequests wCancelsOldCode wCodeSignIn wWrongCode \
    wCodeDies wOldCodeRefused wExpiredCodeRefused wCodeNotInvited wProviderSignIn \
    wEmailNotVerified wProviderNotInvited wUseSession wSessionIdledOut wSignOut \
    wSignedOutRefused
}

messaging() {
  check messaging messaging.qnt messaging_test.qnt messaging_small 10000 40 \
    noDuplicateWithoutCause noLateSends sentWasDelivered noEarlyGiveUp \
    oneHolderPerLease attemptsBounded \
    -- \
    wRequest wSent wRetried wFailedPermanent wFailedOutOfAttempts wExpired \
    wCrashBeforeSend wCrashAfterSend wLeaseExpired wRecordLostLease wDuplicate
}

# The frozen model of the Rails app: its tests pass, and the simulation must still find the
# lost update it documents (spec/legacy/README.md).
legacy() {
  echo "=== legacy"
  (
    cd legacy &&
      quint typecheck rails_pickups.qnt &&
      quint test rails_pickups_test.qnt --main=rails_pickups_test &&
      if quint run rails_pickups.qnt --main=rails_pickups_small --max-samples=5000 --max-steps=30 \
          --invariant noLostUpdates >/dev/null 2>&1; then
        echo "FAIL: legacy model no longer shows the lost update"
        exit 1
      else
        echo "[ok] lost update still found, as expected"
      fi
  ) || failed+=(legacy)
}

specs=("$@")
[[ ${#specs[@]} -eq 0 ]] && specs=(pickups access routes signin messaging legacy)
for s in "${specs[@]}"; do
  case $s in
    pickups | access | routes | signin | messaging | legacy) "$s" ;;
    *) echo "unknown spec: $s" >&2; exit 2 ;;
  esac
done

if [[ ${#failed[@]} -gt 0 ]]; then
  echo "FAILED: ${failed[*]}"
  exit 1
fi
echo "All specs passed."
