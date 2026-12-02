//
//  VideoSchemaSupport.swift
//  CinemaTV
//
//  Tipos auxiliares do domínio .video (iOS 27.3) que as entities de filme,
//  série, temporada e episódio referenciam: imagens, pessoas (elenco/equipe)
//  e seus enums. Os dados vêm do TMDB; nada aqui é pessoal do usuário.
//

import Foundation
import AppIntents
import CinemaTVCore

// MARK: - Enums

@AppEnum(schema: .video.imageType)
enum VideoImageTypeEnum: String {
    case standardPoster
    case widePoster
    case hero
    case headshot
    case logo

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .standardPoster: "Poster",
        .widePoster: "Wide Poster",
        .hero: "Hero Image",
        .headshot: "Headshot",
        .logo: "Logo"
    ]
}

@AppEnum(schema: .video.personRole)
enum VideoPersonRoleEnum: String {
    case actor
    case director
    case producer
    case writer
    case creator
    case executiveProducer
    case other

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .actor: "Actor",
        .director: "Director",
        .producer: "Producer",
        .writer: "Writer",
        .creator: "Creator",
        .executiveProducer: "Executive Producer",
        .other: "Other"
    ]

    /// Mapeia o `job` do crew do TMDB.
    init(tmdbJob job: String?) {
        switch job {
        case "Director": self = .director
        case "Producer": self = .producer
        case "Executive Producer": self = .executiveProducer
        case "Screenplay", "Writer", "Story", "Novel", "Teleplay": self = .writer
        case "Creator": self = .creator
        default: self = .other
        }
    }
}

// MARK: - Imagem

/// Imagem do TMDB. O id codifica tipo + path, então a query reconstrói a
/// entity sem rede.
@AppEntity(schema: .video.image)
struct VideoImageEntity {
    static let defaultQuery = VideoImageQuery()

    let id: String

    var url: URL
    var type: VideoImageTypeEnum
    var width: Int?
    var height: Int?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(type.rawValue)", image: .init(url: url))
    }

    init?(path: String?, type: VideoImageTypeEnum) {
        let size: TMDBImage.Size = switch type {
        case .widePoster, .hero: .backdrop
        case .headshot: .profile
        case .standardPoster, .logo: .poster
        }
        guard let path, let url = TMDBImage.url(path: path, size: size) else { return nil }
        self.id = "\(type.rawValue)|\(path)"
        self.url = url
        self.type = type
        // Larguras fixas dos tamanhos do TMDB; altura varia com o aspect ratio.
        self.width = switch size {
        case .backdrop: 780
        case .profile: 185
        default: 500
        }
        self.height = nil
    }

    /// Poster + backdrop, nessa ordem — o formato que todas as entities usam.
    static func artwork(posterPath: String?, backdropPath: String?) -> [VideoImageEntity] {
        [
            VideoImageEntity(path: posterPath, type: .standardPoster),
            VideoImageEntity(path: backdropPath, type: .widePoster)
        ].compactMap(\.self)
    }
}

struct VideoImageQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [VideoImageEntity] {
        identifiers.compactMap { id in
            let parts = id.split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2, let type = VideoImageTypeEnum(rawValue: parts[0]) else { return nil }
            return VideoImageEntity(path: parts[1], type: type)
        }
    }
}

// MARK: - Pessoa

@AppEntity(schema: .video.person)
struct VideoPersonEntity {
    static let defaultQuery = VideoPersonQuery()

    let id: Int

    var name: String
    var roles: [VideoPersonRoleEnum]
    var image: VideoImageEntity?
    var url: URL?
    var description: String?
    var characterNames: [String]

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)",
            subtitle: characterNames.first.map { "\($0)" },
            image: image.map { .init(url: $0.url) }
        )
    }

    init(id: Int, name: String, roles: [VideoPersonRoleEnum], profilePath: String?, description: String? = nil, characterNames: [String] = []) {
        self.id = id
        self.name = name
        self.roles = roles
        self.image = VideoImageEntity(path: profilePath, type: .headshot)
        self.url = URL(string: "https://www.themoviedb.org/person/\(id)")
        self.description = description
        self.characterNames = characterNames
    }

    /// Elenco principal + diretores/roteiristas/criadores, sem duplicar
    /// pessoas que acumulam funções.
    static func castAndCrew(from credits: CreditsResponse?, castLimit: Int = 10) -> [VideoPersonEntity] {
        guard let credits else { return [] }
        return castAndCrew(cast: credits.cast, crew: credits.crew ?? [], castLimit: castLimit)
    }

    static func castAndCrew(cast: [CastMember], crew: [CrewMember], castLimit: Int = 10) -> [VideoPersonEntity] {
        var people: [Int: VideoPersonEntity] = [:]
        var order: [Int] = []
        for member in cast.sorted(by: { ($0.order ?? .max) < ($1.order ?? .max) }).prefix(castLimit) {
            if people[member.id] == nil { order.append(member.id) }
            // `let`: as propriedades de schema têm setter nonmutating
            // (armazenamento por referência), então append altera a entity.
            let person = people[member.id] ?? VideoPersonEntity(id: member.id, name: member.name, roles: [], profilePath: member.profilePath)
            if !person.roles.contains(.actor) { person.roles.append(.actor) }
            if let character = member.character, !character.isEmpty { person.characterNames.append(character) }
            people[member.id] = person
        }
        for member in crew {
            let role = VideoPersonRoleEnum(tmdbJob: member.job)
            guard role != .other else { continue }
            if people[member.id] == nil { order.append(member.id) }
            // `let`: as propriedades de schema têm setter nonmutating
            // (armazenamento por referência), então append altera a entity.
            let person = people[member.id] ?? VideoPersonEntity(id: member.id, name: member.name, roles: [], profilePath: member.profilePath)
            if !person.roles.contains(role) { person.roles.append(role) }
            people[member.id] = person
        }
        return order.compactMap { people[$0] }
    }
}

struct VideoPersonQuery: EntityQuery {
    func entities(for identifiers: [Int]) async throws -> [VideoPersonEntity] {
        let client = IntentSupport.makeTMDBClient()
        return await withTaskGroup(of: VideoPersonEntity?.self) { group in
            for id in identifiers {
                group.addTask {
                    guard let person: PersonDetails = try? await client.fetch(.person(id: id)) else { return nil }
                    let role: VideoPersonRoleEnum = person.knownForDepartment == "Acting" ? .actor : VideoPersonRoleEnum(tmdbJob: person.knownForDepartment)
                    return VideoPersonEntity(
                        id: person.id,
                        name: person.name,
                        roles: [role],
                        profilePath: person.profilePath,
                        description: person.biography
                    )
                }
            }
            return await group.reduce(into: []) { if let person = $1 { $0.append(person) } }
        }
    }
}

// MARK: - Trailers

enum VideoTrailers {
    /// URLs públicas do YouTube (watch?v=), oficiais primeiro.
    static func urls(from videos: VideosResponse?) -> [URL] {
        (videos?.results ?? [])
            .filter(\.isYouTubeTrailer)
            .sorted { ($0.official ?? false) && !($1.official ?? false) }
            .compactMap { URL(string: "https://www.youtube.com/watch?v=\($0.key)") }
    }
}

// MARK: - Datas do TMDB

enum TMDBDate {
    /// "yyyy-MM-dd" do TMDB → Date (meio-dia UTC, para não trocar de dia por fuso).
    static func date(_ string: String?) -> Date? {
        guard let string, string.count >= 10 else { return nil }
        var components = DateComponents()
        let parts = string.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        components.hour = 12
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: components)
    }
}
