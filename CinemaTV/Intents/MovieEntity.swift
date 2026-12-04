//
//  MovieEntity.swift
//  CinemaTV
//
//  AppEntity de filme para Siri/Shortcuts/Spotlight. Espelha o MediaItem
//  (não o modelo SwiftData). TVShowEntity entra na V2.
//

import Foundation
import AppIntents
import CoreTransferable
import CoreSpotlight
import CinemaTVCore

@AppEntity(schema: .video.movie)
struct MovieEntity: IndexedEntity {
    static let defaultQuery = MovieQuery()

    let id: Int

    // MARK: Schema .video.movie

    var title: String
    var description: String?
    var genres: [String]
    var castAndCrew: [VideoPersonEntity]
    var images: [VideoImageEntity]
    var trailers: [URL]
    var contentRatingValue: String?
    var releaseDate: Date?
    var duration: Duration?

    // MARK: App

    let releaseYear: String?
    let posterPath: String?
    let backdropPath: String?

    var overview: String { description ?? "" }

    var attributeSet: CSSearchableItemAttributeSet {
        SpotlightAttributes.make(title: title, description: description, genres: genres, kind: "Movie")
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: releaseYear.map { "\($0)" },
            image: TMDBImage.url(path: posterPath, size: .thumbnail).map { .init(url: $0) }
        )
    }

    /// Versão leve (busca, listas): sem elenco nem trailers.
    init(item: MediaItem) {
        // Propriedades comuns primeiro: as do schema viram wrappers (@Property)
        // cujo setter passa por self.
        self.id = item.id
        self.releaseYear = item.releaseYear
        self.posterPath = item.posterPath
        self.backdropPath = item.backdropPath
        self.title = item.title
        self.description = item.overview.isEmpty ? nil : item.overview
        self.genres = []
        self.castAndCrew = []
        // Só o pôster na versão leve: cada imagem custa tempo na resolução da Siri.
        self.images = VideoImageEntity.artwork(posterPath: item.posterPath, backdropPath: nil)
        self.trailers = []
        self.contentRatingValue = nil
        self.releaseDate = TMDBDate.date(item.releaseDate)
        self.duration = nil
    }

    /// Versão completa: detalhe + créditos + vídeos.
    init(details: MovieDetails, credits: CreditsResponse? = nil, videos: VideosResponse? = nil) {
        self.init(item: details.mediaItem)
        self.images = VideoImageEntity.artwork(posterPath: details.posterPath, backdropPath: details.backdropPath)
        self.genres = details.genres?.map(\.name) ?? []
        self.castAndCrew = VideoPersonEntity.castAndCrew(from: credits)
        self.trailers = VideoTrailers.urls(from: videos)
        self.duration = details.runtime.flatMap { $0 > 0 ? .seconds($0 * 60) : nil }
    }

    /// A partir dos modelos SwiftData da biblioteca (watchlist/assistidos).
    init(libraryID: Int64?, name: String?, overview: String?, posterPath: String?, releaseDate: String? = nil) {
        self.init(item: MediaItem(
            id: Int(libraryID ?? 0),
            title: name ?? "",
            overview: overview ?? "",
            posterPath: posterPath,
            backdropPath: nil,
            voteAverage: 0,
            releaseDate: releaseDate,
            mediaType: .movie
        ))
    }

    var mediaItem: MediaItem {
        MediaItem(
            id: id,
            title: title,
            overview: overview,
            posterPath: posterPath,
            backdropPath: backdropPath,
            voteAverage: 0,
            releaseDate: releaseDate.map { $0.formatted(.iso8601.year().month().day()) },
            mediaType: .movie
        )
    }
}

// Exigido para multi-turn da Siri e para passar o filme a outros apps:
// link público do TMDB (o cinematv:// só abre aqui) + título como texto.
extension MovieEntity: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: \.publicURL)
        ProxyRepresentation(exporting: \.title)
    }

    var publicURL: URL { URL(string: "https://www.themoviedb.org/movie/\(id)")! }
}

struct MovieQuery: IndexedEntityQuery, EntityStringQuery {
    static let searchLimit = 4

    private var client: TMDBClient { IntentSupport.makeTMDBClient() }

    /// Resolução rápida: a Siri chama isto para hidratar ids vindos do
    /// Spotlight e tem pouco tempo. Títulos da biblioteca saem do banco local
    /// (sem rede); os demais buscam só o detalhe do TMDB. Uma falha isolada
    /// não derruba o lote.
    func entities(for identifiers: [Int]) async throws -> [MovieEntity] {
        let local = await MainActor.run { (try? libraryEntities()) ?? [] }
        let localByID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let missing = identifiers.filter { localByID[$0] == nil }
        let remote = await withTaskGroup(of: MovieEntity?.self) { group in
            for id in missing {
                group.addTask { [client] in
                    guard let details: MovieDetails = try? await client.fetch(.movieDetail(id: id)) else { return nil }
                    return MovieEntity(details: details)
                }
            }
            return await group.reduce(into: [Int: MovieEntity]()) { if let movie = $1 { $0[movie.id] = movie } }
        }
        return identifiers.compactMap { localByID[$0] ?? remote[$0] }
    }

    func entities(matching string: String) async throws -> [MovieEntity] {
        let library = await LibraryTitleMatch.matches(for: string)
        if !library.movies.isEmpty { return library.movies }
        // O nome é de uma série que a pessoa acompanha: não oferecer filmes
        // homônimos (a Siri consulta filmes e séries juntos).
        if !library.shows.isEmpty { return [] }
        let page: PagedResponse<MediaItem> = try await client.fetch(.searchMovies, query: string)
        // Poucos resultados de propósito: a Siri processa cada entity (e suas
        // imagens) dentro de um limite de tempo; com 10+ ela desistia.
        return MediaItem.droppingObscure(page.results).prefix(Self.searchLimit).map(MovieEntity.init)
    }

    /// Sugestões: os filmes da watchlist do usuário.
    @MainActor
    func suggestedEntities() async throws -> [MovieEntity] {
        let store = WatchlistStore(container: AppContainer.shared)
        return try store.moviesToWatch().map {
            MovieEntity(libraryID: $0.id, name: $0.name, overview: $0.overview, posterPath: $0.profilePath)
        }
    }

    /// Corpus do Spotlight: watchlist + assistidos ("o filme que eu vi ontem").
    @MainActor
    func libraryEntities() throws -> [MovieEntity] {
        let store = WatchlistStore(container: AppContainer.shared)
        let toWatch = try store.moviesToWatch().map {
            MovieEntity(libraryID: $0.id, name: $0.name, overview: $0.overview, posterPath: $0.profilePath, releaseDate: $0.releaseDate)
        }
        let watched = try store.moviesWatched().map {
            MovieEntity(libraryID: $0.id, name: $0.name, overview: $0.overview, posterPath: $0.profilePath)
        }
        var seen = Set<Int>()
        return (toWatch + watched).filter { $0.id != 0 && seen.insert($0.id).inserted }
    }

    // MARK: IndexedEntityQuery — reindex dirigido pelo sistema

    func reindexEntities(
        for identifiers: [Int],
        indexDescription: CSSearchableIndexDescription
    ) async throws {
        try await CSSearchableIndex.default().indexAppEntities(entities(for: identifiers))
    }

    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        // Corpus indexado = biblioteca do usuário, não resultados de busca.
        try await CSSearchableIndex.default().indexAppEntities(libraryEntities())
    }
}
