// -*- mode: Bluespec; -*-
/**
 * Signing in to Food Drive HQ: how someone proves they own an email, and sessions.
 *
 * Source: docs/decisions/0017 (sign-in rules). Who may sign in at all is access.qnt's
 * rule (0014 D7): an email that holds an assignment. Here that is the set `invited`, which
 * other people change at any time (inviting someone, removing their last role).
 *
 * Two ways in:
 *   - Google or Microsoft (one step here): the provider vouches for a verified email.
 *   - An emailed one-time code: ask for a code, then type it in.
 * Either way a session is created, stored in Postgres (0007 D3). A session only says WHO
 * someone is; access.qnt decides on every request what they may do (0014 D7).
 *
 * Unlike access.qnt, some refused requests do change state: a wrong code counts a try,
 * and a request for a code is counted for the hourly limit. Each case is named below.
 *
 * Time is in minutes. The code email goes to the outbox (messaging.qnt) carrying the
 * code's expiry, so a late retry never delivers a dead code (0012 D2).
 */
module signin {
  type Option[a] = Some(a) | None

  type Email = str
  type CodeId = int        // one per code issued; the real code is 6 random digits
  type SessionId = int     // the real one is a long random value in a cookie
  type Minutes = int

  const EMAILS: Set[Email]
  const INVITED_AT_START: Set[Email]
  const CODE_TTL: Minutes          // a code works this long after it is issued (D1: 10)
  const MAX_TRIES: int             // wrong tries that kill a code (D2: 5)
  const MAX_REQUESTS: int          // codes asked for per email per window (D4: 5)
  const REQUEST_WINDOW: Minutes    // (D4: 60)
  const SESSION_IDLE: Minutes      // a session ends after this long unused (D7: 90 days)
  const TICKS: Set[Minutes]        // how far time can move in one step

  // Waiting: issued and not yet used. Expiry isn't a status: a Waiting code whose time
  // is up simply no longer works (see codeLive).
  type CodeStatus = Waiting | Used | Cancelled | Dead
  type Code = { email: Email, issuedAt: Minutes, tries: int, status: CodeStatus }

  type Session = { user: Email, lastUsed: Minutes, ended: bool }

  // The sign-in code email, handed to the outbox (messaging.qnt).
  type Message = { code: CodeId, to: Email, expiresAt: Minutes }

  type Provider = Google | Microsoft

  // What someone types into the code form: the digits of some issued code (perhaps an old
  // one, or another email's), or digits that match no code.
  type Guess = Typed(CodeId) | WrongDigits

  type Reason =
    | TooManyRequests   // more than MAX_REQUESTS codes asked for in the window (any email)
    | CodeInvalid       // wrong, old, used, expired or dead code; no code at all. One answer for all.
    | NotInvited        // the email is proven but holds no assignment
    | EmailNotVerified  // the provider doesn't vouch for the email
    | SessionInvalid    // unknown, signed out or idle too long

  type Result = Ok | Refused(Reason)

  // What was asked in the last step, with its arguments (for the harness and the checks).
  type Call =
    | Start
    | RequestCode(Email)
    | EnterCode((Email, Guess))
    | ProviderSignIn((Provider, Email, bool))   // bool: the provider says the email is verified
    | UseSession(SessionId)
    | SignOut(SessionId)
    | Tick(Minutes)
    | SetInvited((Email, bool))                 // someone else invites or removes the last role

  type State = {
    now: Minutes,
    invited: Set[Email],
    codes: CodeId -> Code,              // every code ever issued
    nextCode: CodeId,
    requests: Email -> List[Minutes],   // when each email asked for a code, within the window
    outbox: Set[Message],
    sessions: SessionId -> Session,     // every session ever created
    nextSession: SessionId,
  }

  var s: State
  var lastCall: Call
  var lastResult: Result
  // Ghost: the state before the last step, for the cross-checks below.
  var prev: State
  // Ghost: every request for a code that was answered Ok, with its time.
  var answered: List[(Email, Minutes)]

  // ------------------------------------------------------------------ functional layer

