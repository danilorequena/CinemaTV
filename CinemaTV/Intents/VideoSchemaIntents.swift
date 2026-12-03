//
//  VideoSchemaIntents.swift
//  CinemaTV
//
//  Intents do domínio .video (iOS 27.3): a Siri já entende essas ações, sem
//  `.tool` (que daria erro de build em schema suportado pela Siri).
//
//  A Siri só roteia pedidos de vídeo ("toca", "trailer", "watchlist") para
//  apps de reprodução — quem adota o grupo playContent + IntentValueQuery.
//  O CinemaTV adota o grupo: "assistir X no CinemaTV" abre o título no app,
//  na tela com onde assistir (o TMDB não dá deep link para os streamings).
//
//  - addToWatchList / removeFromWatchList: filme → watchlist; série → seguir.
//  - playContent (+ VideoPlaybackQuery): abre o título com onde assistir.
//  - playTrailer: toca o trailer no player do app.
//
//  Os intents antigos (AddMovieToWatchlistIntent etc.) continuam: são o
//  contrato de atalhos salvos e dos botões dos snippets.
//

import Foundation
import AppIntents
import MediaIntents
import CinemaTVCore

// MARK: - Conteúdo aceito

@UnionValue
enum WatchListContentValue {
    case movie(MovieEntity)
    case tvShow(TVShowEntity)
}

@UnionValue
enum VideoContentValue {
    case movie(MovieEntity)
    case tvShow(TVShowEntity)
    case tvSeason(TVSeasonEntity)
    case tvEpisode(TVEpisodeEntity)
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
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        switch content {
        case .movie(let movie):
            let store = WatchlistStore(container: AppContainer.shared)
            if store.isWatched(movieID: movie.id) {
                return .result(dialog: "You've already watched \(movie.title).", snippetIntent: MovieCardSnippetIntent(movie: movie))
            }
            if store.isInWatchlist(movieID: movie.id) {
                return .result(dialog: "\(movie.title) is already in your watchlist.", snippetIntent: MovieCardSnippetIntent(movie: movie))
            }
            try store.addToWatchlist(movie.mediaItem)
            SpotlightIndexer.index(movie)
            return .result(dialog: "Added \(movie.title) to your watchlist.", snippetIntent: MovieCardSnippetIntent(movie: movie))

        case .tvShow(let show):
            let store = TVShowTrackingStore(container: AppContainer.shared)
            if store.isFollowing(showID: show.id) {
                return .result(dialog: "You're already following \(show.title).", snippetIntent: TVShowCardSnippetIntent(show: show))
            }
            // Seguir grava o skeleton de temporadas: precisa do detalhe completo.
            let details: TVShowDetails = try await IntentSupport.makeTMDBClient().fetch(.tvShowDetail(id: show.id))
            try store.follow(details)
            SpotlightIndexer.index(show)
            return .result(dialog: "Now following \(show.title). New episodes will show up in your Up Next.", snippetIntent: TVShowCardSnippetIntent(show: show))
        }
    }
}

@AppIntent(schema: .video.removeFromWatchList)
struct RemoveFromWatchlistVideoIntent {
    var content: WatchListContentValue

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        switch content {
        case .movie(let movie):
            let store = WatchlistStore(container: AppContainer.shared)
            guard store.isInWatchlist(movieID: movie.id) else {
                return .result(dialog: "\(movie.title) isn't in your watchlist.", snippetIntent: MovieCardSnippetIntent(movie: movie))
            }
            try store.removeFromWatchlist(movieID: movie.id)
            SpotlightIndexer.deindex(movieID: movie.id)
            return .result(dialog: "Removed \(movie.title) from your watchlist.", snippetIntent: MovieCardSnippetIntent(movie: movie))

        case .tvShow(let show):
            let store = TVShowTrackingStore(container: AppContainer.shared)
            guard store.isFollowing(showID: show.id) else {
                return .result(dialog: "You're not following \(show.title).", snippetIntent: TVShowCardSnippetIntent(show: show))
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
            return .result(dialog: "Stopped following \(show.title).", snippetIntent: TVShowCardSnippetIntent(show: show))
        }
    }
}

