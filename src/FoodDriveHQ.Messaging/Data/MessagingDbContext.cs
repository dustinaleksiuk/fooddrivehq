using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.Messaging.Data;

/// <summary>
/// The messaging module's tables, all in the <c>messaging</c> schema (0016 D5, D8). Names are
/// mapped by hand to snake_case so the SQL reads like ordinary Postgres.
/// </summary>
internal sealed class MessagingDbContext(DbContextOptions<MessagingDbContext> options) : DbContext(options)
{
    public const string Schema = "messaging";
    public const string MigrationsHistoryTable = "__ef_migrations_history";

    /// <summary>Lease tokens count up from 1, like the spec's <c>nextToken</c>.</summary>
    public const string LeaseTokenSequence = "lease_tokens";

    public DbSet<Message> Messages => Set<Message>();

    protected override void OnModelCreating(ModelBuilder modelBuilder)
    {
        modelBuilder.HasDefaultSchema(Schema);

        modelBuilder.HasSequence<long>(LeaseTokenSequence);

        modelBuilder.Entity<Message>(message =>
        {
            message.ToTable("messages", t =>
            {
                t.HasCheckConstraint("ck_messages_status", "status IN ('Pending', 'InFlight', 'Sent', 'Failed', 'Expired')");
                t.HasCheckConstraint("ck_messages_attempts", "attempts >= 0");
                // A message is sent only by an attempt, so a sent message used at least one.
                t.HasCheckConstraint("ck_messages_sent_after_an_attempt", "status <> 'Sent' OR attempts >= 1");
                // A lease exists exactly while the message is in flight.
                t.HasCheckConstraint("ck_messages_lease_while_in_flight",
                    "(status = 'InFlight') = (lease_token IS NOT NULL AND lease_until IS NOT NULL)");
            });
            message.HasKey(m => m.Id).HasName("pk_messages");
            message.Property(m => m.Id).HasColumnName("id");
            message.Property(m => m.Kind).HasColumnName("kind");
            message.Property(m => m.ToAddress).HasColumnName("to_address");
            message.Property(m => m.Subject).HasColumnName("subject");
            message.Property(m => m.Body).HasColumnName("body");
            message.Property(m => m.HtmlBody).HasColumnName("html_body");
            message.Property(m => m.RequestedAt).HasColumnName("requested_at");
            message.Property(m => m.ExpiresAt).HasColumnName("expires_at");
            message.Property(m => m.Status).HasColumnName("status").HasConversion<string>();
            message.Property(m => m.Attempts).HasColumnName("attempts");
            message.Property(m => m.LeaseToken).HasColumnName("lease_token");
            message.Property(m => m.LeaseUntil).HasColumnName("lease_until");
            message.Property(m => m.NotBefore).HasColumnName("not_before");
            message.Property(m => m.LastError).HasColumnName("last_error");

            // Spec invariant oneHolderPerLease: a lease token belongs to one message at a time
            // (0013 D6). Tokens come from a sequence, so they are never reused anyway.
            message.HasIndex(m => m.LeaseToken).IsUnique().HasDatabaseName("ux_messages_lease_token");

            // The worker looks for pending messages, oldest first.
            message.HasIndex(m => new { m.Status, m.Id }).HasDatabaseName("ix_messages_status");
        });
    }
}
