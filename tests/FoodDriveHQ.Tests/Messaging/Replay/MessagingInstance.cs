using System.Globalization;
using System.Text.RegularExpressions;
using FoodDriveHQ.Tests.Conformance;

namespace FoodDriveHQ.Tests.Messaging.Replay;

/// <summary>
/// The constants of the spec's small instance (<c>messaging_small</c> in spec/messaging.qnt), read
/// from the spec itself so the app's settings can't drift from the traces' rules.
/// </summary>
internal sealed partial record MessagingInstance(long[] Messages, string[] Workers, int MaxAttempts, int LastDay)
{
    public static MessagingInstance Load()
    {
        var spec = File.ReadAllText(Path.Combine(QuintTraces.RepoRoot, "spec", "messaging.qnt"));
        var instance = spec[spec.IndexOf("module messaging_small", StringComparison.Ordinal)..];

        int Number(string name) => int.Parse(
            Regex.Match(instance, $@"\b{name}\s*=\s*(\d+)").Groups[1].Value, CultureInfo.InvariantCulture);
        string SetOf(string name) => Regex.Match(instance, $@"\b{name}\s*=\s*Set\(([^)]*)\)").Groups[1].Value;

        return new MessagingInstance(
            [.. SetOf("MESSAGES").Split(',').Select(n => long.Parse(n.Trim(), CultureInfo.InvariantCulture))],
            [.. StringPattern().Matches(SetOf("WORKERS")).Select(m => m.Groups[1].Value)],
            Number("MAX_ATTEMPTS"), Number("LAST_DAY"));
    }

    /// <summary>
    /// The app's settings for this instance. The spec counts time in days, only for expiry, and
    /// lets a lease be lost at any step; so the lease outlasts the whole trace (the driver takes
    /// leases back when the spec does), the provider call's timeout is far shorter than a day,
    /// and retries wait for nothing.
    /// </summary>
    public Dictionary<string, string?> Settings() => new()
    {
        ["Messaging:MaxAttempts"] = MaxAttempts.ToString(CultureInfo.InvariantCulture),
        ["Messaging:LeaseDuration"] = TimeSpan.FromDays(LastDay + 2).ToString("c", CultureInfo.InvariantCulture),
        ["Messaging:SendTimeout"] = "00:00:01",
        ["Messaging:RetryDelay"] = "00:00:00",
    };

    [GeneratedRegex("\"([^\"]*)\"")]
    private static partial Regex StringPattern();
}
