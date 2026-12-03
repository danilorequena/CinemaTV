//
//  TVSeasonEpisodeEntities.swift
//  CinemaTV
//
//  Temporadas e episódios no schema .video (iOS 27.3). Ids compostos
//  ("showID-season" e "showID-season-episode") porque o TMDB não expõe um
//  id estável por temporada nos endpoints que o app usa.
//

import Foundation
import AppIntents
import CoreTransferable
import CinemaTVCore

// MARK: - Temporada

@AppEntity(schema: .video.tvSeason)
struct TVSeasonEntity {
    static let defaultQuery = TVSeasonQuery()

    let id: String

    // MARK: Schema .video.tvSeason

    var title: String
    var description: String?
    var premiereDate: Date?
    var castAndCrew: [VideoPersonEntity]
    var images: [VideoImageEntity]
    var trailers: [URL]
    var seasonNumber: String?
    var tvShow: TVShowEntity

    // MARK: App

    let showID: Int
    let seasonIndex: Int
    let posterPath: String?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: "\(tvShow.title)",
            image: TMDBImage.url(path: posterPath ?? tvShow.posterPath, size: .thumbnail).map { .init(url: $0) }
        )
    }

    init(season: SeasonDetails, show: TVShowEntity) {
        self.id = TVSeasonEntity.identifier(showID: show.id, seasonNumber: season.seasonNumber)
        self.showID = show.id
        self.seasonIndex = season.seasonNumber
        self.posterPath = season.posterPath
        self.title = season.name
        self.description = season.overview.flatMap { $0.isEmpty ? nil : $0 }
        self.premiereDate = TMDBDate.date(season.airDate)
        self.castAndCrew = []
        self.images = VideoImageEntity.artwork(posterPath: season.posterPath ?? show.posterPath, backdropPath: show.backdropPath)
        self.trailers = []
        self.seasonNumber = String(season.seasonNumber)
        self.tvShow = show
    }

    static func identifier(showID: Int, seasonNumber: Int) -> String {
        "\(showID)-\(seasonNumber)"
    }

    static func parse(_ id: String) -> (showID: Int, seasonNumber: Int)? {
        let parts = id.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return (parts[0], parts[1])
    }
}

struct TVSeasonQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [TVSeasonEntity] {
        let keys = identifiers.compactMap(TVSeasonEntity.parse)
        let loader = TVCatalogLoader()
        return await withTaskGroup(of: TVSeasonEntity?.self) { group in
            for key in keys {
                group.addTask {
                    guard let show = await loader.show(id: key.showID),
                          let season = await loader.season(showID: key.showID, seasonNumber: key.seasonNumber) else { return nil }
                    return TVSeasonEntity(season: season, show: show)
                }
            }
            return await group.reduce(into: []) { if let season = $1 { $0.append(season) } }
        }
    }

    /// "Severance season 2" ou "temporada 2 de Severance". Sem número de
    /// temporada não devolve nada: a Siri consulta todos os tipos de uma
    /// união em paralelo e espera o mais lento — listar todas as temporadas
    /// de uma série atrasava a resposta e fazia a Siri desistir.
    func entities(matching string: String) async throws -> [TVSeasonEntity] {
        let request = TVSearchRequest(string)
        guard let seasonNumber = request.seasonNumber else { return [] }
        let loader = TVCatalogLoader()
        guard let show = await loader.searchShow(request.showQuery),
              let season = await loader.season(showID: show.id, seasonNumber: seasonNumber) else { return [] }
        return [TVSeasonEntity(season: season, show: show)]
    }
}

// MARK: - Episódio

@AppEntity(schema: .video.tvEpisode)
struct TVEpisodeEntity {
    static let defaultQuery = TVEpisodeQuery()

    let id: String

    // MARK: Schema .video.tvEpisode

    var title: String
    var description: String?
    var premiereDate: Date?
    var castAndCrew: [VideoPersonEntity]
    var images: [VideoImageEntity]
    var trailers: [URL]
    var seasonNumber: String?
    var episodeNumber: String?
    var tvSeason: TVSeasonEntity?
    var tvShow: TVShowEntity
    var duration: Duration?

    // MARK: App

