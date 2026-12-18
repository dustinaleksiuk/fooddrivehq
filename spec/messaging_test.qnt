// -*- mode: Bluespec; -*-
// Scenario tests for messaging.qnt.
// Run: quint test messaging_test.qnt --main=messaging_test
module messaging_test {
  import messaging(
    MESSAGES = Set(1, 2, 3),
    WORKERS = Set("w1", "w2"),
    MAX_ATTEMPTS = 3,
    LAST_DAY = 4
  ).* from "./messaging"

  run happyPathTest =
    init
      .then(request(1, None))
      .then(claim("w1", 1))
      .then(send("w1", Delivered))
      .then(record("w1"))
      .expect(s.outbox.get(1).status == Sent and g.deliveries.get(1) == 1)

  // A sent message can't be claimed again.
  run sentNotClaimedAgainTest =
    init
      .then(request(1, None))
      .then(claim("w1", 1))
      .then(send("w1", Delivered))
      .then(record("w1"))
      .then(claim("w2", 1).fail())

  // Two workers can't hold the same message.
  run claimIsExclusiveTest =
    init
      .then(request(1, None))
      .then(claim("w1", 1))
      .then(claim("w2", 1).fail())

  // A transient error is retried, and the retry succeeds.
  run transientRetriedTest =
    init
      .then(request(1, None))
      .then(claim("w1", 1))
      .then(send("w1", Transient))
      .then(record("w1"))
      .expect(s.outbox.get(1).status == Pending)
      .then(claim("w2", 1))
      .then(send("w2", Delivered))
      .then(record("w2"))
      .expect(s.outbox.get(1).status == Sent and s.outbox.get(1).attempts == 2)

  // A permanent error is not retried.
  run permanentNotRetriedTest =
    init
      .then(request(1, None))
      .then(claim("w1", 1))
      .then(send("w1", Permanent))
      .then(record("w1"))
      .expect(s.outbox.get(1).status == Failed and s.outbox.get(1).attempts == 1)

  // After MAX_ATTEMPTS transient errors the message is marked failed.
  run outOfAttemptsTest =
    init
      .then(request(1, None))
      .then(claim("w1", 1)).then(send("w1", Transient)).then(record("w1"))
      .then(claim("w1", 1)).then(send("w1", Transient)).then(record("w1"))
      .then(claim("w1", 1)).then(send("w1", Transient)).then(record("w1"))
      .expect(s.outbox.get(1).status == Failed and s.outbox.get(1).attempts == 3)

  // Crash before sending: the lease runs out and another worker sends it once.
  run crashBeforeSendTest =
    init
      .then(request(1, None))
      .then(claim("w1", 1))
      .then(crash("w1"))
      .then(expireLease(1))
      .then(claim("w2", 1))
      .then(send("w2", Delivered))
      .then(record("w2"))
      .expect(s.outbox.get(1).status == Sent and g.deliveries.get(1) == 1)

  // Crash after sending, before recording: at least once means it is sent again.
  run crashAfterSendDuplicatesTest =
    init
      .then(request(1, None))
      .then(claim("w1", 1))
      .then(send("w1", Delivered))
      .then(crash("w1"))
      .then(expireLease(1))
      .then(claim("w2", 1))
      .then(send("w2", Delivered))
      .then(record("w2"))
      .expect(g.deliveries.get(1) == 2 and g.unrecorded.get(1) == 1 and noDuplicateWithoutCause)

  // A lost answer looks like a transient error, so the message is sent again.
  run lostAnswerRetriedTest =
    init
      .then(request(1, None))
      .then(claim("w1", 1))
      .then(send("w1", LostAnswer))
      .then(record("w1"))
      .expect(s.outbox.get(1).status == Pending and g.deliveries.get(1) == 1)

  // A slow worker whose lease was taken over can't record, nor send again.
  run lostLeaseCannotRecordTest =
    init
      .then(request(1, None))
      .then(claim("w1", 1))
      .then(send("w1", Delivered))
      .then(expireLease(1))
      .then(claim("w2", 1))
      .then(record("w1"))
      .expect(s.outbox.get(1).status == InFlight(2) and s.workers.get("w1") == Idle)

  run lostLeaseCannotSendTest =
    init
      .then(request(1, None))
      .then(claim("w1", 1))
      .then(expireLease(1))
      .then(claim("w2", 1))
      .then(send("w1", Delivered).fail())

  // Nothing is sent after the message expires; it is marked expired.
  run expiredNotSentTest =
    init
      .then(request(1, Some(1)))
      .then(claim("w1", 1))
      .then(tick)
      .then(send("w1", Delivered).fail())

  run expiredNotClaimedTest =
    init
      .then(request(1, Some(1)))
      .then(tick)
      .then(claim("w1", 1).fail())

  run expiredMarkedTest =
    init
      .then(request(1, Some(1)))
      .then(tick)
      .then(markExpired(1))
      .expect(s.outbox.get(1).status == Expired)

  run unexpiredNotMarkedTest =
    init
      .then(request(1, Some(2)))
      .then(tick)
      .then(markExpired(1).fail())
}
