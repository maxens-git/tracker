//
//  PlaybackModels.swift
//  Tracker
//
//  Streaming d'un torrent débridé et reprise de lecture synchronisée avec le web.
//  Miroir des DTO `PlaybackDtos.cs` du backend.
//

import Foundation

/// Position de lecture enregistrée. `seasonNumber` / `episodeNumber` sont nil pour un film.
struct PlaybackProgress: Codable, Identifiable, Hashable {
    let id: Int
    let tmdbId: Int
    let mediaType: MediaType
    let seasonNumber: Int?
    let episodeNumber: Int?
    let positionSeconds: Double
    let durationSeconds: Double
    let magnet: String
    let fileName: String
    let title: String?
    let posterPath: String?
    let completed: Bool

    /// Lecture commencée et pas terminée : on peut proposer « Reprendre ».
    var isResumable: Bool { !completed && positionSeconds > 5 }

    /// Part regardée, entre 0 et 1.
    var fraction: Double {
        durationSeconds > 0 ? min(1, max(0, positionSeconds / durationSeconds)) : 0
    }
}

struct SavePlaybackProgressRequest: Encodable {
    let tmdbId: Int
    let mediaType: MediaType
    let seasonNumber: Int?
    let episodeNumber: Int?
    let positionSeconds: Double
    let durationSeconds: Double
    let magnet: String
    let fileName: String
    let title: String?
    let posterPath: String?
    let runtime: Int?
}

struct SavePlaybackProgressResult: Decodable {
    let progress: PlaybackProgress
    /// Vrai si ce point de sauvegarde a fait passer le média en « vu » (seuil des 90 %).
    let markedSeen: Bool
}

struct StreamResolveRequest: Encodable {
    let magnet: String
    var fileName: String? = nil
    var seasonNumber: Int? = nil
    var episodeNumber: Int? = nil
}

/// Infos extraites du nom de release par le backend (champs nil si non reconnus).
struct ReleaseInfo: Codable, Hashable {
    let resolution: String?
    let hdr: Bool
    let codec: String?
    let language: String?
    let source: String?
    let seasonPack: Bool

    /// Étiquettes à afficher, les plus importantes d'abord.
    var tags: [(label: String, strong: Bool)] {
        var tags: [(label: String, strong: Bool)] = []
        if let resolution { tags.append((resolution, true)) }
        if hdr { tags.append(("HDR", true)) }
        if let language { tags.append((language, true)) }
        if let codec { tags.append((codec, false)) }
        if let source { tags.append((source, false)) }
        if seasonPack { tags.append(("Saison complète", false)) }
        return tags
    }
}

/// Lecture en un clic : le backend choisit la meilleure source en cache.
struct AutoPlayRequest: Encodable {
    let tmdbId: Int
    let mediaType: MediaType
    let title: String
    let year: String?
    let seasonNumber: Int?
    let episodeNumber: Int?
    var originalTitle: String? = nil
}

struct AutoPlayResult: Decodable {
    let magnet: String
    let releaseTitle: String
    let release: ReleaseInfo
    let stream: StreamResolveResult
}

struct StreamResolveResult: Decodable {
    let directLink: String
    let fileName: String
    let size: Int64
    let videoFiles: [DebridFile]
}

/// Ce qu'on veut regarder : un film, ou un épisode précis d'une série.
struct StreamTarget: Identifiable, Hashable {
    let tmdbId: Int
    let mediaType: MediaType
    let title: String
    let year: String?
    var seasonNumber: Int? = nil
    var episodeNumber: Int? = nil
    var episodeName: String? = nil
    var posterPath: String? = nil
    var runtime: Int? = nil
    /// Titre en VO : utilisé pour chercher les sources (voir `searchTitle`).
    var originalTitle: String? = nil

    var id: String { "\(mediaType.rawValue)-\(tmdbId)-\(seasonNumber ?? 0)-\(episodeNumber ?? 0)" }

    var isEpisode: Bool { episodeNumber != nil }

