using System.Text.Json;
using FoodDriveHQ.FoodDrives;
using FoodDriveHQ.FoodDrives.Operations;
using FoodDriveHQ.Tests.Conformance;

namespace FoodDriveHQ.Tests.FoodDrives.Replay;

/// <summary>
/// The driver (0013 D1, D9): carries out one trace step on the real module and returns the app's
/// answer written like the spec's <c>lastResult</c>. A signed-in person's request is the spec's
/// <c>lastOp</c> (its actor and operation); the other steps are told apart by <c>lastAction</c>.
///
/// <list type="table">
/// <listheader><term>Spec step</term><description>What the driver does</description></listheader>
/// <item><term><c>init</c></term><description>Empties the tables, then <see cref="AddFirstPlatformAdmins"/> with the trace's platform admins, as at the app's first start (0024 D6).</description></item>
/// <item><term><c>CreateFoodDrive((o, g))</c></term><description><see cref="CreateFoodDrive"/> with slug g, named o.</description></item>
/// <item><term><c>Assign(x)</c>, <c>Unassign(x)</c></term><description><see cref="Assign"/>, <see cref="Unassign"/>: the platform admin method for that role, otherwise the one for a role on x's food drive.</description></item>
/// <item><term><c>RemoveUser((u, o))</c></term><description><see cref="RemoveUser"/>.</description></item>
/// <item><term><c>SetStaffActive((u, o, b))</c></term><description><see cref="SetStaffActive"/>.</description></item>
/// <item><term><c>StartEvent(o)</c>, <c>EnterOffSeason(o)</c></term><description><see cref="StartEvent"/>, <see cref="EnterOffSeason"/>.</description></item>
/// <item><term><c>ViewStats(FoodDriveScope(o))</c>, <c>UseCallCentre(o)</c></term><description><see cref="ViewStats"/>, <see cref="UseCallCentre"/>.</description></item>
/// <item><term><c>ViewFoodDrives</c>, <c>ViewPeople(FoodDriveScope(o))</c></term><description><see cref="ViewFoodDrives"/>, <see cref="ViewPeople"/>. The spec says only who may; when the app shows the list, the driver also compares it with the spec's state: every food drive with its slug, or everyone with a role in o, which roles, and which staff are switched off (0025).</description></item>
/// <item><term><c>signIn(u)</c></term><description><see cref="CheckInvited"/>.</description></item>
/// <item><term><c>offSeasonByDate(o)</c></term><description><see cref="EnterOffSeason.HandleByDateAsync"/>. The trace doesn't record o; it is the food drive whose phase changed.</description></item>
/// <item><term><c>openLink(t)</c>, <c>driverConfirms(t)</c></term><description><b>Not sent to the app:</b> the module has no driver links yet. With no drivers the spec refuses every token, and the driver fails if it ever doesn't.</description></item>
/// </list>
/// A food drive is named by its slug. One that doesn't exist yet has none, so the request
/// carries a slug nobody uses. Emails are sent with a capital letter, so a missing normalization
/// shows as a difference. Any other step fails the replay (0013 D3).
/// </summary>
internal sealed class AccessDriver(FoodDrivesTestServices app)
{
    public async Task<string> StepAsync(JsonElement? previous, JsonElement state, CancellationToken cancellationToken)
    {
        var action = Itf.Str(Itf.Var(state, "lastAction"));
        switch (action)
        {
            case "init":
                await app.ResetAsync(
                    Itf.Set(Itf.Var(state, "s").GetProperty("assignments"))
                        .Select(a => Typed(Itf.Str(a.GetProperty("user")))),
                    cancellationToken);
                return "Ok";

            case "signIn":
            {
                var email = Typed(Itf.Str(Itf.Value(Itf.Var(state, "lastCaller"))));
                return Result(await app.RunAsync((CheckInvited op) => op.HandleAsync(email, cancellationToken)));
            }

            case "offSeasonByDate":
            {
                var before = Phases(previous!.Value);
                var ended = Phases(state).Single(kv => kv.Value != before[kv.Key]).Key;
                return await OffSeasonByDateAsync(ended, cancellationToken) ? "Ok" : "Not applied";
            }

            case "openLink" or "driverConfirms":
                return "Refused(LinkInvalid)";

            default:
            {
                var record = Itf.Value(Itf.Var(state, "lastOp"));
                var actor = Typed(Itf.Str(record.GetProperty("actor")));
                var op = record.GetProperty("op");
                var slugs = SlugsBefore(previous!.Value);
                return Itf.Tag(op) switch
                {
                    "ViewFoodDrives" => await ViewFoodDrivesAsync(actor, AccessSpecState.FromTrace(Itf.Var(state, "s")), cancellationToken),
                    "ViewPeople" => await ViewPeopleAsync(
                        actor, AccessSpecState.ScopeFoodDrive(Itf.Value(op)) ?? throw new InvalidOperationException("The spec never asks for the platform's people (0025)."),
                        slugs, AccessSpecState.FromTrace(Itf.Var(state, "s")), cancellationToken),
                    _ => Result(await RequestAsync(actor, op, slugs, cancellationToken)),
                };
            }
        }
    }

