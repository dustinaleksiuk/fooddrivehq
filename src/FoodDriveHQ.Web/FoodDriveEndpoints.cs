using FoodDriveHQ.FoodDrives;
using FoodDriveHQ.FoodDrives.Operations;
using FoodDriveHQ.Web.Pages;
using Microsoft.AspNetCore.Mvc;

namespace FoodDriveHQ.Web;

/// <summary>The platform's food drives: see them all, create one (0017 D9, 0024 D4, 0025). Who may
/// is the module's rule; anyone else gets the page that says there is nothing here.</summary>
internal static class FoodDriveEndpoints
{
    public const int MaxNameLength = 100;

    internal const string NoName = "Give the food drive a name, of at most 100 characters.";
    internal const string NotASlug = "A web address has only lower-case letters, digits and single hyphens between them, and at most 50 characters.";
    internal const string NothingToSuggest = "We couldn't make a web address from that name. Type one.";
    internal const string SlugTaken = "Another food drive has that web address. Choose a different one.";

    public static IEndpointRouteBuilder MapFoodDrivePages(this IEndpointRouteBuilder app)
    {
        app.MapGet("/food-drives", ShowAsync);
        app.MapPost("/food-drives", CreateAsync);
        return app;
    }

    private static async Task<IResult> ShowAsync(
        HttpContext http, CurrentUser currentUser, ViewFoodDrives viewFoodDrives, CancellationToken cancellationToken)
    {
        return await currentUser.FindAsync(http).ConfigureAwait(false) is { } user
            ? await PageAsync(http, user.Email, viewFoodDrives, new Typed(null, null), StatusCodes.Status200OK, cancellationToken).ConfigureAwait(false)
            : Results.Redirect("/sign-in");
    }

    private static async Task<IResult> CreateAsync(
        HttpContext http, [FromForm] string? name, [FromForm] string? slug, CurrentUser currentUser, CreateFoodDrive createFoodDrive,
        ViewFoodDrives viewFoodDrives, CancellationToken cancellationToken)
    {
        if (await currentUser.FindAsync(http).ConfigureAwait(false) is not { } user)
        {
            return Results.Redirect("/sign-in");
        }

        name = name?.Trim() ?? "";
        slug = slug?.Trim() ?? "";
        if (name.Length is 0 or > MaxNameLength)
        {
            return await AgainAsync(new Typed(name, slug, NoName, NameInvalid: true), StatusCodes.Status400BadRequest).ConfigureAwait(false);
        }

        if (slug.Length == 0)
        {
            // Nothing is created before the person has seen the address: it can never change.
            return Slug.Suggest(name) is { } suggestion
                ? await AgainAsync(new Typed(name, suggestion.Value, Suggested: true), StatusCodes.Status200OK).ConfigureAwait(false)
                : await AgainAsync(new Typed(name, slug, NothingToSuggest, SlugInvalid: true), StatusCodes.Status400BadRequest).ConfigureAwait(false);
        }

        if (!Slug.TryParse(slug, out var parsed))
        {
            return await AgainAsync(new Typed(name, slug, NotASlug, SlugInvalid: true), StatusCodes.Status400BadRequest).ConfigureAwait(false);
        }

        var outcome = await createFoodDrive.HandleAsync(user.Email, name, parsed, cancellationToken).ConfigureAwait(false);
        return outcome.Refusal switch
        {
            // Next: someone to run it.
            null => Results.Redirect(PeopleEndpoints.PathOf(parsed.Value)),
            RefusalReason.SlugTaken => await AgainAsync(new Typed(name, slug, SlugTaken, SlugInvalid: true), StatusCodes.Status409Conflict).ConfigureAwait(false),
            _ => PageResults.NotFound(http),
        };

        Task<IResult> AgainAsync(Typed typed, int statusCode) =>
            PageAsync(http, user.Email, viewFoodDrives, typed, statusCode, cancellationToken);
    }

    private static async Task<IResult> PageAsync(
        HttpContext http, string email, ViewFoodDrives viewFoodDrives, Typed typed, int statusCode, CancellationToken cancellationToken)
    {
        var foodDrives = await viewFoodDrives.HandleAsync(email, cancellationToken).ConfigureAwait(false);
        return foodDrives.IsOk
            ? PageResults.Page<FoodDrivesPage>(http, "Food drives", new Dictionary<string, object?>
            {
                [nameof(FoodDrivesPage.FoodDrives)] = foodDrives.Value,
                [nameof(FoodDrivesPage.Name)] = typed.Name,
                [nameof(FoodDrivesPage.SlugText)] = typed.Slug,
                [nameof(FoodDrivesPage.Suggested)] = typed.Suggested,
                [nameof(FoodDrivesPage.Error)] = typed.Error,
                [nameof(FoodDrivesPage.NameInvalid)] = typed.NameInvalid,
                [nameof(FoodDrivesPage.SlugInvalid)] = typed.SlugInvalid,
            }, statusCode)
            : PageResults.NotFound(http);
    }

    /// <summary>What the form holds when it is shown again, and what was wrong with it.</summary>
    private sealed record Typed(
        string? Name, string? Slug, string? Error = null, bool Suggested = false, bool NameInvalid = false, bool SlugInvalid = false);
}
