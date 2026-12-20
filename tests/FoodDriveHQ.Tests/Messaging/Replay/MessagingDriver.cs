using System.Text.Json;
using FoodDriveHQ.Messaging;
using FoodDriveHQ.Messaging.Delivery;
using FoodDriveHQ.Messaging.Operations;
using FoodDriveHQ.Tests.Conformance;

namespace FoodDriveHQ.Tests.Messaging.Replay;

/// <summary>
/// The driver (0013 D1, D9): carries out one trace step on the real module and returns what
/// happened in the spec's words, to compare with the spec's <c>lastAction</c>. The step and its
/// choices come from <c>quint run --mbt</c> (<c>mbt::actionTaken</c>, <c>mbt::nondetPicks</c>).
/// Each operation runs in its own scope, as in the worker.
///
/// <list type="table">
/// <listheader><term>Spec action</term><description>What the driver does</description></listheader>
/// <item><term><c>request(m, e)</c></term><description><see cref="RequestMessage"/> for an email to
///   <c>m{m}@example.org</c>, expiring at the start of day e (or never), and remembers the app's id for m.</description></item>
/// <item><term><c>claim(w, m)</c></term><description><see cref="ClaimMessage"/> for m's id; worker w remembers the lease.
///   The app claiming nothing is a difference.</description></item>
/// <item><term><c>send(w, a)</c></term><description>Tells the fake provider to answer a, then <see cref="SendMessage"/> with w's
///   lease; w remembers the app's answer. The app not calling the provider is a difference.</description></item>
/// <item><term><c>record(w)</c></term><description><see cref="RecordOutcome"/> with w's lease and answer; w forgets them.
///   Recorded reads <c>record</c>, a lost lease <c>recordLostLease</c>.</description></item>
/// <item><term><c>crash(w)</c></term><description>w forgets its lease (<c>crashBeforeSend</c>) or its lease and answer
///   (<c>crashAfterSend</c>). Nothing is called: a crashed worker leaves the database as it was.</description></item>
/// <item><term><c>expireLease(m)</c></term><description><see cref="ExpireLease"/> for m's id (taken back now; the worker takes
///   back only leases that ran out, tested by hand).</description></item>
/// <item><term><c>markExpired(m)</c></term><description><see cref="MarkExpired"/> for m's id.</description></item>
/// <item><term><c>tick</c></term><description>Moves the clock one day.</description></item>
/// </list>
/// Any other action fails the replay (0013 D3).
/// </summary>
internal sealed class MessagingDriver(MessagingTestServices app, MessagingInstance instance)
{
    private readonly Dictionary<long, long> appIds = [];
    private readonly Dictionary<string, (Lease Lease, SendResult? Answer)?> memory = [];

    /// <summary>The app's message ids, mapped to the spec's.</summary>
    public IReadOnlyDictionary<long, long> SpecIds => appIds.ToDictionary(kv => kv.Value, kv => kv.Key);

    public void Reset()
    {
        appIds.Clear();
        memory.Clear();
        foreach (var w in instance.Workers)
        {
            memory[w] = null;
        }
    }

    /// <summary>Each worker's memory, written as the spec writes it.</summary>
    public Dictionary<string, string> Workers() => memory.ToDictionary(kv => kv.Key, kv => kv.Value switch
    {
        null => "Idle",
        ({ } lease, null) => MessagingAbstraction.Claimed(SpecIds[lease.MessageId], lease.Token),
        ({ } lease, { } answer) => MessagingAbstraction.Answered(SpecIds[lease.MessageId], lease.Token, answer.Answer.ToString()),
    });

