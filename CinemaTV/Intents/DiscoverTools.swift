//
//  DiscoverTools.swift
//  CinemaTV
//
//  "O que eu assisto hoje?" pela Siri AI. A própria Siri preenche o filtro
//  (DiscoverFilter, @AppEntity(.generable)) a partir da frase — "algo curto
//  de comédia na Netflix", "uma série de terror nova" — e o tool devolve
//  3 sugestões num card, com + para salvar sem sair da Siri.
//
//  Critério: bem avaliados e populares no TMDB, disponíveis para assistir
//  nos serviços certos da região, sem filmes já vistos nem séries que a
//  pessoa já acompanha.
//

import Foundation
import AppIntents
import SwiftUI
import CinemaTVCore

// MARK: - Filtro gerado pela Siri

enum DiscoverMediaTypeValue: String, AppEnum {
    case any
    case movie
    case tvShow

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Media Type"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .any: "Movies or TV shows",
        .movie: "Movies",
        .tvShow: "TV shows"
    ]
}

@AppEntity(.generable)
struct DiscoverFilter: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Watch Suggestion Filter"

    @Property(
        title: "Type",
        description: "Movies, TV shows, or either. Use movies for \"a movie\"/\"um filme\", TV shows for \"a series\"/\"uma série\", otherwise either."
    )
    var mediaType: DiscoverMediaTypeValue

    @Property(
        title: "Genre",
        description: "One genre the person asked for, in English or Portuguese, for example comedy, horror, drama, sci-fi, comédia, terror. Empty when no genre is mentioned."
    )
    var genre: String?

    @Property(
        title: "Maximum Runtime",
        description: "Longest acceptable runtime in minutes (for TV shows, per episode). Use about 100 for \"something short\"/\"algo curto\" and 30 for a short episode. Empty when length isn't mentioned."
    )
    var maxRuntimeMinutes: Int?

    @Property(
        title: "Released After",
        description: "Earliest release year, for example 2020 for \"something recent\"/\"algo recente\" or \"new\". Empty when not mentioned."
    )
    var releasedAfterYear: Int?

    @Property(
        title: "Streaming Service",
        description: "A streaming service the person named, for example Netflix, Prime Video, Max, Disney+, Apple TV+. Empty when none is named."
    )
    var streamingService: String?

    @Property(
        title: "Only My Services",
        description: "True to limit suggestions to the streaming services the person subscribes to (the default). False only when they ask for anything regardless of service."
    )
    var onlyMyServices: Bool

    init() {
        self.mediaType = .any
        self.onlyMyServices = true
    }

    var displayRepresentation: DisplayRepresentation {
        let parts = [genre, streamingService, maxRuntimeMinutes.map { "≤ \($0) min" }].compactMap(\.self)
        return DisplayRepresentation(title: "Watch suggestions", subtitle: "\(parts.joined(separator: " · "))")
    }
}

// MARK: - Tool

@AppIntent(.tool)
struct RecommendTitlesIntent {
    static let title: LocalizedStringResource = "Suggest Something to Watch"
    static let description = IntentDescription(
        "Suggests three movies or TV shows to watch now, available on the person's streaming services in their region, skipping movies they already watched and shows they already follow in CinemaTV. Use it for requests like \"what should I watch tonight\", \"suggest a short comedy on Netflix\", \"a new horror series\", \"o que eu assisto hoje\", \"me indica um filme curto de comédia\", \"uma série de terror na Netflix\"."
    )

    @Parameter(
        title: "Filter",
        description: "What the person wants: type, genre, maximum runtime, release year and streaming service, filled from their request."
    )
    var filter: DiscoverFilter

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let picks = await DiscoverRecommender.recommend(filter)
        let snippet = RecommendationsSnippetIntent(picks: picks)
        guard !picks.isEmpty else {
            return .result(
                dialog: "I couldn't find anything matching that on your streaming services. Try a different genre or service.",
                snippetIntent: snippet
            )
        }
        let names = ListFormatter.localizedString(byJoining: picks.map(\.title))
        return .result(dialog: "Here are some picks: \(names).", snippetIntent: snippet)
    }
}

