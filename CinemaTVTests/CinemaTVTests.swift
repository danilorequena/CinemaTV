//
//  CinemaTVTests.swift
//  CinemaTVTests
//
//  Created by Danilo Requena on 07/11/21.
//

import Foundation
import Testing
import CinemaTVCore
@testable import CinemaTV

// MARK: - DeepLink

@Suite("DeepLink parsing")
struct DeepLinkTests {
    @Test("cinematv://movie/603 parses to .movie(id: 603)")
    func parsesMovieLink() throws {
        let url = try #require(URL(string: "cinematv://movie/603"))
        #expect(DeepLink(url: url) == .movie(id: 603))
    }

    @Test("cinematv://tvshow/1399 parses to .tvShow(id: 1399)")
    func parsesTVShowLink() throws {
        let url = try #require(URL(string: "cinematv://tvshow/1399"))
        #expect(DeepLink(url: url) == .tvShow(id: 1399))
    }

    @Test("cinematv://watchlist parses to .watchlist")
    func parsesWatchlistLink() throws {
        let url = try #require(URL(string: "cinematv://watchlist"))
        #expect(DeepLink(url: url) == .watchlist)
    }

    @Test("cinematv://search?q=matrix parses to .search(query: \"matrix\")")
    func parsesSearchLinkWithQuery() throws {
        let url = try #require(URL(string: "cinematv://search?q=matrix"))
        #expect(DeepLink(url: url) == .search(query: "matrix"))
    }

    @Test("cinematv://search without query parses to .search(query: nil)")
    func parsesSearchLinkWithoutQuery() throws {
        let url = try #require(URL(string: "cinematv://search"))
        #expect(DeepLink(url: url) == .search(query: nil))
    }

    @Test("cinematv://tvshow/1399/season/2 parses to .tvSeason")
    func parsesTVSeasonLink() throws {
        let url = try #require(URL(string: "cinematv://tvshow/1399/season/2"))
        #expect(DeepLink(url: url) == .tvSeason(showID: 1399, seasonNumber: 2))
    }

    @Test("Unrecognized TV show sub-paths still open the show")
    func tvShowSubPathFallsBackToShow() throws {
        let url = try #require(URL(string: "cinematv://tvshow/1399/season/notanumber"))
        #expect(DeepLink(url: url) == .tvShow(id: 1399))
    }

    @Test(
        "Invalid URLs return nil",
        arguments: [
            "https://movie/603",          // wrong scheme
            "cinematv://unknown",         // unknown host
            "cinematv://movie",           // movie without id
            "cinematv://movie/notanumber", // movie with non-numeric id
            "cinematv://tvshow",           // tv show without id
            "cinematv://tvshow/notanumber" // tv show with non-numeric id
        ]
    )
    func invalidURLsReturnNil(urlString: String) throws {
        let url = try #require(URL(string: urlString))
        #expect(DeepLink(url: url) == nil)
    }

    @Test(
        "Round-trip: DeepLink(url: link.url) == link",
        arguments: [
            DeepLink.movie(id: 603),
            DeepLink.tvShow(id: 1399),
            DeepLink.tvSeason(showID: 1399, seasonNumber: 2),
            DeepLink.watchlist,
            DeepLink.lifetime,
            DeepLink.discover,
            DeepLink.search(query: "matrix"),
            DeepLink.search(query: nil)
        ]
    )
    func roundTrip(link: DeepLink) {
        #expect(DeepLink(url: link.url) == link)
    }
}

// MARK: - AppRouter

@Suite("AppRouter deep link handling")
@MainActor
struct AppRouterTests {
    @Test("tracking is the default tab")
    func trackingIsDefaultTab() {
        let router = AppRouter()

        #expect(router.selectedTab == .tracking)
    }

    @Test("an external open bypasses first-run onboarding for this launch")
    func externalLinkTakesPriorityOverOnboarding() {
        let router = AppRouter()
        #expect(!router.receivedExternalOpen)

        router.open(.watchlist)

        #expect(router.receivedExternalOpen)
        #expect(router.selectedTab == .tracking)
    }

