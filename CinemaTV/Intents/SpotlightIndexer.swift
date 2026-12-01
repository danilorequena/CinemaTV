//
//  SpotlightIndexer.swift
//  CinemaTV
//
//  Mantém o índice do Spotlight alinhado com a watchlist. Taps no Spotlight
//  resolvem via MovieEntity → OpenMovieIntent.
//
//  LibraryChangeObserver: qualquer save no container compartilhado (UI,
//  App Intents/Siri, import) recarrega os widgets — um único ponto em vez de
//  chamadas espalhadas por cada escrita.
//

import Foundation
import CoreSpotlight
import SwiftData
import WidgetKit
import CinemaTVCore

@MainActor
enum LibraryChangeObserver {
    private static var observation: Task<Void, Never>?
    private static var pendingReload: Task<Void, Never>?

    static func start(container: ModelContainer) {
        guard observation == nil else { return }
        observation = Task { @MainActor in
            for await note in NotificationCenter.default.notifications(named: ModelContext.didSave) {
                guard let context = note.object as? ModelContext, context.container === container else { continue }
                scheduleWidgetReload()
            }
        }
    }

    /// Debounce: imports e marcações em lote geram vários saves seguidos.
    private static func scheduleWidgetReload() {
        pendingReload?.cancel()
        pendingReload = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}

enum SpotlightIndexer {
    static func index(_ entity: MovieEntity) {
        Task {
            try? await CSSearchableIndex.default().indexAppEntities([entity])
        }
    }

    static func index(_ item: MediaItem) {
        index(MovieEntity(item: item))
    }

    static func deindex(movieID: Int) {
        Task {
            try? await CSSearchableIndex.default().deleteAppEntities(
                identifiedBy: [movieID],
                ofType: MovieEntity.self
            )
        }
    }

    static func index(_ entity: TVShowEntity) {
        Task {
            try? await CSSearchableIndex.default().indexAppEntities([entity])
        }
    }

    static func deindex(tvShowID: Int) {
        Task {
            try? await CSSearchableIndex.default().deleteAppEntities(
                identifiedBy: [tvShowID],
                ofType: TVShowEntity.self
            )
        }
    }
}

/// Atributos do Spotlight das entities de vídeo — substitui os
/// @Property(indexingKey:) que as entities tinham antes do schema .video.
enum SpotlightAttributes {
    static func make(title: String, description: String?, genres: [String], kind: String) -> CSSearchableItemAttributeSet {
        let attributes = CSSearchableItemAttributeSet(contentType: .movie)
        attributes.title = title
        attributes.displayName = title
        attributes.contentDescription = description
        attributes.keywords = genres + [kind]
        return attributes
    }
}
