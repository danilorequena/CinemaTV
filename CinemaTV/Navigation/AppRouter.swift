//
//  AppRouter.swift
//  CinemaTV
//
//  Estado de navegação do shell: tab selecionada + um path por tab.
//  Deep links, intents e Spotlight entram todos por open(_:).
//

import SwiftUI
import CinemaTVCore

enum AppTab: Hashable {
    case tracking
    case lifetime
    case discover
    case search
}

enum ExternalMediaRoute: Hashable, Identifiable {
    case movie(id: Int)
    case tvShow(id: Int)

    var id: Self { self }
}

struct AppPresentation: Identifiable {
    enum Content {
        case onboardingStreaming
        case libraryImport(LibraryImportRequest)
        case externalMedia(ExternalMediaRoute)
        case trailer(Video, title: String)
    }

    let id = UUID()
    let content: Content
}

@MainActor
@Observable
final class AppRouter {
    /// Tracking é o core do app — abre primeiro.
    var selectedTab: AppTab = .tracking
    var discoverPath = NavigationPath()
    var trackingPath = NavigationPath()
    var lifetimePath = NavigationPath()
    var searchPath = NavigationPath()
    /// Query da busca — bindada ao .searchable e alimentada por deep links.
    var searchQuery = ""
    /// One presentation at a time for Library import and externally opened media.
    var presentation: AppPresentation?
    var externalMediaPath = NavigationPath()
    private(set) var receivedExternalOpen = false

    func openLibraryImport(text: String = "", destination: LibraryImportDestination = .watched) {
        receivedExternalOpen = true
        presentLibraryImport(text: text, destination: destination)
    }

    func presentLibraryImport(text: String = "", destination: LibraryImportDestination = .watched) {
        selectedTab = .tracking
        externalMediaPath = NavigationPath()
        presentation = AppPresentation(
            content: .libraryImport(LibraryImportRequest(text: text, destination: destination))
        )
    }

    /// Toca um trailer por cima da navegação atual (Siri: "toca o trailer de…").
    func presentTrailer(_ video: Video, title: String) {
        receivedExternalOpen = true
        externalMediaPath = NavigationPath()
        presentation = AppPresentation(content: .trailer(video, title: title))
    }

    /// Empilha uma rota na tab ativa (navegação programática de telas que
    /// não usam NavigationLink, ex.: rail de temporadas do design system).
    func push(_ route: Route) {
        if case .externalMedia = presentation?.content {
            externalMediaPath.append(route)
            return
        }
        switch selectedTab {
        case .tracking: trackingPath.append(route)
        case .lifetime: lifetimePath.append(route)
        case .discover: discoverPath.append(route)
        case .search: searchPath.append(route)
        }
    }

    func open(_ deepLink: DeepLink) {
        receivedExternalOpen = true
        presentation = nil
        externalMediaPath = NavigationPath()
        switch deepLink {
        case .boxes:
            showInLibrary(.boxes)
        case .box(let editionID):
            showInLibrary(.sharedBox(editionID: editionID))
        case .movie(let id):
            presentation = AppPresentation(content: .externalMedia(.movie(id: id)))
        case .tvShow(let id):
            presentation = AppPresentation(content: .externalMedia(.tvShow(id: id)))
        case .tvSeason(let showID, let seasonNumber):
            presentation = AppPresentation(content: .externalMedia(.tvShow(id: showID)))
            externalMediaPath.append(Route.season(tvShowID: showID, seasonNumber: seasonNumber, sourceID: nil))
        case .watchlist:
            selectedTab = .tracking
            trackingPath = NavigationPath()
        case .lifetime:
            selectedTab = .lifetime
            lifetimePath = NavigationPath()
        case .discover:
            selectedTab = .discover
            discoverPath = NavigationPath()
        case .search(let query):
            selectedTab = .search
            searchPath = NavigationPath()
            if let query {
                searchQuery = query
            }
        }
    }

    private func showInLibrary(_ route: Route) {
        guard selectedTab != .tracking else {
            trackingPath.append(route)
            return
        }
        selectedTab = .tracking
        Task { trackingPath.append(route) }
    }
}
