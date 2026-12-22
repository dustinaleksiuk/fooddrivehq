using FoodDriveHQ.FoodDrives;
using FoodDriveHQ.FoodDrives.Operations;
using FoodDriveHQ.Web.Pages;
using Microsoft.AspNetCore.Mvc;

namespace FoodDriveHQ.Web;

/// <summary>
/// A food drive's people: see them, add them, remove them, give and take away roles, switch
/// call-centre staff off and on (0024 D3). Every rule is the module's: a refusal the person can
/// do something about is shown on the page, and any other gets the page that says there is
/// nothing here (0024 D5).
/// </summary>
internal static class PeopleEndpoints
{
    internal const string NotAnEmail = "That doesn't look like an email address.";
    internal const string NoRole = "Choose a role.";
    internal const string OtherFoodDrive = "That person belongs to another food drive. They have to be removed there before you can add them.";
    internal const string LastFoodDriveAdmin = "You're the only food drive admin. Make someone else an admin first.";
    internal const string LastRole = "That is their only role. Add another role first, or remove the person.";
    internal const string NotStaff = "That person isn't call-centre staff any more.";

    public static string PathOf(string slug) => $"/d/{slug}/people";

    public static IEndpointRouteBuilder MapPeoplePages(this IEndpointRouteBuilder app)
    {
        var people = app.MapGroup("/d/{slug}/people");
        people.MapGet("", ShowAsync);
        people.MapPost("", AddAsync);
        people.MapPost("/remove-role", RemoveRoleAsync);
        people.MapPost("/staff-active", SetStaffActiveAsync);
        people.MapGet("/{id:long}/remove", ConfirmRemoveAsync);
        people.MapPost("/remove", RemoveAsync);
        return app;
    }

    private static Task<IResult> ShowAsync([AsParameters] PeopleRequest request) =>
        request.RunAsync((user, slug) => PageAsync(request, user, slug, new Typed(), StatusCodes.Status200OK));

    private static Task<IResult> AddAsync(
        [AsParameters] PeopleRequest request, [FromForm] string? email, [FromForm] string? role, Assign assign) =>
        request.RunAsync(async (user, slug) =>
        {
            if (!EmailInput.TryParse(email, out var address))
            {
                return await PageAsync(request, user, slug, new Typed(NotAnEmail, email, role, EmailInvalid: true), StatusCodes.Status400BadRequest)
                    .ConfigureAwait(false);
            }

            if (RoleNames.Parse(role) is not { } wanted)
            {
                return await PageAsync(request, user, slug, new Typed(NoRole, email, RoleInvalid: true), StatusCodes.Status400BadRequest)
                    .ConfigureAwait(false);
            }

            var outcome = await assign.HandleAsync(user, slug, address, wanted, request.CancellationToken).ConfigureAwait(false);
            return await AnswerAsync(request, user, slug, address, outcome, new Typed(null, email, role)).ConfigureAwait(false);
        });

    private static Task<IResult> RemoveRoleAsync(
        [AsParameters] PeopleRequest request, [FromForm] string? email, [FromForm] string? role, Unassign unassign) =>
        request.RunAsync(async (user, slug) =>
        {
            // Only the page's own buttons post here, so anything unreadable wasn't typed by the person.
            if (!EmailInput.TryParse(email, out var address) || RoleNames.Parse(role) is not { } unwanted)
            {
                return Results.BadRequest();
            }

            var outcome = await unassign.HandleAsync(user, slug, address, unwanted, request.CancellationToken).ConfigureAwait(false);
            return await AnswerAsync(request, user, slug, address, outcome, new Typed()).ConfigureAwait(false);
        });

    private static Task<IResult> SetStaffActiveAsync(
        [AsParameters] PeopleRequest request, [FromForm] string? email, [FromForm] bool active, SetStaffActive setStaffActive) =>
        request.RunAsync(async (user, slug) =>
        {
            if (!EmailInput.TryParse(email, out var address))
            {
                return Results.BadRequest();
            }

            var outcome = await setStaffActive.HandleAsync(user, slug, address, active, request.CancellationToken).ConfigureAwait(false);
            return await AnswerAsync(request, user, slug, address, outcome, new Typed()).ConfigureAwait(false);
        });

