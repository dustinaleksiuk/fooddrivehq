using System.Data.Common;
using FoodDriveHQ.Messaging.Data;
using FoodDriveHQ.Messaging.Delivery;
using FoodDriveHQ.Messaging.Operations;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;
using Npgsql;
using Npgsql.EntityFrameworkCore.PostgreSQL.Infrastructure;

namespace FoodDriveHQ.Messaging;

/// <summary>The messaging module's public entry points for the app's startup (0016 D4).</summary>
public static class MessagingModule
{
    /// <summary>
    /// Registers the module's settings, its <c>DbContext</c>, its operations (one per spec
    /// action, 0016 D6) and the SMTP sender. The context uses the request's shared
    /// <see cref="NpgsqlConnection"/>, which the app registers as a scoped service, so a message
    /// is queued in the caller's transaction (0016 D2, D3). Doesn't start the worker:
    /// <see cref="AddMessagingWorker"/> does.
    /// </summary>
    public static IServiceCollection AddMessagingModule(this IServiceCollection services, IConfiguration configuration)
    {
        ArgumentNullException.ThrowIfNull(configuration);

        services.AddOptions<MessagingOptions>()
            .Bind(configuration.GetSection(MessagingOptions.SectionName))
            .ValidateOnStart();
        services.AddSingleton<IValidateOptions<MessagingOptions>, MessagingOptionsValidator>();

        services.AddDbContext<MessagingDbContext>((provider, options) =>
            Configure(options, provider.GetRequiredService<NpgsqlConnection>()));

        // The module reads time only through TimeProvider, so the trace replay can set it (0013 D4).
        services.TryAddSingleton(TimeProvider.System);
        services.TryAddSingleton<IEmailSender, SmtpEmailSender>();

        // Registered by hand: the operations' constructors are internal (0016 D6: no scanning).
        services.AddScoped(p => new RequestMessage(p.GetRequiredService<MessagingDbContext>(), p.GetRequiredService<TimeProvider>()));
        services.AddScoped(p => new ClaimMessage(
            p.GetRequiredService<MessagingDbContext>(), p.GetRequiredService<TimeProvider>(), Options(p)));
        services.AddScoped(p => new SendMessage(
            p.GetRequiredService<MessagingDbContext>(), p.GetRequiredService<IEmailSender>(),
            p.GetRequiredService<TimeProvider>(), Options(p), p.GetRequiredService<ILogger<SendMessage>>()));
        services.AddScoped(p => new RecordOutcome(
            p.GetRequiredService<MessagingDbContext>(), p.GetRequiredService<TimeProvider>(), Options(p)));
        services.AddScoped(p => new ExpireLease(
            p.GetRequiredService<MessagingDbContext>(), p.GetRequiredService<TimeProvider>(), Options(p)));
        services.AddScoped(p => new MarkExpired(p.GetRequiredService<MessagingDbContext>(), p.GetRequiredService<TimeProvider>()));

        return services;
    }

    /// <summary>Runs the outbox worker in the app (0007 D4). With no SMTP host set it logs a
    /// warning and sends nothing.</summary>
    public static IServiceCollection AddMessagingWorker(this IServiceCollection services)
    {
        services.AddHostedService(p => new OutboxWorker(
            p.GetRequiredService<IServiceScopeFactory>(), p.GetRequiredService<IEmailSender>(),
            p.GetRequiredService<IOptions<MessagingOptions>>(), p.GetRequiredService<TimeProvider>(),
            p.GetRequiredService<ILogger<OutboxWorker>>()));
        return services;
    }

    /// <summary>
    /// Brings the <c>messaging</c> schema up to date. Only the <c>--migrate</c> deploy step calls
    /// this, connected as the migration user (0018); the app never does.
    /// </summary>
    public static async Task MigrateMessagingDatabaseAsync(this IServiceProvider services, CancellationToken cancellationToken = default)
    {
        var scope = services.CreateAsyncScope();
        await using (scope.ConfigureAwait(false))
        {
            var db = scope.ServiceProvider.GetRequiredService<MessagingDbContext>();
            await db.Database.MigrateAsync(cancellationToken).ConfigureAwait(false);
        }
    }

    private static MessagingOptions Options(IServiceProvider provider) =>
        provider.GetRequiredService<IOptions<MessagingOptions>>().Value;

    internal static DbContextOptionsBuilder Configure(DbContextOptionsBuilder options, DbConnection connection) =>
        options.UseNpgsql(connection, Npgsql);

    internal static DbContextOptionsBuilder<MessagingDbContext> Configure(
        DbContextOptionsBuilder<MessagingDbContext> options, string connectionString) =>
        options.UseNpgsql(connectionString, Npgsql);

    // The migrations history lives in the module's own schema (0016 D8).
    private static void Npgsql(NpgsqlDbContextOptionsBuilder npgsql) =>
        npgsql.MigrationsHistoryTable(MessagingDbContext.MigrationsHistoryTable, MessagingDbContext.Schema);
}
