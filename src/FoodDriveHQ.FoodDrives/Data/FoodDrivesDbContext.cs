using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.FoodDrives.Data;

/// <summary>
/// The FoodDrives module's tables, all in the <c>fooddrives</c> schema (0024 D2). Two things
/// EF Core can't express are written by hand in the migration: the row-level security policy on
/// <c>assignments</c>, and its foreign key to a user and their food drive together, which makes
/// Postgres enforce one person, one food drive.
/// </summary>
internal sealed class FoodDrivesDbContext(DbContextOptions<FoodDrivesDbContext> options) : DbContext(options)
{
    public const string Schema = "fooddrives";
    public const string MigrationsHistoryTable = "__ef_migrations_history";

    public DbSet<FoodDrive> FoodDrives => Set<FoodDrive>();
    public DbSet<User> Users => Set<User>();
    public DbSet<PlatformAdmin> PlatformAdmins => Set<PlatformAdmin>();
    public DbSet<Assignment> Assignments => Set<Assignment>();

    protected override void OnModelCreating(ModelBuilder modelBuilder)
    {
        modelBuilder.HasDefaultSchema(Schema);

        modelBuilder.Entity<FoodDrive>(drive =>
        {
            drive.ToTable("food_drives", t =>
            {
                t.HasCheckConstraint("ck_food_drives_name", "name = btrim(name) AND name <> ''");
                t.HasCheckConstraint("ck_food_drives_slug", $"slug ~ '{Slug.Pattern}' AND length(slug) <= {Slug.MaxLength}");
                t.HasCheckConstraint("ck_food_drives_phase", "phase IN ('OffSeason', 'Upcoming', 'Open', 'Closed')");
            });
            drive.HasKey(d => d.Id).HasName("pk_food_drives");
            drive.Property(d => d.Id).HasColumnName("id");
            drive.Property(d => d.Name).HasColumnName("name");
            drive.Property(d => d.Slug).HasColumnName("slug");
            drive.Property(d => d.Phase).HasColumnName("phase").HasConversion<string>();

            // Spec invariant slugsUnique; decides when two requests race (0024 D4).
            drive.HasIndex(d => d.Slug).IsUnique().HasDatabaseName("ux_food_drives_slug");
        });

        modelBuilder.Entity<User>(user =>
        {
            user.ToTable("users", t => t.HasCheckConstraint("ck_users_email_lower_case", "email = lower(email)"));
            user.HasKey(u => u.Id).HasName("pk_users");
            user.Property(u => u.Id).HasColumnName("id");
            user.Property(u => u.Email).HasColumnName("email");
            user.Property(u => u.FoodDriveId).HasColumnName("food_drive_id");

            user.HasIndex(u => u.Email).IsUnique().HasDatabaseName("ux_users_email");
            user.HasIndex(u => u.FoodDriveId).HasDatabaseName("ix_users_food_drive_id");
            // What assignments' foreign key points at.
            user.HasIndex(u => new { u.Id, u.FoodDriveId }).IsUnique().HasDatabaseName("ux_users_id_food_drive_id");
            user.HasOne<FoodDrive>().WithMany().HasForeignKey(u => u.FoodDriveId)
                .OnDelete(DeleteBehavior.NoAction).HasConstraintName("fk_users_food_drive");
        });

        modelBuilder.Entity<PlatformAdmin>(admin =>
        {
            admin.ToTable("platform_admins");
            admin.HasKey(a => a.UserId).HasName("pk_platform_admins");
            admin.Property(a => a.UserId).HasColumnName("user_id").ValueGeneratedNever();
            admin.HasOne<User>().WithOne().HasForeignKey<PlatformAdmin>(a => a.UserId)
                .OnDelete(DeleteBehavior.NoAction).HasConstraintName("fk_platform_admins_user");
        });

        modelBuilder.Entity<Assignment>(assignment =>
        {
            assignment.ToTable("assignments", t =>
            {
                t.HasCheckConstraint("ck_assignments_role", "role IN ('FoodDriveAdmin', 'FoodDriveViewer', 'Staff')");
                t.HasCheckConstraint("ck_assignments_staff_active", "(role = 'Staff') = (staff_active IS NOT NULL)");
            });
            assignment.HasKey(a => a.Id).HasName("pk_assignments");
            assignment.Property(a => a.Id).HasColumnName("id");
            assignment.Property(a => a.UserId).HasColumnName("user_id");
            assignment.Property(a => a.FoodDriveId).HasColumnName("food_drive_id");
            assignment.Property(a => a.Role).HasColumnName("role").HasConversion<string>();
            assignment.Property(a => a.StaffActive).HasColumnName("staff_active");

            assignment.HasIndex(a => new { a.UserId, a.FoodDriveId, a.Role }).IsUnique().HasDatabaseName("ux_assignments_user_role");
            assignment.HasIndex(a => a.FoodDriveId).HasDatabaseName("ix_assignments_food_drive_id");
        });
    }
}