    private static Task<IResult> ConfirmRemoveAsync([AsParameters] PeopleRequest request, long id) =>
        request.RunAsync(async (user, slug) =>
        {
            var people = await request.ViewPeople.HandleAsync(user, slug, request.CancellationToken).ConfigureAwait(false);
            return people.Value?.People.SingleOrDefault(p => p.Id == id) is { } person
                ? PageResults.Page<RemovePersonPage>(request.Http, $"Remove from {people.Value.FoodDriveName}", new Dictionary<string, object?>
                {
                    [nameof(RemovePersonPage.FoodDriveName)] = people.Value.FoodDriveName,
                    [nameof(RemovePersonPage.PeoplePath)] = PathOf(slug.Value),
                    [nameof(RemovePersonPage.Person)] = person,
                })
                : PageResults.NotFound(request.Http);
        });

    private static Task<IResult> RemoveAsync([AsParameters] PeopleRequest request, [FromForm] string? email, RemoveUser removeUser) =>
        request.RunAsync(async (user, slug) =>
        {
            if (!EmailInput.TryParse(email, out var address))
            {
                return Results.BadRequest();
            }

            var outcome = await removeUser.HandleAsync(user, slug, address, request.CancellationToken).ConfigureAwait(false);
            return await AnswerAsync(request, user, slug, address, outcome, new Typed()).ConfigureAwait(false);
        });

    /// <summary>After a change: back to the page, or the page again with why it was refused.</summary>
    private static async Task<IResult> AnswerAsync(
        PeopleRequest request, string user, Slug slug, string changed, Outcome outcome, Typed typed)
    {
        if (outcome.IsOk)
        {
            // Someone who changed their own roles may not be allowed to see this page any more.
            return Results.Redirect(string.Equals(changed, user, StringComparison.OrdinalIgnoreCase) ? "/me" : PathOf(slug.Value));
        }

        var error = outcome.Refusal switch
        {
            RefusalReason.OtherFoodDrive => OtherFoodDrive,
            RefusalReason.LastFoodDriveAdmin => LastFoodDriveAdmin,
            RefusalReason.LastRole => LastRole,
            // Of the staff role: if it is the food drive that doesn't exist, PageAsync says so.
            RefusalReason.NotFound => NotStaff,
            _ => null,
        };
        return error is null
            ? PageResults.NotFound(request.Http)
            : await PageAsync(request, user, slug, typed with { Error = error }, StatusCodes.Status409Conflict).ConfigureAwait(false);
    }

    private static async Task<IResult> PageAsync(PeopleRequest request, string user, Slug slug, Typed typed, int statusCode)
    {
        var people = await request.ViewPeople.HandleAsync(user, slug, request.CancellationToken).ConfigureAwait(false);
        return people.IsOk
            ? PageResults.Page<PeoplePage>(request.Http, $"People in {people.Value!.FoodDriveName}", new Dictionary<string, object?>
            {
                [nameof(PeoplePage.Path)] = PathOf(slug.Value),
                [nameof(PeoplePage.People)] = people.Value,
                [nameof(PeoplePage.Error)] = typed.Error,
                [nameof(PeoplePage.Email)] = typed.Email,
                [nameof(PeoplePage.Role)] = typed.Role,
                [nameof(PeoplePage.EmailInvalid)] = typed.EmailInvalid,
                [nameof(PeoplePage.RoleInvalid)] = typed.RoleInvalid,
            }, statusCode, wide: true)
            : PageResults.NotFound(request.Http);
    }

    /// <summary>What "Add someone" holds when it is shown again, and what was wrong.</summary>
    private sealed record Typed(
        string? Error = null, string? Email = null, string? Role = null, bool EmailInvalid = false, bool RoleInvalid = false);
}

/// <summary>What every request for a food drive's people comes with.</summary>
internal sealed record PeopleRequest(
    HttpContext Http, [FromRoute(Name = "slug")] string SlugText, CurrentUser CurrentUser, ViewPeople ViewPeople, CancellationToken CancellationToken)
{
    /// <summary>Runs <paramref name="handle"/> for the signed-in person's email and the food drive
    /// the URL names, or sends them to sign in. Text that can't be a slug names no food drive.</summary>
    public async Task<IResult> RunAsync(Func<string, Slug, Task<IResult>> handle)
    {
        if (await CurrentUser.FindAsync(Http).ConfigureAwait(false) is not { } user)
        {
            return Results.Redirect("/sign-in");
        }

        return Slug.TryParse(SlugText, out var slug)
            ? await handle(user.Email, slug).ConfigureAwait(false)
            : PageResults.NotFound(Http);
    }
}
