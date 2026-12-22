using FoodDriveHQ.SignIn;
using FoodDriveHQ.SignIn.Operations;
using Microsoft.Extensions.Options;

namespace FoodDriveHQ.Web;

/// <summary>Who is signed in, from the session cookie. What they may do is the FoodDrives
/// module's question, asked on every request (0014 D7).</summary>
internal sealed class CurrentUser(UseSession useSession, IOptions<SignInOptions> options)
{
    /// <summary>Who the session cookie belongs to, renewing both (0017 D7); null if nobody
    /// is signed in, and then a dead cookie is removed.</summary>
    public async Task<SessionUser?> FindAsync(HttpContext http)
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

        SessionCookie.Write(http, token, options.Value.SessionIdleTimeout);
        return outcome.Value;
    }
}
