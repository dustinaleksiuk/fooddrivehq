using System.Text;
using FoodDriveHQ.Tests.Conformance;

namespace FoodDriveHQ.Tests.SignIn.Replay;

/// <summary>
/// Replays traces of spec/signin.qnt against the real sign-in module and Postgres, comparing the
/// whole state after every step (0013 D1-D4). A fixed seed is replayed every run, so a failure
/// there reproduces; a new random seed adds fresh traces each run, and a failure names its seed.
/// </summary>
public sealed class SignInReplayTests(RunningApp running)
{
    private const string Spec = "signin.qnt";
    private const string Main = "signin_small";
    private const int Steps = 40;
    private const long FixedSeed = 20261219;

    // Every outcome each spec call can have. A run that never sees one of them fails (0013 D3).
    private static readonly string[] ExpectedOutcomes =
    [
        "RequestCode Ok", "RequestCode Refused(TooManyRequests)",
        "EnterCode Ok", "EnterCode Refused(CodeInvalid)", "EnterCode Refused(NotInvited)",
        "ProviderSignIn Ok", "ProviderSignIn Refused(EmailNotVerified)", "ProviderSignIn Refused(NotInvited)",
        "UseSession Ok", "UseSession Refused(SessionInvalid)",
        "SignOut Ok", "Tick Ok", "SetInvited Ok",
    ];

    [Fact]
    public Task FixedSeedTracesMatchTheSpec() => ReplayAsync(FixedSeed, traces: 100);

    [Fact]
    public Task NewRandomTracesMatchTheSpec() => ReplayAsync(Random.Shared.NextInt64(1, 1L << 40), traces: 100);

    private async Task ReplayAsync(long seed, int traces)
    {
        var cancellationToken = TestContext.Current.CancellationToken;
        var instance = SignInInstance.Load();
        var generated = await QuintTraces.GenerateAsync(Spec, Main, traces, Steps, seed, cancellationToken);

        // Each test gets its own database, so the two can run side by side.
        await using var app = await SignInTestServices.CreateAsync(
            running.ConnectionString, $"signin_replay_{(seed == FixedSeed ? "fixed" : "random")}", instance.Settings(), cancellationToken);
        var driver = new SignInDriver(app);
        var seen = new HashSet<string>();

        foreach (var trace in generated)
        {
            await app.ResetAsync(instance.InvitedAtStart.Select(SignInAbstraction.ToApp), cancellationToken);
            driver.Reset();

            for (var step = 0; step < trace.States.Length; step++)
            {
                var state = trace.States[step];
                var call = Itf.Var(state, "lastCall");
                var expectedResult = SignInDriver.ResultOf(Itf.Var(state, "lastResult"));

                var actualResult = await driver.StepAsync(call, cancellationToken);
                var expected = SignInSpecState.FromTrace(Itf.Var(state, "s"));
                var actual = await SignInAbstraction.ReadAsync(app, instance.Emails, cancellationToken);

                var differences = expected.Differences(actual).ToList();
                if (actualResult != expectedResult)
                {
                    differences.Insert(0, $"  result:\n    spec: {expectedResult}\n    app:  {actualResult}");
                }

                if (differences.Count > 0)
                {
                    Assert.Fail(Report(seed, traces, trace.Number, step, call.ToString(), differences));
                }

                seen.Add($"{Itf.Tag(call)} {actualResult}");
            }
        }

        var missing = ExpectedOutcomes.Where(o => !seen.Contains(o)).ToList();
        Assert.True(missing.Count == 0,
            $"Seed {seed}: these outcomes never occurred in {traces} traces: {string.Join(", ", missing)}. " +
            "Replay more traces, or check the spec still reaches them (0013 D3).");
    }

    private static string Report(long seed, int traces, int trace, int step, string call, List<string> differences)
    {
        var report = new StringBuilder();
        report.AppendLine(System.Globalization.CultureInfo.InvariantCulture, $"Trace {trace}, step {step}: the app differs from the spec after {call}");
        foreach (var difference in differences)
        {
            report.AppendLine(difference);
        }

        report.AppendLine("To regenerate the traces, in the repository root:");
        report.AppendLine("  " + QuintTraces.Command(Spec, Main, traces, Steps, seed));
        return report.ToString();
    }
}
