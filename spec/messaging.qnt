// -*- mode: Bluespec; -*-
/**
 * Outgoing messages for Food Drive HQ: the outbox and its workers (0007 D4, 0012).
 *
 * A module requests a message by writing it to the outbox (in the same transaction as the
 * change that caused it). Workers claim a message with a lease, hand it to the provider
 * (Mailjet or Twilio), and record the outcome. A worker can crash at any point and keeps
 * nothing in memory that survives; a lease that runs out lets another worker take over.
 *
 *   0012 D1  at least once: a duplicate only after an attempt whose outcome went unrecorded
 *   0012 D2  nothing is sent once the message has expired
 *   0012 D3  transient errors are retried up to MAX_ATTEMPTS; permanent errors are not
 *
 * Assumption (0012 consequences): a worker checks its lease just before calling the
 * provider, and the lease outlasts the call's timeout. The model makes that check and the
 * call one step (`send`). The provider's answer can still arrive after the lease is gone.
 *
 * Message content, recipients and the kind of message don't affect the rules, so they
 * aren't modelled. Time is counted in whole days (`today`) only for expiry.
 */
module messaging {
  type Option[a] = Some(a) | None

  type MsgId = int
  type WorkerId = str
  type Day = int
  type Token = int

  const MESSAGES: Set[MsgId]
  const WORKERS: Set[WorkerId]
  const MAX_ATTEMPTS: int
  const LAST_DAY: Day

  // What the provider's answer says. `LostAnswer` means the message was delivered but the
  // worker never heard back (timeout, dropped connection): it looks like a transient error.
  type Answer = Delivered | Transient | Permanent | LostAnswer

  type Status =
    | NotRequested       // modelling slot
    | Pending            // waiting for a worker (new, or retry after a transient error)
    | InFlight(Token)    // claimed by the worker holding this lease token
    | Sent
    | Failed
    | Expired

  type Row = {
    status: Status,
    attempts: int,
    expiresAt: Option[Day],   // nothing may be sent on or after this day
  }

  // A worker's memory (lost on a crash).
  type Work =
    | Idle
    | Claimed((MsgId, Token))            // holds the lease, hasn't called the provider
    | Answered((MsgId, Token, Answer))   // called the provider, outcome not yet recorded

  type State = {
    outbox: MsgId -> Row,
    workers: WorkerId -> Work,
    nextToken: Token,
    today: Day,
  }

  // The provider's side and ghost state: observation only, they never influence behaviour.
  type Ghost = {
    deliveries: MsgId -> int,   // how many times the provider actually delivered it
    unrecorded: MsgId -> int,   // delivered attempts whose outcome was never recorded
    lateSends: Set[MsgId],      // delivered on or after its expiry
    gaveUpEarly: Set[MsgId],    // marked failed without a permanent error or the last attempt
  }

  var s: State
  var g: Ghost
  var lastAction: str

  // ---------------------------------------------------------------- functional layer

  pure def isSome(o: Option[a]): bool = match o { | Some(_) => true | None => false }

  pure def expiredOn(r: Row, day: Day): bool = match r.expiresAt {
    | Some(d) => day >= d
    | None => false
  }

  pure def holds(r: Row, t: Token): bool = r.status == InFlight(t)

  pure def isInFlight(r: Row): bool = match r.status { | InFlight(_) => true | _ => false }

  // After a failed or abandoned attempt: try again, or give up if it was the last one.
  pure def afterFailedAttempt(r: Row): Row =
    if (r.attempts >= MAX_ATTEMPTS) { ...r, status: Failed } else { ...r, status: Pending }

  pure def wasDelivered(a: Answer): bool = a == Delivered or a == LostAnswer

  pure def bump(m: MsgId -> int, id: MsgId): MsgId -> int = m.set(id, m.get(id) + 1)

  // Only used behind a match; the dummies are never acted on.
  pure def claimedOf(w: Work): (MsgId, Token) = match w {
    | Claimed(p) => p
    | _ => (0, 0)
  }
  pure def answeredOf(w: Work): (MsgId, Token, Answer) = match w {
    | Answered(p) => p
    | _ => (0, 0, Transient)
  }
  pure def isClaimed(w: Work): bool = match w { | Claimed(_) => true | _ => false }
  pure def isAnswered(w: Work): bool = match w { | Answered(_) => true | _ => false }

  // Ghost check, written independently of the actions: giving up is allowed only after a
  // permanent error or once every attempt has been used.
  pure def givesUpEarly(before: Row, after: Row, answer: Answer): bool =
    after.status == Failed and before.status != Failed and
      answer != Permanent and after.attempts < MAX_ATTEMPTS

  // ---------------------------------------------------------------- state machine