  pure def isSome(o: Option[a]): bool = match o { | Some(_) => true | None => false }

  pure def codesOf(st: State, e: Email): Set[CodeId] =
    st.codes.keys().filter(id => st.codes.get(id).email == e)

  pure def waitingCodes(st: State, e: Email): Set[CodeId] =
    codesOf(st, e).filter(id => st.codes.get(id).status == Waiting)

  // D1: a code works for CODE_TTL minutes after it is issued.
  pure def codeLive(st: State, id: CodeId): bool = {
    val c = st.codes.get(id)
    c.status == Waiting and st.now < c.issuedAt + CODE_TTL
  }

  pure def recentRequests(st: State, e: Email): List[Minutes] =
    st.requests.get(e).select(t => st.now - t < REQUEST_WINDOW)

  pure def newSession(st: State, e: Email): State = { ...st,
    sessions: st.sessions.put(st.nextSession, { user: e, lastUsed: st.now, ended: false }),
    nextSession: st.nextSession + 1,
  }

  // D7: a session works until SESSION_IDLE minutes pass without it being used.
  pure def sessionLive(st: State, id: SessionId): bool =
    st.sessions.keys().contains(id) and {
      val x = st.sessions.get(id)
      not(x.ended) and st.now < x.lastUsed + SESSION_IDLE
    }

  // --- requests

  // D4, D5: the answer is the same whether or not the email was invited; only an invited
  // email gets a code. A request over the limit is refused and not counted, so someone
  // hammering an address can't keep its owner locked out past the window. A request under
  // the limit is counted, invited or not.
  pure def requestCode(st: State, e: Email): (Result, State) = {
    val recent = recentRequests(st, e)
    if (recent.length() >= MAX_REQUESTS) (Refused(TooManyRequests), st)
    else {
      val counted = { ...st, requests: st.requests.set(e, recent.append(st.now)) }
      if (not(st.invited.contains(e))) (Ok, counted)
      else {
        // D3: a new code cancels any earlier one
        val cancelled = counted.codes.keys().mapBy(id => {
          val c = counted.codes.get(id)
          if (c.email == e and c.status == Waiting) { ...c, status: Cancelled } else c
        })
        val id = st.nextCode
        (Ok, { ...counted,
          codes: cancelled.put(id, { email: e, issuedAt: st.now, tries: 0, status: Waiting }),
          nextCode: id + 1,
          outbox: counted.outbox.union(Set({ code: id, to: e, expiresAt: st.now + CODE_TTL })),
        })
      }
    }
  }

  // D1-D3, D5: only the email's newest code works, once, while it is live. A wrong try
  // counts against it (state changes even though the request is refused); at MAX_TRIES it
  // is dead. Every failure gives the same answer, so the form says nothing about whether
  // the email was invited. A right code for an email no longer invited is used up and
  // refused as NotInvited: typing it proves the person owns the mailbox.
  pure def enterCode(st: State, e: Email, g: Guess): (Result, State) =
    waitingCodes(st, e).fold((Refused(CodeInvalid), st), (acc, id) => {
      val c = st.codes.get(id)
      if (not(codeLive(st, id))) acc
      else if (g == Typed(id)) {
        val used = { ...st, codes: st.codes.set(id, { ...c, status: Used }) }
        if (st.invited.contains(e)) (Ok, newSession(used, e)) else (Refused(NotInvited), used)
      } else {
        val tries = c.tries + 1
        (Refused(CodeInvalid), { ...st, codes: st.codes.set(id,
          { ...c, tries: tries, status: if (tries >= MAX_TRIES) Dead else Waiting }) })
      }
    })

  // D6: Google or Microsoft. A Microsoft work account whose organization hasn't proven it
  // owns the email's domain counts as not verified; that person uses the emailed code.
  pure def providerSignIn(st: State, e: Email, verified: bool): (Result, State) =
    if (not(verified)) (Refused(EmailNotVerified), st)
    else if (not(st.invited.contains(e))) (Refused(NotInvited), st)
    else (Ok, newSession(st, e))

