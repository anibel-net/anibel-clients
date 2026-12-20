import Foundation

struct LocalizedText: Codable, Hashable, Sendable {
    var be: String?
    var ru: String?
    var en: String?
    var text: String { [be, ru, en].compactMap { $0 }.first { !$0.isEmpty } ?? "Без назвы" }
    var plainText: String {
        text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
    }
}

struct MediaCard: Codable, Hashable, Identifiable, Sendable {
    let mediaId: String
    let mediaType: String
    let slug: String
    var title: LocalizedText?
    var poster: String?
    var year: Int?
    var rating: Double?
    var genres: [String]?
    var language: [String]?
    var updateType: String?
    var released: Int64?
    var num: Int?
    var id: String { "\(mediaType):\(mediaId):\(updateType ?? ""):\(num ?? 0)" }
    var name: String { title?.text ?? "Без назвы" }
    var versionLabel: String? {
        guard mediaType == "anime" || mediaType == "cinema" else { return nil }
        // A release describes one version. Catalog entries list every available version.
        if let update = updateType?.lowercased(), update == "sub" || update == "dub" {
            return metadataLabel(update)
        }
        let available = Set((language ?? []).map { $0.lowercased() })
        let names = ["sub", "dub"].filter(available.contains).map(metadataLabel)
        return names.isEmpty ? nil : names.joined(separator: " · ")
    }
    var badge: String {
        switch mediaType {
        case "games": "Гульня"
        case "books": "Кніга"
        default: versionLabel ?? metadataLabel(mediaType)
        }
    }
    var subtitle: String {
        return [year.map(String.init), genres?.first.map(metadataLabel)].compactMap { $0 }.joined(separator: " · ")
    }
    var updateLabel: String? {
        guard let num else { return nil }
        if mediaType == "manga" { return "Раздзел \(num)" }
        if mediaType == "anime" || mediaType == "cinema" { return "Серыя \(num)" }
        return nil
    }

    // Match the site's calendar day even when the viewer is outside Belarus.
    func releaseLabel(at now: Date) -> String? {
        guard let released, released > 0 else { return nil }
        let date = Date(timeIntervalSince1970: Double(released) / 1_000)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Minsk")!
        let elapsed = now.timeIntervalSince(date)
        if elapsed >= 0 {
            if elapsed < 60 { return "Толькі што" }
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = Locale(identifier: "be")
            if elapsed < 3_600 {
                return formatter.localizedString(from: DateComponents(minute: -Int(elapsed / 60)))
            }
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                               to: calendar.startOfDay(for: now)).day
            switch days {
            case 0: return "Сёння"
            case 1: return "Учора"
            case let days? where (2...6).contains(days):
                return formatter.localizedString(from: DateComponents(day: -days))
            default: break
            }
        }
        return date.formatted(.verbatim("\(day: .twoDigits).\(month: .twoDigits).\(year: .defaultDigits)",
                                        timeZone: calendar.timeZone, calendar: calendar))
    }
}

struct MediaDetail: Decodable, Sendable {
    let mediaId: String
    let mediaType: String
    let slug: String
    let title: LocalizedText?
    let description: LocalizedText?
    let poster: String?
    let wallpaper: String?
    let year: Int?
    let rating: Double?
    let genres: [String]?
    let studio: String?
    let country: String?
    let status: String?
    let language: [String]?
    let trailer: String?
    let translators: [String]?
    let editors: [String]?
    let dubbers: [String]?
    let audioEngineers: [String]?
    let programmers: [String]?
    let typpers: [String]?
    let cleanners: [String]?
    var favorite: Bool?
    var mark: TitleMark?
    let chapters: [Chapter]
    let relations: [MediaCard]
    let recommendations: [MediaCard]
    var hasEpisodes: Bool { mediaType == "anime" || mediaType == "cinema" }
    var canContinue: Bool { hasEpisodes || mediaType == "manga" }
    var card: MediaCard { MediaCard(mediaId: mediaId, mediaType: mediaType, slug: slug, title: title, poster: poster, year: year, rating: rating, genres: genres, language: language) }
    var name: String { title?.text ?? "Без назвы" }
    var websiteURL: URL { URL(string: "https://anibel.net")!.appendingPathComponent(mediaType).appendingPathComponent(slug) }
    var credits: [LocalizationCredit] {
        let groups: [(CreditRole, [String]?)] = [(.translation, translators), (.editing, editors), (.dubbing, dubbers), (.audio, audioEngineers), (.programming, programmers), (.typesetting, typpers), (.cleaning, cleanners)]
        var seen = Set<String>()
        return groups.flatMap { role, names in (names ?? []).filter { !$0.isEmpty }.map { LocalizationCredit(name: $0, role: role) } }.filter { seen.insert($0.id).inserted }
    }
}

