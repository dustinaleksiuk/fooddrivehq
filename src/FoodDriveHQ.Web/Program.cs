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

var app = builder.Build();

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
