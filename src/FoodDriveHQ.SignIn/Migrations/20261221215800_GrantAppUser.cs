using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace FoodDriveHQ.SignIn.Migrations;

/// <inheritdoc />
public partial class _20261221215800_GrantAppUser : Migration
{
    /// <inheritdoc />
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        // What the app's own database user may do (0018 D2): use the rows, never change the schema.
        migrationBuilder.Sql("""
            GRANT USAGE ON SCHEMA signin TO fooddrivehq_app;
            GRANT SELECT, INSERT, UPDATE, DELETE ON signin.codes, signin.code_requests, signin.sessions, signin.data_protection_keys TO fooddrivehq_app;
            """);
    }

    /// <inheritdoc />
    protected override void Down(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.Sql("""
            REVOKE ALL ON signin.codes, signin.code_requests, signin.sessions, signin.data_protection_keys FROM fooddrivehq_app;
            REVOKE ALL ON SCHEMA signin FROM fooddrivehq_app;
            """);
    }
}
