using System.Data.Common;
using FoodDriveHQ.SignIn.Data;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Options;
using Npgsql;
using Npgsql.EntityFrameworkCore.PostgreSQL.Infrastructure;

namespace FoodDriveHQ.SignIn;

/// <summary>The sign-in module's public entry points for the app's startup (0016 D4).</summary>
public static class SignInModule
{
    /// <summary>
    /// Registers the module's settings and its <c>DbContext</c>. The context uses the request's
    /// shared <see cref="NpgsqlConnection"/>, which the app registers as a scoped service, so
    /// every module writes in the same connection and transaction (0016 D3, D8).
    /// </summary>
    public static IServiceCollection AddSignInModule(this IServiceCollection services, IConfiguration configuration)
    {
        ArgumentNullException.ThrowIfNull(configuration);

        services.AddOptions<SignInOptions>()
            .Bind(configuration.GetSection(SignInOptions.SectionName))
            .ValidateOnStart();
        services.AddSingleton<IValidateOptions<SignInOptions>, SignInOptionsValidator>();

        services.AddDbContext<SignInDbContext>((provider, options) =>
            Configure(options, provider.GetRequiredService<NpgsqlConnection>()));

        return services;
    }

    /// <summary>
    /// Brings the <c>signin</c> schema up to date. The app calls this at startup, before it
    /// serves requests.
    /// </summary>
    public static async Task MigrateSignInDatabaseAsync(this IServiceProvider services, CancellationToken cancellationToken = default)
    {
        var scope = services.CreateAsyncScope();
        await using (scope.ConfigureAwait(false))
        {
            var db = scope.ServiceProvider.GetRequiredService<SignInDbContext>();
            await db.Database.MigrateAsync(cancellationToken).ConfigureAwait(false);
        }
    }

    internal static DbContextOptionsBuilder Configure(DbContextOptionsBuilder options, DbConnection connection) =>
        options.UseNpgsql(connection, Npgsql);

    internal static DbContextOptionsBuilder<SignInDbContext> Configure(
        DbContextOptionsBuilder<SignInDbContext> options, string connectionString) =>
        options.UseNpgsql(connectionString, Npgsql);

    // The migrations history lives in the module's own schema (0016 D8).
    private static void Npgsql(NpgsqlDbContextOptionsBuilder npgsql) =>
        npgsql.MigrationsHistoryTable(SignInDbContext.MigrationsHistoryTable, SignInDbContext.Schema);
}
