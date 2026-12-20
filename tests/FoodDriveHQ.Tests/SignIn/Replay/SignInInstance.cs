using System.Globalization;
using System.Text.RegularExpressions;
using FoodDriveHQ.Tests.Conformance;

namespace FoodDriveHQ.Tests.SignIn.Replay;

/// <summary>
/// The constants of the spec's small instance (<c>signin_small</c> in spec/signin.qnt), read
/// from the spec itself so the app's settings can't drift from the traces' rules.
/// </summary>
internal sealed partial record SignInInstance(
    string[] Emails, string[] InvitedAtStart, int CodeTtl, int MaxTries, int MaxRequests, int RequestWindow, int SessionIdle)
{
    public static SignInInstance Load()
    {
        var spec = File.ReadAllText(Path.Combine(QuintTraces.RepoRoot, "spec", "signin.qnt"));
        var instance = spec[spec.IndexOf("module signin_small", StringComparison.Ordinal)..];

        int Number(string name) => int.Parse(
            Regex.Match(instance, $@"\b{name}\s*=\s*(\d+)").Groups[1].Value, CultureInfo.InvariantCulture);
        string[] Strings(string name) => [.. StringPattern().Matches(
            Regex.Match(instance, $@"\b{name}\s*=\s*Set\(([^)]*)\)").Groups[1].Value).Select(m => m.Groups[1].Value)];

        return new SignInInstance(
            Strings("EMAILS"), Strings("INVITED_AT_START"), Number("CODE_TTL"), Number("MAX_TRIES"),
            Number("MAX_REQUESTS"), Number("REQUEST_WINDOW"), Number("SESSION_IDLE"));
    }

    /// <summary>The app's settings for this instance (time in the spec is minutes).</summary>
    public Dictionary<string, string?> Settings() => new()
    {
        ["SignIn:CodeLifetime"] = Minutes(CodeTtl),
        ["SignIn:MaxWrongTries"] = MaxTries.ToString(CultureInfo.InvariantCulture),
        ["SignIn:MaxCodeRequestsPerEmail"] = MaxRequests.ToString(CultureInfo.InvariantCulture),
        ["SignIn:CodeRequestWindow"] = Minutes(RequestWindow),
        ["SignIn:SessionIdleTimeout"] = Minutes(SessionIdle),
    };

    private static string Minutes(int minutes) => TimeSpan.FromMinutes(minutes).ToString("c", CultureInfo.InvariantCulture);

    [GeneratedRegex("\"([^\"]*)\"")]
    private static partial Regex StringPattern();
}