  action init = all {
    s' = {
      outbox: MESSAGES.mapBy(_ => { status: NotRequested, attempts: 0, expiresAt: None }),
      workers: WORKERS.mapBy(_ => Idle),
      nextToken: 1,
      today: 0,
    },
    g' = { deliveries: MESSAGES.mapBy(_ => 0), unrecorded: MESSAGES.mapBy(_ => 0),
           lateSends: Set(), gaveUpEarly: Set() },
    lastAction' = "init",
  }

  // A module writes a message to the outbox.
  action request(m: MsgId, expiresAt: Option[Day]): bool = all {
    s.outbox.get(m).status == NotRequested,
    match expiresAt { | Some(d) => d > s.today | None => true },
    s' = { ...s, outbox: s.outbox.set(m, { status: Pending, attempts: 0, expiresAt: expiresAt }) },
    g' = g,
    lastAction' = "request",
  }

  // A worker claims a pending message (SELECT ... FOR UPDATE SKIP LOCKED), taking a fresh
  // lease token and using up one attempt.
  action claim(w: WorkerId, m: MsgId): bool = {
    val r = s.outbox.get(m)
    all {
      s.workers.get(w) == Idle,
      r.status == Pending,
      not(expiredOn(r, s.today)),
      r.attempts < MAX_ATTEMPTS,
      s' = { ...s,
        outbox: s.outbox.set(m, { ...r, status: InFlight(s.nextToken), attempts: r.attempts + 1 }),
        workers: s.workers.set(w, Claimed((m, s.nextToken))),
        nextToken: s.nextToken + 1 },
      g' = g,
      lastAction' = "claim",
    }
  }

  // The worker checks it still holds the lease and the message hasn't expired, then calls
  // the provider. The provider's answer is chosen freely.
  action send(w: WorkerId, answer: Answer): bool = {
    val mt = claimedOf(s.workers.get(w))
    val m = mt._1
    val r = s.outbox.get(m)
    all {
      isClaimed(s.workers.get(w)),
      holds(r, mt._2),
      not(expiredOn(r, s.today)),
      s' = { ...s, workers: s.workers.set(w, Answered((m, mt._2, answer))) },
      g' = { ...g,
        deliveries: if (wasDelivered(answer)) bump(g.deliveries, m) else g.deliveries,
        unrecorded: if (answer == LostAnswer) bump(g.unrecorded, m) else g.unrecorded,
        lateSends: if (wasDelivered(answer) and expiredOn(r, s.today))
                     g.lateSends.union(Set(m)) else g.lateSends },
      lastAction' = "send",
    }
  }

  // The worker records the outcome, only if it still holds the lease (a conditional update
  // on the token). If the lease was taken over, nothing is recorded.
  action record(w: WorkerId): bool = {
    val mta = answeredOf(s.workers.get(w))
    val m = mta._1
    val answer = mta._3
    val r = s.outbox.get(m)
    val stillHeld = holds(r, mta._2)
    val after =
      if (not(stillHeld)) r
      else if (answer == Delivered) { ...r, status: Sent }
      else if (answer == Permanent) { ...r, status: Failed }
      else afterFailedAttempt(r)   // Transient, or LostAnswer, which looks the same
    all {
      isAnswered(s.workers.get(w)),
      s' = { ...s, outbox: s.outbox.set(m, after), workers: s.workers.set(w, Idle) },
      // A delivered attempt whose lease was lost was already counted in expireLease.
      g' = { ...g,
        gaveUpEarly: if (givesUpEarly(r, after, answer)) g.gaveUpEarly.union(Set(m))
                     else g.gaveUpEarly },
      lastAction' = if (stillHeld) "record" else "recordLostLease",
    }
  }

  // A worker crashes and forgets everything. Its lease runs out later (expireLease).
  action crash(w: WorkerId): bool = {
    val work = s.workers.get(w)
    val (m, t, a) = answeredOf(work)
    // Counted here only while the lease is still held; otherwise expireLease counted it.
    val delivered = isAnswered(work) and a == Delivered and holds(s.outbox.get(m), t)
    all {
      work != Idle,
      s' = { ...s, workers: s.workers.set(w, Idle) },
      g' = { ...g, unrecorded: if (delivered) bump(g.unrecorded, m) else g.unrecorded },
      lastAction' = if (isClaimed(work)) "crashBeforeSend" else "crashAfterSend",
    }
  }

  // A lease runs out (its holder crashed or is too slow): the message is retried or, after
  // its last attempt, marked failed.
  action expireLease(m: MsgId): bool = {
    val r = s.outbox.get(m)
    val after = afterFailedAttempt(r)
    // A live worker that was told "delivered" for this lease can no longer record it.
    val strandedDelivery = WORKERS.exists(w => {
      val work = s.workers.get(w)
      isAnswered(work) and answeredOf(work)._1 == m and answeredOf(work)._3 == Delivered
        and holds(r, answeredOf(work)._2)
    })
    all {
      isInFlight(r),
      s' = { ...s, outbox: s.outbox.set(m, after) },
      g' = { ...g,
        unrecorded: if (strandedDelivery) bump(g.unrecorded, m) else g.unrecorded,
        gaveUpEarly: if (givesUpEarly(r, after, Transient))
                                  g.gaveUpEarly.union(Set(m)) else g.gaveUpEarly },
      lastAction' = "expireLease",
    }
  }

  // A pending message past its expiry is marked expired (a sweep, or when a worker sees it).
  action markExpired(m: MsgId): bool = {
    val r = s.outbox.get(m)
    all {
      r.status == Pending,
      expiredOn(r, s.today),
      s' = { ...s, outbox: s.outbox.set(m, { ...r, status: Expired }) },
      g' = g,
      lastAction' = "markExpired",
    }
  }

  action tick: bool = all {
    s.today < LAST_DAY,
    s' = { ...s, today: s.today + 1 },
    g' = g,
    lastAction' = "tick",
  }

  // ---------------------------------------------------------------- step

  pure val OPT_DAYS = Set(None).union(1.to(LAST_DAY).map(d => Some(d)))

  action step = any {
    { nondet m = MESSAGES.oneOf()  nondet e = OPT_DAYS.oneOf()  request(m, e) },
    { nondet w = WORKERS.oneOf()  nondet m = MESSAGES.oneOf()  claim(w, m) },
    { nondet w = WORKERS.oneOf()
      nondet a = Set(Delivered, Transient, Permanent, LostAnswer).oneOf()  send(w, a) },
    { nondet w = WORKERS.oneOf()  record(w) },
    { nondet w = WORKERS.oneOf()  crash(w) },
    { nondet m = MESSAGES.oneOf()  expireLease(m) },
    { nondet m = MESSAGES.oneOf()  markExpired(m) },
    tick,
  }

  // ---------------------------------------------------------------- properties

  // 0012 D1: a message is delivered at most once plus once per unrecorded delivered attempt.
  // So with no crash or lost answer, never twice; and never once its delivery is recorded.
  val noDuplicateWithoutCause =
    MESSAGES.forall(m => g.deliveries.get(m) <= 1 + g.unrecorded.get(m))

  // 0012 D2: nothing is delivered on or after its expiry.
  val noLateSends = g.lateSends.size() == 0

  // A message recorded as sent really was delivered.
  val sentWasDelivered =
    MESSAGES.forall(m => s.outbox.get(m).status == Sent implies g.deliveries.get(m) >= 1)

  // 0012 D3: give up only after a permanent error or the last attempt.
  val noEarlyGiveUp = g.gaveUpEarly.size() == 0

  // At most one worker believes it holds a given message's current lease.
  val oneHolderPerLease = MESSAGES.forall(m =>
    WORKERS.filter(w => {
      val work = s.workers.get(w)
      or {
        isClaimed(work) and claimedOf(work)._1 == m and holds(s.outbox.get(m), claimedOf(work)._2),
        isAnswered(work) and answeredOf(work)._1 == m and holds(s.outbox.get(m), answeredOf(work)._2),
      }
    }).size() <= 1)

  val attemptsBounded = MESSAGES.forall(m => s.outbox.get(m).attempts <= MAX_ATTEMPTS)

  // --- Witnesses (reachability; each should be reached in > 0 traces)

  val wRequest = lastAction == "request"
  val wSent = MESSAGES.exists(m => s.outbox.get(m).status == Sent)
  val wRetried = MESSAGES.exists(m => s.outbox.get(m).status == Sent and s.outbox.get(m).attempts > 1)
  val wFailedPermanent = lastAction == "record" and MESSAGES.exists(m => s.outbox.get(m).status == Failed)
  val wFailedOutOfAttempts = MESSAGES.exists(m =>
    s.outbox.get(m).status == Failed and s.outbox.get(m).attempts == MAX_ATTEMPTS)
  val wExpired = MESSAGES.exists(m => s.outbox.get(m).status == Expired)
  val wCrashBeforeSend = lastAction == "crashBeforeSend"
  val wCrashAfterSend = lastAction == "crashAfterSend"
  val wLeaseExpired = lastAction == "expireLease"
  val wRecordLostLease = lastAction == "recordLostLease"
  // The allowed duplicate actually happens.
  val wDuplicate = MESSAGES.exists(m => g.deliveries.get(m) >= 2)
}

module messaging_small {
  import messaging(
    MESSAGES = Set(1, 2, 3),
    WORKERS = Set("w1", "w2"),
    MAX_ATTEMPTS = 3,
    LAST_DAY = 4
  ).*
}