    /// « S01E02 », nil pour un film.
    var episodeCode: String? {
        guard let episodeNumber else { return nil }
        return String(format: "S%02dE%02d", seasonNumber ?? 0, episodeNumber)
    }

    /// Titre à chercher : l'original s'il est en alphabet latin (les releases le reprennent :
    /// « Only Murders in the Building » plutôt que le titre français), sinon le titre traduit
    /// (un titre japonais ou coréen ne correspond à aucun nom de release).
    var searchTitle: String {
        guard let original = originalTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !original.isEmpty else { return title }
        let latin = original.unicodeScalars.allSatisfy {
            $0.value < 0x250 || CharacterSet.whitespaces.contains($0) ||
                CharacterSet.punctuationCharacters.contains($0) || CharacterSet.symbols.contains($0)
        }
        return latin ? original : title
    }

    /// Recherche Prowlarr par défaut : « Titre 2024 » ou « Titre S01E02 » (titre original de préférence).
    var defaultQuery: String {
        if let episodeCode { return "\(searchTitle) \(episodeCode)" }
        return [searchTitle, year].compactMap { $0 }.joined(separator: " ")
    }

    var seasonPackQuery: String { String(format: "%@ S%02d", searchTitle, seasonNumber ?? 0) }

    func matches(_ progress: PlaybackProgress) -> Bool {
        progress.seasonNumber == seasonNumber && progress.episodeNumber == episodeNumber
    }

