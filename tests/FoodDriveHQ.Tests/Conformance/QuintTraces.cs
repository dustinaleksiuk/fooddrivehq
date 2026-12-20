using System.Diagnostics;
using System.Globalization;
using System.Text.Json;

namespace FoodDriveHQ.Tests.Conformance;

/// <summary>One trace from <c>quint run</c>: its number within the run and its states.</summary>
internal sealed record QuintTrace(int Number, JsonElement[] States);

/// <summary>
/// Generates traces with <c>quint run --out-itf</c> (0013 D1). Quint must be on the PATH
/// (or named by the <c>QUINT</c> environment variable); CI installs the pinned version.
/// A missing Quint fails the test rather than skipping it, so drift can't pass unnoticed (0013 D3).
/// </summary>
internal static class QuintTraces
{
    public static string RepoRoot { get; } = FindRepoRoot();

    public static string Command(string spec, string main, int traces, int steps, long seed, bool mbt = false) =>
        $"quint run spec/{spec} --main={main} --max-samples={traces} --n-traces={traces} " +
        $"--max-steps={steps} --seed={seed}{(mbt ? " --mbt" : "")} --out-itf=trace{{seq}}.itf.json";

    /// <param name="mbt">Adds <c>--mbt</c>: each state also records the action taken
    /// (<c>mbt::actionTaken</c>) and its <c>nondet</c> choices (<c>mbt::nondetPicks</c>), for a
    /// spec that doesn't record its own calls (0013 D1).</param>
    public static async Task<List<QuintTrace>> GenerateAsync(
        string spec, string main, int traces, int steps, long seed, CancellationToken cancellationToken, bool mbt = false)
    {
        var dir = Directory.CreateTempSubdirectory("quint-traces-");
        try
        {
            var start = new ProcessStartInfo(Environment.GetEnvironmentVariable("QUINT") ?? "quint")
            {
                WorkingDirectory = Path.Combine(RepoRoot, "spec"),
                RedirectStandardOutput = true,
                RedirectStandardError = true,
            };
            foreach (var arg in new[]
            {
                "run", spec, $"--main={main}",
                $"--max-samples={traces}", $"--n-traces={traces}", $"--max-steps={steps}",
                $"--seed={seed.ToString(CultureInfo.InvariantCulture)}",
                $"--out-itf={Path.Combine(dir.FullName, "trace{seq}.itf.json")}",
            })
            {
                start.ArgumentList.Add(arg);
            }

            if (mbt)
            {
                start.ArgumentList.Add("--mbt");
            }

            Process process;
            try
            {
                process = Process.Start(start)!;
            }
            catch (System.ComponentModel.Win32Exception e)
            {
                throw new InvalidOperationException(
                    "Quint isn't installed or isn't on the PATH (npm install --global @informalsystems/quint@0.35.0).", e);
            }

            using (process)
            {
                var stdout = process.StandardOutput.ReadToEndAsync(cancellationToken);
                var stderr = process.StandardError.ReadToEndAsync(cancellationToken);
                await process.WaitForExitAsync(cancellationToken);
                if (process.ExitCode != 0)
                {
                    throw new InvalidOperationException(
                        $"quint run failed ({process.ExitCode}):\n{await stdout}\n{await stderr}");
                }
            }

            var result = new List<QuintTrace>();
            for (var n = 0; n < traces; n++)
            {
                var file = Path.Combine(dir.FullName, $"trace{n}.itf.json");
                await using var stream = File.OpenRead(file);
                using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: cancellationToken);
                result.Add(new QuintTrace(n, [.. doc.RootElement.GetProperty("states").EnumerateArray().Select(s => s.Clone())]));
            }

            return result;
        }
        finally
        {
            dir.Delete(recursive: true);
        }
    }

    private static string FindRepoRoot()
    {
        for (var dir = new DirectoryInfo(AppContext.BaseDirectory); dir is not null; dir = dir.Parent)
        {
            if (File.Exists(Path.Combine(dir.FullName, "FoodDriveHQ.slnx")))
            {
                return dir.FullName;
            }
        }

        throw new InvalidOperationException("Can't find the repository root (FoodDriveHQ.slnx).");
    }
}
