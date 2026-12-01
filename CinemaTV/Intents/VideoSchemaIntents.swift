//
//  VideoSchemaIntents.swift
//  CinemaTV
//
//  Intents do domínio .video (iOS 27.3): a Siri já entende essas ações, sem
//  `.tool` (que daria erro de build em schema suportado pela Siri). O
//  trailer é a exceção: é um tool próprio.
//
//  - addToWatchList / removeFromWatchList: filme → watchlist; série → seguir.
//  - PlayTrailerVideoIntent: tool da Siri AI (ver comentário abaixo).
//
//  Os intents antigos (AddMovieToWatchlistIntent etc.) continuam: são o
//  contrato de atalhos salvos e dos botões dos snippets.
//

import Foundation
import AppIntents
import CinemaTVCore

// MARK: - Conteúdo aceito

@UnionValue
enum WatchListContentValue {
    case movie(MovieEntity)
    case tvShow(TVShowEntity)
}

@UnionValue
enum TrailerContentValue {
    case movie(MovieEntity)
    case tvShow(TVShowEntity)
    case tvSeason(TVSeasonEntity)
}

// MARK: - Watchlist

@AppIntent(schema: .video.addToWatchList)
struct AddToWatchlistVideoIntent {
    var content: WatchListContentValue

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        switch content {
        case .movie(let movie):
            let store = WatchlistStore(container: AppContainer.shared)
            if store.isWatched(movieID: movie.id) {
                return .result(dialog: "You've already watched \(movie.title).")
            }
            if store.isInWatchlist(movieID: movie.id) {
                return .result(dialog: "\(movie.title) is already in your watchlist.")
            }
            try store.addToWatchlist(movie.mediaItem)
            SpotlightIndexer.index(movie)
            return .result(dialog: "Added \(movie.title) to your watchlist.")

        case .tvShow(let show):
            let store = TVShowTrackingStore(container: AppContainer.shared)
            if store.isFollowing(showID: show.id) {
                return .result(dialog: "You're already following \(show.title).")
            }
            // Seguir grava o skeleton de temporadas: precisa do detalhe completo.
            let details: TVShowDetails = try await IntentSupport.makeTMDBClient().fetch(.tvShowDetail(id: show.id))
            try store.follow(details)
            SpotlightIndexer.index(show)
            return .result(dialog: "Now following \(show.title). New episodes will show up in your Up Next.")
        }
    }
}

@AppIntent(schema: .video.removeFromWatchList)
struct RemoveFromWatchlistVideoIntent {
    var content: WatchListContentValue

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        switch content {
        case .movie(let movie):
            let store = WatchlistStore(container: AppContainer.shared)
            guard store.isInWatchlist(movieID: movie.id) else {
                return .result(dialog: "\(movie.title) isn't in your watchlist.")
            }
            try store.removeFromWatchlist(movieID: movie.id)
            SpotlightIndexer.deindex(movieID: movie.id)
            return .result(dialog: "Removed \(movie.title) from your watchlist.")

        case .tvShow(let show):
            let store = TVShowTrackingStore(container: AppContainer.shared)
            guard store.isFollowing(showID: show.id) else {
                return .result(dialog: "You're not following \(show.title).")
            }
            // Deixar de seguir apaga o progresso: confirma se houver episódios vistos.
            let progress = store.showProgress(showID: show.id)
            if progress.watched > 0 {
                try await requestConfirmation(
                    dialog: "Stop following \(show.title)? This also deletes your progress (\(progress.watched) episodes watched)."
                )
            }
            try store.unfollow(showID: show.id)
            SpotlightIndexer.deindex(tvShowID: show.id)
            return .result(dialog: "Stopped following \(show.title).")
        }
    }
}

// MARK: - Trailer

// Tool da Siri AI, e não o schema .video.playTrailer: a Siri só roteia
// pedidos de "tocar" do domínio de vídeo para apps de reprodução (grupo
// playContent + IntentValueQuery), e o CinemaTV não é um player. Como tool,
// "toca o trailer de X no CinemaTV" chega aqui.
@AppIntent(.tool)
struct PlayTrailerVideoIntent {
    static let title: LocalizedStringResource = "Play Trailer"
    static let description = IntentDescription(
        "Plays the official trailer of a movie, TV show or TV season inside CinemaTV. Use it when the person asks to watch, see or play a trailer or preview."
    )

    @Parameter(
        title: "Title",
        description: "The movie, TV show or TV season whose trailer should play. For a season, the trailer of the show is used."
    )
    var content: TrailerContentValue

    // Busca o trailer em background; só traz o app para frente se houver
    // algo para tocar — senão responde inline.
    static var supportedModes: IntentModes { .foreground(.dynamic) }

    @Dependency
    private var router: AppRouter

    init() {}
    init(content: TrailerContentValue) {
        self.content = content
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let client = IntentSupport.makeTMDBClient()
        let title: String
        let videos: VideosResponse?
        switch content {
        case .movie(let movie):
            title = movie.title
            videos = try? await client.fetch(.movieVideos(id: movie.id))
        case .tvShow(let show):
            title = show.title
            videos = try? await client.fetch(.tvShowVideos(id: show.id))
        case .tvSeason(let season):
            // O app não consulta vídeos por temporada: usa os da série.
            title = "\(season.tvShow.title) · \(season.title)"
            videos = try? await client.fetch(.tvShowVideos(id: season.showID))
        }

        guard let trailer = TrailerPicker.best(from: videos) else {
            return .result(dialog: "I couldn't find a trailer for \(title).")
        }
        try await continueInForeground(alwaysConfirm: false)
        router.presentTrailer(trailer, title: title)
        return .result(dialog: "Playing the trailer for \(title).")
    }
}

enum TrailerPicker {
    /// Trailer oficial do YouTube primeiro; qualquer trailer do YouTube como fallback.
    static func best(from videos: VideosResponse?) -> Video? {
        let trailers = (videos?.results ?? []).filter(\.isYouTubeTrailer)
        return trailers.first(where: { $0.official == true }) ?? trailers.first
    }
}
