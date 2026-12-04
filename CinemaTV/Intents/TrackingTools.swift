//
//  TrackingTools.swift
//  CinemaTV
//
//  Tools da Siri AI (@AppIntent(.tool)) para acompanhar séries: próximo
//  episódio, marcar episódio/temporada, progresso e deixar de acompanhar.
//  Respondem dentro da Siri (fala + card); o app só abre se a pessoa tocar.
//
//  Títulos e descrições são lidos pelo modelo da Siri: escritos para quem
//  não conhece o app, com o formato de cada parâmetro.
//

import Foundation
import AppIntents
import SwiftUI
import CinemaTVCore

// MARK: - Próximo episódio

@AppIntent(.tool)
struct GetUpNextIntent {
    static let title: LocalizedStringResource = "Get Next Episodes"
    static let description = IntentDescription(
        "Lists the next unwatched episode of every TV show the person follows in CinemaTV. Use it when the person asks about their shows in general, not one show by name (for one show, use Get Next Episode of Show). Always use it instead of answering from memory or earlier messages, because progress changes often. Examples: \"what's next on my shows\", \"what should I keep watching\", \"onde eu parei nas minhas séries\", \"o que eu continuo assistindo\"."
    )

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[TVEpisodeEntity]> & ProvidesDialog & ShowsSnippetIntent {
        let store = TVShowTrackingStore(container: AppContainer.shared)
        let snippet = UpNextSnippetIntent(showID: nil)
        let upNext = try UpNextLoader.allUpNext(store: store)
        guard let first = upNext.first else {
            return .result(value: [], dialog: "You're all caught up. No shows have unwatched episodes.", snippetIntent: snippet)
        }
        let episodes = await UpNextLoader.entities(for: Array(upNext.prefix(5)))
        let firstShow = (try? store.show(id: first.showID))??.name ?? ""
        return .result(
            value: episodes,
            dialog: "You have \(upNext.count) shows to keep watching. Next up: \(firstShow), season \(first.seasonNumber), episode \(first.episodeNumber).",
            snippetIntent: snippet
        )
    }
}

/// Uma série só, com o parâmetro obrigatório: com ele opcional (no
/// GetUpNextIntent) a Siri chamava o tool sem preencher a série.
@AppIntent(.tool)
struct GetNextEpisodeIntent {
    static let title: LocalizedStringResource = "Get Next Episode of Show"
    static let description = IntentDescription(
        "Finds the next episode the person should watch in one TV show they follow in CinemaTV. Use it whenever a show is named. Always use it instead of answering from memory or earlier messages, because progress changes often. Examples: \"what's the next episode of Silo\", \"which Silo episode is next\", \"qual o próximo episódio de Silo\", \"qual episódio de Silo eu vejo agora\"."
    )

    @Parameter(title: "TV Show", description: "The TV show the person names, by title (for example Silo).")
    var show: TVShowEntity

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[TVEpisodeEntity]> & ProvidesDialog & ShowsSnippetIntent {
        let store = TVShowTrackingStore(container: AppContainer.shared)
        let snippet = UpNextSnippetIntent(showID: show.id)
        guard store.isFollowing(showID: show.id) else {
            return .result(value: [], dialog: "You're not following \(show.title) in CinemaTV.", snippetIntent: snippet)
        }
        guard let next = store.upNext(showID: show.id) else {
            return .result(value: [], dialog: "You're all caught up on \(show.title).", snippetIntent: snippet)
        }
        let episodes = await UpNextLoader.entities(for: [next])
        return .result(
            value: episodes,
            dialog: "Next up in \(show.title): season \(next.seasonNumber), episode \(next.episodeNumber)\(UpNextLoader.nameSuffix(next)).",
            snippetIntent: snippet
        )
    }
}

enum UpNextLoader {
    /// Próximo episódio de cada série acompanhada, na ordem da biblioteca.
    @MainActor
    static func allUpNext(store: TVShowTrackingStore) throws -> [UpNextEpisode] {
        try store.watchingShows().compactMap { store.upNext(of: $0) }
    }

    /// Entities completas (para encadear com outros tools), em paralelo.
    static func entities(for upNext: [UpNextEpisode]) async -> [TVEpisodeEntity] {
        let loader = TVCatalogLoader()
        let indexed = await withTaskGroup(of: (Int, TVEpisodeEntity?).self) { group in
            for (index, next) in upNext.enumerated() {
                group.addTask {
                    (index, await loader.episode(showID: next.showID, seasonNumber: next.seasonNumber, episodeNumber: next.episodeNumber))
                }
            }
            return await group.reduce(into: [Int: TVEpisodeEntity]()) { $0[$1.0] = $1.1 }
        }
        return upNext.indices.compactMap { indexed[$0] }
    }

