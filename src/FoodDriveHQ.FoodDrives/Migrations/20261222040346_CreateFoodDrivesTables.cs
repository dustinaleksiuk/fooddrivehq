using Microsoft.EntityFrameworkCore.Migrations;
using Npgsql.EntityFrameworkCore.PostgreSQL.Metadata;

#nullable disable

namespace FoodDriveHQ.FoodDrives.Migrations;

/// <inheritdoc />
public partial class _20261222040346_CreateFoodDrivesTables : Migration
{
    /// <inheritdoc />
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.EnsureSchema(
            name: "fooddrives");

        migrationBuilder.CreateTable(
            name: "assignments",
            schema: "fooddrives",
            columns: table => new
            {
                id = table.Column<long>(type: "bigint", nullable: false)
                    .Annotation("Npgsql:ValueGenerationStrategy", NpgsqlValueGenerationStrategy.IdentityByDefaultColumn),
                user_id = table.Column<long>(type: "bigint", nullable: false),
                food_drive_id = table.Column<long>(type: "bigint", nullable: false),
                role = table.Column<string>(type: "text", nullable: false),
                staff_active = table.Column<bool>(type: "boolean", nullable: true)
            },
            constraints: table =>
            {
                table.PrimaryKey("pk_assignments", x => x.id);
                table.CheckConstraint("ck_assignments_role", "role IN ('FoodDriveAdmin', 'FoodDriveViewer', 'Staff')");
                table.CheckConstraint("ck_assignments_staff_active", "(role = 'Staff') = (staff_active IS NOT NULL)");
            });

        migrationBuilder.CreateTable(
            name: "food_drives",
            schema: "fooddrives",
            columns: table => new
            {
                id = table.Column<long>(type: "bigint", nullable: false)
                    .Annotation("Npgsql:ValueGenerationStrategy", NpgsqlValueGenerationStrategy.IdentityByDefaultColumn),
                name = table.Column<string>(type: "text", nullable: false),
                slug = table.Column<string>(type: "text", nullable: false),
                phase = table.Column<string>(type: "text", nullable: false)
            },
            constraints: table =>
            {
                table.PrimaryKey("pk_food_drives", x => x.id);
                table.CheckConstraint("ck_food_drives_name", "name = btrim(name) AND name <> ''");
                table.CheckConstraint("ck_food_drives_phase", "phase IN ('OffSeason', 'Upcoming', 'Open', 'Closed')");
                table.CheckConstraint("ck_food_drives_slug", "slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$' AND length(slug) <= 50");
            });

        migrationBuilder.CreateTable(
            name: "users",
            schema: "fooddrives",
            columns: table => new
            {
                id = table.Column<long>(type: "bigint", nullable: false)
                    .Annotation("Npgsql:ValueGenerationStrategy", NpgsqlValueGenerationStrategy.IdentityByDefaultColumn),
                email = table.Column<string>(type: "text", nullable: false),
                food_drive_id = table.Column<long>(type: "bigint", nullable: true)
            },
            constraints: table =>
            {
                table.PrimaryKey("pk_users", x => x.id);
                table.CheckConstraint("ck_users_email_lower_case", "email = lower(email)");
                table.ForeignKey(
                    name: "fk_users_food_drive",
                    column: x => x.food_drive_id,
                    principalSchema: "fooddrives",
                    principalTable: "food_drives",
                    principalColumn: "id");
            });

        migrationBuilder.CreateTable(
            name: "platform_admins",
            schema: "fooddrives",
            columns: table => new
            {
                user_id = table.Column<long>(type: "bigint", nullable: false)
            },
            constraints: table =>
            {
                table.PrimaryKey("pk_platform_admins", x => x.user_id);
                table.ForeignKey(
                    name: "fk_platform_admins_user",
                    column: x => x.user_id,
                    principalSchema: "fooddrives",
                    principalTable: "users",
                    principalColumn: "id");
            });

        migrationBuilder.CreateIndex(
            name: "ix_assignments_food_drive_id",
            schema: "fooddrives",
            table: "assignments",
            column: "food_drive_id");

        migrationBuilder.CreateIndex(
            name: "ux_assignments_user_role",
            schema: "fooddrives",
            table: "assignments",
            columns: new[] { "user_id", "food_drive_id", "role" },
            unique: true);

        migrationBuilder.CreateIndex(
            name: "ux_food_drives_slug",
            schema: "fooddrives",
            table: "food_drives",
            column: "slug",
            unique: true);

        migrationBuilder.CreateIndex(
            name: "ix_users_food_drive_id",
            schema: "fooddrives",
            table: "users",
            column: "food_drive_id");

        migrationBuilder.CreateIndex(
            name: "ux_users_email",
            schema: "fooddrives",
            table: "users",
            column: "email",
            unique: true);

        migrationBuilder.CreateIndex(
            name: "ux_users_id_food_drive_id",
            schema: "fooddrives",
            table: "users",
            columns: new[] { "id", "food_drive_id" },
            unique: true);

        // Written by hand, because EF Core can't express them (0024 D2, D5).
        migrationBuilder.Sql("""
            -- A role is held by someone who is in that food drive: one person, one food drive (0001).
            ALTER TABLE fooddrives.assignments ADD CONSTRAINT fk_assignments_user_in_food_drive
                FOREIGN KEY (user_id, food_drive_id) REFERENCES fooddrives.users (id, food_drive_id);

            -- The app sees and writes only the rows of the food drive it set for the transaction,
            -- and none with nothing set. (Once set, the setting is '' afterwards, not absent.)
            ALTER TABLE fooddrives.assignments ENABLE ROW LEVEL SECURITY;
            CREATE POLICY food_drive_isolation ON fooddrives.assignments
                USING (food_drive_id = NULLIF(current_setting('app.food_drive_id', true), '')::bigint)
                WITH CHECK (food_drive_id = NULLIF(current_setting('app.food_drive_id', true), '')::bigint);

            -- What the app's own database user may do (0018 D2).
            GRANT USAGE ON SCHEMA fooddrives TO fooddrivehq_app;
            GRANT SELECT, INSERT, UPDATE, DELETE
                ON fooddrives.food_drives, fooddrives.users, fooddrives.platform_admins, fooddrives.assignments
                TO fooddrivehq_app;
            """);
    }

    /// <inheritdoc />
    protected override void Down(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.DropTable(
            name: "assignments",
            schema: "fooddrives");

        migrationBuilder.DropTable(
            name: "platform_admins",
            schema: "fooddrives");

        migrationBuilder.DropTable(
            name: "users",
            schema: "fooddrives");

        migrationBuilder.DropTable(
            name: "food_drives",
            schema: "fooddrives");

        migrationBuilder.Sql("REVOKE ALL ON SCHEMA fooddrives FROM fooddrivehq_app;");
    }
}