    @Test("only external imports bypass first-run onboarding")
    func externalImportTakesPriorityOverOnboarding() {
        let router = AppRouter()
        router.presentLibraryImport()
        #expect(!router.receivedExternalOpen)

        router.openLibraryImport(text: "The Matrix", destination: .watchlist)

        #expect(router.receivedExternalOpen)
        guard case .libraryImport(let request)? = router.presentation?.content else {
            Issue.record("The external import was not presented")
            return
        }
        #expect(request.text == "The Matrix")
        #expect(request.destination == .watchlist)
    }

    @Test("lifetime and discover links select their tab and reset its path")
    func lifetimeAndDiscoverSelectTheirTabs() {
        let router = AppRouter()
        router.lifetimePath.append(Route.movieDetail(id: 603))
        router.discoverPath.append(Route.discoverDeck)

        router.open(.lifetime)
        #expect(router.selectedTab == .lifetime)
        #expect(router.lifetimePath.isEmpty)

        router.open(.discover)
        #expect(router.selectedTab == .discover)
        #expect(router.discoverPath.isEmpty)
    }

    @Test("a season link presents the show with the season pushed")
    func seasonLinkPresentsShowAndSeason() {
        let router = AppRouter()
        router.selectedTab = .search

        router.open(.tvSeason(showID: 1399, seasonNumber: 2))

        guard case .externalMedia(.tvShow(let id))? = router.presentation?.content else {
            Issue.record("The show was not presented")
            return
        }
        #expect(id == 1399)
        #expect(router.externalMediaPath.count == 1)
        #expect(router.selectedTab == .search)
    }

    @Test("opening a movie externally preserves the current tab and Discover path")
    func openMoviePreservesCurrentNavigation() async {
        let router = AppRouter()
        router.selectedTab = .search
        router.discoverPath.append(Route.tvShowDetail(id: 1399))
        let initialCount = router.discoverPath.count

        router.open(.movie(id: 603))

        await Task { @MainActor in }.value
        #expect(router.selectedTab == .search)
        #expect(router.discoverPath.count == initialCount)
    }

    @Test("opening a TV show externally preserves the current tab and Discover path")
    func openTVShowPreservesCurrentNavigation() async {
        let router = AppRouter()
        router.selectedTab = .tracking
        router.discoverPath.append(Route.movieDetail(id: 603))
        let initialCount = router.discoverPath.count

        router.open(.tvShow(id: 1399))

        await Task { @MainActor in }.value
        #expect(router.selectedTab == .tracking)
        #expect(router.discoverPath.count == initialCount)
    }

    @Test("a season opened from an external TV show does not navigate the hidden tab")
    func externalSeasonPushLeavesTabPathsUntouched() {
        let router = AppRouter()
        router.open(.tvShow(id: 1399))

        router.push(.season(tvShowID: 1399, seasonNumber: 1, sourceID: nil))

        #expect(router.trackingPath.isEmpty)
        #expect(router.discoverPath.isEmpty)
        #expect(router.searchPath.isEmpty)
        #expect(router.externalMediaPath.count == 1)
    }

    @Test("opening media externally replaces an active import presentation")
    func externalMediaReplacesImport() {
        let router = AppRouter()
        router.presentLibraryImport(text: "Dune")

        router.open(.movie(id: 603))

        guard case .some(.externalMedia(.movie(id: 603))) = router.presentation?.content else {
            Issue.record("The movie should replace the import presentation")
            return
        }
    }

    @Test("starting import replaces an external media presentation")
    func importReplacesExternalMedia() {
        let router = AppRouter()
        router.open(.movie(id: 603))

        router.presentLibraryImport(text: "Dune")

        guard case .some(.libraryImport(let request)) = router.presentation?.content else {
            Issue.record("The import should replace the movie presentation")
            return
        }
        #expect(request.text == "Dune")
    }

    @Test("open(.watchlist) selects tracking tab and resets trackingPath")
    func openWatchlistSelectsTrackingTabAndResetsPath() {
        let router = AppRouter()
        router.trackingPath.append("something")

        router.open(.watchlist)

        #expect(router.selectedTab == .tracking)
        #expect(router.trackingPath.isEmpty)
    }

