// -*- mode: Bluespec; -*-
// Scenario tests for signin.qnt, with the real limits from decision 0017.
// Run: quint test signin_test.qnt --main=signin_test
module signin_test {
  import signin(
    EMAILS = Set("pat", "olive", "eve"),
    INVITED_AT_START = Set("pat", "olive"),
    CODE_TTL = 10,
    MAX_TRIES = 5,
    MAX_REQUESTS = 5,
    REQUEST_WINDOW = 60,
    SESSION_IDLE = 129600,
    TICKS = Set(1)
  ).* from "./signin"

  def refused(r: Reason): bool = lastResult == Refused(r)

  // --- The emailed code (D1-D3)

  run codeSignsInTest =
    init
      .then(doRequestCode("pat"))
      .expect(lastResult == Ok and s.outbox == Set({ code: 0, to: "pat", expiresAt: 10 }))
      .then(doEnterCode("pat", Typed(0)))
      .expect(lastResult == Ok and s.codes.get(0).status == Used and s.sessions.get(0).user == "pat")

  run codeWorksOnceTest =
    init
      .then(doRequestCode("pat"))
      .then(doEnterCode("pat", Typed(0)))
      .then(doEnterCode("pat", Typed(0))).expect(refused(CodeInvalid) and s.nextSession == 1)

  run codeExpiresAfterTenMinutesTest =
    init
      .then(doRequestCode("pat"))
      .then(tick(9))
      .then(doRequestCode("olive"))
      .then(tick(1))
      .then(doEnterCode("pat", Typed(0))).expect(refused(CodeInvalid))
      .then(doEnterCode("olive", Typed(1))).expect(lastResult == Ok)

  run fiveWrongTriesKillTheCodeTest =
    init
      .then(doRequestCode("pat"))
      .then(doEnterCode("pat", WrongDigits))
      .then(doEnterCode("pat", WrongDigits))
      .then(doEnterCode("pat", WrongDigits))
      .then(doEnterCode("pat", WrongDigits))
      .expect(s.codes.get(0).status == Waiting and s.codes.get(0).tries == 4)
      .then(doEnterCode("pat", WrongDigits))
      .expect(s.codes.get(0).status == Dead)
      .then(doEnterCode("pat", Typed(0))).expect(refused(CodeInvalid))

  run newCodeCancelsOldTest =
    init
      .then(doRequestCode("pat"))
      .then(doRequestCode("pat"))
      .expect(s.codes.get(0).status == Cancelled and s.codes.get(1).status == Waiting)
      .then(doEnterCode("pat", Typed(0))).expect(refused(CodeInvalid))
      .then(doEnterCode("pat", Typed(1))).expect(lastResult == Ok)

  run anotherEmailsCodeDoesNotWorkTest =
    init
      .then(doRequestCode("pat"))
      .then(doRequestCode("olive"))
      .then(doEnterCode("olive", Typed(0))).expect(refused(CodeInvalid) and s.codes.get(1).tries == 1)

  // --- Limits and invitations (D4, D5)

  run uninvitedGetsSameAnswerAndNoCodeTest =
    init
      .then(doRequestCode("eve"))
      .expect(lastResult == Ok and s.outbox == Set() and s.nextCode == 0)
      .then(doEnterCode("eve", WrongDigits)).expect(refused(CodeInvalid))

  run fiveRequestsAnHourTest =
    init
      .then(doRequestCode("pat"))
      .then(doRequestCode("pat"))
      .then(doRequestCode("pat"))
      .then(doRequestCode("pat"))
      .then(doRequestCode("pat"))
      .then(doRequestCode("pat")).expect(refused(TooManyRequests) and s.nextCode == 5)
      .then(tick(59))
      .then(doRequestCode("pat")).expect(refused(TooManyRequests))
      .then(tick(1))
      .then(doRequestCode("pat")).expect(lastResult == Ok and s.nextCode == 6)

  // The limit counts uninvited emails too, so it doesn't reveal who is invited.
  run limitAppliesToUninvitedTest =
    init
      .then(doRequestCode("eve"))
      .then(doRequestCode("eve"))
      .then(doRequestCode("eve"))
      .then(doRequestCode("eve"))
      .then(doRequestCode("eve"))
      .then(doRequestCode("eve")).expect(refused(TooManyRequests))

  run roleRemovedAfterCodeSentTest =
    init
      .then(doRequestCode("olive"))
      .then(setInvited("olive", false))
      .then(doEnterCode("olive", Typed(0)))
      .expect(refused(NotInvited) and s.codes.get(0).status == Used and s.nextSession == 0)

  // --- Google and Microsoft (D6)

  run providerSignsInTest =
    init
      .then(doProviderSignIn(Google, "pat", true)).expect(lastResult == Ok)
      .then(doProviderSignIn(Microsoft, "olive", true)).expect(lastResult == Ok and s.nextSession == 2)

  run unverifiedEmailRefusedTest =
    init.then(doProviderSignIn(Microsoft, "pat", false)).expect(refused(EmailNotVerified) and s.nextSession == 0)

  run providerUninvitedRefusedTest =
    init.then(doProviderSignIn(Google, "eve", true)).expect(refused(NotInvited))

  // --- Sessions (D7)

  run sessionLastsNinetyDaysUnusedTest =
    init
      .then(doProviderSignIn(Google, "pat", true))
      .then(tick(129599))
      .then(doUseSession(0)).expect(lastResult == Ok)
      .then(tick(129599))
      .then(doUseSession(0)).expect(lastResult == Ok)
      .then(tick(129600))
      .then(doUseSession(0)).expect(refused(SessionInvalid))

  run signOutEndsSessionTest =
    init
      .then(doProviderSignIn(Google, "pat", true))
      .then(doSignOut(0))
      .then(doUseSession(0)).expect(refused(SessionInvalid))
      .then(doSignOut(0)).expect(lastResult == Ok)

  run unknownSessionRefusedTest =
    init.then(doUseSession(7)).expect(refused(SessionInvalid))

  // A session says who someone is; removing their roles is access.qnt's business (0014 D7).
  run sessionOutlivesRoleRemovalTest =
    init
      .then(doProviderSignIn(Google, "olive", true))
      .then(setInvited("olive", false))
      .then(doUseSession(0)).expect(lastResult == Ok)
}