    static func nameSuffix(_ next: UpNextEpisode) -> String {
        next.name.map { ", “\($0)”" } ?? ""
    }
}

// MARK: - Marcar episódio / temporada

// Série + números, não uma entity de episódio: a Siri resolve bem o nome
// da série e tira os números da frase ("primeiro episódio" = 1), mas não
// conseguia montar a entity composta "Severance T1E1" a partir do texto.
@AppIntent(.tool)
struct MarkEpisodeWatchedIntent {
    static let title: LocalizedStringResource = "Mark Episode as Watched"
    static let description = IntentDescription(
        "Marks one episode of a TV show as watched in CinemaTV and starts following the show if needed. Episodes that haven't aired yet can't be marked. Examples: \"mark Severance season 1 episode 1 as watched\", \"I watched the first episode of Severance\", \"marca o episódio 3 da temporada 2 de Silo como visto\", \"vi o primeiro episódio de Severance\"."
    )

    @Parameter(title: "TV Show", description: "The TV show, by title (for example Severance).")
    var show: TVShowEntity

    @Parameter(
        title: "Season",
        description: "Season number. Use 1 for \"first season\", and 1 when the person names only an episode of a show with one season or says \"the first episode\"."
    )
    var seasonNumber: Int

    @Parameter(title: "Episode", description: "Episode number within the season. Use 1 for \"first episode\", 2 for \"second\", and so on.")
    var episodeNumber: Int

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let snippet = ShowProgressSnippetIntent(showID: show.id, title: show.title, posterPath: show.posterPath)
        guard let season = await TVCatalogLoader().season(showID: show.id, seasonNumber: seasonNumber),
              let episode = season.episodes.first(where: { $0.episodeNumber == episodeNumber }) else {
            return .result(
                dialog: "I couldn't find season \(seasonNumber), episode \(episodeNumber) of \(show.title).",
                snippetIntent: snippet
            )
        }
        guard episode.hasAired else {
            return .result(dialog: "That episode of \(show.title) hasn't aired yet.", snippetIntent: snippet)
        }
        let store = TVShowTrackingStore(container: AppContainer.shared)
        try await TrackingSupport.ensureFollowing(showID: show.id, store: store)
        try store.markEpisodeWatched(episode, showID: show.id)

        if let next = store.upNext(showID: show.id) {
            return .result(
                dialog: "Marked season \(seasonNumber), episode \(episodeNumber) of \(show.title) as watched. Next up: season \(next.seasonNumber), episode \(next.episodeNumber).",
                snippetIntent: snippet
            )
        }
        return .result(
            dialog: "Marked season \(seasonNumber), episode \(episodeNumber) of \(show.title) as watched. You're all caught up.",
            snippetIntent: snippet
        )
    }
}

@AppIntent(.tool)
struct MarkSeasonWatchedIntent {
    static let title: LocalizedStringResource = "Mark Season as Watched"
    static let description = IntentDescription(
        "Marks every aired episode of one season of a TV show as watched in CinemaTV and starts following the show if needed. Examples: \"mark season 1 of Severance as watched\", \"I finished the first season of The Bear\", \"marca a temporada 1 de Severance como vista\", \"terminei a primeira temporada de Silo\"."
    )

    @Parameter(title: "TV Show", description: "The TV show, by title (for example Severance).")
    var show: TVShowEntity

    @Parameter(title: "Season", description: "Season number. Use 1 for \"first season\", 2 for \"second\", and so on.")
    var seasonNumber: Int

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let snippet = ShowProgressSnippetIntent(showID: show.id, title: show.title, posterPath: show.posterPath)
        guard let details = await TVCatalogLoader().season(showID: show.id, seasonNumber: seasonNumber) else {
            return .result(dialog: "I couldn't load season \(seasonNumber) of \(show.title). Try again in a moment.", snippetIntent: snippet)
        }
        let store = TVShowTrackingStore(container: AppContainer.shared)
        try await TrackingSupport.ensureFollowing(showID: show.id, store: store)
        try store.markSeasonWatched(details, showID: show.id)
        let progress = store.seasonProgress(showID: show.id, seasonNumber: seasonNumber)
        return .result(
            dialog: "Marked season \(seasonNumber) of \(show.title) as watched: \(progress.watched) of \(progress.total) episodes.",
            snippetIntent: snippet
        )
    }
}

// MARK: - Progresso