// MARK: - Recomendação

struct DiscoverPick: Hashable, Sendable {
    let id: Int
    let isMovie: Bool
    let title: String
    let year: String?
    let posterPath: String?

    /// Codificação em uma string, para passar ao card como parâmetro primitivo.
    var token: String {
        [isMovie ? "m" : "t", String(id), title, year ?? "", posterPath ?? ""].joined(separator: "\u{1F}")
    }

    init(id: Int, isMovie: Bool, title: String, year: String?, posterPath: String?) {
        self.id = id
        self.isMovie = isMovie
        self.title = title
        self.year = year
        self.posterPath = posterPath
    }

    init?(token: String) {
        let parts = token.components(separatedBy: "\u{1F}")
        guard parts.count == 5, let id = Int(parts[1]) else { return nil }
        self.init(
            id: id,
            isMovie: parts[0] == "m",
            title: parts[2],
            year: parts[3].isEmpty ? nil : parts[3],
            posterPath: parts[4].isEmpty ? nil : parts[4]
        )
    }

    var mediaItem: MediaItem {
        MediaItem(
            id: id, title: title, overview: "", posterPath: posterPath, backdropPath: nil,
            voteAverage: 0, releaseDate: year.map { "\($0)-01-01" }, mediaType: isMovie ? .movie : .tvShow
        )
    }
}

enum DiscoverRecommender {
    static let count = 3

    @MainActor
    static func recommend(_ filter: DiscoverFilter) async -> [DiscoverPick] {
        let client = IntentSupport.makeTMDBClient()
        let region = TMDBRegion.current
        let kinds: [StreamingMediaKind] = switch filter.mediaType {
        case .movie: [.movie]
        case .tvShow: [.tv]
        case .any: [.movie, .tv]
        }

        // Serviços: o citado na frase, senão os que a pessoa assina.
        var providerIDs: [Int] = []
        if let named = filter.streamingService, !named.isEmpty {
            async let movieCatalog: WatchProviderCatalogResponse? = try? client.fetch(.movieWatchProviderCatalog, parameters: ["watch_region": region])
            async let tvCatalog: WatchProviderCatalogResponse? = try? client.fetch(.tvWatchProviderCatalog, parameters: ["watch_region": region])
            let catalog = await (movieCatalog?.results ?? []) + (tvCatalog?.results ?? [])
            if let provider = DiscoverRecommendationQuery.provider(named: named, in: catalog) {
                providerIDs = [provider.id]
            }
        } else if filter.onlyMyServices {
            providerIDs = Array(StreamingServicePreferences.load(from: AppDefaults.shared).providerIDs(for: region))
        }

        let today = Date.now.formatted(.iso8601.year().month().day())
        let pages = await withTaskGroup(of: (StreamingMediaKind, [MediaItem]).self) { group in
            for kind in kinds {
                let genres = DiscoverRecommendationGenre.filter(for: filter.genre, kind: kind)
                let query = DiscoverRecommendationQuery(
                    kind: kind,
                    region: region,
                    providerIDs: providerIDs,
                    includeGenres: genres?.include ?? [],
                    excludeGenres: genres?.exclude ?? [],
                    maxRuntimeMinutes: filter.maxRuntimeMinutes,
                    releasedAfterYear: filter.releasedAfterYear,
                    today: today
                )
                group.addTask {
                    let page: PagedResponse<MediaItem>? = try? await client.fetch(query.endpoint, parameters: query.parameters)
                    return (kind, page?.results ?? [])
                }
            }
            var pages: [StreamingMediaKind: [MediaItem]] = [:]
            for await (kind, items) in group {
                pages[kind] = items
            }
            return pages
        }

        // Sem o que a pessoa já viu ou já acompanha.
        let watchlist = WatchlistStore(container: AppContainer.shared)
        let tracking = TVShowTrackingStore(container: AppContainer.shared)
        let movies = (pages[.movie] ?? []).filter { !watchlist.isWatched(movieID: $0.id) }
        let shows = (pages[.tv] ?? []).filter { !tracking.isFollowing(showID: $0.id) }

        // Alterna filme/série quando os dois tipos valem.
        var merged: [(MediaItem, Bool)] = []
        for index in 0..<max(movies.count, shows.count) {
            if index < movies.count { merged.append((movies[index], true)) }
            if index < shows.count { merged.append((shows[index], false)) }
        }
        return merged.prefix(count).map { item, isMovie in
            DiscoverPick(id: item.id, isMovie: isMovie, title: item.title, year: item.releaseYear, posterPath: item.posterPath)
        }
    }
}

