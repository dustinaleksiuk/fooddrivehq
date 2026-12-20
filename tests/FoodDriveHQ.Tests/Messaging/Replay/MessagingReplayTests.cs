using System.Globalization;
using System.Text;
using FoodDriveHQ.Tests.Conformance;

namespace FoodDriveHQ.Tests.Messaging.Replay;

/// <summary>
/// Replays traces of spec/messaging.qnt against the real messaging module and Postgres, with a
/// fake provider, comparing the whole state after every step (0013 D1-D4). After each step the
/// steps the spec doesn't allow are tried too, and must be refused
/// (<see cref="MessagingDriver.ProbeDisabledStepsAsync"/>). A fixed seed is replayed every run, so
/// a failure there reproduces; a new random seed adds fresh traces each run, and a failure names
/// its seed.
/// </summary>
public sealed class MessagingReplayTests(RunningApp running)
{
    private const string Spec = "messaging.qnt";
    private const string Main = "messaging_small";
    private const int Steps = 40;
    private const long FixedSeed = 20261220;

    // Everything each step can do. A run that never sees one of them fails (0013 D3).
    private static readonly string[] ExpectedOutcomes =
    [
        "request", "claim", "send Delivered", "send Transient", "send Permanent", "send LostAnswer",
        "record", "recordLostLease", "crashBeforeSend", "crashAfterSend", "expireLease", "markExpired", "tick",
    ];

    [Fact]
    public Task FixedSeedTracesMatchTheSpec() => ReplayAsync(FixedSeed, traces: 100);

    [Fact]
    public Task NewRandomTracesMatchTheSpec() => ReplayAsync(Random.Shared.NextInt64(1, 1L << 40), traces: 100);

    private async Task ReplayAsync(long seed, int traces)
    {
        var cancellationToken = TestContext.Current.CancellationToken;
        var instance = MessagingInstance.Load();
        var generated = await QuintTraces.GenerateAsync(Spec, Main, traces, Steps, seed, cancellationToken, mbt: true);

        // Each test gets its own database, so the two can run side by side.
        await using var app = await MessagingTestServices.CreateAsync(
            running.ConnectionString, $"messaging_replay_{(seed == FixedSeed ? "fixed" : "random")}", instance.Settings(), cancellationToken);
        var driver = new MessagingDriver(app, instance);
        var seen = new HashSet<string>();

        foreach (var trace in generated)
        {
            await app.ResetAsync(cancellationToken);
            driver.Reset();

            for (var step = 0; step < trace.States.Length; step++)
            {
                var state = trace.States[step];
                var action = Itf.Str(Itf.Var(state, "actionTaken"));
                var picks = Itf.Var(state, "nondetPicks");
                var expectedResult = MessagingDriver.Expected(Itf.Str(Itf.Var(state, "lastAction")), action, picks);

                var actualResult = await driver.StepAsync(action, picks, cancellationToken);
                var expected = MessagingSpecState.FromTrace(Itf.Var(state, "s"), Itf.Var(state, "g"));
                var actual = await MessagingAbstraction.ReadAsync(app, driver, instance, cancellationToken);

                var differences = expected.Differences(actual).ToList();
                if (differences.Count == 0 && actualResult == expectedResult)
                {
                    var acted = await driver.ProbeDisabledStepsAsync(expected, cancellationToken);
                    if (acted.Count > 0)
                    {
                        differences.Add($"  steps the spec doesn't allow here, which the app carried out: {string.Join(", ", acted)}");
                    }
                }

                if (actualResult != expectedResult)
                {
                    differences.Insert(0, $"  step:\n    spec: {expectedResult}\n    app:  {actualResult}");
                }

                if (differences.Count > 0)
                {
                    Assert.Fail(Report(seed, traces, trace.Number, step, $"{action} {picks}", differences));
                }

                seen.Add(actualResult);
            }
        }

        var missing = ExpectedOutcomes.Where(o => !seen.Contains(o)).ToList();
        Assert.True(missing.Count == 0,
            $"Seed {seed}: these steps never occurred in {traces} traces: {string.Join(", ", missing)}. " +
            "Replay more traces, or check the spec still reaches them (0013 D3).");
    }

    private static string Report(long seed, int traces, int trace, int step, string call, List<string> differences)
    {
        var report = new StringBuilder();
        report.AppendLine(CultureInfo.InvariantCulture, $"Trace {trace}, step {step}: the app differs from the spec after {call}");
        foreach (var difference in differences)
        {
            report.AppendLine(difference);
        }

        report.AppendLine("To regenerate the traces, in the repository root:");
        report.AppendLine("  " + QuintTraces.Command(Spec, Main, traces, Steps, seed, mbt: true));
        return report.ToString();
    }
}
