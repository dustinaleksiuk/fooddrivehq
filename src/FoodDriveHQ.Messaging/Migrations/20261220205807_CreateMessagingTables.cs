using System;
using Microsoft.EntityFrameworkCore.Migrations;
using Npgsql.EntityFrameworkCore.PostgreSQL.Metadata;

#nullable disable

namespace FoodDriveHQ.Messaging.Migrations;

/// <inheritdoc />
public partial class _20261220205807_CreateMessagingTables : Migration
{
    /// <inheritdoc />
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.EnsureSchema(
            name: "messaging");

        migrationBuilder.CreateSequence(
            name: "lease_tokens",
            schema: "messaging");

        migrationBuilder.CreateTable(
            name: "messages",
            schema: "messaging",
            columns: table => new
            {
                id = table.Column<long>(type: "bigint", nullable: false)
                    .Annotation("Npgsql:ValueGenerationStrategy", NpgsqlValueGenerationStrategy.IdentityByDefaultColumn),
                kind = table.Column<string>(type: "text", nullable: false),
                to_address = table.Column<string>(type: "text", nullable: false),
                subject = table.Column<string>(type: "text", nullable: false),
                body = table.Column<string>(type: "text", nullable: false),
                requested_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                expires_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                status = table.Column<string>(type: "text", nullable: false),
                attempts = table.Column<int>(type: "integer", nullable: false),
                lease_token = table.Column<long>(type: "bigint", nullable: true),
                lease_until = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                not_before = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                last_error = table.Column<string>(type: "text", nullable: true)
            },
            constraints: table =>
            {
                table.PrimaryKey("pk_messages", x => x.id);
                table.CheckConstraint("ck_messages_attempts", "attempts >= 0");
                table.CheckConstraint("ck_messages_lease_while_in_flight", "(status = 'InFlight') = (lease_token IS NOT NULL AND lease_until IS NOT NULL)");
                table.CheckConstraint("ck_messages_sent_after_an_attempt", "status <> 'Sent' OR attempts >= 1");
                table.CheckConstraint("ck_messages_status", "status IN ('Pending', 'InFlight', 'Sent', 'Failed', 'Expired')");
            });

        migrationBuilder.CreateIndex(
            name: "ix_messages_status",
            schema: "messaging",
            table: "messages",
            columns: new[] { "status", "id" });

        migrationBuilder.CreateIndex(
            name: "ux_messages_lease_token",
            schema: "messaging",
            table: "messages",
            column: "lease_token",
            unique: true);
    }

    /// <inheritdoc />
    protected override void Down(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.DropTable(
            name: "messages",
            schema: "messaging");

        migrationBuilder.DropSequence(
            name: "lease_tokens",
            schema: "messaging");
    }
}