    @Test("open(.search(query:)) selects search tab and sets searchQuery")
    func openSearchWithQuerySetsQuery() {
        let router = AppRouter()

        router.open(.search(query: "matrix"))

        #expect(router.selectedTab == .search)
        #expect(router.searchQuery == "matrix")
        #expect(router.searchPath.isEmpty)
    }

    @Test("open(.search(query: nil)) keeps existing searchQuery")
    func openSearchWithNilQueryKeepsExistingQuery() {
        let router = AppRouter()
        router.searchQuery = "blade runner"

        router.open(.search(query: nil))

        #expect(router.selectedTab == .search)
        #expect(router.searchQuery == "blade runner")
    }
}

// MARK: - Visual Intelligence

@Suite("VisualMediaResult mapping")
struct VisualMediaQueryTests {
    private func item(id: Int, type: MediaItem.MediaType, title: String = "Item") -> MediaItem {
        MediaItem(
            id: id,
            title: title,
            overview: "",
            posterPath: nil,
            backdropPath: nil,
            voteAverage: 0,
            releaseDate: nil,
            mediaType: type
        )
    }

    @Test("Person results are filtered out")
    func filtersPersons() {
        let results = VisualMediaResult.results(from: [
            item(id: 1, type: .person),
            item(id: 2, type: .movie),
            item(id: 3, type: .person)
        ])

        #expect(results.count == 1)
    }

    @Test("Movies and TV shows map to their union cases")
    func mapsMediaTypesToCases() throws {
        let results = VisualMediaResult.results(from: [
            item(id: 603, type: .movie, title: "The Matrix"),
            item(id: 1399, type: .tvShow, title: "Game of Thrones")
        ])

        try #require(results.count == 2)
        guard case .movie(let movie) = results[0] else {
            Issue.record("Expected .movie as first result")
            return
        }
        guard case .tvShow(let show) = results[1] else {
            Issue.record("Expected .tvShow as second result")
            return
        }
        #expect(movie.id == 603)
        #expect(show.id == 1399)
    }

    @Test("Duplicates of the same type and id are removed")
    func deduplicatesSameTypeAndID() {
        let results = VisualMediaResult.results(from: [
            item(id: 603, type: .movie),
            item(id: 603, type: .movie),
            item(id: 1399, type: .tvShow),
            item(id: 1399, type: .tvShow)
        ])

        #expect(results.count == 2)
    }

    @Test("A movie and a TV show sharing the same numeric id both survive")
    func sameIDAcrossTypesDoesNotCollide() {
        let results = VisualMediaResult.results(from: [
            item(id: 42, type: .movie),
            item(id: 42, type: .tvShow)
        ])

        #expect(results.count == 2)
    }

    @Test("Results are capped at 10")
    func capsAtTen() {
        let items = (1...25).map { item(id: $0, type: $0.isMultiple(of: 2) ? .movie : .tvShow) }

        #expect(VisualMediaResult.results(from: items).count == 10)
    }

    @Test("Empty input produces empty output")
    func emptyInput() {
        #expect(VisualMediaResult.results(from: []).isEmpty)
    }
}

@Suite("Boxes navigation")
@MainActor
struct BoxesNavigationTests {
    @Test func sharedEditionDeepLinkRoundTrips() {
        let link = DeepLink.box(editionID: UUID())
        #expect(DeepLink(url: link.url) == link)
        #expect(DeepLink(url: DeepLink.boxes.url) == .boxes)
    }

    @Test(arguments: [
        "cinematv://box/not-a-uuid",
        "cinematv://box/5c085737-b280-4b09-9bbf-9414c608c045/extra",
        "https://untrusted.example/boxes/5c085737-b280-4b09-9bbf-9414c608c045"
    ])
    func invalidBoxLinksAreRejected(_ raw: String) throws {
        #expect(DeepLink(url: try #require(URL(string: raw))) == nil)
    }

    @Test func receivingABoxSelectsLibraryAndPreservesOtherTabs() async {
        let router = AppRouter()
        router.selectedTab = .search
        router.searchQuery = "Interstellar"
        router.discoverPath.append(Route.movieDetail(id: 157336))
        router.open(.box(editionID: UUID()))
        #expect(router.selectedTab == .tracking)
        // Navigation appends on the next main-actor turn after switching tabs.
        await Task { @MainActor in }.value
        #expect(router.trackingPath.count == 1)
        #expect(router.discoverPath.count == 1)
        #expect(router.searchQuery == "Interstellar")
    }