    /// <summary>
    /// The one step the spec guards, Off-season by date, tried wherever its guard forbids it: a
    /// trace takes only allowed steps, so it can't show that the app refuses the others.
    /// Returns the food drives where the app went ahead all the same.
    /// </summary>
    public async Task<List<string>> ProbeAsync(JsonElement state, CancellationToken cancellationToken)
    {
        var live = SlugsBefore(state);
        var wrong = new List<string>();
        foreach (var (foodDrive, phase) in Phases(state))
        {
            if (phase == "OffSeason" && live.ContainsKey(foodDrive) && await OffSeasonByDateAsync(foodDrive, cancellationToken))
            {
                wrong.Add(foodDrive);
            }
        }

        return wrong;
    }

    /// <summary>The spec's <c>lastResult</c> in the same words: <c>Ok</c> or <c>Refused(Reason)</c>.</summary>
    public static string ResultOf(JsonElement lastResult) =>
        Itf.Tag(lastResult) == "Ok" ? "Ok" : $"Refused({Itf.Tag(Itf.Value(lastResult))})";

    private async Task<string> ViewFoodDrivesAsync(string actor, AccessSpecState spec, CancellationToken cancellationToken)
    {
        var outcome = await app.RunAsync((ViewFoodDrives o) => o.HandleAsync(actor, cancellationToken));
        return outcome.IsOk
            // The spec's "fd1 north InEvent", without the phase, which the list doesn't show.
            ? Shown(spec.FoodDrives.Select(d => d[..d.LastIndexOf(' ')]), outcome.Value!.Select(d => $"{d.Name} {d.Slug}"))
            : $"Refused({outcome.Refusal})";
    }

    private async Task<string> ViewPeopleAsync(
        string actor, string foodDrive, Dictionary<string, string> slugs, AccessSpecState spec, CancellationToken cancellationToken)
    {
        var slug = Parse(slugs.GetValueOrDefault(foodDrive, "no-such-food-drive"));
        var outcome = await app.RunAsync((ViewPeople o) => o.HandleAsync(actor, slug, cancellationToken));
        if (!outcome.IsOk)
        {
            return $"Refused({outcome.Refusal})";
        }

        var expected = spec.Assignments.Where(a => a.EndsWith(" " + foodDrive, StringComparison.Ordinal))
            .Concat(spec.InactiveStaff.Where(i => i.EndsWith(" " + foodDrive, StringComparison.Ordinal)).Select(i => i + " switched off"));
        var shown = outcome.Value!.People.SelectMany(p => p.Roles.SelectMany(r =>
        {
            var person = p.Email.Replace(AccessAbstraction.Domain, "", StringComparison.Ordinal);
            string[] role = [$"{person} {r.Role} {foodDrive}"];
            return r.StaffActive == false ? [.. role, $"{person} {foodDrive} switched off"] : role;
        }));
        return Shown(expected, shown);
    }

    private static string Shown(IEnumerable<string> expected, IEnumerable<string> shown)
    {
        var (wanted, got) = (Sorted(expected), Sorted(shown));
        return wanted == got ? "Ok" : $"Ok, but showed [{got}] and not [{wanted}]";

        static string Sorted(IEnumerable<string> values) => string.Join("; ", values.Order(StringComparer.Ordinal));
    }

