//
//  WhereToWatchSnippet.swift
//  CinemaTV
//
//  Resposta inline de "assistir X no CinemaTV": a Siri fala onde o título
//  está disponível e mostra um card — o app só abre se a pessoa tocar.
//  O CinemaTV não reproduz; o que ele sabe é onde assistir, na região do
//  usuário, com os serviços que ele assina em destaque.
//

import Foundation
import AppIntents
import SwiftUI
import UIKit
import CinemaTVCore

// MARK: - Modelo (puro, testável)

struct WhereToWatchSummary: Equatable {
    /// Streaming/grátis nos serviços que o usuário marcou como assinante.
    let subscribed: [WatchProvider]
    /// Streaming/grátis/anúncios em outros serviços.
    let otherStreaming: [WatchProvider]
    /// Aluguel ou compra (sem duplicar quem já aparece acima).
    let rentOrBuy: [WatchProvider]
    let watchPageURL: URL?

    init(providers: RegionProviders?, preferredIDs: Set<Int>) {
        func unique(_ lists: [[WatchProvider]?], excluding: Set<Int> = []) -> [WatchProvider] {
            var seen = excluding
            return lists.flatMap { $0 ?? [] }.filter { seen.insert($0.id).inserted }
        }
        let streaming = unique([providers?.flatrate, providers?.free, providers?.ads])
        subscribed = streaming.filter { preferredIDs.contains($0.id) }
        otherStreaming = streaming.filter { !preferredIDs.contains($0.id) }
        rentOrBuy = unique([providers?.rent, providers?.buy], excluding: Set(streaming.map(\.id)))
        watchPageURL = providers?.watchPageURL
    }

    var isEmpty: Bool { subscribed.isEmpty && otherStreaming.isEmpty && rentOrBuy.isEmpty }

    static func names(_ providers: [WatchProvider], limit: Int = 3) -> String {
        ListFormatter.localizedString(byJoining: providers.prefix(limit).map(\.providerName))
    }

    /// Fala da Siri — curta, com o essencial; o card traz o resto.
    func dialog(for title: String) -> IntentDialog {
        if !subscribed.isEmpty {
            return "\(title) is on \(Self.names(subscribed)), which you subscribe to."
        }
        if !otherStreaming.isEmpty {
            return "\(title) is streaming on \(Self.names(otherStreaming))."
        }
        if !rentOrBuy.isEmpty {
            return "\(title) isn't streaming in your region, but you can rent or buy it on \(Self.names(rentOrBuy))."
        }
        return "I couldn't find where to watch \(title) in your region."
    }
}

enum WhereToWatchKind: String, AppEnum {
    case movie
    case tvShow

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Media Type"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .movie: "Movie",
        .tvShow: "TV Show"
    ]
}

enum WhereToWatchLoader {
    static func summary(kind: WhereToWatchKind, id: Int) async -> WhereToWatchSummary {
        let client = IntentSupport.makeTMDBClient()
        let response: WatchProvidersResponse? = switch kind {
        case .movie: try? await client.fetch(.movieWatchProviders(id: id))
        case .tvShow: try? await client.fetch(.tvShowWatchProviders(id: id))
        }
        let region = TMDBRegion.current
        let preferred = StreamingServicePreferences.load(from: AppDefaults.shared).providerIDs(for: region)
        return WhereToWatchSummary(providers: response?.results[region], preferredIDs: preferred)
    }
}

// MARK: - Snippet

struct WhereToWatchSnippetIntent: SnippetIntent {
    static let title: LocalizedStringResource = "Where to Watch Snippet"

    // Só primitivos: o sistema re-hidrata os parâmetros a cada redraw.
    @Parameter(title: "Kind") var kind: WhereToWatchKind
    @Parameter(title: "ID") var id: Int
    @Parameter(title: "Title") var title: String
    @Parameter(title: "Poster") var posterPath: String?
    /// Temporada: o card mostra o progresso do usuário nela.
    @Parameter(title: "Season") var seasonNumber: Int?

    init() {}
    init(kind: WhereToWatchKind, id: Int, title: String, posterPath: String?, seasonNumber: Int? = nil) {
        self.kind = kind
        self.id = id
        self.title = title
        self.posterPath = posterPath
        self.seasonNumber = seasonNumber
    }

