//
//  MediaItemDecodingTests.swift
//  CinemaTVKit
//

import Foundation
import Testing
@testable import CinemaTVCore

@Suite struct MediaItemDecodingTests {
    private func decode<T: Decodable>(_ json: String, as type: T.Type) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: Data(json.utf8))
    }

    @Test func decodesMoviePayload() throws {
        let json = """
        {
            "id": 603,
            "title": "The Matrix",
            "overview": "A hacker...",
            "poster_path": "/matrix.jpg",
            "backdrop_path": "/matrix-back.jpg",
            "vote_average": 8.2,
            "release_date": "1999-03-31"
        }
        """
        let item = try decode(json, as: MediaItem.self)
        #expect(item.id == 603)
        #expect(item.title == "The Matrix")
        #expect(item.mediaType == .movie)
        #expect(item.releaseYear == "1999")
        #expect(item.posterURL?.absoluteString == "https://image.tmdb.org/t/p/w500/matrix.jpg")
    }

    @Test func decodesTVShowPayload() throws {
        let json = """
        {
            "id": 1399,
            "name": "Game of Thrones",
            "overview": "Seven noble families...",
            "poster_path": "/got.jpg",
            "vote_average": 8.4,
            "first_air_date": "2011-04-17"
        }
        """
        let item = try decode(json, as: MediaItem.self)
        #expect(item.title == "Game of Thrones")
        #expect(item.mediaType == .tvShow)
        #expect(item.releaseYear == "2011")
    }

    @Test func decodesMultiSearchWithExplicitMediaType() throws {
        let json = """
        {
            "id": 31,
            "name": "Tom Hanks",
            "profile_path": "/hanks.jpg",
            "media_type": "person"
        }
        """
        let item = try decode(json, as: MediaItem.self)
        #expect(item.mediaType == .person)
        #expect(item.posterPath == "/hanks.jpg")
    }

    @Test func decodesPagedResponse() throws {
        let json = """
        {
            "page": 1,
            "results": [{"id": 1, "title": "A", "vote_average": 5.0}],
            "total_pages": 3,
            "total_results": 60
        }
        """
        let page = try decode(json, as: PagedResponse<MediaItem>.self)
        #expect(page.results.count == 1)
        #expect(page.hasMorePages)
    }
}

@Suite struct MediaItemPopularityTests {
    private func item(_ id: Int, _ popularity: Double?) -> MediaItem {
        MediaItem(id: id, title: "T\(id)", overview: "", posterPath: nil, backdropPath: nil,
                  voteAverage: 0, releaseDate: nil, mediaType: .movie, popularity: popularity)
    }

    @Test func dropsObscureHomonymsKeepingOrder() {
        let results = [item(1, 2), item(2, 180), item(3, 40), item(4, 9), item(5, nil)]
        #expect(MediaItem.droppingObscure(results).map(\.id) == [2, 3])
    }

    @Test func keepsEverythingWithoutPopularityData() {
        let results = [item(1, nil), item(2, nil)]
        #expect(MediaItem.droppingObscure(results).map(\.id) == [1, 2])
    }

    @Test func decodesPopularity() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let decoded = try decoder.decode(MediaItem.self, from: Data(#"{"id":157336,"title":"Interstellar","popularity":51.2}"#.utf8))
        #expect(decoded.popularity == 51.2)
    }
}
