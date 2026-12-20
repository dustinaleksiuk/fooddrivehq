using FoodDriveHQ.Messaging;
using FoodDriveHQ.SignIn;
using FoodDriveHQ.Web;
using Npgsql;

// Container health check (see HealthProbe): probe the running app and exit, without starting a host.
if (HealthProbe.IsRequested(args))
{
    return await HealthProbe.RunAsync().ConfigureAwait(false);
}

var builder = WebApplication.CreateBuilder(args);

builder.AddServiceDefaults();

// Registers an NpgsqlDataSource and a health check that opens a connection.
// Connection string: ConnectionStrings:fooddrivehq (Aspire sets it locally; Compose sets it on the server).
builder.AddNpgsqlDataSource("fooddrivehq");

// One connection per request, shared by every module's DbContext, so a spec step that
// touches several modules runs in one transaction (0016 D3, D8).
builder.Services.AddScoped(provider => provider.GetRequiredService<NpgsqlDataSource>().CreateConnection());

builder.Services.AddSignInModule(builder.Configuration);
builder.Services.AddSingleton<IInvitedEmails, NobodyInvitedYet>();
builder.Services.AddScoped<ISignInCodeOutbox, SignInCodeOutbox>();

// The outbox, and its worker sending email (Mailpit locally; Messaging:Smtp settings).
builder.Services.AddMessagingModule(builder.Configuration);
builder.Services.AddMessagingWorker();

var app = builder.Build();

// Each module brings its own schema up to date before the app serves requests.
// Temporary (0018): migrations move to a `--migrate` deploy step under their own database
// user before the first per-food-drive tables (PLAN.md, sign-in chain step 6).
await app.Services.MigrateSignInDatabaseAsync().ConfigureAwait(false);
await app.Services.MigrateMessagingDatabaseAsync().ConfigureAwait(false);

app.MapDefaultEndpoints();

app.MapGet("/", () => Results.Content(
    """
    <!DOCTYPE html>
    <html lang="en">
    <head><meta charset="utf-8"><title>Food Drive HQ</title></head>
    <body><h1>Food Drive HQ</h1><p>Walking skeleton.</p></body>
    </html>
    """,
    "text/html"));

await app.RunAsync().ConfigureAwait(false);
return 0;
