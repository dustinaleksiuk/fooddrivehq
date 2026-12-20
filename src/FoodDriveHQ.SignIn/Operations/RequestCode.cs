using System.Net;
using FoodDriveHQ.SignIn.Data;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.SignIn.Operations;

/// <summary>
/// Someone asks for a sign-in code. Spec: <c>requestCode</c> (signin.qnt; 0017 D3-D5).
/// The answer is the same whether or not the email is invited; only an invited email gets a code.
/// </summary>
public sealed class RequestCode
{
    private readonly SignInDbContext db;
    private readonly IInvitedEmails invited;
    private readonly ISignInCodeOutbox outbox;
    private readonly ICodeGenerator codes;
    private readonly TimeProvider time;
    private readonly SignInOptions options;

    internal RequestCode(
        SignInDbContext db, IInvitedEmails invited, ISignInCodeOutbox outbox, ICodeGenerator codes, TimeProvider time, SignInOptions options)
    {
        this.db = db;
        this.invited = invited;
        this.outbox = outbox;
        this.codes = codes;
        this.time = time;
        this.options = options;
    }

    /// <param name="email">As typed; normalized here.</param>
    /// <param name="ipAddress">Where the request came from, for the per-IP limit (not in the spec); null if unknown.</param>
    public async Task<Outcome> HandleAsync(string email, IPAddress? ipAddress, CancellationToken cancellationToken)
    {
        email = Emails.Normalize(email);
        var now = time.GetUtcNow();
        // Spec: a request at time t is recent while now - t < REQUEST_WINDOW.
        var windowStart = now - options.CodeRequestWindow;

        var transaction = await db.Database.BeginTransactionAsync(cancellationToken).ConfigureAwait(false);
        await using (transaction.ConfigureAwait(false))
        {
            await db.LockEmailAsync(email, cancellationToken).ConfigureAwait(false);

            // D4: over the limit is refused and not counted, so nobody can keep an address locked out.
            var recent = await db.CodeRequests
                .CountAsync(r => r.Email == email && r.RequestedAt > windowStart, cancellationToken).ConfigureAwait(false);
            if (recent >= options.MaxCodeRequestsPerEmail)
            {
                return Outcome.Refused(RefusalReason.TooManyRequests);
            }

            // D4: the per-IP limit, for any emails. Not in the spec.
            if (ipAddress is not null)
            {
                var fromAddress = await db.CodeRequests
                    .CountAsync(r => r.IpAddress == ipAddress && r.RequestedAt > windowStart, cancellationToken).ConfigureAwait(false);
                if (fromAddress >= options.MaxCodeRequestsPerIpAddress)
                {
                    return Outcome.Refused(RefusalReason.TooManyRequests);
                }
            }

            // Counted, invited or not. Like the spec, keep only this email's recent requests.
            await db.CodeRequests
                .Where(r => r.Email == email && r.RequestedAt <= windowStart)
                .ExecuteDeleteAsync(cancellationToken).ConfigureAwait(false);
            db.CodeRequests.Add(new CodeRequest { Email = email, IpAddress = ipAddress, RequestedAt = now });

            if (await invited.IsInvitedAsync(email, cancellationToken).ConfigureAwait(false))
            {
                // D3: a new code cancels any earlier one.
                await db.Codes
                    .Where(c => c.Email == email && c.Status == CodeStatus.Waiting)
                    .ExecuteUpdateAsync(c => c.SetProperty(x => x.Status, CodeStatus.Cancelled), cancellationToken)
                    .ConfigureAwait(false);

                var code = new Code { Email = email, Digits = codes.NewDigits(), IssuedAt = now, Tries = 0, Status = CodeStatus.Waiting };
                db.Codes.Add(code);

                // The email carries the code's expiry, so a late retry never delivers a dead code (0012 D2).
                await outbox.EnqueueAsync(new SignInCodeEmail(email, code.Digits, now + options.CodeLifetime), cancellationToken)
                    .ConfigureAwait(false);
            }

            await db.SaveChangesAsync(cancellationToken).ConfigureAwait(false);
            await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
            return Outcome.Ok();
        }
    }
}
