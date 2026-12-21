// Local development only (decision 0006): starts Postgres, Mailpit and the app, with the Aspire dashboard.
// The server runs a hand-written Compose file instead. Postgres stays on 16 everywhere to match
// Lightsail managed Postgres (phase 2), which offers nothing newer.
var builder = DistributedApplication.CreateBuilder(args);

var postgres = builder.AddPostgres("postgres")
    .WithImageTag("16");

// Development keeps its data in a volume. Tests start the AppHost with
// `--Postgres:Throwaway=true`: a fresh container with no volume, removed when the test ends,
// so tests never see or change development data (0013 D8).
if (!bool.TryParse(builder.Configuration["Postgres:Throwaway"], out var throwaway) || !throwaway)
{
    postgres.WithDataVolume();
}

var database = postgres.AddDatabase("fooddrivehq");

// The database's two users and the migrations, the way the server does it (0018, deploy/compose.yaml):
// make the users, run the app once with --migrate as the migration user, then start the app as its own.
// Each start sets the passwords again, so nobody needs to know them.
var migratorPassword = builder.AddParameter("migrator-password", new GenerateParameterDefault { MinLength = 32, Special = false }, secret: true);
var appPassword = builder.AddParameter("app-password", new GenerateParameterDefault { MinLength = 32, Special = false }, secret: true);
var endpoint = postgres.Resource.PrimaryEndpoint;
var migratorDatabase = builder.AddConnectionString("migrator-database", ReferenceExpression.Create(
    $"Host={endpoint.Property(EndpointProperty.Host)};Port={endpoint.Property(EndpointProperty.Port)};Database=fooddrivehq;Username=fooddrivehq_migrator;Password={migratorPassword}"));
var appDatabase = builder.AddConnectionString("app-database", ReferenceExpression.Create(
    $"Host={endpoint.Property(EndpointProperty.Host)};Port={endpoint.Property(EndpointProperty.Port)};Database=fooddrivehq;Username=fooddrivehq_app;Password={appPassword}"));

var databaseUsers = builder.AddContainer("database-users", "postgres", "16")
    .WithBindMount("../../deploy/database-users.sql", "/database-users.sql", isReadOnly: true)
    .WithEnvironment("PGHOST", endpoint.Property(EndpointProperty.Host))
    .WithEnvironment("PGPORT", endpoint.Property(EndpointProperty.Port))
    .WithEnvironment("PGUSER", "postgres")
    .WithEnvironment("PGPASSWORD", postgres.Resource.PasswordParameter)
    .WithEnvironment("PGDATABASE", "fooddrivehq")
    .WithEnvironment("MIGRATOR_PASSWORD", migratorPassword)
    .WithEnvironment("APP_PASSWORD", appPassword)
    .WithArgs("psql", "--no-psqlrc", "--single-transaction", "--set", "ON_ERROR_STOP=1", "--file", "/database-users.sql")
    .WaitFor(database);

var migrate = builder.AddDotnetProject("migrate", "../FoodDriveHQ.Web", options => options.ExcludeLaunchProfile = true)
    .WithArgs("--migrate")
    .WithReference(migratorDatabase, "fooddrivehq")
    .WaitForCompletion(databaseUsers);

// Mailpit catches every email the app sends (0017 D10); read them at its web page, linked from
// the Aspire dashboard. Nothing reaches a real inbox.
var mailpit = builder.AddContainer("mailpit", "axllent/mailpit", "v1.35.1")
    .WithHttpEndpoint(targetPort: 8025, name: "http")
    .WithEndpoint(targetPort: 1025, name: "smtp", scheme: "tcp");
var smtp = mailpit.GetEndpoint("smtp");

var web = builder.AddDotnetProject("web", "../FoodDriveHQ.Web")
    .WithReference(appDatabase, "fooddrivehq")
    .WaitForCompletion(migrate)
    .WithEnvironment("Messaging__Smtp__Host", smtp.Property(EndpointProperty.Host))
    .WithEnvironment("Messaging__Smtp__Port", smtp.Property(EndpointProperty.Port))
    .WithEnvironment("Messaging__Smtp__Security", "None")
    .WaitFor(mailpit)
    .WithHttpHealthCheck("/health");

// Who may sign in locally: the platform admins (0017 D9), passed on from the AppHost's own
// configuration. Set yours once with
//   dotnet user-secrets set "Access:PlatformAdmins:0" "you@example.org" --project src/FoodDriveHQ.AppHost
// Tests pass theirs on the command line (--Access:PlatformAdmins:0=...).
foreach (var admin in builder.Configuration.GetSection("Access:PlatformAdmins").GetChildren())
{
    web.WithEnvironment($"Access__PlatformAdmins__{admin.Key}", admin.Value);
}

await builder.Build().RunAsync().ConfigureAwait(false);