    /// Titre affiché par le lecteur : « Série · S01E02 · Nom de l'épisode ».
    var displayTitle: String {
        [title, episodeCode, episodeName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Cible correspondant à une position enregistrée (reprise depuis l'accueil).
    init(progress: PlaybackProgress) {
        self.init(tmdbId: progress.tmdbId, mediaType: progress.mediaType, title: progress.title ?? "",
                  year: nil, seasonNumber: progress.seasonNumber, episodeNumber: progress.episodeNumber,
                  posterPath: progress.posterPath)
    }

    init(tmdbId: Int, mediaType: MediaType, title: String, year: String?,
         seasonNumber: Int? = nil, episodeNumber: Int? = nil, episodeName: String? = nil,
         posterPath: String? = nil, runtime: Int? = nil, originalTitle: String? = nil) {
        self.tmdbId = tmdbId
        self.mediaType = mediaType
        self.title = title
        self.year = year
        self.seasonNumber = seasonNumber
        self.episodeNumber = episodeNumber
        self.episodeName = episodeName
        self.posterPath = posterPath
        self.runtime = runtime
        self.originalTitle = originalTitle
    }
}

enum Timecode {
    /// « 42:13 » ou « 1:05:09 ».
    static func string(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

// MARK: - Pistes préférées du lecteur

/// Langues proposées pour l'audio et les sous-titres (miroir de `StreamTranscoder.LanguageCodes`).
nonisolated struct TrackLanguage: Sendable {
    /// Code ISO 639-1 enregistré dans les réglages.
    let code: String
    let name: String
    /// Étiquettes ISO 639-2 possibles dans le fichier.
    let tags: [String]
    /// Mots du titre de piste à défaut d'étiquette.
    let titlePattern: String

    static let all: [TrackLanguage] = [
        TrackLanguage(code: "fr", name: "Français", tags: ["fre", "fra", "fr"],
                      titlePattern: "fr|fre|fra|french|fran[cç]ais|vff?|vfq|vfi|truefrench"),
        TrackLanguage(code: "en", name: "Anglais", tags: ["eng", "en"], titlePattern: "eng|english|anglais"),
        TrackLanguage(code: "es", name: "Espagnol", tags: ["spa", "es"],
                      titlePattern: "spa|spanish|espa[nñ]ol|espagnol|castellano|latino"),
        TrackLanguage(code: "de", name: "Allemand", tags: ["ger", "deu", "de"], titlePattern: "ger|deu|german|deutsch|allemand"),
        TrackLanguage(code: "it", name: "Italien", tags: ["ita", "it"], titlePattern: "ita|italian|italiano|italien"),
        TrackLanguage(code: "pt", name: "Portugais", tags: ["por", "pt"], titlePattern: "por|portuguese|portugu[eê]s|portugais"),
        TrackLanguage(code: "ja", name: "Japonais", tags: ["jpn", "ja"], titlePattern: "jpn|japanese|japonais"),
        TrackLanguage(code: "ko", name: "Coréen", tags: ["kor", "ko"], titlePattern: "kor|korean|cor[ée]en"),
    ]

    static func named(_ code: String) -> TrackLanguage? { all.first { $0.code == code } }
}

/// Pistes choisies à l'ouverture du lecteur, selon les réglages (mêmes règles que le serveur pour le web).
/// nil = laisser KSPlayer choisir.
nonisolated struct TrackPreferences: Sendable {
    /// Code ISO 639-1 ou « original ».
    var audio: String?
    /// Code ISO 639-1 ou « off ».
    var subtitle: String?

    static let none = TrackPreferences(audio: nil, subtitle: nil)

    init(audio: String?, subtitle: String?) {
        self.audio = audio
        self.subtitle = subtitle
    }

    init(settings: AppSettingsDTO?) {
        audio = settings?.preferredAudioLanguage.flatMap { $0.isEmpty ? nil : $0 }
        subtitle = settings?.preferredSubtitleLanguage.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Une piste vue par le lecteur : étiquette de langue et titre.
    struct Track {
        let language: String?
        let title: String
    }

    /// Rang de la piste audio voulue, nil = choix du lecteur.
    func audioIndex(in tracks: [Track]) -> Int? {
        guard let audio else { return nil }
        let candidates = tracks.indices.filter { !Self.isAudioDescription(tracks[$0].title) }
        if audio == "original" {
            return candidates.first { !Self.matches("fr", tracks[$0]) }
        }
        let matching = candidates.filter { Self.matches(audio, tracks[$0]) }
        // Français : VFF avant VFQ.
        return matching.first { !Self.matches(pattern: "vfq|qu[ée]b|canad", tracks[$0].title, wholeWord: false) }
            ?? matching.first
    }

    /// Rang du sous-titre voulu ; `.some(nil)` = désactivés, nil = choix du lecteur.
    func subtitleIndex(in tracks: [Track], audio: Track?) -> Int?? {
        guard let subtitle else { return nil }
        if subtitle == "off" { return .some(nil) }
        let matching = tracks.indices.filter { Self.matches(subtitle, tracks[$0]) }
        let forced = matching.filter { Self.matches(pattern: "forced|forc[ée]s?", tracks[$0].title) }
        if let audio, Self.matches(subtitle, audio) {
            return .some(forced.first)
        }
        let full = matching.filter { !forced.contains($0) }
        let sdh = { (i: Int) in Self.matches(pattern: "sdh|cc|malentendant\\w*|hearing", tracks[i].title, wholeWord: false) }
        return .some(full.first { !sdh($0) } ?? full.first ?? forced.first)
    }

    static func matches(_ code: String, _ track: Track) -> Bool {
        let language = TrackLanguage.named(code)
        let tags = language?.tags ?? [code]
        if let tag = track.language?.lowercased(), tags.contains(tag) { return true }
        // Comme le serveur : le français se reconnaît aussi au titre (« VFF », « TRUEFRENCH »).
        guard track.language == nil || code == "fr" else { return false }
        return matches(pattern: language?.titlePattern ?? code, track.title)
    }

    private static func isAudioDescription(_ title: String) -> Bool {
        matches(pattern: "ad|audio ?desc\\w*|description", title)
    }

    private static func matches(pattern: String, _ text: String, wholeWord: Bool = true) -> Bool {
        let regex = wholeWord ? "\\b(\(pattern))\\b" : "\\b(\(pattern))"
        return text.range(of: regex, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