enum CreditRole: String, Sendable {
    case translation, editing, dubbing, audio, programming, typesetting, cleaning
    var label: String {
        switch self { case .translation: "Пераклад"; case .editing: "Рэдактура"; case .dubbing: "Агучка"; case .audio: "Праца з гукам"; case .programming: "Праграмаванне"; case .typesetting: "Вёрстка"; case .cleaning: "Ачыстка" }
    }
}
struct LocalizationCredit: Identifiable, Sendable { let name: String; let role: CreditRole; var id: String { role.rawValue + ":" + name } }
struct TitleMark: Decodable, Sendable { let status: TitleStatus? }
struct MediaKind: Decodable, Sendable { let marks: [TitleStatus] }
enum TitleStatus: String, Decodable, Identifiable, Sendable {
    case notselected, watching, watched, reading, read, playing, played, dropped, planned
    var id: String { rawValue }
    var label: String {
        switch self {
        case .notselected: "Без статусу"; case .watching: "Гляджу"; case .watched: "Прагледжана"
        case .reading: "Чытаю"; case .read: "Прачытана"; case .playing: "Гуляю"; case .played: "Пройдзена"
        case .dropped: "Пакінута"; case .planned: "Планую"
        }
    }
}
struct CatalogFilters: Decodable, Sendable {
    private let fields: [String: [JSONValue]]
    init(from decoder: any Decoder) throws { fields = try decoder.singleValueContainer().decode([String: [JSONValue]].self) }
    var genres: [String]? { fields["genres"].map { $0.compactMap { if case .string(let value) = $0 { value } else { nil } } } }
    func values(_ key: String) -> [String] {
        (fields[key] ?? []).compactMap {
            switch $0 { case .string(let value): value; case .integer(let value): String(value); default: nil }
        }
    }
}

struct MediaPage: Decodable, Sendable {
    let docs: [MediaCard]
    let nextOffset: Int64
    let hasMore: Bool
}

struct Episode: Decodable, Identifiable, Sendable {
    let id: String
    let episode: Double
    let title: String?
    let url: String?
    let type: String?
    let resource: Int?
    let watched: Bool?
    var name: String { "Серыя \(episode.formatted(.number.precision(.fractionLength(0...2))))" }
    var videoID: String? { url.flatMap(URL.init(string:))?.pathComponents.first { UUID(uuidString: $0) != nil } }
}

struct VideoPreview: Decodable, Sendable {
    struct Metadata: Decodable, Sendable { let duraction: Double? }
    let videoId: String
    let host: String?
    let screenshots: [String]
    let meta: Metadata?
    var image: URL? {
        let urls = screenshots.compactMap { value -> URL? in
            guard let url = URL(string: value, relativeTo: host.flatMap(URL.init(string:)))?.absoluteURL,
                  ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
            return url
        }
        return urls.isEmpty ? nil : urls[urls.count / 2]
    }
    var durationLabel: String? {
        guard let value = meta?.duraction, value.isFinite, value > 0 else { return nil }
        if value < 60 { return value.rounded(.up).formatted(.number.precision(.fractionLength(0))) + " с" }
        return (value / 60).rounded(.up).formatted(.number.precision(.fractionLength(0))) + " хв"
    }
}
struct EpisodeChoices: Decodable, Sendable {
    let items: [Episode]
    let kinds: [String]
    let selectedKind: String
    let resources: [Int]
}
struct ContinueEpisode: Decodable, Sendable { let episode: Episode? }
struct ContinueChapter: Decodable, Sendable { let chapter: Double?; let chapters: [Double] }
struct Chapter: Decodable, Identifiable, Sendable {
    let id: String
    let chapter: Double
    let title: String?
    let images: [ChapterImage]
    var name: String { "Раздзел \(chapter.formatted(.number.precision(.fractionLength(0...2))))" }
}
struct ChapterImage: Decodable, Sendable { let large: String }
struct ChapterPage: Decodable, Sendable { let chapter: Chapter; let previous: Double?; let next: Double? }

