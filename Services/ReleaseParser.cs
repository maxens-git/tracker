using System.Text.RegularExpressions;
using Tracker.ModelsDTO;

namespace Tracker.Services;

/// <summary>
/// Extrait d'un nom de release (« Film.2024.MULTI.1080p.WEB-DL.x265-GRP ») les infos utiles
/// à l'affichage et au choix automatique : résolution, HDR, codec, langue, source, pack de saison.
/// Heuristique volontairement simple : un nom illisible donne juste des champs vides.
/// </summary>
public static partial class ReleaseParser
{
    public static ReleaseInfoDto Parse(string title)
    {
        string t = title ?? "";
        return new ReleaseInfoDto(
            Resolution: ParseResolution(t),
            Hdr: HdrPattern().IsMatch(t),
            Codec: ParseCodec(t),
            Language: ParseLanguage(t),
            Source: ParseSource(t),
            SeasonPack: SeasonPackPattern().IsMatch(t) && !EpisodePattern().IsMatch(t));
    }

    /// <summary>Saison couverte par un pack (« S02 », « Saison 2 »), ou null.</summary>
    public static int? PackSeason(string title)
    {
        Match m = SeasonPackPattern().Match(title ?? "");
        return m.Success && !EpisodePattern().IsMatch(title ?? "") ? int.Parse(m.Groups["s"].Value) : null;
    }

    private static string? ParseResolution(string t)
    {
        if (Res2160().IsMatch(t)) return "2160p";
        if (Res1080().IsMatch(t)) return "1080p";
        if (Res720().IsMatch(t)) return "720p";
        if (Res480().IsMatch(t)) return "480p";
        return null;
    }

    private static string? ParseCodec(string t)
    {
        if (HevcPattern().IsMatch(t)) return "HEVC";
        if (Av1Pattern().IsMatch(t)) return "AV1";
        if (AvcPattern().IsMatch(t)) return "H.264";
        return null;
    }

    private static string? ParseLanguage(string t)
    {
        if (MultiPattern().IsMatch(t)) return "MULTI";
        if (VostfrPattern().IsMatch(t)) return "VOSTFR";
        if (VfPattern().IsMatch(t)) return "VF";
        return null;
    }

    private static string? ParseSource(string t)
    {
        if (RemuxPattern().IsMatch(t)) return "REMUX";
        if (BluRayPattern().IsMatch(t)) return "BluRay";
        if (WebDlPattern().IsMatch(t)) return "WEB-DL";
        if (WebRipPattern().IsMatch(t)) return "WEBRip";
        if (HdtvPattern().IsMatch(t)) return "HDTV";
        return null;
    }

    // Séparateurs usuels des noms de release : . _ - espace crochets parenthèses.
    private const string B = @"(?:^|[\s._\-\[\(])";
    private const string E = @"(?=$|[\s._\-\]\)])";

    [GeneratedRegex(B + @"(?:2160p|4k|uhd)" + E, RegexOptions.IgnoreCase)] private static partial Regex Res2160();
    [GeneratedRegex(B + @"1080[pi]" + E, RegexOptions.IgnoreCase)] private static partial Regex Res1080();
    [GeneratedRegex(B + @"720p" + E, RegexOptions.IgnoreCase)] private static partial Regex Res720();
    [GeneratedRegex(B + @"(?:480p|576p|dvdrip)" + E, RegexOptions.IgnoreCase)] private static partial Regex Res480();
    [GeneratedRegex(B + @"(?:hdr10\+?|hdr|dv|dovi|dolby[\s._]?vision)" + E, RegexOptions.IgnoreCase)] private static partial Regex HdrPattern();
    [GeneratedRegex(B + @"(?:x265|h\.?265|hevc)" + E, RegexOptions.IgnoreCase)] private static partial Regex HevcPattern();
    [GeneratedRegex(B + @"av1" + E, RegexOptions.IgnoreCase)] private static partial Regex Av1Pattern();
    [GeneratedRegex(B + @"(?:x264|h\.?264|avc)" + E, RegexOptions.IgnoreCase)] private static partial Regex AvcPattern();
    [GeneratedRegex(B + @"multi(?:[\s._-]?(?:vff|vfq|vfi|truefrench))?" + E, RegexOptions.IgnoreCase)] private static partial Regex MultiPattern();
    [GeneratedRegex(B + @"(?:vostfr|subfrench)" + E, RegexOptions.IgnoreCase)] private static partial Regex VostfrPattern();
    [GeneratedRegex(B + @"(?:truefrench|french|vff|vfq|vfi|vf2|vf)" + E, RegexOptions.IgnoreCase)] private static partial Regex VfPattern();
    [GeneratedRegex(B + @"remux" + E, RegexOptions.IgnoreCase)] private static partial Regex RemuxPattern();
    [GeneratedRegex(B + @"(?:blu[\s._-]?ray|bdrip|brrip|bdlight)" + E, RegexOptions.IgnoreCase)] private static partial Regex BluRayPattern();
    [GeneratedRegex(B + @"web[\s._-]?dl" + E, RegexOptions.IgnoreCase)] private static partial Regex WebDlPattern();
    [GeneratedRegex(B + @"(?:web[\s._-]?rip|web)" + E, RegexOptions.IgnoreCase)] private static partial Regex WebRipPattern();
    [GeneratedRegex(B + @"hdtv" + E, RegexOptions.IgnoreCase)] private static partial Regex HdtvPattern();
    [GeneratedRegex(B + @"(?:s(?<s>\d{1,2})|saison[\s._-]?(?<s>\d{1,2})|season[\s._-]?(?<s>\d{1,2}))" + E, RegexOptions.IgnoreCase)] private static partial Regex SeasonPackPattern();
    [GeneratedRegex(@"s\d{1,2}[\s._-]?e\d{1,3}|(?:^|[^a-z0-9])\d{1,2}x\d{2,3}(?![0-9])", RegexOptions.IgnoreCase)] private static partial Regex EpisodePattern();
}
