using FoodDriveHQ.FoodDrives.Operations;
using FoodDriveHQ.SignIn;
using FoodDriveHQ.SignIn.Operations;
using FoodDriveHQ.Web.Pages;
using Microsoft.AspNetCore.Antiforgery;
using Microsoft.AspNetCore.Http.HttpResults;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Options;

namespace FoodDriveHQ.Web;

/// <summary>
/// Sign-in's pages (0017 D11): ask for a code, type it in, see who you are, sign out. Each
/// endpoint reads the request, calls one sign-in operation and picks a page for its outcome
/// (0022 D7); the rules are the module's.
/// </summary>
internal static class SignInEndpoints
{
    // One answer for every failed code (0017 D5).
    internal const string CodeRefused = "That code is wrong or has expired. Check you typed the newest code, or ask for a new one.";
    internal const string NotAnEmail = "That doesn't look like an email address.";
    internal const string TooManyRequests = "Too many codes asked for. Wait an hour, then ask again.";
    internal const string NotInvited = "That email can't sign in: nobody has given it a role. Ask whoever runs your food drive.";
    internal const string SignedOut = "You're signed out.";

    public static IEndpointRouteBuilder MapSignInPages(this IEndpointRouteBuilder app)
    {
        app.MapGet("/", () => Results.Redirect("/me"));
        app.MapGet("/sign-in", ShowSignInAsync);
        app.MapPost("/sign-in", RequestCodeAsync);
        app.MapPost("/sign-in/code", EnterCodeAsync);
        app.MapGet("/me", ShowMeAsync);
        app.MapPost("/sign-out", SignOutAsync);
        return app;
    }

    private static async Task<IResult> ShowSignInAsync(HttpContext http, UseSession useSession, IOptions<SignInOptions> options, bool? signedOut)
    {
        // Already signed in: nothing to do here.
        if (await CurrentUserAsync(http, useSession, options.Value).ConfigureAwait(false) is not null)
        {
            return Results.Redirect("/me");
        }

        return PageResults.Page<SignInPage>(http, "Sign in", new Dictionary<string, object?>
        {
            [nameof(SignInPage.Notice)] = signedOut == true ? SignedOut : null,
        });
    }

    private static async Task<IResult> RequestCodeAsync(
        HttpContext http, [FromForm] string? email, RequestCode requestCode, IOptions<SignInOptions> options, CancellationToken cancellationToken)
    {
        if (!EmailInput.TryParse(email, out var address))
        {
            return SignInPageWith(http, email, NotAnEmail, StatusCodes.Status400BadRequest);
        }

        var outcome = await requestCode.HandleAsync(address, http.Connection.RemoteIpAddress, cancellationToken).ConfigureAwait(false);
        if (outcome.Refusal == RefusalReason.TooManyRequests)
        {
            return SignInPageWith(http, address, TooManyRequests, StatusCodes.Status429TooManyRequests);
        }

        // Invited or not, the same page (0017 D5).
        return CodePageWith(http, address, options.Value, error: null, StatusCodes.Status200OK);
    }

    private static async Task<IResult> EnterCodeAsync(
        HttpContext http, [FromForm] string? email, [FromForm] string? code, EnterCode enterCode, IOptions<SignInOptions> options,
        CancellationToken cancellationToken)
    {
        if (!EmailInput.TryParse(email, out var address))
        {
            return SignInPageWith(http, email, NotAnEmail, StatusCodes.Status400BadRequest);
        }

        var outcome = await enterCode.HandleAsync(address, code ?? "", cancellationToken).ConfigureAwait(false);
        switch (outcome.Refusal)
        {
            case null:
                SessionCookie.Write(http, outcome.Value!.Token, options.Value.SessionIdleTimeout);
                return Results.Redirect("/me");
            case RefusalReason.NotInvited:
                // Only someone who typed the right code learns this (0017 D5).
                return SignInPageWith(http, address, NotInvited, StatusCodes.Status403Forbidden);
            default:
                return CodePageWith(http, address, options.Value, CodeRefused, StatusCodes.Status400BadRequest);
        }
    }

    private static async Task<IResult> ShowMeAsync(
        HttpContext http, UseSession useSession, IOptions<SignInOptions> options, ViewOwnRoles viewOwnRoles, CancellationToken cancellationToken)
    {
        var user = await CurrentUserAsync(http, useSession, options.Value).ConfigureAwait(false);
        if (user is null)
        {
            return Results.Redirect("/sign-in");
        }

        // Read on every request, so a change shows at once (0014 D7).
        var roles = await viewOwnRoles.HandleAsync(user.Email, cancellationToken).ConfigureAwait(false);
        return PageResults.Page<MePage>(http, "You're signed in", new Dictionary<string, object?>
        {
            [nameof(MePage.Email)] = user.Email,
            [nameof(MePage.Roles)] = roles,
        });
    }

    private static async Task<IResult> SignOutAsync(HttpContext http, IAntiforgery antiforgery, SignOut signOut, CancellationToken cancellationToken)
    {
        // No form fields to bind, so check the form token here rather than by binding.
        if (!await antiforgery.IsRequestValidAsync(http).ConfigureAwait(false))
        {
            return Results.BadRequest();
        }

        if (SessionCookie.Read(http) is { } token)
        {
            await signOut.HandleAsync(token, cancellationToken).ConfigureAwait(false);
        }

        SessionCookie.Delete(http);
        return Results.Redirect("/sign-in?signedOut=true");
    }

    /// <summary>Who the session cookie belongs to, renewing both (0017 D7); null if nobody
    /// is signed in, and then a dead cookie is removed.</summary>
    private static async Task<SessionUser?> CurrentUserAsync(HttpContext http, UseSession useSession, SignInOptions options)
    {
        if (SessionCookie.Read(http) is not { } token)
        {
            return null;
        }

        var outcome = await useSession.HandleAsync(token, http.RequestAborted).ConfigureAwait(false);
        if (!outcome.IsOk)
        {
            SessionCookie.Delete(http);
            return null;
        }

        SessionCookie.Write(http, token, options.SessionIdleTimeout);
        return outcome.Value;
    }

    private static RazorComponentResult SignInPageWith(HttpContext http, string? email, string error, int statusCode) =>
        PageResults.Page<SignInPage>(http, "Sign in", new Dictionary<string, object?>
        {
            [nameof(SignInPage.Email)] = email,
            [nameof(SignInPage.Error)] = error,
        }, statusCode);

    private static RazorComponentResult CodePageWith(HttpContext http, string email, SignInOptions options, string? error, int statusCode) =>
        PageResults.Page<CodePage>(http, "Check your email", new Dictionary<string, object?>
        {
            [nameof(CodePage.Email)] = email,
            [nameof(CodePage.CodeMinutes)] = (int)options.CodeLifetime.TotalMinutes,
            [nameof(CodePage.Error)] = error,
        }, statusCode);
}
