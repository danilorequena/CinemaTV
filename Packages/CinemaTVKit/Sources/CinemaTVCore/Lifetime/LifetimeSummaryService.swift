//
//  LifetimeSummaryService.swift
//  CinemaTVKit
//
//  Montagem do Lifetime fora da UI: a tela (via @Query) e os App Intents
//  (via ModelContext) chegam ao mesmo LifetimeSnapshot pelo mesmo caminho.
//

import Foundation
import SwiftData

/// Converte os modelos do SwiftData + metadata do TMDB em registros do
/// `LifetimeStatistics`. Puro: não faz I/O.
public struct LifetimeSummaryBuilder {
    public let watchedMovies: [MoviesWatched]
    public let watchedEpisodes: [EpisodeSD]
    public let followedShows: [TVShowWatchingModel]
    public let reviews: [MovieReview]

    public init(
        watchedMovies: [MoviesWatched],
        watchedEpisodes: [EpisodeSD],
        followedShows: [TVShowWatchingModel],
        reviews: [MovieReview]
    ) {
        self.watchedMovies = watchedMovies
        self.watchedEpisodes = watchedEpisodes
        self.followedShows = followedShows
        self.reviews = reviews
    }

    // MARK: Metadata necessária

    public var movieIDs: [Int] {
        Array(Set(watchedMovies.compactMap { $0.id.flatMap(Int.init(exactly:)) })).sorted()
    }

    public var watchedShowIDs: [Int] {
        Array(Set(watchedEpisodes.compactMap(\.showID))).sorted()
    }

    /// Temporadas com episódios assistidos sem runtime gravado.
    public var missingRuntimeSeasons: [LifetimeSeasonKey] {
        Array(Set(watchedEpisodes.compactMap { episode -> LifetimeSeasonKey? in
            guard (episode.runtime ?? 0) <= 0,
                  let showID = episode.showID,
                  let seasonNumber = episode.seasonNumber,
                  episode.episodeNumber != nil else { return nil }
            return LifetimeSeasonKey(showID: showID, seasonNumber: seasonNumber)
        })).sorted()
    }

    /// Chave estável dos episódios sem runtime (usada pela tela como task id).
    public var missingEpisodeKeys: [String] {
        watchedEpisodes.compactMap { episode -> String? in
            guard (episode.runtime ?? 0) <= 0,
                  let showID = episode.showID,
                  let season = episode.seasonNumber,
                  let number = episode.episodeNumber else { return nil }
            return "\(showID)-\(season)-\(number)"
        }.sorted()
    }

    // MARK: Snapshot

    public func snapshot(
        movieMetadata: [Int: LifetimeMovieMetadata],
        showMetadata: [Int: LifetimeShowMetadata],
        seasonMetadata: [LifetimeSeasonKey: LifetimeSeasonMetadata]
    ) -> LifetimeSnapshot {
        let ratings = Dictionary(grouping: reviews.compactMap { review -> (Int, MovieReview)? in
            guard let id = review.movieID.flatMap(Int.init(exactly:)) else { return nil }
            return (id, review)
        }, by: \.0).compactMapValues { entries in
            entries.max { ($0.1.updatedAt ?? .distantPast) < ($1.1.updatedAt ?? .distantPast) }?.1.rating
        }
        let movies: [LifetimeMovieRecord] = watchedMovies.compactMap { movie in
            guard let id = movie.id.flatMap(Int.init(exactly:)) else { return nil }
            let metadata = movieMetadata[id]
            return LifetimeMovieRecord(
                id: id,
                title: movie.name ?? "",
                watchedAt: movie.watchedAt,
                runtimeMinutes: metadata?.runtimeMinutes,
                genres: metadata?.genres ?? [],
                releaseYear: metadata?.releaseYear,
                personalRating: ratings[id]
            )
        }
        let names = Dictionary(grouping: followedShows.compactMap { show -> (Int, String)? in
            guard let id = show.id else { return nil }
            return (id, show.name ?? "")
        }, by: \.0).compactMapValues { $0.first?.1 }
        let episodes: [LifetimeEpisodeRecord] = watchedEpisodes.compactMap { episode in
            guard let showID = episode.showID,
                  let seasonNumber = episode.seasonNumber,
                  let episodeNumber = episode.episodeNumber else { return nil }
            return LifetimeEpisodeRecord(
                showID: showID,
                showName: names[showID] ?? episode.season?.tvShow?.name ?? "",
                seasonNumber: seasonNumber,
                episodeNumber: episodeNumber,
                watchedAt: episode.watchedAt,
                runtimeMinutes: (episode.runtime ?? 0) > 0
                    ? episode.runtime
                    : seasonMetadata[LifetimeSeasonKey(showID: showID, seasonNumber: seasonNumber)]?.runtimesByEpisode[episodeNumber]
            )
        }
        let followedByID = Dictionary(grouping: followedShows.compactMap { show -> (Int, TVShowWatchingModel)? in
            guard let id = show.id else { return nil }
            return (id, show)
        }, by: \.0).compactMapValues { $0.first?.1 }
        let episodeNames = Dictionary(grouping: episodes, by: \.showID).compactMapValues { records in
            records.first(where: { !$0.showName.isEmpty })?.showName
        }
        let shows: [LifetimeShowRecord] = watchedShowIDs.map { id in
            let show = followedByID[id]
            return LifetimeShowRecord(
                id: id,
                name: show?.name ?? episodeNames[id] ?? "",
                firstAirYear: showMetadata[id]?.firstAirYear ?? show?.firstAirDate.flatMap { Int($0.prefix(4)) },
                genres: showMetadata[id]?.genres ?? [],
                status: show?.status
            )
        }
        return LifetimeStatistics.calculate(movies: movies, episodes: episodes, shows: shows)
    }