// MARK: - Reprodução

@AppIntent(schema: .video.playContent)
struct PlayContentVideoIntent {
    var content: VideoContentValue

    // Responde dentro da Siri (fala + card de onde assistir); o app só abre
    // se a pessoa tocar em "Abrir". .foreground(.dynamic): o schema exige
    // modo foreground, mas perform() nunca chama continueInForeground.
    static var supportedModes: IntentModes { .foreground(.dynamic) }

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let kind: WhereToWatchKind
        let id: Int
        let title: String
        let posterPath: String?
        var seasonNumber: Int?
        switch content {
        case .movie(let movie):
            (kind, id, title, posterPath) = (.movie, movie.id, movie.title, movie.posterPath)
        case .tvShow(let show):
            (kind, id, title, posterPath) = (.tvShow, show.id, show.title, show.posterPath)
        case .tvSeason(let season):
            (kind, id, posterPath) = (.tvShow, season.showID, season.posterPath ?? season.tvShow.posterPath)
            title = "\(season.tvShow.title) · \(season.title)"
            seasonNumber = season.seasonIndex
        case .tvEpisode(let episode):
            (kind, id, posterPath) = (.tvShow, episode.showID, episode.tvShow.posterPath)
            title = "\(episode.tvShow.title) · S\(episode.seasonIndex)E\(episode.episodeIndex)"
            seasonNumber = episode.seasonIndex
        }
        // TMDB não tem disponibilidade por temporada/episódio: vale a da série.
        let summary = await WhereToWatchLoader.summary(kind: kind, id: id)
        return .result(
            dialog: summary.dialog(for: title),
            snippetIntent: WhereToWatchSnippetIntent(
                kind: kind, id: id, title: title, posterPath: posterPath, seasonNumber: seasonNumber
            )
        )
    }
}

/// Metade "busca" do grupo de reprodução: a Siri entrega o que a pessoa quer
/// ver e devolvemos o conteúdo correspondente do TMDB.
struct VideoPlaybackQuery {
    func values(for input: VideoSearch) async throws -> [VideoContentValue] {
        switch input.criteria {
        case .searchQuery(let text):
            return await Self.content(matching: text)
        case .urls(let urls):
            return await Self.content(from: urls)
        case .unspecified:
            return try await Self.suggestions()
        @unknown default:
            return []
        }
    }

    /// Texto livre. Com temporada/episódio ("Severance S2E3"), resolve o
    /// episódio ou a temporada; senão, filmes e séries da busca do TMDB.
    static func content(matching text: String) async -> [VideoContentValue] {
        let request = TVSearchRequest(text)
        if request.seasonNumber != nil {
            if request.episodeNumber != nil,
               let episodes = try? await TVEpisodeQuery().entities(matching: text), !episodes.isEmpty {
                return episodes.prefix(5).map { .tvEpisode($0) }
            }
            if let seasons = try? await TVSeasonQuery().entities(matching: text), !seasons.isEmpty {
                return seasons.prefix(5).map { .tvSeason($0) }
            }
        }
        let client = IntentSupport.makeTMDBClient()
        guard let page: PagedResponse<MediaItem> = try? await client.fetch(.multiSearch, query: text) else { return [] }
        return VisualMediaResult.results(from: page.results).map { result in
            switch result {
            case .movie(let movie): .movie(movie)
            case .tvShow(let show): .tvShow(show)
            }
        }
    }

