using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace FoodDriveHQ.Messaging.Migrations;

/// <inheritdoc />
public partial class _20261221144206_AddHtmlBody : Migration
{
    /// <inheritdoc />
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.AddColumn<string>(
            name: "html_body",
            schema: "messaging",
            table: "messages",
            type: "text",
            nullable: true);
    }

    /// <inheritdoc />
    protected override void Down(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.DropColumn(
            name: "html_body",
            schema: "messaging",
            table: "messages");
    }
}
