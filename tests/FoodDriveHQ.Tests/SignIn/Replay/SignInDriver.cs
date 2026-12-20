using System.Text.Json;
using FoodDriveHQ.SignIn;
using FoodDriveHQ.SignIn.Operations;
using FoodDriveHQ.Tests.Conformance;

namespace FoodDriveHQ.Tests.SignIn.Replay;

/// <summary>
/// The driver (0013 D1, D9): carries out one trace step, the spec's <c>lastCall</c>, on the real
/// module, and returns the app's answer written like the spec's <c>lastResult</c>. Each request
/// runs in its own scope, as a web request would.
///
/// <list type="table">
/// <listheader><term>Spec call</term><description>What the driver does</description></listheader>
/// <item><term><c>RequestCode(e)</c></term><description><see cref="RequestCode"/> for e, with no IP address.</description></item>
/// <item><term><c>EnterCode((e, Typed(id)))</c></term><description><see cref="EnterCode"/> for e with the digits of code id.</description></item>
/// <item><term><c>EnterCode((e, WrongDigits))</c></term><description><see cref="EnterCode"/> for e with digits no code has.</description></item>
/// <item><term><c>ProviderSignIn((p, e, v))</c></term><description><see cref="ProviderSignIn"/> for e, verified v. The provider p changes nothing in the spec, so it isn't passed.</description></item>
/// <item><term><c>UseSession(id)</c></term><description><see cref="UseSession"/> with session id's token (an unknown token for an id not yet created).</description></item>
/// <item><term><c>SignOut(id)</c></term><description><see cref="SignOut"/> with session id's token, likewise.</description></item>
/// <item><term><c>Tick(d)</c></term><description>Moves the clock d minutes.</description></item>
/// <item><term><c>SetInvited((e, b))</c></term><description>Invites e, or removes the invitation (Access's job, faked here).</description></item>
/// </list>
/// Emails are sent with a capital letter ("Pat@example.org"), so a missing normalization shows
/// as a difference. Any other call fails the replay (0013 D3).
/// </summary>
internal sealed class SignInDriver(SignInTestServices app)
{
    private const string UnknownToken = "a-token-never-issued";

    // The spec's session ids are the order sessions were created; the app's tokens, in that order.
    private readonly List<string> tokens = [];

    public void Reset() => tokens.Clear();

    public async Task<string> StepAsync(JsonElement call, CancellationToken cancellationToken)
    {
        var value = Itf.Value(call);
        switch (Itf.Tag(call))
        {
            case "Start":
                return "Ok";

            case "RequestCode":
                return await RunAsync<RequestCode>(op => op.HandleAsync(Typed(Itf.Str(value)), null, cancellationToken));

            case "EnterCode":
            {
                var args = Itf.Tuple(value);
                var guess = args[1];
                var digits = Itf.Tag(guess) switch
                {
                    "Typed" => await SignInAbstraction.DigitsOfAsync(app, Itf.Int(Itf.Value(guess)), cancellationToken),
                    "WrongDigits" => SequentialCodeGenerator.NeverIssued,
                    var other => throw new InvalidOperationException($"No driver mapping for guess {other}."),
                };
                return await SignInAsync<EnterCode>(op => op.HandleAsync(Typed(Itf.Str(args[0])), digits, cancellationToken));
            }

            case "ProviderSignIn":
            {
                var args = Itf.Tuple(value);
                return await SignInAsync<ProviderSignIn>(op => op.HandleAsync(Typed(Itf.Str(args[1])), Itf.Bool(args[2]), cancellationToken));
            }

            case "UseSession":
                return await RunAsync<UseSession>(async op => (await op.HandleAsync(Token(Itf.Int(value)), cancellationToken)).Refusal);

            case "SignOut":
                return await RunAsync<SignOut>(op => op.HandleAsync(Token(Itf.Int(value)), cancellationToken));

            case "Tick":
                app.Time.Now += TimeSpan.FromMinutes(Itf.Int(value));
                return "Ok";

            case "SetInvited":
            {
                var args = Itf.Tuple(value);
                var email = SignInAbstraction.ToApp(Itf.Str(args[0]));
                if (Itf.Bool(args[1]))
                {
                    app.Invited.Emails.Add(email);
                }
                else
                {
                    app.Invited.Emails.Remove(email);
                }

                return "Ok";
            }

            default:
                throw new InvalidOperationException($"No driver mapping for spec action {Itf.Tag(call)} (0013 D3).");
        }
    }

    /// <summary>The spec's <c>lastResult</c> in the same words: <c>Ok</c> or <c>Refused(Reason)</c>.</summary>
    public static string ResultOf(JsonElement lastResult) =>
        Itf.Tag(lastResult) == "Ok" ? "Ok" : $"Refused({Itf.Tag(Itf.Value(lastResult))})";

    private static string Typed(string specEmail) =>
        char.ToUpperInvariant(specEmail[0]) + specEmail[1..] + SignInAbstraction.Domain;

    private string Token(long specSessionId) => specSessionId < tokens.Count ? tokens[(int)specSessionId] : UnknownToken;

    private static string Result(RefusalReason? refusal) => refusal is null ? "Ok" : $"Refused({refusal})";

    private Task<string> RunAsync<TOperation>(Func<TOperation, Task<Outcome>> run)
        where TOperation : notnull =>
        RunAsync<TOperation>(async op => (await run(op)).Refusal);

    private async Task<string> RunAsync<TOperation>(Func<TOperation, Task<RefusalReason?>> run)
        where TOperation : notnull
    {
        await using var scope = app.Services.CreateAsyncScope();
        return Result(await run(scope.ServiceProvider.GetRequiredService<TOperation>()));
    }

    // A successful sign-in creates the next session; keep its token for later steps.
    private Task<string> SignInAsync<TOperation>(Func<TOperation, Task<Outcome<NewSession>>> run)
        where TOperation : notnull =>
        RunAsync<TOperation>(async op =>
        {
            var outcome = await run(op);
            if (outcome.IsOk)
            {
                tokens.Add(outcome.Value!.Token);
            }

            return outcome.Refusal;
        });
}