    /// Links do TMDB (themoviedb.org/movie/{id}, /tv/{id}[/season/{n}[/episode/{e}]])
    /// ou do próprio app (cinematv://).
    static func content(from urls: [URL]) async -> [VideoContentValue] {
        var results: [VideoContentValue] = []
        for url in urls {
            if let link = DeepLink(url: url) ?? tmdbLink(url) {
                switch link {
                case .movie(let id):
                    if let movie = try? await MovieQuery().entities(for: [id]).first { results.append(.movie(movie)) }
                case .tvShow(let id):
                    if let show = try? await TVShowQuery().entities(for: [id]).first { results.append(.tvShow(show)) }
                case .tvSeason(let showID, let seasonNumber):
                    let id = TVSeasonEntity.identifier(showID: showID, seasonNumber: seasonNumber)
                    if let season = try? await TVSeasonQuery().entities(for: [id]).first { results.append(.tvSeason(season)) }
                default:
                    continue
                }
            }
        }
        return results
    }

    static func tmdbLink(_ url: URL) -> DeepLink? {
        guard let host = url.host?.lowercased(), host == "themoviedb.org" || host.hasSuffix(".themoviedb.org") else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        // Slugs do TMDB: "603-the-matrix" → 603.
        func id(_ index: Int) -> Int? {
            guard parts.indices.contains(index) else { return nil }
            return Int(parts[index].prefix { $0.isNumber })
        }
        switch parts.first {
        case "movie": return id(1).map { .movie(id: $0) }
        case "tv":
            guard let showID = id(1) else { return nil }
            if parts.count >= 4, parts[2] == "season", let season = id(3) { return .tvSeason(showID: showID, seasonNumber: season) }
            return .tvShow(id: showID)
        default: return nil
        }
    }

    /// Sem critério: o próximo episódio das séries acompanhadas e a watchlist.
    @MainActor
    static func suggestions() async throws -> [VideoContentValue] {
        let episodes = try await TVEpisodeQuery().suggestedEntities().prefix(5).map { VideoContentValue.tvEpisode($0) }
        let movies = try await MovieQuery().suggestedEntities().prefix(5).map { VideoContentValue.movie($0) }
        return Array(episodes) + Array(movies)
    }
}

// MARK: - Trailer

@AppIntent(schema: .video.playTrailer)
struct PlayTrailerVideoIntent {
    var content: TrailerContentValue

    // Responde dentro da Siri com um card do trailer; o vídeo só abre no
    // player do app se a pessoa tocar em ▶︎. (Abrindo o app direto, a Siri
    // muitas vezes só dizia "Done." e a resposta se perdia.)
    static var supportedModes: IntentModes { .foreground(.dynamic) }

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let client = IntentSupport.makeTMDBClient()
        let title: String
        let kind: WhereToWatchKind
        let id: Int
        let videos: VideosResponse?
        switch content {
        case .movie(let movie):
            (title, kind, id) = (movie.title, .movie, movie.id)
            videos = try? await client.fetch(.movieVideos(id: movie.id))
        case .tvShow(let show):
            (title, kind, id) = (show.title, .tvShow, show.id)
            videos = try? await client.fetch(.tvShowVideos(id: show.id))
        case .tvSeason(let season):
            // O app não consulta vídeos por temporada: usa os da série.
            (title, kind, id) = ("\(season.tvShow.title) · \(season.title)", .tvShow, season.showID)
            videos = try? await client.fetch(.tvShowVideos(id: season.showID))
        }

        let trailer = TrailerPicker.best(from: videos)
        let snippet = TrailerSnippetIntent(
            kind: kind,
            id: id,
            title: title,
            videoKey: trailer?.key,
            videoName: trailer?.name
        )
        guard trailer != nil else {
            return .result(dialog: "I couldn't find a trailer for \(title).", snippetIntent: snippet)
        }
        return .result(dialog: "Here's the trailer for \(title).", snippetIntent: snippet)
    }
}

enum TrailerPicker {
    /// Trailer oficial do YouTube primeiro; qualquer trailer do YouTube como fallback.
    static func best(from videos: VideosResponse?) -> Video? {
        let trailers = (videos?.results ?? []).filter(\.isYouTubeTrailer)
        return trailers.first(where: { $0.official == true }) ?? trailers.first
    }
}
