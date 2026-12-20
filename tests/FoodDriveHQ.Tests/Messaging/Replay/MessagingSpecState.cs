using System.Text.Json;
using FoodDriveHQ.Tests.Conformance;

namespace FoodDriveHQ.Tests.Messaging.Replay;

/// <summary>
/// The spec's <c>State</c> (spec/messaging.qnt) and the provider's side of its <c>Ghost</c>, with
/// every field written out as text in a fixed order, so two states compare field by field and a
/// difference reads plainly (0013 D1). Built from a trace (<see cref="FromTrace"/>) or from the
/// database and the fakes (<see cref="MessagingAbstraction"/>).
///
/// Of the ghost, <c>deliveries</c> and <c>lateSends</c> are what the provider saw, so they are
/// compared. <c>unrecorded</c> and <c>gaveUpEarly</c> are the spec's own bookkeeping for its
/// invariants, with no counterpart in the app; the comparison of everything else covers them.
/// </summary>
internal sealed record MessagingSpecState(
    IReadOnlyDictionary<long, MessagingSpecState.Row> Outbox,
    IReadOnlyDictionary<string, string> Workers,
    long NextToken,
    long Today,
    IReadOnlyDictionary<long, long> Deliveries,
    IReadOnlyCollection<long> LateSends)
{
    /// <param name="Status">As the spec writes it: <c>Pending</c>, <c>InFlight(3)</c>, ...</param>
    /// <param name="ExpiresAt"><c>Some(2)</c> or <c>None</c>.</param>
    public sealed record Row(string Status, long Attempts, string ExpiresAt);

    public static MessagingSpecState FromTrace(JsonElement s, JsonElement g) => new(
        Itf.Map(s.GetProperty("outbox")).ToDictionary(
            kv => Itf.Int(kv.Key),
            kv => new Row(
                Status(kv.Value.GetProperty("status")), Itf.Int(kv.Value.GetProperty("attempts")),
                Itf.Tag(kv.Value.GetProperty("expiresAt")) == "Some"
                    ? $"Some({Itf.Int(Itf.Value(kv.Value.GetProperty("expiresAt")))})" : "None")),
        Itf.Map(s.GetProperty("workers")).ToDictionary(kv => Itf.Str(kv.Key), kv => Work(kv.Value)),
        Itf.Int(s.GetProperty("nextToken")),
        Itf.Int(s.GetProperty("today")),
        Itf.Map(g.GetProperty("deliveries")).ToDictionary(kv => Itf.Int(kv.Key), kv => Itf.Int(kv.Value)),
        [.. Itf.Set(g.GetProperty("lateSends")).Select(Itf.Int)]);

    private static string Status(JsonElement status) =>
        Itf.Tag(status) == "InFlight" ? $"InFlight({Itf.Int(Itf.Value(status))})" : Itf.Tag(status);

    // A worker can't tell a lost answer from a transient error (0012), so its memory of one reads
    // Transient, as the app's does.
    private static string Work(JsonElement work)
    {
        switch (Itf.Tag(work))
        {
            case "Idle":
                return "Idle";
            case "Claimed":
            {
                var t = Itf.Tuple(Itf.Value(work));
                return MessagingAbstraction.Claimed(Itf.Int(t[0]), Itf.Int(t[1]));
            }

            case "Answered":
            {
                var t = Itf.Tuple(Itf.Value(work));
                var answer = Itf.Tag(t[2]) == "LostAnswer" ? "Transient" : Itf.Tag(t[2]);
                return MessagingAbstraction.Answered(Itf.Int(t[0]), Itf.Int(t[1]), answer);
            }

            default:
                throw new InvalidOperationException($"Unknown worker state {Itf.Tag(work)}.");
        }
    }

    /// <summary>Each field as text; sets and maps sorted.</summary>
    public IEnumerable<(string Field, string Value)> Fields()
    {
        yield return ("outbox", string.Join("; ", Outbox.OrderBy(kv => kv.Key).Select(kv => $"{kv.Key}: {kv.Value}")));
        yield return ("workers", string.Join("; ", Workers.OrderBy(kv => kv.Key, StringComparer.Ordinal).Select(kv => $"{kv.Key}: {kv.Value}")));
        yield return ("nextToken", $"{NextToken}");
        yield return ("today", $"{Today}");
        yield return ("deliveries", string.Join("; ", Deliveries.OrderBy(kv => kv.Key).Select(kv => $"{kv.Key}: {kv.Value}")));
        yield return ("lateSends", string.Join(", ", LateSends.Order()));
    }

    /// <summary>The fields where <paramref name="actual"/> differs from this (the expected state).</summary>
    public IEnumerable<string> Differences(MessagingSpecState actual) =>
        Fields().Zip(actual.Fields())
            .Where(p => p.First.Value != p.Second.Value)
            .Select(p => $"  {p.First.Field}:\n    spec: {p.First.Value}\n    app:  {p.Second.Value}");
}
