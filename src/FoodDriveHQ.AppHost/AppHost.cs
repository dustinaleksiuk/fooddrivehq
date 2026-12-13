// Local development only (decision 0006): starts Postgres and the app, with the Aspire dashboard.
// The server runs a hand-written Compose file instead. Postgres stays on 16 everywhere to match
// Lightsail managed Postgres (phase 2), which offers nothing newer.
var builder = DistributedApplication.CreateBuilder(args);

var postgres = builder.AddPostgres("postgres")
    .WithImageTag("16")
    .WithDataVolume();

var database = postgres.AddDatabase("fooddrivehq");

builder.AddDotnetProject("web", "../FoodDriveHQ.Web")
    .WithReference(database)
    .WaitFor(database)
    .WithHttpHealthCheck("/health");

await builder.Build().RunAsync().ConfigureAwait(false);
