//
//  TrailerSnippet.swift
//  CinemaTV
//
//  Card do trailer dentro da Siri: miniatura com ▶︎, título e nome do
//  vídeo. Tocar em Assistir abre o player do app já com o vídeo; YouTube
//  abre o vídeo no YouTube; + salva sem sair da Siri.
//

import Foundation
import AppIntents
import SwiftUI
import UIKit
import CinemaTVCore

// MARK: - Snippet

struct TrailerSnippetIntent: SnippetIntent {
    static let title: LocalizedStringResource = "Trailer Snippet"

    // Só primitivos: o sistema re-hidrata os parâmetros a cada redraw.
    @Parameter(title: "Kind") var kind: WhereToWatchKind
    @Parameter(title: "ID") var id: Int
    @Parameter(title: "Title") var title: String
    @Parameter(title: "Video") var videoKey: String?
    @Parameter(title: "Video Name") var videoName: String?

    init() {}
    init(kind: WhereToWatchKind, id: Int, title: String, videoKey: String?, videoName: String?) {
        self.kind = kind
        self.id = id
        self.title = title
        self.videoKey = videoKey
        self.videoName = videoName
    }

    @MainActor
    func perform() async throws -> some IntentResult & ShowsSnippetView {
        let isSaved: Bool = switch kind {
        case .movie:
            WatchlistStore(container: AppContainer.shared).isInWatchlist(movieID: id)
                || WatchlistStore(container: AppContainer.shared).isWatched(movieID: id)
        case .tvShow:
            TVShowTrackingStore(container: AppContainer.shared).isFollowing(showID: id)
        }
        return .result(view: TrailerSnippetView(
            kind: kind,
            id: id,
            title: title,
            videoKey: videoKey,
            videoName: videoName,
            thumbnail: await TrailerThumbnail.load(videoKey),
            isSaved: isSaved
        ))
    }
}

enum TrailerThumbnail {
    /// Miniatura do YouTube como Image concreta (o card é renderizado fora do
    /// app, então AsyncImage não teria chance de carregar).
    static func load(_ key: String?) async -> Image? {
        guard let key,
              let url = URL(string: "https://img.youtube.com/vi/\(key)/hqdefault.jpg"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let image = UIImage(data: data) else { return nil }
        return Image(uiImage: image)
    }

    static func watchURL(_ key: String) -> URL? {
        URL(string: "https://www.youtube.com/watch?v=\(key)")
    }
}

// MARK: - Botão ▶︎

/// Abre o player do app com o trailer já escolhido. Invisível no Atalhos:
/// só existe para o botão do card.
struct PlayTrailerInAppIntent: AppIntent {
    static let title: LocalizedStringResource = "Play Trailer in CinemaTV"
    static let isDiscoverable = false
    static var supportedModes: IntentModes { .foreground }

    @Parameter(title: "Video") var videoKey: String
    @Parameter(title: "Video Name") var videoName: String
    @Parameter(title: "Title") var title: String

    @Dependency
    private var router: AppRouter

    init() {}
    init(videoKey: String, videoName: String, title: String) {
        self.videoKey = videoKey
        self.videoName = videoName
        self.title = title
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        router.presentTrailer(
            Video(id: videoKey, key: videoKey, name: videoName, site: "YouTube", type: "Trailer", official: nil),
            title: title
        )
        return .result()
    }
}

// MARK: - View

struct TrailerSnippetView: View {
    let kind: WhereToWatchKind
    let id: Int
    let title: String
    let videoKey: String?
    let videoName: String?
    let thumbnail: Image?
    let isSaved: Bool

    var body: some View {
        // Cores chapadas: o renderer remoto não desenha glass/Material.
        VStack(alignment: .leading, spacing: 12) {
            preview

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                    .lineLimit(2)
                if let videoName {
                    Text(videoName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("No trailer available")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                if let videoKey {
                    Button(intent: PlayTrailerInAppIntent(videoKey: videoKey, videoName: videoName ?? title, title: title)) {
                        Label("Watch", systemImage: "play.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.accentColor, in: .capsule)
                    }
                    .buttonStyle(.plain)
                    if let url = TrailerThumbnail.watchURL(videoKey) {
                        Button(intent: OpenURLIntent(url)) {
                            Label("YouTube", systemImage: "arrow.up.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Color.accentColor.opacity(0.12), in: .capsule)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer(minLength: 0)
                saveButton
            }
        }
        .padding(16)
    }

    @ViewBuilder
    private var preview: some View {
        ZStack {
            if let thumbnail {
                thumbnail
                    .resizable()
                    .aspectRatio(16 / 9, contentMode: .fill)
            } else {
                Color(.systemGray5)
            }
            if videoKey != nil {
                Image(systemName: "play.fill")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(.black.opacity(0.55), in: .circle)
            } else {
                Image(systemName: "film")
                    .font(.system(size: 28))
                    .foregroundStyle(.secondary)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private var saveButton: some View {
        Group {
            switch kind {
            case .movie:
                Button(intent: AddMovieToWatchlistIntent(movie: MovieEntity(item: mediaItem(.movie)))) { saveIcon }
            case .tvShow:
                Button(intent: FollowShowIntent(show: TVShowEntity(item: mediaItem(.tvShow)))) { saveIcon }
            }
        }
        .buttonStyle(.plain)
        .disabled(isSaved)
    }

    private var saveIcon: some View {
        Image(systemName: isSaved ? "checkmark" : "plus")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(isSaved ? Color.green : Color.accentColor)
            .frame(width: 36, height: 36)
            .background((isSaved ? Color.green : Color.accentColor).opacity(0.12), in: .circle)
    }

    private func mediaItem(_ type: MediaItem.MediaType) -> MediaItem {
        MediaItem(id: id, title: title, overview: "", posterPath: nil, backdropPath: nil, voteAverage: 0, releaseDate: nil, mediaType: type)
    }
}

#Preview("Trailer") {
    TrailerSnippetView(
        kind: .movie,
        id: 693134,
        title: "Dune: Part Two",
        videoKey: "Way9Dexny3w",
        videoName: "Official Trailer 3",
        thumbnail: nil,
        isSaved: false
    )
}
