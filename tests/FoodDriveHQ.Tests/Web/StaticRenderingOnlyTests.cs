using System.Net;
using System.Text.RegularExpressions;

namespace FoodDriveHQ.Tests.Web;

/// <summary>
/// 0022 D2: pages are rendered on the server only. No interactive render mode (Blazor Server,
/// Blazor WebAssembly), and no Blazor script, ever; changing that needs a new decision.
/// </summary>
public sealed partial class StaticRenderingOnlyTests(RunningApp running)
{
    [Theory]
    [InlineData("/_framework/blazor.web.js")]
    [InlineData("/_framework/blazor.server.js")]
    [InlineData("/_framework/blazor.webassembly.js")]
    [InlineData("/_blazor")]
    [InlineData("/_blazor/negotiate")]
    public async Task TheAppServesNoBlazorScriptOrCircuit(string path)
    {
        using var http = running.CreateClient();

        using var response = await http.GetAsync(new Uri(path, UriKind.Relative), TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
    }

    [Fact]
    public void NoSourceFileTurnsOnAnInteractiveRenderModeOrEventHandlers()
    {
        var src = Path.Combine(RepositoryRoot(), "src");
        var found = Directory.EnumerateFiles(src, "*.*", SearchOption.AllDirectories)
            .Where(f => f.EndsWith(".razor", StringComparison.Ordinal) || f.EndsWith(".cs", StringComparison.Ordinal))
            .Where(f => !f.Contains($"{Path.DirectorySeparatorChar}obj{Path.DirectorySeparatorChar}", StringComparison.Ordinal)
                && !f.Contains($"{Path.DirectorySeparatorChar}bin{Path.DirectorySeparatorChar}", StringComparison.Ordinal))
            .SelectMany(f => File.ReadLines(f).Select((line, i) => (File: f, Line: i + 1, Text: line)))
            // Comments may name them (Program.cs says never to add them).
            .Where(l => !l.Text.TrimStart().StartsWith("//", StringComparison.Ordinal))
            .Where(l => ForbiddenPattern().IsMatch(l.Text))
            .Select(l => $"{Path.GetRelativePath(src, l.File)}:{l.Line}: {l.Text.Trim()}")
            .ToList();

        Assert.True(found.Count == 0, "Interactive rendering found (0022 D2):\n" + string.Join("\n", found));
    }

    private static string RepositoryRoot()
    {
        var directory = new DirectoryInfo(AppContext.BaseDirectory);
        while (directory is not null && !File.Exists(Path.Combine(directory.FullName, "FoodDriveHQ.slnx")))
        {
            directory = directory.Parent;
        }

        return directory?.FullName ?? throw new InvalidOperationException("FoodDriveHQ.slnx not found above the test's folder.");
    }

    // Render modes, their registrations, and component event handlers (@onclick and the like),
    // which do nothing without an interactive mode.
    [GeneratedRegex(@"@rendermode|AddInteractive\w*Components|AddInteractive\w*RenderMode|Interactive(Server|WebAssembly|Auto)\b|blazor\.web\.js|@on[a-z]+\s*=")]
    private static partial Regex ForbiddenPattern();
}