// MARK: - Card

struct RecommendationsSnippetIntent: SnippetIntent {
    static let title: LocalizedStringResource = "Watch Suggestions Snippet"

    // Só primitivos: cada sugestão codificada numa string.
    @Parameter(title: "Picks") var tokens: [String]

    init() {}
    init(picks: [DiscoverPick]) {
        self.tokens = picks.map(\.token)
    }

    @MainActor
    func perform() async throws -> some IntentResult & ShowsSnippetView {
        let watchlist = WatchlistStore(container: AppContainer.shared)
        let tracking = TVShowTrackingStore(container: AppContainer.shared)
        var rows: [RecommendationRow] = []
        for pick in tokens.compactMap(DiscoverPick.init(token:)) {
            let saved = pick.isMovie ? watchlist.isInWatchlist(movieID: pick.id) : tracking.isFollowing(showID: pick.id)
            rows.append(RecommendationRow(pick: pick, poster: await SnippetPoster.load(pick.posterPath), isSaved: saved))
        }
        return .result(view: RecommendationsSnippetView(rows: rows))
    }
}

struct RecommendationRow: Identifiable {
    let pick: DiscoverPick
    let poster: Image?
    let isSaved: Bool
    var id: String { pick.token }
}

struct RecommendationsSnippetView: View {
    let rows: [RecommendationRow]

    var body: some View {
        // Cores chapadas: o renderer remoto não desenha glass/Material.
        VStack(alignment: .leading, spacing: 12) {
            if rows.isEmpty {
                Label("No suggestions right now", systemImage: "sparkles")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
            ForEach(rows) { row in
                HStack(spacing: 12) {
                    openButton(row)
                        .buttonStyle(.plain)
                    Spacer(minLength: 8)
                    saveButton(row)
                        .buttonStyle(.plain)
                        .disabled(row.isSaved)
                }
            }
        }
        .padding(16)
    }

    @ViewBuilder
    private func openButton(_ row: RecommendationRow) -> some View {
        if row.pick.isMovie {
            Button(intent: OpenMovieIntent(target: MovieEntity(item: row.pick.mediaItem))) { label(row) }
        } else {
            Button(intent: OpenTVShowIntent(target: TVShowEntity(item: row.pick.mediaItem))) { label(row) }
        }
    }

    private func label(_ row: RecommendationRow) -> some View {
        HStack(spacing: 12) {
            SnippetPosterView(poster: row.poster, width: 48, height: 72)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.pick.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Text(subtitle(row.pick))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func subtitle(_ pick: DiscoverPick) -> String {
        let kind = pick.isMovie ? String(localized: "Movie") : String(localized: "TV Show")
        return [pick.year, kind].compactMap(\.self).joined(separator: " · ")
    }

    @ViewBuilder
    private func saveButton(_ row: RecommendationRow) -> some View {
        if row.pick.isMovie {
            Button(intent: AddMovieToWatchlistIntent(movie: MovieEntity(item: row.pick.mediaItem))) { saveIcon(row.isSaved) }
        } else {
            Button(intent: FollowShowIntent(show: TVShowEntity(item: row.pick.mediaItem))) { saveIcon(row.isSaved) }
        }
    }

    private func saveIcon(_ saved: Bool) -> some View {
        Image(systemName: saved ? "checkmark" : "plus")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(saved ? Color.green : Color.accentColor)
            .frame(width: 36, height: 36)
            .background((saved ? Color.green : Color.accentColor).opacity(0.12), in: .circle)
    }
}
