//
//  TVShowEntity.swift
//  CinemaTV
//
//  AppEntity de série para Siri/Shortcuts/Spotlight/Visual Intelligence.
//  Espelha o MediaItem (não o modelo SwiftData), como o MovieEntity.
//

import Foundation
import AppIntents
import CoreTransferable
import CoreSpotlight
import CinemaTVCore

@AppEntity(schema: .video.tvShow)
struct TVShowEntity: IndexedEntity {
    static let defaultQuery = TVShowQuery()

    let id: Int

    // MARK: Schema .video.tvShow

    var title: String
    var description: String?
    var genres: [String]
    var premiereDate: Date?
    var finaleDate: Date?
    var castAndCrew: [VideoPersonEntity]
    var images: [VideoImageEntity]
    var trailers: [URL]
    var seasonCount: Int?
    var contentRatingValue: String?

    // MARK: App

    let firstAirYear: String?
    let posterPath: String?
    let backdropPath: String?

    var overview: String { description ?? "" }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: firstAirYear.map { "\($0)" },
            image: TMDBImage.url(path: posterPath, size: .thumbnail).map { .init(url: $0) }
        )
    }

    var attributeSet: CSSearchableItemAttributeSet {
        SpotlightAttributes.make(title: title, description: description, genres: genres, kind: "TV Show")
    }

    /// Versão leve (busca, listas): sem elenco nem trailers.
    init(item: MediaItem) {
        // Propriedades comuns primeiro: as do schema viram wrappers.
        self.id = item.id
        self.firstAirYear = item.releaseYear
        self.posterPath = item.posterPath
        self.backdropPath = item.backdropPath
        self.title = item.title
        self.description = item.overview.isEmpty ? nil : item.overview
        self.genres = []
        self.premiereDate = TMDBDate.date(item.releaseDate)
        self.finaleDate = nil
        self.castAndCrew = []
        // Só o pôster na versão leve: cada imagem custa tempo na resolução da Siri.
        self.images = VideoImageEntity.artwork(posterPath: item.posterPath, backdropPath: nil)
        self.trailers = []
        self.seasonCount = nil
        self.contentRatingValue = nil
    }

    /// Versão completa: detalhe + créditos + vídeos.
    init(details: TVShowDetails, credits: CreditsResponse? = nil, videos: VideosResponse? = nil) {
        self.init(item: details.mediaItem)
        self.images = VideoImageEntity.artwork(posterPath: details.posterPath, backdropPath: details.backdropPath)
        self.genres = details.genres?.map(\.name) ?? []
        self.seasonCount = details.numberOfSeasons
        var people = VideoPersonEntity.castAndCrew(from: credits)
        for creator in details.createdBy ?? [] where !people.contains(where: { $0.id == creator.id }) {
            people.append(VideoPersonEntity(id: creator.id, name: creator.name, roles: [.creator], profilePath: nil))
        }
        self.castAndCrew = people
        self.trailers = VideoTrailers.urls(from: videos)
        if details.status == "Ended" || details.status == "Canceled" {
            self.finaleDate = TMDBDate.date(details.lastAirDate)
        }
    }

    var mediaItem: MediaItem {
        MediaItem(
            id: id,
            title: title,
            overview: overview,
            posterPath: posterPath,
            backdropPath: backdropPath,
            voteAverage: 0,
            releaseDate: premiereDate.map { $0.formatted(.iso8601.year().month().day()) },
            mediaType: .tvShow
        )
    }
}

struct TVShowQuery: IndexedEntityQuery, EntityStringQuery {
    static let searchLimit = 4

    private var client: TMDBClient { IntentSupport.makeTMDBClient() }

    /// Resolução rápida (ver MovieQuery): séries acompanhadas saem do banco
    /// local; as demais buscam só o detalhe do TMDB.
    func entities(for identifiers: [Int]) async throws -> [TVShowEntity] {
        let local = (try? await suggestedEntities()) ?? []
        let localByID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let missing = identifiers.filter { localByID[$0] == nil }
        let remote = await withTaskGroup(of: TVShowEntity?.self) { group in
            for id in missing {
                group.addTask { [client] in
                    guard let details: TVShowDetails = try? await client.fetch(.tvShowDetail(id: id)) else { return nil }
                    return TVShowEntity(details: details)
                }
            }
            return await group.reduce(into: [Int: TVShowEntity]()) { if let show = $1 { $0[show.id] = show } }
        }
        return identifiers.compactMap { localByID[$0] ?? remote[$0] }
    }

    func entities(matching string: String) async throws -> [TVShowEntity] {
        let library = await LibraryTitleMatch.matches(for: string)
        if !library.shows.isEmpty { return library.shows }
        if !library.movies.isEmpty { return [] }
        let page: PagedResponse<MediaItem> = try await client.fetch(.searchTVShows, query: string)
        // Poucos resultados de propósito: a Siri processa cada entity (e suas
        // imagens) dentro de um limite de tempo; com 10+ ela desistia.
        return MediaItem.droppingObscure(page.results).prefix(Self.searchLimit).map(TVShowEntity.init)
    }

    /// Sugestões: as séries que o usuário acompanha.
    @MainActor
    func suggestedEntities() async throws -> [TVShowEntity] {
        let store = TVShowTrackingStore(container: AppContainer.shared)
        return try store.watchingShows().map { show in
            TVShowEntity(
                item: MediaItem(
                    id: show.id ?? 0,
                    title: show.name ?? "",
                    overview: show.overview ?? "",
                    posterPath: show.imagePath,
                    backdropPath: nil,
                    voteAverage: show.voteAverage ?? 0,
                    releaseDate: show.firstAirDate,
                    mediaType: .tvShow
                )
            )
        }
    }

    // MARK: IndexedEntityQuery — reindex dirigido pelo sistema

    func reindexEntities(
        for identifiers: [Int],
        indexDescription: CSSearchableIndexDescription
    ) async throws {
        try await CSSearchableIndex.default().indexAppEntities(entities(for: identifiers))
    }

    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        // Corpus indexado = séries acompanhadas, não resultados de busca.
        try await CSSearchableIndex.default().indexAppEntities(suggestedEntities())
    }
}

extension TVShowEntity: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: \.publicURL)
        ProxyRepresentation(exporting: \.title)
    }

    var publicURL: URL { URL(string: "https://www.themoviedb.org/tv/\(id)")! }
}
