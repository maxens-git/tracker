using System;
using Microsoft.EntityFrameworkCore.Metadata;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace TrackerApi.Migrations
{
    /// <inheritdoc />
    public partial class WatchlistReleaseTracking : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            // Le suivi des sorties est désormais dérivé de la watchlist : les médias
            // suivis manuellement qui n'y figuraient pas y sont ajoutés (avec leur date
            // de suivi comme date d'ajout) pour ne pas perdre leurs notifications.
            migrationBuilder.Sql(
                """
                INSERT INTO `UserMedia` (`TmdbId`, `MediaType`, `Seen`, `WatchCount`, `Liked`, `PosterPath`, `Title`, `AddedAt`)
                SELECT t.`TmdbId`, t.`MediaType`, 0, 0, 0, t.`PosterPath`, t.`Title`, t.`AddedAt`
                FROM `TrackedMediaReleases` t
                WHERE NOT EXISTS (
                    SELECT 1 FROM `UserMedia` m WHERE m.`TmdbId` = t.`TmdbId` AND m.`MediaType` = t.`MediaType`);
                """);
            migrationBuilder.Sql(
                """
                INSERT INTO `MediaListItems` (`MediaListId`, `TmdbId`, `MediaType`, `PosterPath`, `Title`, `AddedAt`)
                SELECT w.`Id`, t.`TmdbId`, t.`MediaType`, t.`PosterPath`, t.`Title`, t.`AddedAt`
                FROM `TrackedMediaReleases` t
                CROSS JOIN `MediaLists` w
                WHERE w.`IsSystem` = 1 AND w.`Name` = 'Watchlist'
                  AND NOT EXISTS (
                    SELECT 1 FROM `MediaListItems` i
                    WHERE i.`MediaListId` = w.`Id` AND i.`TmdbId` = t.`TmdbId` AND i.`MediaType` = t.`MediaType`);
                """);

            migrationBuilder.DropTable(
                name: "TrackedMediaReleases");

            migrationBuilder.AddColumn<DateOnly>(
                name: "ReleaseDate",
                table: "MediaListItems",
                type: "date",
                nullable: true);

            migrationBuilder.AddColumn<DateTime>(
                name: "ReleaseDateCheckedAt",
                table: "MediaListItems",
                type: "datetime(6)",
                nullable: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "ReleaseDate",
                table: "MediaListItems");

            migrationBuilder.DropColumn(
                name: "ReleaseDateCheckedAt",
                table: "MediaListItems");

            migrationBuilder.CreateTable(
                name: "TrackedMediaReleases",
                columns: table => new
                {
                    Id = table.Column<int>(type: "int", nullable: false)
                        .Annotation("MySql:ValueGenerationStrategy", MySqlValueGenerationStrategy.IdentityColumn),
                    AddedAt = table.Column<DateTime>(type: "datetime(6)", nullable: false),
                    MediaType = table.Column<int>(type: "int", nullable: false),
                    PosterPath = table.Column<string>(type: "varchar(500)", maxLength: 500, nullable: true)
                        .Annotation("MySql:CharSet", "utf8mb4"),
                    Title = table.Column<string>(type: "varchar(300)", maxLength: 300, nullable: false)
                        .Annotation("MySql:CharSet", "utf8mb4"),
                    TmdbId = table.Column<int>(type: "int", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_TrackedMediaReleases", x => x.Id);
                })
                .Annotation("MySql:CharSet", "utf8mb4");

            migrationBuilder.CreateIndex(
                name: "IX_TrackedMediaReleases_TmdbId_MediaType",
                table: "TrackedMediaReleases",
                columns: new[] { "TmdbId", "MediaType" },
                unique: true);
        }
    }
}
