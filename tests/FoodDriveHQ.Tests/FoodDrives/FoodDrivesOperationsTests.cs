using FoodDriveHQ.FoodDrives;
using FoodDriveHQ.FoodDrives.Data;
using FoodDriveHQ.FoodDrives.Operations;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.Tests.FoodDrives;

/// <summary>What the trace replay can't show: requests at the same moment, what one request
/// leaves for the next, and rows the spec has no word for.</summary>
public sealed class FoodDrivesOperationsTests(RunningApp running) : IAsyncLifetime
{
    private const string Pat = "pat@example.org";
    private const string Pam = "pam@example.org";
    private const string Olive = "olive@example.org";
    private const string Ann = "ann@example.org";
    private const int Rounds = 20;

    private static readonly Slug North = ParseSlug("north");
    private static readonly Slug South = ParseSlug("south");

    private FoodDrivesTestServices app = null!;

    private static CancellationToken Cancel => TestContext.Current.CancellationToken;

    public async ValueTask InitializeAsync()
    {
        app = await FoodDrivesTestServices.CreateAsync(running, "fooddrives_operations_" + Guid.NewGuid().ToString("N"), Cancel);
        await StartAsync();
    }

    public ValueTask DisposeAsync() => app.DisposeAsync();

    [Fact]
    public async Task AnUnknownSlugAndAFoodDriveWithoutARoleGetTheSameAnswer()
    {
        await AssignAsync(Pat, North, Olive, FoodDriveRole.FoodDriveAdmin);

        foreach (var slug in new[] { South, ParseSlug("nowhere") })
        {
            Assert.Equal(RefusalReason.Forbidden, (await app.RunAsync((ViewStats o) => o.HandleAsync(Olive, slug, Cancel))).Refusal);
            Assert.Equal(RefusalReason.Forbidden, (await AssignAsync(Olive, slug, Ann, FoodDriveRole.Staff)).Refusal);
        }
    }

    [Fact]
    public async Task SomeoneInNoFoodDriveWhoIsNoPlatformAdminHasNoAccess()
    {
        // 0024 D2: an empty food drive never makes a platform admin. No operation leaves such a row.
        await ExecuteAsync("INSERT INTO fooddrives.users (email) VALUES ('ann@example.org')");

        Assert.Equal(RefusalReason.NotInvited, (await app.RunAsync((CheckInvited o) => o.HandleAsync(Ann, Cancel))).Refusal);
        Assert.Equal(RefusalReason.Forbidden, (await app.RunAsync((CreateFoodDrive o) => o.HandleAsync(Ann, "West", ParseSlug("west"), Cancel))).Refusal);
        Assert.Equal(RefusalReason.Forbidden, (await app.RunAsync((ViewStats o) => o.HandleAsync(Ann, North, Cancel))).Refusal);
        Assert.Equal(RefusalReason.Forbidden, (await app.RunAsync((ViewStats o) => o.HandleAsync(Ann, ParseSlug("nowhere"), Cancel))).Refusal);
    }

    [Fact]
    public async Task ARequestLeavesNoFoodDriveSetOnItsConnection()
    {
        await AssignAsync(Pat, North, Olive, FoodDriveRole.FoodDriveAdmin);

        await using var scope = app.Services.CreateAsyncScope();
        var db = scope.ServiceProvider.GetRequiredService<FoodDrivesDbContext>();
        await db.Database.OpenConnectionAsync(Cancel);
        // A request that commits: rolling back would undo the setting whatever its kind.
        Assert.True((await scope.ServiceProvider.GetRequiredService<StartEvent>().HandleAsync(Olive, North, Cancel)).IsOk);

        // Same connection, still open: row-level security hides everything again.
        Assert.Equal(0, await db.Assignments.CountAsync(Cancel));
    }

    [Fact]
    public async Task StaffSwitchedOffStayOffUntilSwitchedOnAgain()
    {
        // Random traces rarely get here: someone whose only role is staff, switched off.
        await AssignAsync(Pat, North, Ann, FoodDriveRole.Staff);
        Assert.True((await UseCallCentreAsync()).IsOk);

        await SwitchAsync(false);
        Assert.Equal(RefusalReason.Forbidden, (await UseCallCentreAsync()).Refusal);

        // Giving the role they already have is a repeat: it changes nothing.
        Assert.True((await AssignAsync(Pat, North, Ann, FoodDriveRole.Staff)).IsOk);
        Assert.Equal(RefusalReason.Forbidden, (await UseCallCentreAsync()).Refusal);

        await SwitchAsync(true);
        Assert.True((await UseCallCentreAsync()).IsOk);

        Task<Outcome> UseCallCentreAsync() => app.RunAsync((UseCallCentre o) => o.HandleAsync(Ann, North, Cancel));
        async Task SwitchAsync(bool active) =>
            Assert.True((await app.RunAsync((SetStaffActive o) => o.HandleAsync(Pat, North, Ann, active, Cancel))).IsOk);
    }

    [Fact]
    public async Task ARefusedInviteLeavesNoPersonBehind()
    {
        await AssignAsync(Pat, North, Ann, FoodDriveRole.Staff);

        Assert.Equal(RefusalReason.OtherFoodDrive, (await AssignAsync(Pat, South, Ann, FoodDriveRole.Staff)).Refusal);
        Assert.Equal(RefusalReason.Forbidden, (await AssignAsync(Ann, North, Olive, FoodDriveRole.Staff)).Refusal);

        Assert.Equal(2, await CountAsync("SELECT count(*) FROM fooddrives.users"));
    }

