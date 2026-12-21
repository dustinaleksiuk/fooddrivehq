using Microsoft.AspNetCore.DataProtection.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.SignIn.Data;

/// <summary>
/// The sign-in module's tables, all in the <c>signin</c> schema (0016 D5, D8). Names are
/// mapped by hand to snake_case so the SQL reads like ordinary Postgres.
/// </summary>
internal sealed class SignInDbContext(DbContextOptions<SignInDbContext> options) : DbContext(options), IDataProtectionKeyContext
{
    public const string Schema = "signin";
    public const string MigrationsHistoryTable = "__ef_migrations_history";

    public DbSet<Code> Codes => Set<Code>();
    public DbSet<CodeRequest> CodeRequests => Set<CodeRequest>();
    public DbSet<Session> Sessions => Set<Session>();

    /// <summary>ASP.NET Core's Data Protection keys, which protect form tokens and, later, the
    /// Google and Microsoft redirects (0017 D7). In Postgres, so they survive restarts and
    /// deploys; rows are written and read by ASP.NET Core itself.</summary>
    public DbSet<DataProtectionKey> DataProtectionKeys => Set<DataProtectionKey>();

    protected override void OnModelCreating(ModelBuilder modelBuilder)
    {
        modelBuilder.HasDefaultSchema(Schema);

        modelBuilder.Entity<Code>(code =>
        {
            code.ToTable("codes", t =>
            {
                t.HasCheckConstraint("ck_codes_email_lower_case", "email = lower(email)");
                t.HasCheckConstraint("ck_codes_digits", "digits ~ '^[0-9]{6}$'");
                t.HasCheckConstraint("ck_codes_tries", "tries >= 0");
                t.HasCheckConstraint("ck_codes_status", "status IN ('Waiting', 'Used', 'Cancelled', 'Dead')");
            });
            code.HasKey(c => c.Id).HasName("pk_codes");
            code.Property(c => c.Id).HasColumnName("id");
            code.Property(c => c.Email).HasColumnName("email");
            code.Property(c => c.Digits).HasColumnName("digits");
            code.Property(c => c.IssuedAt).HasColumnName("issued_at");
            code.Property(c => c.Tries).HasColumnName("tries");
            code.Property(c => c.Status).HasColumnName("status").HasConversion<string>();
            code.Property(c => c.Version).IsRowVersion();

            // 0017 D3, spec invariant oneWaitingCodePerEmail: at most one waiting code per email,
            // enforced by the database (0013 D6), even for two requests at the same moment.
            code.HasIndex(c => c.Email)
                .IsUnique()
                .HasFilter("status = 'Waiting'")
                .HasDatabaseName("ux_codes_one_waiting_per_email");
        });

        modelBuilder.Entity<CodeRequest>(request =>
        {
            request.ToTable("code_requests", t =>
                t.HasCheckConstraint("ck_code_requests_email_lower_case", "email = lower(email)"));
            request.HasKey(r => r.Id).HasName("pk_code_requests");
            request.Property(r => r.Id).HasColumnName("id");
            request.Property(r => r.Email).HasColumnName("email");
            request.Property(r => r.IpAddress).HasColumnName("ip_address");
            request.Property(r => r.RequestedAt).HasColumnName("requested_at");

            // The two hourly limits count recent requests by email and by IP address (0017 D4).
            request.HasIndex(r => new { r.Email, r.RequestedAt }).HasDatabaseName("ix_code_requests_email");
            request.HasIndex(r => new { r.IpAddress, r.RequestedAt }).HasDatabaseName("ix_code_requests_ip_address");
        });

        modelBuilder.Entity<Session>(session =>
        {
            session.ToTable("sessions", t =>
            {
                t.HasCheckConstraint("ck_sessions_email_lower_case", "email = lower(email)");
                t.HasCheckConstraint("ck_sessions_token_hash_length", "length(token_hash) = 32");
            });
            session.HasKey(s => s.Id).HasName("pk_sessions");
            session.Property(s => s.Id).HasColumnName("id");
            session.Property(s => s.TokenHash).HasColumnName("token_hash");
            session.Property(s => s.Email).HasColumnName("email");
            session.Property(s => s.CreatedAt).HasColumnName("created_at");
            session.Property(s => s.LastUsedAt).HasColumnName("last_used_at");
            session.Property(s => s.EndedAt).HasColumnName("ended_at");

            session.HasIndex(s => s.TokenHash).IsUnique().HasDatabaseName("ux_sessions_token_hash");
        });

        modelBuilder.Entity<DataProtectionKey>(key =>
        {
            key.ToTable("data_protection_keys");
            key.HasKey(k => k.Id).HasName("pk_data_protection_keys");
            key.Property(k => k.Id).HasColumnName("id");
            key.Property(k => k.FriendlyName).HasColumnName("friendly_name");
            key.Property(k => k.Xml).HasColumnName("xml");
        });
    }
}