    let showID: Int
    let seasonIndex: Int
    let episodeIndex: Int
    let stillPath: String?
    /// Payload original — o TVShowTrackingStore marca episódios a partir dele.
    let summary: EpisodeSummary

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: "\(tvShow.title) · S\(seasonIndex) E\(episodeIndex)",
            image: TMDBImage.url(path: stillPath ?? tvShow.posterPath, size: .thumbnail).map { .init(url: $0) }
        )
    }

    /// `includeCredits: false` nas buscas: elenco convidado com fotos deixa a
    /// resposta pesada demais para a Siri processar a tempo.
    init(episode: EpisodeSummary, seasonNumber: Int, season: TVSeasonEntity?, show: TVShowEntity, includeCredits: Bool = true) {
        self.id = TVEpisodeEntity.identifier(showID: show.id, seasonNumber: seasonNumber, episodeNumber: episode.episodeNumber)
        self.showID = show.id
        self.seasonIndex = seasonNumber
        self.episodeIndex = episode.episodeNumber
        self.stillPath = episode.stillPath
        self.summary = episode
        self.title = episode.name
        self.description = episode.overview.flatMap { $0.isEmpty ? nil : $0 }
        self.premiereDate = TMDBDate.date(episode.airDate)
        self.castAndCrew = includeCredits
            ? VideoPersonEntity.castAndCrew(cast: episode.guestStars ?? [], crew: episode.crew ?? [], castLimit: 6)
            : []
        self.images = [VideoImageEntity(path: episode.stillPath, type: .widePoster)].compactMap(\.self)
            + VideoImageEntity.artwork(posterPath: show.posterPath, backdropPath: nil)
        self.trailers = []
        self.seasonNumber = String(seasonNumber)
        self.episodeNumber = String(episode.episodeNumber)
        self.tvSeason = season
        self.tvShow = show
        self.duration = episode.runtime.flatMap { $0 > 0 ? .seconds($0 * 60) : nil }
    }

    var isAired: Bool {
        guard let premiereDate else { return false }
        return premiereDate <= .now
    }

    static func identifier(showID: Int, seasonNumber: Int, episodeNumber: Int) -> String {
        "\(showID)-\(seasonNumber)-\(episodeNumber)"
    }

    static func parse(_ id: String) -> (showID: Int, seasonNumber: Int, episodeNumber: Int)? {
        let parts = id.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return (parts[0], parts[1], parts[2])
    }
}

struct TVEpisodeQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [TVEpisodeEntity] {
        let keys = identifiers.compactMap(TVEpisodeEntity.parse)
        let loader = TVCatalogLoader()
        return await withTaskGroup(of: TVEpisodeEntity?.self) { group in
            for key in keys {
                group.addTask {
                    await loader.episode(showID: key.showID, seasonNumber: key.seasonNumber, episodeNumber: key.episodeNumber)
                }
            }
            return await group.reduce(into: []) { if let episode = $1 { $0.append(episode) } }
        }
    }

    /// "Severance S2E3", "Severance season 2 episode 3" ou
    /// "temporada 2 episódio 3 de Severance". Exige temporada E episódio:
    /// devolver a temporada inteira (dezenas de entities aninhadas com
    /// imagens) fazia a Siri estourar o tempo e cancelar o pedido.
    func entities(matching string: String) async throws -> [TVEpisodeEntity] {
        let request = TVSearchRequest(string)
        guard let seasonNumber = request.seasonNumber,
              let episodeNumber = request.episodeNumber else { return [] }
        let loader = TVCatalogLoader()
        guard let show = await loader.searchShow(request.showQuery),
              let season = await loader.season(showID: show.id, seasonNumber: seasonNumber),
              let episode = season.episodes.first(where: { $0.episodeNumber == episodeNumber }) else { return [] }
        return [TVEpisodeEntity(
            episode: episode,
            seasonNumber: seasonNumber,
            season: TVSeasonEntity(season: season, show: show),
            show: show,
            includeCredits: false
        )]
    }

    /// Sugestões: o próximo episódio de cada série acompanhada.
    @MainActor
    func suggestedEntities() async throws -> [TVEpisodeEntity] {
        let store = TVShowTrackingStore(container: AppContainer.shared)
        let upNext = try store.watchingShows().compactMap { store.upNext(of: $0) }.prefix(10)
        let loader = TVCatalogLoader()
        var episodes: [TVEpisodeEntity] = []
        for next in upNext {
            if let episode = await loader.episode(showID: next.showID, seasonNumber: next.seasonNumber, episodeNumber: next.episodeNumber) {
                episodes.append(episode)
            }
        }
        return episodes
    }
}