    @Test func openingShelfOnActiveLibraryPushesImmediately() {
        let router = AppRouter()
        router.open(.boxes)
        #expect(router.trackingPath.count == 1)
    }
}

// MARK: - Siri AI: domínio .video

@Suite("TV search text parsing")
struct TVSearchRequestTests {
    @Test(
        "Extracts show, season and episode in English and Portuguese",
        arguments: [
            ("Severance S2E3", "severance", 2, 3),
            ("severance season 2 episode 3", "severance", 2, 3),
            ("temporada 2 episódio 3 de Severance", "severance", 2, 3),
            ("The Bear 3x07", "the bear", 3, 7),
            ("Severance season 2", "severance", 2, nil),
            ("Severance", "severance", nil, nil)
        ] as [(String, String, Int?, Int?)]
    )
    func parses(input: String, show: String, season: Int?, episode: Int?) {
        let request = TVSearchRequest(input)
        #expect(request.showQuery == show)
        #expect(request.seasonNumber == season)
        #expect(request.episodeNumber == episode)
    }
}

@Suite("Video schema helpers")
struct VideoSchemaHelperTests {
    @Test func tmdbDatesUseNoonUTCAndRoundTripThroughMediaItem() throws {
        let date = try #require(TMDBDate.date("2024-03-01"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        #expect(calendar.dateComponents([.year, .month, .day, .hour], from: date) == DateComponents(year: 2024, month: 3, day: 1, hour: 12))
        #expect(TMDBDate.date("") == nil)
        #expect(TMDBDate.date(nil) == nil)

        let movie = MovieEntity(item: MediaItem(
            id: 693134, title: "Dune: Part Two", overview: "", posterPath: "/p.jpg",
            backdropPath: "/b.jpg", voteAverage: 8, releaseDate: "2024-03-01", mediaType: .movie
        ))
        #expect(movie.mediaItem.releaseDate == "2024-03-01")
        #expect(movie.description == nil)
        #expect(movie.images.map(\.type) == [.standardPoster])
    }

    @Test func imageQueryRebuildsEntitiesFromTheirIDs() async throws {
        let poster = try #require(VideoImageEntity(path: "/p.jpg", type: .standardPoster))
        let rebuilt = try await VideoImageQuery().entities(for: [poster.id, "garbage"])
        #expect(rebuilt.map(\.id) == [poster.id])
        #expect(rebuilt.first?.url == poster.url)
    }

    @Test func castAndCrewMergesRolesForTheSamePerson() {
        let people = VideoPersonEntity.castAndCrew(
            cast: [
                CastMember(id: 2, name: "Second", character: "B", profilePath: nil, order: 1),
                CastMember(id: 1, name: "Lead", character: "A", profilePath: nil, order: 0)
            ],
            crew: [
                CrewMember(id: 1, name: "Lead", job: "Director", department: "Directing", profilePath: nil),
                CrewMember(id: 3, name: "Grip", job: "Key Grip", department: "Crew", profilePath: nil)
            ]
        )
        #expect(people.map(\.id) == [1, 2])
        #expect(people.first?.roles == [.actor, .director])
        #expect(people.first?.characterNames == ["A"])
    }

    @Test func trailerPickerPrefersOfficialYouTubeTrailers() throws {
        let videos = try JSONDecoder().decode(VideosResponse.self, from: Data("""
            {"id":1,"results":[
              {"id":"a","key":"teaser","name":"Teaser","site":"YouTube","type":"Teaser","official":true},
              {"id":"b","key":"fan","name":"Fan","site":"YouTube","type":"Trailer","official":false},
              {"id":"c","key":"vimeo","name":"Vimeo","site":"Vimeo","type":"Trailer","official":true},
              {"id":"d","key":"official","name":"Official","site":"YouTube","type":"Trailer","official":true}
            ]}
            """.utf8))
        #expect(TrailerPicker.best(from: videos)?.key == "official")
        #expect(TrailerPicker.best(from: nil) == nil)
    }