@AppIntent(.tool)
struct GetShowProgressIntent {
    // Título centrado na pessoa: com "TV Show Progress" a Siri respondia
    // "quantos episódios faltam" com dados da série na web.
    static let title: LocalizedStringResource = "Get My Progress in TV Show"
    static let description = IntentDescription(
        "Tells the person's own progress in a TV show they follow in CinemaTV: how many episodes they have watched, how many they still have left to watch and which episode is next. Use it, not general knowledge about the show, for requests like \"how far am I in Silo\", \"how many episodes of Silo are left\", \"how many episodes of Silo have I watched\", \"quanto falta para eu terminar Silo\", \"em que ponto eu estou de Silo\", \"quantos episódios de Silo eu já vi\"."
    )

    @Parameter(title: "TV Show", description: "The TV show to check, by name.")
    var show: TVShowEntity

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let store = TVShowTrackingStore(container: AppContainer.shared)
        let snippet = ShowProgressSnippetIntent(showID: show.id, title: show.title, posterPath: show.posterPath)
        guard store.isFollowing(showID: show.id) else {
            return .result(dialog: "You're not following \(show.title) in CinemaTV.", snippetIntent: snippet)
        }
        let progress = store.showProgress(showID: show.id)
        if progress.isComplete {
            return .result(dialog: "You've watched all \(progress.total) episodes of \(show.title).", snippetIntent: snippet)
        }
        return .result(
            dialog: "You've watched \(progress.watched) of \(progress.total) episodes of \(show.title), \(progress.total - progress.watched) to go.",
            snippetIntent: snippet
        )
    }
}

// MARK: - Deixar de acompanhar

@AppIntent(.tool)
struct UnfollowShowIntent {
    static let title: LocalizedStringResource = "Stop Following TV Show"
    static let description = IntentDescription(
        "Stops following a TV show in CinemaTV. This deletes the person's watched episodes for that show, so it asks for confirmation when there is progress."
    )

    @Parameter(title: "TV Show", description: "The followed TV show to stop following, by name.")
    var show: TVShowEntity

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = TVShowTrackingStore(container: AppContainer.shared)
        guard store.isFollowing(showID: show.id) else {
            return .result(dialog: "You're not following \(show.title).")
        }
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

// MARK: - Filmes

@AppIntent(.tool)
struct UnmarkMovieWatchedIntent {
    static let title: LocalizedStringResource = "Unmark Movie as Watched"
    static let description = IntentDescription(
        "Removes a movie from the person's watched history in CinemaTV, for example when it was marked by mistake."
    )

    @Parameter(title: "Movie", description: "The watched movie to unmark, by title.")
    var movie: MovieEntity

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let store = WatchlistStore(container: AppContainer.shared)
        guard store.isWatched(movieID: movie.id) else {
            return .result(dialog: "\(movie.title) isn't marked as watched.", snippetIntent: MovieCardSnippetIntent(movie: movie))
        }
        try store.unmarkWatched(movieID: movie.id)
        return .result(dialog: "\(movie.title) is no longer marked as watched.", snippetIntent: MovieCardSnippetIntent(movie: movie))
    }
}

// MARK: - Apoio

enum TrackingSupport {
    /// Marcar episódio exige a série acompanhada (o store grava por temporada).
    @MainActor
    static func ensureFollowing(showID: Int, store: TVShowTrackingStore) async throws {
        guard !store.isFollowing(showID: showID) else { return }
        let details: TVShowDetails = try await IntentSupport.makeTMDBClient().fetch(.tvShowDetail(id: showID))
        try store.follow(details)
        SpotlightIndexer.index(TVShowEntity(item: details.mediaItem))
    }
}

/// Botão dos cards: marca o próximo episódio sem sair da Siri. Só
/// primitivos como parâmetro, e invisível no app Atalhos.
struct MarkNextEpisodeFromSnippetIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark Next Episode as Watched"
    static let isDiscoverable = false

    @Parameter(title: "Show ID") var showID: Int
    @Parameter(title: "Season") var seasonNumber: Int
    @Parameter(title: "Episode") var episodeNumber: Int

    init() {}
    init(_ next: UpNextEpisode) {
        self.showID = next.showID
        self.seasonNumber = next.seasonNumber
        self.episodeNumber = next.episodeNumber
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let season = await TVCatalogLoader().season(showID: showID, seasonNumber: seasonNumber),
              let episode = season.episodes.first(where: { $0.episodeNumber == episodeNumber }) else {
            return .result()
        }
        try TVShowTrackingStore(container: AppContainer.shared).markEpisodeWatched(episode, showID: showID)
        return .result()
    }
}

// MARK: - Cards

