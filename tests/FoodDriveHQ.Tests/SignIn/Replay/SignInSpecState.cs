using System.Text.Json;
using FoodDriveHQ.Tests.Conformance;

namespace FoodDriveHQ.Tests.SignIn.Replay;

/// <summary>
/// The spec's <c>State</c> (spec/signin.qnt), with every field written out as text in a fixed
/// order, so two states compare field by field and a difference reads plainly (0013 D1).
/// Built from a trace (<see cref="FromTrace"/>) or from the database (<see cref="SignInAbstraction"/>).
/// </summary>
internal sealed record SignInSpecState(
    long Now,
    IReadOnlyCollection<string> Invited,
    IReadOnlyDictionary<long, SignInSpecState.Code> Codes,
    long NextCode,
    IReadOnlyDictionary<string, IReadOnlyList<long>> Requests,
    IReadOnlyCollection<SignInSpecState.Message> Outbox,
    IReadOnlyDictionary<long, SignInSpecState.Session> Sessions,
    long NextSession)
{
    public sealed record Code(string Email, long IssuedAt, long Tries, string Status);

    public sealed record Message(long Code, string To, long ExpiresAt);

    public sealed record Session(string User, long LastUsed, bool Ended);

    public static SignInSpecState FromTrace(JsonElement s) => new(
        Itf.Int(s.GetProperty("now")),
        [.. Itf.Set(s.GetProperty("invited")).Select(Itf.Str)],
        Itf.Map(s.GetProperty("codes")).ToDictionary(
            kv => Itf.Int(kv.Key),
            kv => new Code(
                Itf.Str(kv.Value.GetProperty("email")), Itf.Int(kv.Value.GetProperty("issuedAt")),
                Itf.Int(kv.Value.GetProperty("tries")), Itf.Tag(kv.Value.GetProperty("status")))),
        Itf.Int(s.GetProperty("nextCode")),
        Itf.Map(s.GetProperty("requests")).ToDictionary(
            kv => Itf.Str(kv.Key), kv => (IReadOnlyList<long>)[.. Itf.List(kv.Value).Select(Itf.Int)]),
        [.. Itf.Set(s.GetProperty("outbox")).Select(m => new Message(
            Itf.Int(m.GetProperty("code")), Itf.Str(m.GetProperty("to")), Itf.Int(m.GetProperty("expiresAt"))))],
        Itf.Map(s.GetProperty("sessions")).ToDictionary(
            kv => Itf.Int(kv.Key),
            kv => new Session(
                Itf.Str(kv.Value.GetProperty("user")), Itf.Int(kv.Value.GetProperty("lastUsed")),
                Itf.Bool(kv.Value.GetProperty("ended")))),
        Itf.Int(s.GetProperty("nextSession")));

    /// <summary>Each field as text; sets and maps sorted, lists in their order.</summary>
    public IEnumerable<(string Field, string Value)> Fields()
    {
        yield return ("now", $"{Now}");
        yield return ("invited", string.Join(", ", Invited.Order(StringComparer.Ordinal)));
        yield return ("codes", string.Join("; ", Codes.OrderBy(kv => kv.Key).Select(kv => $"{kv.Key}: {kv.Value}")));
        yield return ("nextCode", $"{NextCode}");
        yield return ("requests", string.Join("; ", Requests.OrderBy(kv => kv.Key, StringComparer.Ordinal)
            .Select(kv => $"{kv.Key}: [{string.Join(", ", kv.Value)}]")));
        yield return ("outbox", string.Join("; ", Outbox.Select(m => m.ToString()).Order(StringComparer.Ordinal)));
        yield return ("sessions", string.Join("; ", Sessions.OrderBy(kv => kv.Key).Select(kv => $"{kv.Key}: {kv.Value}")));
        yield return ("nextSession", $"{NextSession}");
    }

    /// <summary>The fields where <paramref name="actual"/> differs from this (the expected state).</summary>
    public IEnumerable<string> Differences(SignInSpecState actual) =>
        Fields().Zip(actual.Fields())
            .Where(p => p.First.Value != p.Second.Value)
            .Select(p => $"  {p.First.Field}:\n    spec: {p.First.Value}\n    app:  {p.Second.Value}");
}
