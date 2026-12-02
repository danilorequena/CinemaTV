import Foundation
import SwiftData
import Testing
@testable import CinemaTVCore

@MainActor
@Suite struct LifetimeSummaryServiceTests {
    @Test func summarizesTheStoreUsingCachedMetadataAndEpisodeRuntimes() async throws {
        let container = try ModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let watchedAt = try #require(ISO8601DateFormatter().date(from: "2024-03-02T12:00:00Z"))
        context.insert(MoviesWatched(id: 603, name: "The Matrix", watchedAt: watchedAt))
        let show = TVShowWatchingModel(id: 100, name: "A Long Story", firstAirDate: "2020-01-01", totalEpisodes: 2)
        context.insert(show)
        let season = SeasonSD(episodeCount: 2, seasonNumber: 1, tvShow: show)
        context.insert(season)
        context.insert(EpisodeSD(episodeNumber: 1, name: "Pilot", runtime: 45, seasonNumber: 1, showID: 100, watchedAt: watchedAt, season: season))
        context.insert(LifetimeProfile(birthDateISO: "1990-05-14", updatedAt: watchedAt))
        try context.save()

        let (cache, url) = makeCache()
        defer { try? FileManager.default.removeItem(at: url) }
        await cache.putMovie(.init(runtimeMinutes: 136, genres: ["Action"], releaseYear: 1999), id: 603, locale: "en_US")

        let summary = try await LifetimeSummaryService(context: context, cache: cache).summary(locale: "en_US")

        #expect(summary.snapshot.movieCount == 1)
        #expect(summary.snapshot.episodeCount == 1)
        #expect(summary.snapshot.totalKnownMinutes == 136 + 45)
        #expect(summary.snapshot.topGenres.first?.name == "Action")
        // A série não tem metadata em cache: conta como pendente (gêneros).
        #expect(summary.pendingMetadataCount == 1)
        #expect(summary.birthDate != nil)
        #expect(summary.lifePercentage != nil)
    }

    @Test func scopeRestrictsTheSummaryToOneMediaType() async throws {
        let container = try ModelContainerFactory.makeInMemory()
        let context = container.mainContext
        context.insert(MoviesWatched(id: 603, name: "The Matrix", watchedAt: nil))
        context.insert(EpisodeSD(episodeNumber: 1, name: "Pilot", runtime: 45, seasonNumber: 1, showID: 100, watchedAt: nil, season: nil))
        try context.save()
        let (cache, url) = makeCache()
        defer { try? FileManager.default.removeItem(at: url) }
        await cache.putMovie(.init(runtimeMinutes: 136, genres: [], releaseYear: 1999), id: 603, locale: "en_US")
        let service = LifetimeSummaryService(context: context, cache: cache)

        let movies = try await service.summary(scope: .movies, locale: "en_US")
        #expect(movies.snapshot.movieCount == 1)
        #expect(movies.snapshot.episodeCount == 0)
        #expect(movies.snapshot.totalKnownMinutes == 136)

        let shows = try await service.summary(scope: .tvShows, locale: "en_US")
        #expect(shows.snapshot.movieCount == 0)
        #expect(shows.snapshot.episodeCount == 1)
        #expect(shows.snapshot.totalKnownMinutes == 45)
    }

    @Test func emptyStoreProducesAnEmptySummary() async throws {
        let container = try ModelContainerFactory.makeInMemory()
        let (cache, url) = makeCache()
        defer { try? FileManager.default.removeItem(at: url) }

        let summary = try await LifetimeSummaryService(context: container.mainContext, cache: cache).summary()

        #expect(summary.snapshot.totalItemCount == 0)
        #expect(summary.pendingMetadataCount == 0)
        #expect(summary.birthDate == nil)
        #expect(summary.lifePercentage == nil)
    }

    @Test func builderListsSeasonsMissingEpisodeRuntimes() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let context = container.mainContext
        context.insert(EpisodeSD(episodeNumber: 1, name: "A", runtime: 0, seasonNumber: 2, showID: 7, watchedAt: nil, season: nil))
        context.insert(EpisodeSD(episodeNumber: 2, name: "B", runtime: 30, seasonNumber: 3, showID: 7, watchedAt: nil, season: nil))
        try context.save()

        let builder = try LifetimeSummaryService(context: context, cache: makeCache().0).makeBuilder()

        #expect(builder.missingRuntimeSeasons == [LifetimeSeasonKey(showID: 7, seasonNumber: 2)])
        #expect(builder.missingEpisodeKeys == ["7-2-1"])
        #expect(builder.watchedShowIDs == [7])
    }

    private func makeCache() -> (LifetimeMetadataCache, URL) {
        let url = FileManager.default.temporaryDirectory.appending(path: "lifetime-summary-\(UUID().uuidString).json")
        return (LifetimeMetadataCache(fileURL: url), url)
    }
}
