import Foundation
import Testing
@testable import CinemaTVCore

@Suite struct DiscoverRecommendationQueryTests {
    @Test(arguments: [
        ("comédia", StreamingMediaKind.movie, 35),
        ("Comedy", .tv, 35),
        ("terror", .movie, 27),
        ("ficção científica", .movie, 878),
        ("sci-fi", .tv, 10765),
        ("ação", .tv, 10759),
        ("filme de suspense", .movie, 53),
    ])
    func mapsGenresInPortugueseAndEnglish(name: String, kind: StreamingMediaKind, expected: Int) {
        #expect(DiscoverRecommendationGenre.id(for: name, kind: kind) == expected)
    }

    @Test func horrorSeriesExcludesCrimeProcedurals() throws {
        let tv = try #require(DiscoverRecommendationGenre.filter(for: "série de terror", kind: .tv))
        #expect(tv.include == [9648, 10765])
        #expect(tv.exclude == [80])
        let movie = try #require(DiscoverRecommendationGenre.filter(for: "terror", kind: .movie))
        #expect(movie.include == [27])
        #expect(movie.exclude.isEmpty)

        let parameters = DiscoverRecommendationQuery(
            kind: .tv, region: "BR", providerIDs: [8], includeGenres: tv.include, excludeGenres: tv.exclude,
            maxRuntimeMinutes: nil, releasedAfterYear: nil, today: "2026-12-04"
        ).parameters
        #expect(parameters["with_genres"] == "9648,10765")
        #expect(parameters["without_genres"] == "80")
    }

    @Test func unknownOrEmptyGenreIsIgnored() {
        #expect(DiscoverRecommendationGenre.id(for: "qualquer coisa", kind: .movie) == nil)
        #expect(DiscoverRecommendationGenre.id(for: "", kind: .movie) == nil)
        #expect(DiscoverRecommendationGenre.id(for: nil, kind: .tv) == nil)
    }

    @Test func buildsMovieParametersWithEveryFilter() {
        let query = DiscoverRecommendationQuery(
            kind: .movie, region: "BR", providerIDs: [8, 337], includeGenres: [35],
            maxRuntimeMinutes: 100, releasedAfterYear: 2020, today: "2026-12-04"
        )
        let parameters = query.parameters
        #expect(query.endpoint == .discoverMovies)
        #expect(parameters["with_watch_providers"] == "8|337")
        #expect(parameters["watch_region"] == "BR")
        #expect(parameters["with_genres"] == "35")
        #expect(parameters["with_runtime.lte"] == "100")
        #expect(parameters["primary_release_date.gte"] == "2020-01-01")
        #expect(parameters["primary_release_date.lte"] == "2026-12-04")
        #expect(parameters["sort_by"] == "popularity.desc")
    }

    @Test func anyServiceAndNoOptionalFiltersOmitThoseParameters() {
        let parameters = DiscoverRecommendationQuery(
            kind: .tv, region: "US", providerIDs: [],
            maxRuntimeMinutes: nil, releasedAfterYear: nil, today: "2026-12-04"
        ).parameters
        #expect(parameters["with_watch_providers"] == nil)
        #expect(parameters["with_genres"] == nil)
        #expect(parameters["without_genres"] == nil)
        #expect(parameters["with_runtime.lte"] == nil)
        #expect(parameters["first_air_date.lte"] == "2026-12-04")
        #expect(parameters["first_air_date.gte"] == nil)
    }

    @Test func matchesServiceNamesLoosely() {
        let catalog = [
            WatchProvider(providerId: 8, providerName: "Netflix", logoPath: nil),
            WatchProvider(providerId: 119, providerName: "Amazon Prime Video", logoPath: nil),
            WatchProvider(providerId: 350, providerName: "Apple TV+", logoPath: nil),
            WatchProvider(providerId: 1899, providerName: "Max", logoPath: nil),
        ]
        #expect(DiscoverRecommendationQuery.provider(named: "netflix", in: catalog)?.id == 8)
        #expect(DiscoverRecommendationQuery.provider(named: "Prime Video", in: catalog)?.id == 119)
        #expect(DiscoverRecommendationQuery.provider(named: "Apple TV+", in: catalog)?.id == 350)
        #expect(DiscoverRecommendationQuery.provider(named: "HBO Max", in: catalog)?.id == 1899)
        #expect(DiscoverRecommendationQuery.provider(named: "Globoplay", in: catalog) == nil)
    }
}
