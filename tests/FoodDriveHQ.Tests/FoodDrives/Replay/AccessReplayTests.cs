using System.Globalization;
using System.Text;
using FoodDriveHQ.Tests.Conformance;

namespace FoodDriveHQ.Tests.FoodDrives.Replay;

/// <summary>
/// Replays traces of spec/access.qnt against the real FoodDrives module and Postgres, comparing
/// the whole state after every step (0013 D1-D4). The instance has people and roles but no
/// regions, areas or drivers, which the module doesn't have yet (0024 D9).
/// </summary>
public sealed class AccessReplayTests(RunningApp running)
{
    private const string Spec = "access.qnt";
    private const string Main = "access_people";
    private const int Steps = 40;
    private const int Traces = 100;

    // Reaches every refusal below. When the spec changes, its traces change and it may not: then try
    // seeds spread out over the whole range. Seeds next to each other give much the same traces.
    private const long FixedSeed = 473327552259;

    // Traces don't depend on each other, so they are shared out, each worker with a database of its own.
    private const int Workers = 4;

    // What every run must see (0013 D3).
    private static readonly string[] EveryStep =
    [
        "init Ok", "CreateFoodDrive Ok", "Assign Ok", "Unassign Ok", "RemoveUser Ok", "SetStaffActive Ok",
        "StartEvent Ok", "EnterOffSeason Ok", "offSeasonByDate Ok", "ViewStats Ok", "UseCallCentre Ok", "signIn Ok",
        "ViewFoodDrives Ok", "ViewPeople Ok",
    ];

    // Every way each can be refused. Some take many traces to reach, so only the fixed seed,
    // which reaches them all, must see them.
    private static readonly string[] EveryRefusal =
    [
        "CreateFoodDrive Refused(Forbidden)", "CreateFoodDrive Refused(SlugTaken)",
        "Assign Refused(Forbidden)", "Assign Refused(NotFound)", "Assign Refused(OtherFoodDrive)",
        "Unassign Refused(Forbidden)", "Unassign Refused(LastPlatformAdmin)", "Unassign Refused(LastFoodDriveAdmin)",
        "Unassign Refused(LastRole)",
        "RemoveUser Refused(Forbidden)", "RemoveUser Refused(NotFound)", "RemoveUser Refused(LastFoodDriveAdmin)",
        "SetStaffActive Refused(Forbidden)", "SetStaffActive Refused(NotFound)",
        "StartEvent Refused(Forbidden)", "StartEvent Refused(NotFound)", "StartEvent Refused(EventAlreadyStarted)",
        "EnterOffSeason Refused(Forbidden)", "EnterOffSeason Refused(NotFound)", "EnterOffSeason Refused(NoEventRunning)",
        "ViewStats Refused(Forbidden)", "ViewStats Refused(NotFound)",
        "UseCallCentre Refused(Forbidden)", "UseCallCentre Refused(NotFound)",
        "ViewFoodDrives Refused(Forbidden)", "ViewPeople Refused(Forbidden)", "ViewPeople Refused(NotFound)",
        "signIn Refused(NotInvited)",
    ];

    [Fact]
    public Task FixedSeedTracesMatchTheSpec() => ReplayAsync(FixedSeed, "fixed", [.. EveryStep, .. EveryRefusal]);

    [Fact]
    public Task NewRandomTracesMatchTheSpec() => ReplayAsync(Random.Shared.NextInt64(1, 1L << 40), "random", EveryStep);

    private async Task ReplayAsync(long seed, string database, string[] mustSee)
    {
        var cancellationToken = TestContext.Current.CancellationToken;
        var generated = await QuintTraces.GenerateAsync(Spec, Main, Traces, Steps, seed, cancellationToken);

        var seen = await Task.WhenAll(Enumerable.Range(0, Workers).Select(worker =>
            Task.Run(() => ReplayAsync(
                seed, $"{database}_{worker}", generated.Where(t => t.Number % Workers == worker), cancellationToken), cancellationToken)));

        var missing = mustSee.Except(seen.SelectMany(s => s)).ToList();
        Assert.True(missing.Count == 0,
            $"Seed {seed}: these outcomes never occurred in {Traces} traces: {string.Join(", ", missing)}. " +
            "Replay more traces, or check the spec still reaches them (0013 D3).");
    }

    /// <summary>Replays these traces one after another; returns each step and outcome it saw.</summary>
    private async Task<HashSet<string>> ReplayAsync(
        long seed, string database, IEnumerable<QuintTrace> traces, CancellationToken cancellationToken)
    {
        await using var app = await FoodDrivesTestServices.CreateAsync(running, $"fooddrives_replay_{database}", cancellationToken);
        var driver = new AccessDriver(app);
        var seen = new HashSet<string>();

        foreach (var trace in traces)
        {
            for (var step = 0; step < trace.States.Length; step++)
            {
                var state = trace.States[step];
                var expectedResult = AccessDriver.ResultOf(Itf.Var(state, "lastResult"));
                var actualResult = await driver.StepAsync(step == 0 ? null : trace.States[step - 1], state, cancellationToken);
                var wrongProbes = await driver.ProbeAsync(state, cancellationToken);

                var expected = AccessSpecState.FromTrace(Itf.Var(state, "s"));
                var actual = await AccessAbstraction.ReadAsync(app, cancellationToken);

                var differences = expected.Differences(actual).ToList();
                if (wrongProbes.Count > 0)
                {
                    differences.Insert(0, $"  Off-season by date went ahead with no event running: {string.Join(", ", wrongProbes)}");
                }

                if (actualResult != expectedResult)
                {
                    differences.Insert(0, $"  result:\n    spec: {expectedResult}\n    app:  {actualResult}");
                }

                if (differences.Count > 0)
                {
                    Assert.Fail(Report(seed, trace.Number, step, state, differences));
                }

                seen.Add($"{Itf.Str(Itf.Var(state, "lastAction"))} {actualResult}");
            }
        }

        return seen;
    }

    private static string Report(long seed, int trace, int step, System.Text.Json.JsonElement state, List<string> differences)
    {
        var report = new StringBuilder();
        report.AppendLine(CultureInfo.InvariantCulture,
            $"Trace {trace}, step {step}: the app differs from the spec after {Itf.Str(Itf.Var(state, "lastAction"))} {Itf.Var(state, "lastOp")} {Itf.Var(state, "lastCaller")}");
        foreach (var difference in differences)
        {
            report.AppendLine(difference);
        }

        report.AppendLine("To regenerate the traces, in the repository root:");
        report.AppendLine("  " + QuintTraces.Command(Spec, Main, Traces, Steps, seed));
        return report.ToString();
    }
}