    @MainActor
    func perform() async throws -> some IntentResult & ShowsSnippetView {
        let summary = await WhereToWatchLoader.summary(kind: kind, id: id)
        let shown = Array((summary.subscribed + summary.otherStreaming + summary.rentOrBuy).prefix(6))
        let logos = await SnippetLogos.load(shown)

        let status: String?
        let isSaved: Bool
        switch kind {
        case .movie:
            let store = WatchlistStore(container: AppContainer.shared)
            isSaved = store.isInWatchlist(movieID: id) || store.isWatched(movieID: id)
            status = store.isWatched(movieID: id) ? String(localized: "Watched") : nil
        case .tvShow:
            let store = TVShowTrackingStore(container: AppContainer.shared)
            isSaved = store.isFollowing(showID: id)
            if isSaved {
                let progress = seasonNumber.map { store.seasonProgress(showID: id, seasonNumber: $0) } ?? store.showProgress(showID: id)
                status = progress.total > 0 ? String(localized: "\(progress.watched) of \(progress.total) episodes watched") : nil
            } else {
                status = nil
            }
        }

        return .result(view: WhereToWatchSnippetView(
            kind: kind,
            id: id,
            title: title,
            seasonNumber: seasonNumber,
            poster: await SnippetPoster.load(posterPath),
            summary: summary,
            logos: logos,
            status: status,
            isSaved: isSaved
        ))
    }
}

enum SnippetLogos {
    /// Logos dos provedores como Image concreta (o card é renderizado fora
    /// do app, então AsyncImage não teria chance de carregar).
    static func load(_ providers: [WatchProvider]) async -> [Int: Image] {
        await withTaskGroup(of: (Int, Image?).self) { group in
            for provider in providers {
                group.addTask {
                    guard let url = TMDBImage.url(path: provider.logoPath, size: .thumbnail),
                          let (data, _) = try? await URLSession.shared.data(from: url),
                          let image = UIImage(data: data) else { return (provider.id, nil) }
                    return (provider.id, Image(uiImage: image))
                }
            }
            return await group.reduce(into: [:]) { if let image = $1.1 { $0[$1.0] = image } }
        }
    }
}

struct WhereToWatchSnippetView: View {
    let kind: WhereToWatchKind
    let id: Int
    let title: String
    let seasonNumber: Int?
    let poster: Image?
    let summary: WhereToWatchSummary
    let logos: [Int: Image]
    let status: String?
    let isSaved: Bool

    var body: some View {
        // Cores chapadas: o renderer remoto não desenha glass/Material.
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                SnippetPosterView(poster: poster, width: 64, height: 96)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.headline)
                        .lineLimit(2)
                    if let status {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if summary.isEmpty {
                        Text("Not available to stream in your region.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }

            providerRow("Your services", summary.subscribed, tint: .green)
            providerRow("Streaming", summary.otherStreaming, tint: .accentColor)
            providerRow("Rent or buy", summary.rentOrBuy, tint: .secondary)

            HStack(spacing: 8) {
                openInAppButton
                if let url = summary.watchPageURL {
                    Button(intent: OpenURLIntent(url)) {
                        actionLabel("All options", systemImage: "list.bullet")
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                saveButton
            }
        }
        .padding(16)
    }

    @ViewBuilder
    private func providerRow(_ label: LocalizedStringKey, _ providers: [WatchProvider], tint: Color) -> some View {
        if !providers.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                HStack(spacing: 8) {
                    ForEach(providers.prefix(4)) { provider in
                        HStack(spacing: 6) {
                            if let logo = logos[provider.id] {
                                logo.resizable().frame(width: 22, height: 22).clipShape(.rect(cornerRadius: 5))
                            }
                            Text(provider.providerName)
                                .font(.caption)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(tint.opacity(0.12), in: .capsule)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var openInAppButton: some View {
        switch kind {
        case .movie:
            Button(intent: OpenMovieIntent(target: MovieEntity(item: mediaItem(.movie)))) {
                actionLabel("Open", systemImage: "arrow.up.forward.app")
            }
            .buttonStyle(.plain)
        case .tvShow:
            Button(intent: OpenTVShowIntent(target: TVShowEntity(item: mediaItem(.tvShow)))) {
                actionLabel("Open", systemImage: "arrow.up.forward.app")
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var saveButton: some View {
        // Salvar sem sair da Siri: watchlist para filme, acompanhar para série.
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

    private func actionLabel(_ text: LocalizedStringKey, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.accentColor.opacity(0.12), in: .capsule)
    }

    private func mediaItem(_ type: MediaItem.MediaType) -> MediaItem {
        MediaItem(id: id, title: title, overview: "", posterPath: nil, backdropPath: nil, voteAverage: 0, releaseDate: nil, mediaType: type)
    }
}

#Preview("Where to watch") {
    WhereToWatchSnippetView(
        kind: .tvShow,
        id: 95396,
        title: "Severance",
        seasonNumber: 2,
        poster: nil,
        summary: WhereToWatchSummary(
            providers: nil,
            preferredIDs: []
        ),
        logos: [:],
        status: "3 of 10 episodes watched",
        isSaved: true
    )
}