    /// <returns>What happened, in the words of the spec's <c>lastAction</c>; for a send, also the answer chosen.</returns>
    public async Task<string> StepAsync(string action, JsonElement picks, CancellationToken cancellationToken)
    {
        switch (action)
        {
            case "init":
                return "init";

            case "request":
            {
                var m = Pick(picks, "m");
                var e = Itf.Value(picks.GetProperty("e"));
                DateTimeOffset? expiresAt = Itf.Tag(e) == "Some" ? MessagingAbstraction.DayStart(Itf.Int(Itf.Value(e))) : null;
                var email = new OutgoingEmail("Test", $"m{m}@example.org", $"Message {m}", "Hello.");
                appIds[m] = await app.RunAsync<RequestMessage, long>(op => op.HandleAsync(email, expiresAt, cancellationToken));
                return "request";
            }

            case "claim":
            {
                var w = PickString(picks, "w");
                var lease = await app.RunAsync<ClaimMessage, Lease?>(op => op.HandleAsync(appIds[Pick(picks, "m")], cancellationToken));
                if (lease is null)
                {
                    return "claim (the app claimed nothing)";
                }

                memory[w] = (lease, null);
                return "claim";
            }

            case "send":
            {
                var w = PickString(picks, "w");
                var answer = Itf.Tag(Itf.Value(picks.GetProperty("a")));
                var lease = memory[w]!.Value.Lease;
                app.Sender.NextAnswer = answer;
                var result = await app.RunAsync<SendMessage, SendResult?>(op => op.HandleAsync(lease, cancellationToken));
                if (result is null)
                {
                    return "send (the app didn't call the provider)";
                }

                memory[w] = (lease, result);
                return $"send {answer}";
            }

            case "record":
            {
                var w = PickString(picks, "w");
                var (lease, answer) = memory[w]!.Value;
                var recorded = await app.RunAsync<RecordOutcome, bool>(op => op.HandleAsync(lease, answer!, cancellationToken));
                memory[w] = null;
                return recorded ? "record" : "recordLostLease";
            }

            case "crash":
            {
                var w = PickString(picks, "w");
                var answered = memory[w]!.Value.Answer is not null;
                memory[w] = null;
                return answered ? "crashAfterSend" : "crashBeforeSend";
            }

            case "expireLease":
                return await app.RunAsync<ExpireLease, bool>(op => op.HandleAsync(appIds[Pick(picks, "m")], cancellationToken))
                    ? "expireLease" : "expireLease (the message wasn't in flight)";

            case "markExpired":
                return await app.RunAsync<MarkExpired, bool>(op => op.HandleAsync(appIds[Pick(picks, "m")], cancellationToken))
                    ? "markExpired" : "markExpired (the app didn't mark it)";

            case "tick":
                app.Time.Now += TimeSpan.FromDays(1);
                return "tick";

            default:
                throw new InvalidOperationException($"No driver mapping for spec action {action} (0013 D3).");
        }
    }

    /// <summary>
    /// Tries every step the spec says can't happen in <paramref name="expected"/> (the state after
    /// the step just replayed), and reports each one the app carried out. Replaying only the steps
    /// a trace takes can't catch a missing guard; this can. The guards below are the spec's,
    /// written independently of the app (reviewed with the abstraction function, 0013 D9):
    /// <list type="bullet">
    /// <item><c>claim(_, m)</c>: m is pending, not expired, with attempts left. (The worker being
    ///   idle is the driver's memory, not the app's.)</item>
    /// <item><c>send(w, _)</c>: w holds the lease the row has (<c>InFlight</c> with its token), and m
    ///   isn't expired.</item>
    /// <item><c>expireLease(m)</c>: m is in flight.</item>
    /// <item><c>markExpired(m)</c>: m is pending and expired.</item>
    /// </list>
    /// A correct app refuses and changes nothing, so the probes need no rollback; one that acts has
    /// already failed the replay.
    /// </summary>
    public async Task<List<string>> ProbeDisabledStepsAsync(MessagingSpecState expected, CancellationToken cancellationToken)
    {
        var acted = new List<string>();
        bool Expired(MessagingSpecState.Row r) =>
            r.ExpiresAt.StartsWith("Some(", StringComparison.Ordinal) && expected.Today >= long.Parse(r.ExpiresAt[5..^1], System.Globalization.CultureInfo.InvariantCulture);

        foreach (var (m, appId) in appIds)
        {
            var r = expected.Outbox[m];
            if (!(r.Status == "Pending" && !Expired(r) && r.Attempts < instance.MaxAttempts)
                && await app.RunAsync<ClaimMessage, Lease?>(op => op.HandleAsync(appId, cancellationToken)) is not null)
            {
                acted.Add($"claim(_, {m})");
            }

            if (!r.Status.StartsWith("InFlight", StringComparison.Ordinal)
                && await app.RunAsync<ExpireLease, bool>(op => op.HandleAsync(appId, cancellationToken)))
            {
                acted.Add($"expireLease({m})");
            }

            if (!(r.Status == "Pending" && Expired(r))
                && await app.RunAsync<MarkExpired, bool>(op => op.HandleAsync(appId, cancellationToken)))
            {
                acted.Add($"markExpired({m})");
            }
        }

        foreach (var (w, work) in memory)
        {
            if (work is not ({ } lease, null))
            {
                continue;   // send needs a worker that has claimed and not yet sent
            }

            var r = expected.Outbox[SpecIds[lease.MessageId]];
            if (!(r.Status == $"InFlight({lease.Token})" && !Expired(r)))
            {
                app.Sender.NextAnswer = "Delivered";
                if (await app.RunAsync<SendMessage, SendResult?>(op => op.HandleAsync(lease, cancellationToken)) is not null)
                {
                    acted.Add($"send({w}, _)");
                }
            }
        }

        return acted;
    }

    /// <summary>The spec's <c>lastAction</c>, written like <see cref="StepAsync"/>'s answer.</summary>
    public static string Expected(string lastAction, string action, JsonElement picks) =>
        action == "send" ? $"send {Itf.Tag(Itf.Value(picks.GetProperty("a")))}" : lastAction;

    private static long Pick(JsonElement picks, string name) => Itf.Int(Itf.Value(picks.GetProperty(name)));

    private static string PickString(JsonElement picks, string name) => Itf.Str(Itf.Value(picks.GetProperty(name)));
}