    /// Data de nascimento do perfil mais recente (CloudKit pode trazer duplicados).
    public static func birthDate(from profiles: [LifetimeProfile]) -> Date? {
        guard let iso = profiles.max(by: { ($0.updatedAt ?? .distantPast) < ($1.updatedAt ?? .distantPast) })?.birthDateISO else {
            return nil
        }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: iso)
    }
}

/// Recorte do Lifetime pedido pela Siri ("quantas horas de filme?").
public enum LifetimeScope: String, Sendable, CaseIterable {
    case all, movies, tvShows
}

extension LifetimeSummaryBuilder {
    /// Mesmo builder, só com o tipo pedido.
    public func filtered(to scope: LifetimeScope) -> LifetimeSummaryBuilder {
        switch scope {
        case .all:
            self
        case .movies:
            LifetimeSummaryBuilder(watchedMovies: watchedMovies, watchedEpisodes: [], followedShows: [], reviews: reviews)
        case .tvShows:
            LifetimeSummaryBuilder(watchedMovies: [], watchedEpisodes: watchedEpisodes, followedShows: followedShows, reviews: [])
        }
    }
}

/// Resultado consumido por App Intents (Siri) e outros pontos fora da tela.
public struct LifetimeSummary: Sendable, Equatable {
    public let snapshot: LifetimeSnapshot
    public let birthDate: Date?
    /// Itens cuja metadata (runtime/gêneros) ainda não está disponível —
    /// o total de minutos é um piso enquanto isso for > 0.
    public let pendingMetadataCount: Int

    public var lifePercentage: Double? {
        birthDate.flatMap { LifetimeStatistics.lifePercentage(totalKnownMinutes: snapshot.totalKnownMinutes, birthDate: $0) }
    }
}

@MainActor
public struct LifetimeSummaryService {
    private let context: ModelContext
    private let cache: LifetimeMetadataCache

    public init(context: ModelContext, cache: LifetimeMetadataCache = .shared) {
        self.context = context
        self.cache = cache
    }

    public func makeBuilder() throws -> LifetimeSummaryBuilder {
        LifetimeSummaryBuilder(
            watchedMovies: try context.fetch(FetchDescriptor<MoviesWatched>()),
            watchedEpisodes: try context.fetch(FetchDescriptor<EpisodeSD>()),
            followedShows: try context.fetch(FetchDescriptor<TVShowWatchingModel>()),
            reviews: try context.fetch(FetchDescriptor<MovieReview>())
        )
    }

    /// Snapshot com a metadata em cache. Com `client`, busca no TMDB até
    /// `networkBudget` itens faltantes (intents têm pouco tempo de execução;
    /// a tela continua fazendo o enriquecimento completo e progressivo).
    public func summary(
        scope: LifetimeScope = .all,
        locale: String = Locale.current.identifier,
        client: TMDBClient? = nil,
        networkBudget: Int = 0
    ) async throws -> LifetimeSummary {
        let builder = try makeBuilder().filtered(to: scope)
        let birthDate = LifetimeSummaryBuilder.birthDate(from: try context.fetch(FetchDescriptor<LifetimeProfile>()))
        let movieIDs = builder.movieIDs
        let showIDs = builder.watchedShowIDs
        let seasonKeys = builder.missingRuntimeSeasons

        var movies = await cache.cachedMovies(ids: movieIDs, locale: locale)
        var shows = await cache.cachedShows(ids: showIDs, locale: locale)
        var seasons = await cache.cachedSeasons(keys: seasonKeys, locale: locale)

        if let client, networkBudget > 0 {
            // Só o que afeta o total de minutos: runtimes de filmes e de
            // temporadas. Gêneros de séries ficam para a tela.
            var remaining = networkBudget
            for id in movieIDs where movies[id] == nil {
                guard remaining > 0 else { break }
                remaining -= 1
                if let metadata = try? await cache.loadMovie(id: id, locale: locale, client: client) { movies[id] = metadata }
            }
            for key in seasonKeys where seasons[key] == nil {
                guard remaining > 0 else { break }
                remaining -= 1
                if let metadata = try? await cache.loadSeason(showID: key.showID, seasonNumber: key.seasonNumber, locale: locale, client: client) { seasons[key] = metadata }
            }
        }

        let pending = (movieIDs.count - movies.count) + (showIDs.count - shows.count) + (seasonKeys.count - seasons.count)
        return LifetimeSummary(
            snapshot: builder.snapshot(movieMetadata: movies, showMetadata: shows, seasonMetadata: seasons),
            birthDate: birthDate,
            pendingMetadataCount: pending
        )
    }
}

extension LifetimeMetadataCache {
    /// Cache do processo em Caches/ (metadata pública do TMDB, só neste aparelho).
    public static let shared: LifetimeMetadataCache = {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return LifetimeMetadataCache(fileURL: directory.appending(path: "LifetimeMetadata.json"))
    }()
}
