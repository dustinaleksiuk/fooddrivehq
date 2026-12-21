using System.Data.Common;
using FoodDriveHQ.SignIn.Data;
using FoodDriveHQ.SignIn.Operations;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Microsoft.Extensions.Options;
using Npgsql;
using Npgsql.EntityFrameworkCore.PostgreSQL.Infrastructure;

namespace FoodDriveHQ.SignIn;

/// <summary>The sign-in module's public entry points for the app's startup (0016 D4).</summary>
public static class SignInModule
{
    /// <summary>
    /// Registers the module's settings, its <c>DbContext</c> and its operations (one per spec
    /// action, 0016 D6). The context uses the request's shared <see cref="NpgsqlConnection"/>,
    /// which the app registers as a scoped service, so every module writes in the same
    /// connection and transaction (0016 D3, D8). The app must also register
    /// <see cref="IInvitedEmails"/> and <see cref="ISignInCodeOutbox"/>.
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

        // The app reads time only through TimeProvider, so the trace replay can set it (0013 D4).
        services.TryAddSingleton(TimeProvider.System);
        services.TryAddSingleton<ICodeGenerator, RandomCodeGenerator>();

        // Registered by hand: the operations' constructors are internal (0016 D6: no scanning).
        services.AddScoped(p => new RequestCode(
            p.GetRequiredService<SignInDbContext>(), p.GetRequiredService<IInvitedEmails>(),
            p.GetRequiredService<ISignInCodeOutbox>(), p.GetRequiredService<ICodeGenerator>(),
            p.GetRequiredService<TimeProvider>(), Options(p)));
        services.AddScoped(p => new EnterCode(
            p.GetRequiredService<SignInDbContext>(), p.GetRequiredService<IInvitedEmails>(),
            p.GetRequiredService<TimeProvider>(), Options(p)));
        services.AddScoped(p => new ProviderSignIn(
            p.GetRequiredService<SignInDbContext>(), p.GetRequiredService<IInvitedEmails>(),
            p.GetRequiredService<TimeProvider>()));
        services.AddScoped(p => new UseSession(
            p.GetRequiredService<SignInDbContext>(), p.GetRequiredService<TimeProvider>(), Options(p)));
        services.AddScoped(p => new SignOut(
            p.GetRequiredService<SignInDbContext>(), p.GetRequiredService<TimeProvider>()));

        return services;
    }

    /// <summary>
    /// Brings the <c>signin</c> schema up to date. Only the <c>--migrate</c> deploy step calls
    /// this, connected as the migration user (0018); the app never does.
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

    /// <summary>
    /// Keeps ASP.NET Core's Data Protection keys in <c>signin.data_protection_keys</c> (0017 D7),
    /// so form tokens and cookies protected by them still work after a restart or deploy, and
    /// every copy of the app shares them.
    /// </summary>
    public static IDataProtectionBuilder PersistKeysToSignInDatabase(this IDataProtectionBuilder builder) =>
        builder.PersistKeysToDbContext<SignInDbContext>();

    private static SignInOptions Options(IServiceProvider provider) =>
        provider.GetRequiredService<IOptions<SignInOptions>>().Value;

    internal static DbContextOptionsBuilder Configure(DbContextOptionsBuilder options, DbConnection connection) =>
        options.UseNpgsql(connection, Npgsql);

    internal static DbContextOptionsBuilder<SignInDbContext> Configure(
        DbContextOptionsBuilder<SignInDbContext> options, string connectionString) =>
        options.UseNpgsql(connectionString, Npgsql);

    // The migrations history lives in the module's own schema (0016 D8).
    private static void Npgsql(NpgsqlDbContextOptionsBuilder npgsql) =>
        npgsql.MigrationsHistoryTable(SignInDbContext.MigrationsHistoryTable, SignInDbContext.Schema);
}
