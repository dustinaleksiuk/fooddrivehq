using System.Text.Json;
using FoodDriveHQ.Tests.Conformance;

namespace FoodDriveHQ.Tests.FoodDrives.Replay;

/// <summary>
/// The spec's <c>State</c> (spec/access.qnt), each part written out as text, so two states
/// compare field by field and a difference reads plainly (0013 D1). Built from a trace
/// (<see cref="FromTrace"/>) or from the database (<see cref="AccessAbstraction"/>).
/// </summary>
/// <param name="FoodDrives">Those that exist: id, slug and phase ("fd1 north InEvent").</param>
/// <param name="Assignments">"olive Staff fd1", or "pat PlatformAdmin".</param>
/// <param name="InactiveStaff">"sam fd1".</param>
/// <param name="Users">Not in the spec: a user there just is their roles. Everyone who holds one,
/// with their food drive ("olive fd1", "pat -"). So a row left behind, or in the wrong food
/// drive, is a difference (0024 D3).</param>
internal sealed record AccessSpecState(
    IReadOnlyCollection<string> FoodDrives,
    IReadOnlyCollection<string> Assignments,
    IReadOnlyCollection<string> InactiveStaff,
    IReadOnlyCollection<string> Users)
{
    public static AccessSpecState FromTrace(JsonElement s)
    {
        // The people-only instance has none of these; the module can't show them yet (0024 D9).
        foreach (var later in new[] { "regions", "areas", "groups", "drivers" })
        {
            if (Itf.Map(s.GetProperty(later)).Any())
            {
                throw new InvalidOperationException($"The trace has {later}, which the module and this comparison don't know yet.");
            }
        }

        if (Itf.Int(s.GetProperty("nextToken")) != 0)
        {
            throw new InvalidOperationException("The trace issued a driver link, which the module doesn't know yet.");
        }

        var slugs = Itf.Map(s.GetProperty("slugs")).ToDictionary(kv => Itf.Str(kv.Key), kv => Itf.Str(kv.Value));
        var phases = Itf.Map(s.GetProperty("phases")).ToDictionary(kv => Itf.Str(kv.Key), kv => Itf.Tag(kv.Value));
        var assignments = Itf.Set(s.GetProperty("assignments")).Select(a => (
            User: Itf.Str(a.GetProperty("user")),
            Role: Itf.Tag(a.GetProperty("role")),
            FoodDrive: ScopeFoodDrive(a.GetProperty("scope")))).ToList();

        return new AccessSpecState(
            [.. Itf.Map(s.GetProperty("foodDrives")).Where(kv => Itf.Tag(kv.Value) == "Live")
                .Select(kv => Itf.Str(kv.Key)).Select(id => $"{id} {slugs[id]} {phases[id]}")],
            [.. assignments.Select(a => a.FoodDrive is null ? $"{a.User} {a.Role}" : $"{a.User} {a.Role} {a.FoodDrive}")],
            [.. Itf.Set(s.GetProperty("inactiveStaff")).Select(Itf.Tuple).Select(t => $"{Itf.Str(t[0])} {Itf.Str(t[1])}")],
            [.. assignments.GroupBy(a => a.User).Select(g =>
                $"{g.Key} {g.Select(a => a.FoodDrive).Distinct().SingleOrDefault(o => o is not null) ?? "-"}")]);
    }

    /// <summary>The food drive a scope names; null for the platform.</summary>
    public static string? ScopeFoodDrive(JsonElement scope) => Itf.Tag(scope) switch
    {
        "Platform" => null,
        "FoodDriveScope" => Itf.Str(Itf.Value(scope)),
        var other => throw new InvalidOperationException($"The module doesn't know scope {other} yet (0024 D9)."),
    };

    private IEnumerable<(string Field, string Value)> Fields()
    {
        yield return ("food drives", Sorted(FoodDrives));
        yield return ("assignments", Sorted(Assignments));
        yield return ("inactive staff", Sorted(InactiveStaff));
        yield return ("users", Sorted(Users));

        static string Sorted(IEnumerable<string> values) => string.Join("; ", values.Order(StringComparer.Ordinal));
    }

    /// <summary>The fields where <paramref name="actual"/> differs from this (the expected state).</summary>
    public IEnumerable<string> Differences(AccessSpecState actual) =>
        Fields().Zip(actual.Fields())
            .Where(p => p.First.Value != p.Second.Value)
            .Select(p => $"  {p.First.Field}:\n    spec: {p.First.Value}\n    app:  {p.Second.Value}");
}
