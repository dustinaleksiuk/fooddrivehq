using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace FoodDriveHQ.Messaging.Migrations;

/// <inheritdoc />
public partial class _20261221215803_GrantAppUser : Migration
{
    /// <inheritdoc />
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        // What the app's own database user may do (0018 D2): use the rows, never change the schema.
        migrationBuilder.Sql("""
            GRANT USAGE ON SCHEMA messaging TO fooddrivehq_app;
            GRANT SELECT, INSERT, UPDATE, DELETE ON messaging.messages TO fooddrivehq_app;
            GRANT USAGE ON SEQUENCE messaging.lease_tokens TO fooddrivehq_app;
            """);
    }

    /// <inheritdoc />
    protected override void Down(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.Sql("""
            REVOKE ALL ON SEQUENCE messaging.lease_tokens FROM fooddrivehq_app;
            REVOKE ALL ON messaging.messages FROM fooddrivehq_app;
            REVOKE ALL ON SCHEMA messaging FROM fooddrivehq_app;
            """);
    }
}
