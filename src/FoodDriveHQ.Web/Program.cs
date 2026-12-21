using FoodDriveHQ.Messaging;
using FoodDriveHQ.SignIn;
using FoodDriveHQ.Web;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.AspNetCore.HttpOverrides;
using Microsoft.Extensions.Options;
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
builder.Services.AddScoped<ISignInCodeOutbox, SignInCodeOutbox>();

// Platform admins from configuration (0017 D9); until Access exists, the only people invited.
builder.Services.AddOptions<AccessOptions>()
    .Bind(builder.Configuration.GetSection(AccessOptions.SectionName))
    .ValidateOnStart();
builder.Services.AddSingleton<IValidateOptions<AccessOptions>, AccessOptionsValidator>();
builder.Services.AddSingleton<ConfiguredPlatformAdmins>();
builder.Services.AddSingleton<IInvitedEmails>(p => p.GetRequiredService<ConfiguredPlatformAdmins>());

// The outbox, and its worker sending email (Mailpit locally; Messaging:Smtp settings).
builder.Services.AddMessagingModule(builder.Configuration);
builder.Services.AddMessagingWorker();

// Pages are Razor components rendered on the server only (0022 D1, D2). Never add
// AddInteractiveServerComponents or AddInteractiveWebAssemblyComponents: a test fails if
// an interactive render mode appears.
builder.Services.AddRazorComponents();
builder.Services.AddScoped<EmailRenderer>();

// Form tokens; their keys live in Postgres so they survive restarts and deploys (0017 D7).
builder.Services.AddAntiforgery(options => options.Cookie.Name = "fdhq_antiforgery");
builder.Services.AddDataProtection()
    .SetApplicationName("FoodDriveHQ")
    .PersistKeysToSignInDatabase();

// On the server only Caddy reaches the app, and Caddy sets X-Forwarded-For to the visitor's
// address (it drops any the visitor sent), so trust it from any address: the per-IP limit on
// code requests (0017 D4) must count visitors, not Caddy.
builder.Services.Configure<ForwardedHeadersOptions>(options =>
{
    options.ForwardedHeaders = ForwardedHeaders.XForwardedFor | ForwardedHeaders.XForwardedProto;
    options.ForwardLimit = 1;
    options.KnownIPNetworks.Clear();
    options.KnownProxies.Clear();
});

var app = builder.Build();

// Each module brings its own schema up to date before the app serves requests.
// Temporary (0018): migrations move to a `--migrate` deploy step under their own database
// user before the first per-food-drive tables (PLAN.md, sign-in chain step 6).
await app.Services.MigrateSignInDatabaseAsync().ConfigureAwait(false);
await app.Services.MigrateMessagingDatabaseAsync().ConfigureAwait(false);

if (app.Services.GetRequiredService<ConfiguredPlatformAdmins>().Count == 0)
{
    Log.NoPlatformAdmins(app.Logger);
}

app.UseForwardedHeaders();
app.MapDefaultEndpoints();

app.UseAntiforgery();

// The built CSS and the pinned htmx from wwwroot (0022 D3, 0023 D2), compressed at build time.
app.MapStaticAssets();
app.MapSignInPages();

await app.RunAsync().ConfigureAwait(false);
return 0;
