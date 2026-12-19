using System;
using System.Net;
using Microsoft.EntityFrameworkCore.Migrations;
using Npgsql.EntityFrameworkCore.PostgreSQL.Metadata;

#nullable disable

namespace FoodDriveHQ.SignIn.Migrations
{
    /// <inheritdoc />
    public partial class CreateSignInTables : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.EnsureSchema(
                name: "signin");

            migrationBuilder.CreateTable(
                name: "code_requests",
                schema: "signin",
                columns: table => new
                {
                    id = table.Column<long>(type: "bigint", nullable: false)
                        .Annotation("Npgsql:ValueGenerationStrategy", NpgsqlValueGenerationStrategy.IdentityByDefaultColumn),
                    email = table.Column<string>(type: "text", nullable: false),
                    ip_address = table.Column<IPAddress>(type: "inet", nullable: true),
                    requested_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_code_requests", x => x.id);
                    table.CheckConstraint("ck_code_requests_email_lower_case", "email = lower(email)");
                });

            migrationBuilder.CreateTable(
                name: "codes",
                schema: "signin",
                columns: table => new
                {
                    id = table.Column<long>(type: "bigint", nullable: false)
                        .Annotation("Npgsql:ValueGenerationStrategy", NpgsqlValueGenerationStrategy.IdentityByDefaultColumn),
                    email = table.Column<string>(type: "text", nullable: false),
                    digits = table.Column<string>(type: "text", nullable: false),
                    issued_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    tries = table.Column<int>(type: "integer", nullable: false),
                    status = table.Column<string>(type: "text", nullable: false),
                    xmin = table.Column<uint>(type: "xid", rowVersion: true, nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_codes", x => x.id);
                    table.CheckConstraint("ck_codes_digits", "digits ~ '^[0-9]{6}$'");
                    table.CheckConstraint("ck_codes_email_lower_case", "email = lower(email)");
                    table.CheckConstraint("ck_codes_status", "status IN ('Waiting', 'Used', 'Cancelled', 'Dead')");
                    table.CheckConstraint("ck_codes_tries", "tries >= 0");
                });

            migrationBuilder.CreateTable(
                name: "sessions",
                schema: "signin",
                columns: table => new
                {
                    id = table.Column<long>(type: "bigint", nullable: false)
                        .Annotation("Npgsql:ValueGenerationStrategy", NpgsqlValueGenerationStrategy.IdentityByDefaultColumn),
                    token_hash = table.Column<byte[]>(type: "bytea", nullable: false),
                    email = table.Column<string>(type: "text", nullable: false),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    last_used_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    ended_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_sessions", x => x.id);
                    table.CheckConstraint("ck_sessions_email_lower_case", "email = lower(email)");
                    table.CheckConstraint("ck_sessions_token_hash_length", "length(token_hash) = 32");
                });

            migrationBuilder.CreateIndex(
                name: "ix_code_requests_email",
                schema: "signin",
                table: "code_requests",
                columns: new[] { "email", "requested_at" });

            migrationBuilder.CreateIndex(
                name: "ix_code_requests_ip_address",
                schema: "signin",
                table: "code_requests",
                columns: new[] { "ip_address", "requested_at" });

            migrationBuilder.CreateIndex(
                name: "ux_codes_one_waiting_per_email",
                schema: "signin",
                table: "codes",
                column: "email",
                unique: true,
                filter: "status = 'Waiting'");

            migrationBuilder.CreateIndex(
                name: "ux_sessions_token_hash",
                schema: "signin",
                table: "sessions",
                column: "token_hash",
                unique: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "code_requests",
                schema: "signin");

            migrationBuilder.DropTable(
                name: "codes",
                schema: "signin");

            migrationBuilder.DropTable(
                name: "sessions",
                schema: "signin");
        }
    }
}