    @Test func compositeIdentifiersRoundTrip() {
        let seasonID = TVSeasonEntity.identifier(showID: 95396, seasonNumber: 2)
        #expect(TVSeasonEntity.parse(seasonID)! == (95396, 2))
        let episodeID = TVEpisodeEntity.identifier(showID: 95396, seasonNumber: 2, episodeNumber: 3)
        #expect(TVEpisodeEntity.parse(episodeID)! == (95396, 2, 3))
        #expect(TVSeasonEntity.parse(episodeID) == nil)
        #expect(TVEpisodeEntity.parse("x-1-2") == nil)
    }

    @MainActor
    @Test func presentingATrailerReplacesThePresentation() {
        let router = AppRouter()
        router.open(.tvSeason(showID: 1399, seasonNumber: 1))

        router.presentTrailer(Video(id: "v", key: "abc", name: "Trailer", site: "YouTube", type: "Trailer", official: true), title: "GoT")

        guard case .trailer(let video, let title)? = router.presentation?.content else {
            Issue.record("The trailer was not presented")
            return
        }
        #expect(video.key == "abc")
        #expect(title == "GoT")
        #expect(router.externalMediaPath.isEmpty)
    }
}

@Suite("Where to watch summary")
struct WhereToWatchSummaryTests {
    private func providers(_ json: String) throws -> RegionProviders {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(RegionProviders.self, from: Data(json.utf8))
    }

    @Test func splitsSubscribedStreamingAndRentalsWithoutDuplicates() throws {
        let region = try providers("""
            {"link":"https://www.themoviedb.org/tv/95396/watch?locale=BR",
             "flatrate":[{"provider_id":350,"provider_name":"Apple TV+"},{"provider_id":8,"provider_name":"Netflix"}],
             "free":[{"provider_id":8,"provider_name":"Netflix"}],
             "rent":[{"provider_id":2,"provider_name":"Apple TV"},{"provider_id":350,"provider_name":"Apple TV+"}],
             "buy":[{"provider_id":2,"provider_name":"Apple TV"}]}
            """)

        let summary = WhereToWatchSummary(providers: region, preferredIDs: [350])

        #expect(summary.subscribed.map(\.id) == [350])
        #expect(summary.otherStreaming.map(\.id) == [8])
        #expect(summary.rentOrBuy.map(\.id) == [2])
        #expect(summary.watchPageURL?.host() == "www.themoviedb.org")
        #expect(!summary.isEmpty)
    }

    @Test func missingRegionIsEmpty() {
        let summary = WhereToWatchSummary(providers: nil, preferredIDs: [8])
        #expect(summary.isEmpty)
        #expect(summary.watchPageURL == nil)
    }
}

@Suite("Library title matching")
struct LibraryTitleMatchTests {
    @Test(
        "Normalizes case, accents and punctuation",
        arguments: [
            ("Dune: Part Two", "dune part two"),
            ("  Silo ", "silo"),
            ("Ruptura", "ruptura"),
            ("Amélie", "amelie"),
            ("Spider-Man: No Way Home", "spider man no way home"),
        ]
    )
    func normalizes(input: String, expected: String) {
        #expect(LibraryTitleMatch.normalized(input) == expected)
    }

    @Test func emptyTextHasNoKey() {
        #expect(LibraryTitleMatch.normalized("  :  ").isEmpty)
    }
}

@Suite("Discover picks")
struct DiscoverPickTests {
    @Test func tokenRoundTripsEveryField() throws {
        let pick = DiscoverPick(id: 693134, isMovie: true, title: "Dune: Part Two", year: "2024", posterPath: "/p.jpg")
        let decoded = try #require(DiscoverPick(token: pick.token))
        #expect(decoded == pick)
    }

    @Test func tokenKeepsMissingOptionalsEmpty() throws {
        let pick = DiscoverPick(id: 95396, isMovie: false, title: "Severance", year: nil, posterPath: nil)
        let decoded = try #require(DiscoverPick(token: pick.token))
        #expect(decoded == pick)
        #expect(decoded.mediaItem.mediaType == .tvShow)
        #expect(DiscoverPick(token: "garbage") == nil)
    }
}
