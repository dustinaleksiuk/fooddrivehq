// Local development only (decision 0006): starts Postgres and the app, with the Aspire dashboard.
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

builder.AddDotnetProject("web", "../FoodDriveHQ.Web")
    .WithReference(database)
    .WaitFor(database)
    .WithHttpHealthCheck("/health");

await builder.Build().RunAsync().ConfigureAwait(false);