    [Fact]
    public async Task TwoAdminsRemovingThemselvesAtOnceLeaveOne()
    {
        for (var round = 0; round < Rounds; round++)
        {
            await StartAsync();
            foreach (var person in new[] { Olive, Ann })
            {
                await AssignAsync(Pat, North, person, FoodDriveRole.FoodDriveAdmin);
                await AssignAsync(Pat, North, person, FoodDriveRole.Staff);
            }

            var outcomes = await Task.WhenAll(
                app.RunAsync((Unassign o) => o.HandleAsync(Olive, North, Olive, FoodDriveRole.FoodDriveAdmin, Cancel)),
                app.RunAsync((RemoveUser o) => o.HandleAsync(Ann, North, Ann, Cancel)));

            Assert.Single(outcomes, o => o.IsOk);
            Assert.Single(outcomes, o => o.Refusal == RefusalReason.LastFoodDriveAdmin);
        }
    }

    [Fact]
    public async Task TwoPlatformAdminsRemovingEachOtherAtOnceLeaveOne()
    {
        for (var round = 0; round < Rounds; round++)
        {
            await StartAsync(Pat, Pam);

            var outcomes = await Task.WhenAll(
                app.RunAsync((Unassign o) => o.HandlePlatformAdminAsync(Pat, Pam, Cancel)),
                app.RunAsync((Unassign o) => o.HandlePlatformAdminAsync(Pam, Pat, Cancel)));

            // Whoever comes second is no longer a platform admin.
            Assert.Single(outcomes, o => o.IsOk);
            Assert.Single(outcomes, o => o.Refusal == RefusalReason.Forbidden);
            Assert.Equal(1, await CountAsync("SELECT count(*) FROM fooddrives.platform_admins"));
        }
    }

    [Fact]
    public async Task TwoFoodDrivesInvitingTheSameNewPersonAtOnceGetOneOfThem()
    {
        for (var round = 0; round < Rounds; round++)
        {
            await StartAsync();

            var outcomes = await Task.WhenAll(
                AssignAsync(Pat, North, Ann, FoodDriveRole.Staff),
                AssignAsync(Pat, South, Ann, FoodDriveRole.Staff));

            Assert.Single(outcomes, o => o.IsOk);
            Assert.Single(outcomes, o => o.Refusal == RefusalReason.OtherFoodDrive);
        }
    }

    [Fact]
    public async Task LosingBothKindsOfRoleAtOnceIsRefusedOrDeletesThePerson()
    {
        // Ann is a platform admin and staff. Whichever goes first, no one is left with no role.
        for (var round = 0; round < Rounds; round++)
        {
            await StartAsync(Pat, Ann);
            await AssignAsync(Pat, North, Ann, FoodDriveRole.Staff);

            await Task.WhenAll(
                app.RunAsync((Unassign o) => o.HandlePlatformAdminAsync(Pat, Ann, Cancel)),
                app.RunAsync((RemoveUser o) => o.HandleAsync(Pat, North, Ann, Cancel)));

            Assert.Equal(0, await CountAsync("SELECT count(*) FROM fooddrives.users WHERE email = 'ann@example.org'"));
        }
    }

    [Fact]
    public async Task TwoFoodDrivesCreatedAtOnceWithOneSlugGetOneOfThem()
    {
        var west = ParseSlug("west");

        var outcomes = await Task.WhenAll(Enumerable.Range(0, 5).Select(i =>
            app.RunAsync((CreateFoodDrive o) => o.HandleAsync(Pat, $"West {i}", west, Cancel))));

        Assert.Single(outcomes, o => o.IsOk);
        Assert.Equal(4, outcomes.Count(o => o.Refusal == RefusalReason.SlugTaken));
    }

    [Theory]
    [InlineData("calgary", true)]
    [InlineData("calgary-2027", true)]
    [InlineData("7", true)]
    [InlineData("", false)]
    [InlineData(null, false)]
    [InlineData("Calgary", false)]
    [InlineData("calgary north", false)]
    [InlineData("-calgary", false)]
    [InlineData("calgary-", false)]
    [InlineData("calgary--north", false)]
    [InlineData("calgary\n", false)]
    [InlineData("montréal", false)]
    [InlineData("a/b", false)]
    public void ASlugIsLowerCaseLettersDigitsAndSingleHyphens(string? text, bool valid) =>
        Assert.Equal(valid, Slug.TryParse(text, out _));

    [Fact]
    public void ASlugHasAtMostFiftyCharacters()
    {
        Assert.True(Slug.TryParse(new string('a', 50), out _));
        Assert.False(Slug.TryParse(new string('a', 51), out _));
    }

    // Food drives north and south, and only these platform admins.
    private async Task StartAsync(params string[] platformAdmins)
    {
        await app.ResetAsync(platformAdmins.Length == 0 ? [Pat] : platformAdmins, Cancel);
        Assert.True((await app.RunAsync((CreateFoodDrive o) => o.HandleAsync(Pat, "North", North, Cancel))).IsOk);
        Assert.True((await app.RunAsync((CreateFoodDrive o) => o.HandleAsync(Pat, "South", South, Cancel))).IsOk);
    }

    private Task<Outcome> AssignAsync(string actor, Slug foodDrive, string person, FoodDriveRole role) =>
        app.RunAsync((Assign o) => o.HandleAsync(actor, foodDrive, person, role, Cancel));

    private async Task ExecuteAsync(string sql)
    {
        await using var command = app.DataSource.CreateCommand(sql);
        await command.ExecuteNonQueryAsync(Cancel);
    }

    private async Task<long> CountAsync(string sql)
    {
        await using var command = app.DataSource.CreateCommand(sql);
        return (long)(await command.ExecuteScalarAsync(Cancel))!;
    }

    private static Slug ParseSlug(string text) => Slug.TryParse(text, out var slug) ? slug : throw new ArgumentException(text);
}