    private Task<Outcome> RequestAsync(
        string actor, JsonElement op, Dictionary<string, string> slugs, CancellationToken cancellationToken)
    {
        var value = Itf.Value(op);
        switch (Itf.Tag(op))
        {
            case "CreateFoodDrive":
            {
                var args = Itf.Tuple(value);
                return app.RunAsync((CreateFoodDrive o) =>
                    o.HandleAsync(actor, Itf.Str(args[0]), Parse(Itf.Str(args[1])), cancellationToken));
            }

            case "Assign":
            {
                var (person, role, foodDrive) = Assignment();
                return app.RunAsync((Assign o) => foodDrive is null
                    ? o.HandlePlatformAdminAsync(actor, person, cancellationToken)
                    : o.HandleAsync(actor, foodDrive, person, Enum.Parse<FoodDriveRole>(role), cancellationToken));
            }

            case "Unassign":
            {
                var (person, role, foodDrive) = Assignment();
                return app.RunAsync((Unassign o) => foodDrive is null
                    ? o.HandlePlatformAdminAsync(actor, person, cancellationToken)
                    : o.HandleAsync(actor, foodDrive, person, Enum.Parse<FoodDriveRole>(role), cancellationToken));
            }

            case "RemoveUser":
            {
                var args = Itf.Tuple(value);
                return app.RunAsync((RemoveUser o) =>
                    o.HandleAsync(actor, SlugOf(args[1]), Typed(Itf.Str(args[0])), cancellationToken));
            }

            case "SetStaffActive":
            {
                var args = Itf.Tuple(value);
                return app.RunAsync((SetStaffActive o) =>
                    o.HandleAsync(actor, SlugOf(args[1]), Typed(Itf.Str(args[0])), Itf.Bool(args[2]), cancellationToken));
            }

            case "StartEvent":
                return app.RunAsync((StartEvent o) => o.HandleAsync(actor, SlugOf(value), cancellationToken));

            case "EnterOffSeason":
                return app.RunAsync((EnterOffSeason o) => o.HandleAsync(actor, SlugOf(value), cancellationToken));

            case "ViewStats":
            {
                var foodDrive = AccessSpecState.ScopeFoodDrive(value)
                    ?? throw new InvalidOperationException("The spec never asks for the platform's stats (0014).");
                return app.RunAsync((ViewStats o) => o.HandleAsync(actor, Slug(foodDrive), cancellationToken));
            }

            case "UseCallCentre":
                return app.RunAsync((UseCallCentre o) => o.HandleAsync(actor, SlugOf(value), cancellationToken));

            default:
                throw new InvalidOperationException($"No driver mapping for spec operation {Itf.Tag(op)} (0013 D3).");
        }

        (string Person, string Role, Slug? FoodDrive) Assignment() => (
            Typed(Itf.Str(value.GetProperty("user"))),
            Itf.Tag(value.GetProperty("role")),
            AccessSpecState.ScopeFoodDrive(value.GetProperty("scope")) is { } id ? Slug(id) : null);

        Slug SlugOf(JsonElement foodDrive) => Slug(Itf.Str(foodDrive));

        Slug Slug(string foodDrive) => Parse(slugs.GetValueOrDefault(foodDrive, "no-such-food-drive"));
    }

    private async Task<bool> OffSeasonByDateAsync(string foodDrive, CancellationToken cancellationToken)
    {
        await using var command = app.DataSource.CreateCommand("SELECT id FROM fooddrives.food_drives WHERE name = $1");
        command.Parameters.Add(new Npgsql.NpgsqlParameter { Value = foodDrive });
        var id = (long?)await command.ExecuteScalarAsync(cancellationToken)
            ?? throw new InvalidOperationException($"The app has no food drive {foodDrive}.");
        return await app.RunAsync((EnterOffSeason op) => op.HandleByDateAsync(id, cancellationToken));
    }

    private static Dictionary<string, string> Phases(JsonElement state) =>
        Itf.Map(Itf.Var(state, "s").GetProperty("phases")).ToDictionary(kv => Itf.Str(kv.Key), kv => Itf.Tag(kv.Value));

    // The slugs of the food drives that exist in a state; the spec gives the others none ("").
    private static Dictionary<string, string> SlugsBefore(JsonElement state) =>
        Itf.Map(Itf.Var(state, "s").GetProperty("slugs"))
            .Where(kv => Itf.Str(kv.Value).Length > 0)
            .ToDictionary(kv => Itf.Str(kv.Key), kv => Itf.Str(kv.Value));

    private static Slug Parse(string text) =>
        FoodDriveHQ.FoodDrives.Slug.TryParse(text, out var slug) ? slug : throw new InvalidOperationException($"'{text}' isn't a slug.");

    private static string Typed(string specUser) =>
        char.ToUpperInvariant(specUser[0]) + specUser[1..] + AccessAbstraction.Domain;

    private static string Result(Outcome outcome) => outcome.IsOk ? "Ok" : $"Refused({outcome.Refusal})";
}