struct UpNextSnippetIntent: SnippetIntent {
    static let title: LocalizedStringResource = "Up Next Snippet"

    @Parameter(title: "Show ID") var showID: Int?

    init() {}
    init(showID: Int?) {
        self.showID = showID
    }

    @MainActor
    func perform() async throws -> some IntentResult & ShowsSnippetView {
        let store = TVShowTrackingStore(container: AppContainer.shared)
        let shows = try store.watchingShows().filter { showID == nil || $0.id == showID }
        var rows: [UpNextRow] = []
        for show in shows {
            guard let id = show.id, let next = store.upNext(of: show) else { continue }
            rows.append(UpNextRow(
                showID: id,
                showName: show.name ?? "",
                next: next,
                poster: await SnippetPoster.load(show.imagePath),
                progress: store.showProgress(of: show)
            ))
            if rows.count == 4 { break }
        }
        return .result(view: UpNextSnippetView(rows: rows))
    }
}

struct UpNextRow: Identifiable {
    let showID: Int
    let showName: String
    let next: UpNextEpisode
    let poster: Image?
    let progress: WatchProgress
    var id: Int { showID }
}

struct UpNextSnippetView: View {
    let rows: [UpNextRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if rows.isEmpty {
                Label("You're all caught up", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
            }
            ForEach(rows) { row in
                HStack(spacing: 12) {
                    Button(intent: OpenTVShowIntent(target: TVShowEntity(item: MediaItem(
                        id: row.showID, title: row.showName, overview: "", posterPath: nil,
                        backdropPath: nil, voteAverage: 0, releaseDate: nil, mediaType: .tvShow
                    )))) {
                        HStack(spacing: 12) {
                            SnippetPosterView(poster: row.poster, width: 44, height: 66)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.showName)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text("S\(row.next.seasonNumber) E\(row.next.episodeNumber)\(row.next.name.map { " · \($0)" } ?? "")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                ProgressView(value: row.progress.fraction)
                                    .tint(.accentColor)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 8)
                    Button(intent: MarkNextEpisodeFromSnippetIntent(row.next)) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 36, height: 36)
                            .background(Color.accentColor.opacity(0.12), in: .circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Mark as watched"))
                }
            }
        }
        .padding(16)
    }
}

struct ShowProgressSnippetIntent: SnippetIntent {
    static let title: LocalizedStringResource = "TV Show Progress Snippet"

    @Parameter(title: "Show ID") var showID: Int
    @Parameter(title: "Title") var title: String
    @Parameter(title: "Poster") var posterPath: String?

    init() {}
    init(showID: Int, title: String, posterPath: String?) {
        self.showID = showID
        self.title = title
        self.posterPath = posterPath
    }

    @MainActor
    func perform() async throws -> some IntentResult & ShowsSnippetView {
        let store = TVShowTrackingStore(container: AppContainer.shared)
        let following = store.isFollowing(showID: showID)
        return .result(view: ShowProgressSnippetView(
            showID: showID,
            title: title,
            poster: await SnippetPoster.load(posterPath),
            isFollowing: following,
            progress: following ? store.showProgress(showID: showID) : nil,
            next: following ? store.upNext(showID: showID) : nil
        ))
    }
}

struct ShowProgressSnippetView: View {
    let showID: Int
    let title: String
    let poster: Image?
    let isFollowing: Bool
    let progress: WatchProgress?
    let next: UpNextEpisode?

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            SnippetPosterView(poster: poster, width: 64, height: 96)
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.headline)
                    .lineLimit(2)
                if let progress, progress.total > 0 {
                    ProgressView(value: progress.fraction)
                        .tint(progress.isComplete ? .green : .accentColor)
                    Text("\(progress.watched) of \(progress.total) episodes watched")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if !isFollowing {
                    SnippetStatusChip(label: "Not following", symbolName: "tv", tint: .secondary)
                }
                if let next {
                    HStack(spacing: 8) {
                        Text("Next: S\(next.seasonNumber) E\(next.episodeNumber)\(next.name.map { " · \($0)" } ?? "")")
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button(intent: MarkNextEpisodeFromSnippetIntent(next)) {
                            Label("Watched", systemImage: "checkmark")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.accentColor.opacity(0.12), in: .capsule)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Spacer(minLength: 0)
            Button(intent: OpenTVShowIntent(target: TVShowEntity(item: MediaItem(
                id: showID, title: title, overview: "", posterPath: nil,
                backdropPath: nil, voteAverage: 0, releaseDate: nil, mediaType: .tvShow
            )))) {
                SnippetOpenIcon()
            }
            .buttonStyle(.plain)
        }
        .padding(16)
    }
}