// MARK: - Transferable

extension TVSeasonEntity: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: \.publicURL)
        ProxyRepresentation(exporting: \.shareText)
    }

    var publicURL: URL { URL(string: "https://www.themoviedb.org/tv/\(showID)/season/\(seasonIndex)")! }
    var shareText: String { "\(tvShow.title) · \(title)" }
}

extension TVEpisodeEntity: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: \.publicURL)
        ProxyRepresentation(exporting: \.shareText)
    }

    var publicURL: URL {
        URL(string: "https://www.themoviedb.org/tv/\(showID)/season/\(seasonIndex)/episode/\(episodeIndex)")!
    }
    var shareText: String { "\(tvShow.title) S\(seasonIndex)E\(episodeIndex) · \(title)" }
}

// MARK: - Loader

/// Busca série/temporada/episódio no TMDB para montar as entities. Falhas
/// viram nil: a query devolve só o que conseguiu resolver.
struct TVCatalogLoader: Sendable {
    private let client = IntentSupport.makeTMDBClient()

    func show(id: Int) async -> TVShowEntity? {
        guard let details: TVShowDetails = try? await client.fetch(.tvShowDetail(id: id)) else { return nil }
        return TVShowEntity(details: details, credits: nil, videos: nil)
    }

    /// Série mais relevante para o texto (busca do TMDB). Versão leve, sem
    /// o detalhe: buscas da Siri precisam responder rápido.
    func searchShow(_ query: String) async -> TVShowEntity? {
        if let followed = await LibraryTitleMatch.matches(for: query).shows.first { return followed }
        guard !query.isEmpty,
              let page: PagedResponse<MediaItem> = try? await client.fetch(.searchTVShows, query: query),
              let first = page.results.first else { return nil }
        return TVShowEntity(item: first)
    }

    func season(showID: Int, seasonNumber: Int) async -> SeasonDetails? {
        try? await client.fetch(.tvShowSeason(id: showID, season: seasonNumber))
    }

    func episode(showID: Int, seasonNumber: Int, episodeNumber: Int) async -> TVEpisodeEntity? {
        async let showResult = show(id: showID)
        async let seasonResult = season(showID: showID, seasonNumber: seasonNumber)
        guard let show = await showResult,
              let season = await seasonResult,
              let episode = season.episodes.first(where: { $0.episodeNumber == episodeNumber }) else { return nil }
        return TVEpisodeEntity(
            episode: episode,
            seasonNumber: seasonNumber,
            season: TVSeasonEntity(season: season, show: show),
            show: show
        )
    }
}

// MARK: - Interpretação do texto

/// Separa "nome da série" de temporada/episódio em en e pt-BR:
/// "S2E3", "season 2 episode 3", "temporada 2 episódio 3", "2x03".
struct TVSearchRequest: Equatable {
    let showQuery: String
    let seasonNumber: Int?
    let episodeNumber: Int?

    init(_ raw: String) {
        var text = raw.lowercased()
        var season: Int?
        var episode: Int?

        let patterns: [(String, (inout Int?, inout Int?, [Int]) -> Void)] = [
            (#"\bs(\d{1,2})\s*e(\d{1,3})\b"#, { s, e, n in s = n[0]; e = n[1] }),
            (#"\b(\d{1,2})x(\d{1,3})\b"#, { s, e, n in s = n[0]; e = n[1] }),
            (#"\b(?:season|temporada)\s+(\d{1,2})\b"#, { s, _, n in s = n[0] }),
            (#"\b(?:episode|epis[oó]dio|ep)\.?\s+(\d{1,3})\b"#, { _, e, n in e = n[0] })
        ]
        for (pattern, apply) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { continue }
            let numbers = (1..<match.numberOfRanges).compactMap { index -> Int? in
                Range(match.range(at: index), in: text).flatMap { Int(text[$0]) }
            }
            apply(&season, &episode, numbers)
            if let range = Range(match.range, in: text) { text.replaceSubrange(range, with: " ") }
        }

        // Conectores que sobram ("de", "of", "from") e espaços.
        let stopWords: Set<String> = ["de", "da", "do", "of", "from"]
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        while let first = words.first, stopWords.contains(first) { words.removeFirst() }
        while let last = words.last, stopWords.contains(last) { words.removeLast() }

        self.showQuery = words.joined(separator: " ")
        self.seasonNumber = season
        self.episodeNumber = episode
    }
}