struct CoreCapabilities: Decodable, Sendable { let protocolVersion: Int; let downloadFormats: [String] }
struct CoreStatus: Decodable, Sendable { let status: String }
struct Session: Decodable, Sendable {
    let revision: UInt64
    let authenticated: Bool
    let username: String?
    let userId: String?
    let avatar: String?
}
struct LoginUser: Codable, Sendable {
    let id: String
    let username: String
    let token: String?
    let avatar: String?
    var restoreArgs: [String: JSONValue] {
        ["id": .string(id), "username": .string(username), "token": token.map(JSONValue.string) ?? .null, "avatar": avatar.map(JSONValue.string) ?? .null]
    }
}
enum PersonalList: String, CaseIterable, Identifiable, Sendable {
    case favorites, inprogress, done, planned, dropped
    var id: String { rawValue }
    var label: String {
        switch self {
        case .favorites: "Абранае"
        case .inprogress: "Гляджу / Чытаю"
        case .done: "Завершанае"
        case .planned: "Планую"
        case .dropped: "Пакінутае"
        }
    }
}
enum CatalogKind: String, CaseIterable, Identifiable, Sendable {
    case anime, cinema, manga, books, games
    var id: String { rawValue }
    var label: String { switch self { case .anime: "Анімэ"; case .cinema: "Кіно"; case .manga: "Манга"; case .books: "Кнігі"; case .games: "Гульні" } }
}

enum UpdateKind: String, CaseIterable, Identifiable, Sendable {
    case all = "ALL", dub = "DUB", sub = "SUB", manga = "MANGA", cinema = "CINEMA", games = "GAMES"
    var id: String { rawValue }
    var label: String { switch self { case .all: "Усё"; case .dub: "Агучка"; case .sub: "Субцітры"; case .manga: "Манга"; case .cinema: "Кіно"; case .games: "Гульні" } }
    static let home: [Self] = [.sub, .dub, .cinema, .manga, .games]
}

struct FeaturedSlide: Decodable, Sendable {
    let id: String?
    let title: LocalizedText?
    let content: LocalizedText?
    let link: String?
    let img: String?
    var key: String { id ?? img ?? link ?? title?.text ?? "" }
    var destination: URL? {
        guard let link, let url = URL(string: link, relativeTo: URL(string: "https://anibel.net"))?.absoluteURL,
              ["https", "http"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }
    var card: MediaCard? {
        guard let url = destination, ["anibel.net", "www.anibel.net"].contains(url.host?.lowercased() ?? "") else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 2, CatalogKind(rawValue: parts[0]) != nil else { return nil }
        return MediaCard(mediaId: "", mediaType: parts[0], slug: parts[1], title: title, poster: img)
    }
}

struct PlaybackOpen: Decodable, Sendable {
    let sessionId: UInt64
    let intent: PlaybackIntent
    let subtitlePaths: [String]
    let configDirectory: String
    let preferDub: Bool
}
struct PlaybackIntent: Decodable, Sendable {
    enum Kind: String, Decodable, Sendable { case native, embed, pendingNative }
    let kind: Kind
    let pageUrl: String?
    let videoSrc: String?
    let audioSrc: String?
    let subtitles: [SubtitleTrack]
}
struct SubtitleTrack: Decodable, Sendable { let url: String; let fonts: [String]; let label: String? }
struct TrackSelection: Decodable, Sendable { let audio: Int?; let subtitle: Int? }
struct PlaybackAction: Decodable, Sendable { let seekTo: Double? }

func imageURL(_ value: String?) -> URL? {
    guard let value, !value.isEmpty else { return nil }
    if value.hasPrefix("/") { return URL(string: value, relativeTo: URL(string: "https://anibel.net"))?.absoluteURL }
    guard let url = URL(string: value), ["https", "http", "file"].contains(url.scheme?.lowercased() ?? "") else { return nil }
    return url
}