  // D7: each use renews the session.
  pure def useSession(st: State, id: SessionId): (Result, State) =
    if (sessionLive(st, id))
      (Ok, { ...st, sessions: st.sessions.set(id, { ...st.sessions.get(id), lastUsed: st.now }) })
    else (Refused(SessionInvalid), st)

  // Signing out ends the session for good. Signing out twice, or with a dead session, is Ok.
  pure def signOut(st: State, id: SessionId): (Result, State) =
    if (st.sessions.keys().contains(id))
      (Ok, { ...st, sessions: st.sessions.set(id, { ...st.sessions.get(id), ended: true }) })
    else (Ok, st)

  // ------------------------------------------------------------------ state machine

  pure val START: State = {
    now: 0,
    invited: INVITED_AT_START,
    codes: Map(),
    nextCode: 0,
    requests: EMAILS.mapBy(_ => List()),
    outbox: Set(),
    sessions: Map(),
    nextSession: 0,
  }

  action init = all {
    s' = START,
    prev' = START,
    answered' = List(),
    lastCall' = Start,
    lastResult' = Ok,
  }

  action record(c: Call, out: (Result, State)): bool = all {
    s' = out._2,
    prev' = s,
    answered' = match c {
      | RequestCode(e) => if (out._1 == Ok) answered.append((e, s.now)) else answered
      | _ => answered
    },
    lastCall' = c,
    lastResult' = out._1,
  }

  // Requests from outside: they always happen and record an outcome (0013 D5).
  action doRequestCode(e: Email): bool = record(RequestCode(e), requestCode(s, e))
  action doEnterCode(e: Email, g: Guess): bool = record(EnterCode((e, g)), enterCode(s, e, g))
  action doProviderSignIn(p: Provider, e: Email, v: bool): bool =
    record(ProviderSignIn((p, e, v)), providerSignIn(s, e, v))
  action doUseSession(id: SessionId): bool = record(UseSession(id), useSession(s, id))
  action doSignOut(id: SessionId): bool = record(SignOut(id), signOut(s, id))

  // Not requests to sign-in: time passing, and access.qnt changing who is invited.
  action tick(d: Minutes): bool = record(Tick(d), (Ok, { ...s, now: s.now + d }))
  action setInvited(e: Email, b: bool): bool = record(SetInvited((e, b)),
    (Ok, { ...s, invited: if (b) s.invited.union(Set(e)) else s.invited.exclude(Set(e)) }))

  def guesses: Set[Guess] = s.codes.keys().map(id => Typed(id)).union(Set(WrongDigits))

  // Each branch draws only the choices it needs.
  action step = any {
    { nondet e = EMAILS.oneOf()  doRequestCode(e) },
    // the right code, often enough to reach the successes
    { nondet e = EMAILS.oneOf()  nondet id = waitingCodes(s, e).oneOf()  doEnterCode(e, Typed(id)) },
    { nondet e = EMAILS.oneOf()  nondet g = guesses.oneOf()  doEnterCode(e, g) },
    // wrong digits against a waiting code, often enough to use up its tries
    { nondet e = EMAILS.oneOf()  nondet id = waitingCodes(s, e).oneOf()  doEnterCode(e, WrongDigits) },
    { nondet p = Set(Google, Microsoft).oneOf()  nondet e = EMAILS.oneOf()
      nondet v = Set(true, false).oneOf()  doProviderSignIn(p, e, v) },
    { nondet id = 0.to(s.nextSession).oneOf()  doUseSession(id) },
    { nondet id = 0.to(s.nextSession).oneOf()  doSignOut(id) },
    { nondet d = TICKS.oneOf()  tick(d) },
    { nondet e = EMAILS.oneOf()  nondet b = Set(true, false).oneOf()  setInvited(e, b) },
  }

  // ------------------------------------------------------------------ properties

  // --- State invariants

  // D3: at most one code per email is waiting.
  val oneWaitingCodePerEmail = EMAILS.forall(e => waitingCodes(s, e).size() <= 1)

  // D2: a code takes at most MAX_TRIES wrong tries, and dies at the last one.
  val triesBounded = s.codes.keys().forall(id => {
    val c = s.codes.get(id)
    c.tries <= MAX_TRIES and (c.tries == MAX_TRIES iff c.status == Dead)
  })

  // D4: no email is sent more than MAX_REQUESTS codes in any window. Counted from the codes
  // themselves, not from the request log the rule uses.
  val codesLimited = s.codes.keys().forall(id => {
    val c = s.codes.get(id)
    codesOf(s, c.email).filter(j => {
      val t = s.codes.get(j).issuedAt
      t <= c.issuedAt and c.issuedAt - t < REQUEST_WINDOW
    }).size() <= MAX_REQUESTS
  })

  // D1, 0012 D2: every code email expires with its code, so it is never delivered dead.
  val messagesExpireWithCode = s.outbox.forall(m =>
    s.codes.keys().contains(m.code) and s.codes.get(m.code).email == m.to and
    m.expiresAt == s.codes.get(m.code).issuedAt + CODE_TTL)

  // --- Cross-checks on the last step, written independently of the rules above.

  // D4, D5: asking for a code gives the same answer whether or not the email was invited:
  // Ok, unless MAX_REQUESTS requests for that email were answered Ok within the window.
  // Refused requests don't count, so nobody can keep an address locked out.
  val sameAnswerForEveryone = match lastCall {
    | RequestCode(e) => {
        val okBefore = answered.slice(0, answered.length() - (if (lastResult == Ok) 1 else 0))
        val asked = okBefore.select(x => x._1 == e and prev.now - x._2 < REQUEST_WINDOW).length()
        lastResult == (if (asked >= MAX_REQUESTS) Refused(TooManyRequests) else Ok)
      }
    | _ => true
  }

  // D5: a code is only ever sent to an email that was invited when it asked.
  val codesOnlyToInvited = s.outbox.exclude(prev.outbox).forall(m => prev.invited.contains(m.to))

  // D1-D3: a code signs someone in only if it is the newest code issued to that email,
  // within its time, unused, not dead, and the email is invited. It is used up.
  val codeSignInSound = match lastCall {
    | EnterCode(x) => lastResult == Ok implies match x._2 {
        | Typed(id) => and {
            prev.codes.keys().contains(id),
            prev.codes.get(id).email == x._1,
            codesOf(prev, x._1).forall(j => j <= id),
            prev.codes.get(id).status == Waiting,
            prev.now - prev.codes.get(id).issuedAt < CODE_TTL,
            prev.codes.get(id).tries < MAX_TRIES,
            prev.invited.contains(x._1),
            s.codes.get(id).status == Used,
          }
        | WrongDigits => false
      }
    | _ => true
  }

  // A session is only created by a successful sign-in, for an email that was invited and
  // proven (the right code, or a provider that verified it).
  val sessionsOnlyForProvenInvited =
    s.nextSession > prev.nextSession implies and {
      lastResult == Ok,
      s.nextSession == prev.nextSession + 1,
      prev.invited.contains(s.sessions.get(prev.nextSession).user),
      match lastCall {
        | EnterCode(x) => x._1 == s.sessions.get(prev.nextSession).user
        | ProviderSignIn(x) => x._3 and x._2 == s.sessions.get(prev.nextSession).user
        | _ => false
      },
    }

  // D7: a session works only if it exists, wasn't signed out and was used recently.
  val sessionUseSound = match lastCall {
    | UseSession(id) => lastResult == Ok implies and {
        prev.sessions.keys().contains(id),
        not(prev.sessions.get(id).ended),
        prev.now - prev.sessions.get(id).lastUsed < SESSION_IDLE,
      }
    | _ => true
  }

  // D2: a wrong try against the email's live code is counted.
  val wrongTryCounted = match lastCall {
    | EnterCode(x) => prev.codes.keys().forall(id => {
        val c = prev.codes.get(id)
        (c.email == x._1 and c.status == Waiting and prev.now - c.issuedAt < CODE_TTL and x._2 != Typed(id))
          implies s.codes.get(id).tries == c.tries + 1
      })
    | _ => true
  }

  // D7: using a session renews it.
  val sessionRenewed = match lastCall {
    | UseSession(id) => lastResult == Ok implies s.sessions.get(id).lastUsed == s.now
    | _ => true
  }

  // Signed out stays out: no session ever comes back.
  val signedOutStaysOut = prev.sessions.keys().forall(id =>
    prev.sessions.get(id).ended implies (s.sessions.get(id).ended and not(sessionLive(s, id))))

  // --- Witnesses (each should be reached in > 0 traces)

  def last(name: str): bool = match lastCall {
    | RequestCode(_) => name == "RequestCode"
    | EnterCode(_) => name == "EnterCode"
    | ProviderSignIn(_) => name == "ProviderSignIn"
    | UseSession(_) => name == "UseSession"
    | SignOut(_) => name == "SignOut"
    | Tick(_) => name == "Tick"
    | SetInvited(_) => name == "SetInvited"
    | Start => name == "Start"
  }
  val wCodeSent = last("RequestCode") and s.nextCode > prev.nextCode
  val wUninvitedAsks = last("RequestCode") and lastResult == Ok and s.nextCode == prev.nextCode
  val wTooManyRequests = lastResult == Refused(TooManyRequests)
  val wCancelsOldCode = last("RequestCode") and
    s.codes.keys().exists(id => s.codes.get(id).status == Cancelled and prev.codes.get(id).status == Waiting)
  val wCodeSignIn = last("EnterCode") and lastResult == Ok
  val wWrongCode = last("EnterCode") and lastResult == Refused(CodeInvalid) and
    s.codes.keys().exists(id => s.codes.get(id).tries > prev.codes.get(id).tries)
  val wCodeDies = last("EnterCode") and
    s.codes.keys().exists(id => s.codes.get(id).status == Dead and prev.codes.get(id).status == Waiting)
  val wOldCodeRefused = match lastCall {
    | EnterCode(x) => match x._2 {
        | Typed(id) => lastResult == Refused(CodeInvalid) and prev.codes.get(id).status == Cancelled
        | WrongDigits => false
      }
    | _ => false
  }
  val wExpiredCodeRefused = match lastCall {
    | EnterCode(x) => match x._2 {
        | Typed(id) => lastResult == Refused(CodeInvalid) and prev.codes.get(id).status == Waiting and
            prev.codes.get(id).email == x._1 and not(codeLive(prev, id))
        | WrongDigits => false
      }
    | _ => false
  }
  val wCodeNotInvited = last("EnterCode") and lastResult == Refused(NotInvited)
  val wProviderSignIn = last("ProviderSignIn") and lastResult == Ok
  val wEmailNotVerified = lastResult == Refused(EmailNotVerified)
  val wProviderNotInvited = last("ProviderSignIn") and lastResult == Refused(NotInvited)
  val wUseSession = last("UseSession") and lastResult == Ok
  val wSessionIdledOut = match lastCall {
    | UseSession(id) => lastResult == Refused(SessionInvalid) and prev.sessions.keys().contains(id) and
        not(prev.sessions.get(id).ended)
    | _ => false
  }
  val wSignOut = match lastCall {
    | SignOut(id) => prev.sessions.keys().contains(id) and not(prev.sessions.get(id).ended)
    | _ => false
  }
  val wSignedOutRefused = match lastCall {
    | UseSession(id) => lastResult == Refused(SessionInvalid) and prev.sessions.keys().contains(id) and
        prev.sessions.get(id).ended
    | _ => false
  }
}

// A small instance to run. Fewer tries and requests than the real limits (5 and 5) so the
// simulator reaches them often; the scenario tests use the real values.
module signin_small {
  import signin(
    EMAILS = Set("pat", "olive", "eve"),
    INVITED_AT_START = Set("pat"),
    CODE_TTL = 10,
    MAX_TRIES = 3,
    MAX_REQUESTS = 3,
    REQUEST_WINDOW = 60,
    SESSION_IDLE = 129600,
    TICKS = Set(1, 9, 10, 50, 129600)
  ).*
}
