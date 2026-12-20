using System.Security.Cryptography;
using System.Text;
using FoodDriveHQ.SignIn.Data;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.SignIn.Operations;

/// <summary>
/// Someone types in a code. Spec: <c>enterCode</c> (signin.qnt; 0017 D1-D3, D5).
/// Only the email's newest code works, once, while it is live. Every failure gives the same answer.
/// </summary>
public sealed class EnterCode
{
    private readonly SignInDbContext db;
    private readonly IInvitedEmails invited;
    private readonly TimeProvider time;
    private readonly SignInOptions options;

    internal EnterCode(SignInDbContext db, IInvitedEmails invited, TimeProvider time, SignInOptions options)
    {
        this.db = db;
        this.invited = invited;
        this.time = time;
        this.options = options;
    }

    /// <param name="email">As typed; normalized here.</param>
    /// <param name="digits">The code as typed.</param>
    public async Task<Outcome<NewSession>> HandleAsync(string email, string digits, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(digits);
        email = Emails.Normalize(email);
        var now = time.GetUtcNow();

        var transaction = await db.Database.BeginTransactionAsync(cancellationToken).ConfigureAwait(false);
        await using (transaction.ConfigureAwait(false))
        {
            await db.LockEmailAsync(email, cancellationToken).ConfigureAwait(false);

            // D3: at most one waiting code per email (a unique index guarantees it).
            var code = await db.Codes
                .SingleOrDefaultAsync(c => c.Email == email && c.Status == CodeStatus.Waiting, cancellationToken).ConfigureAwait(false);

            // D1: a code works while now < issuedAt + CODE_TTL. An expired code isn't charged a try.
            if (code is null || now >= code.IssuedAt + options.CodeLifetime)
            {
                return Outcomes.Refused<NewSession>(RefusalReason.CodeInvalid);
            }

            Outcome<NewSession> outcome;
            if (!SameDigits(code.Digits, digits))
            {
                // D2: a wrong try counts, even though the request is refused; the last one kills the code.
                code.Tries++;
                if (code.Tries >= options.MaxWrongTries)
                {
                    code.Status = CodeStatus.Dead;
                }

                outcome = Outcomes.Refused<NewSession>(RefusalReason.CodeInvalid);
            }
            else
            {
                code.Status = CodeStatus.Used;

                // D5: the right code proves the mailbox, so only now may the answer say "not invited".
                if (await invited.IsInvitedAsync(email, cancellationToken).ConfigureAwait(false))
                {
                    db.Sessions.Add(SessionTokens.Create(email, now, out var token));
                    outcome = Outcomes.Ok(new NewSession(token));
                }
                else
                {
                    outcome = Outcomes.Refused<NewSession>(RefusalReason.NotInvited);
                }
            }

            await db.SaveChangesAsync(cancellationToken).ConfigureAwait(false);
            await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
            return outcome;
        }
    }

    // Compared in constant time, so the answer's timing says nothing about how many digits matched.
    private static bool SameDigits(string expected, string typed) =>
        CryptographicOperations.FixedTimeEquals(Encoding.ASCII.GetBytes(expected), Encoding.ASCII.GetBytes(typed.Trim()));
}
