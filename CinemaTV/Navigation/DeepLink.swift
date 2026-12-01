//
//  DeepLink.swift
//  CinemaTV
//
//  Funil único de roteamento externo: URLs cinematv://, App Intents,
//  Spotlight e taps de widget produzem um DeepLink, e o AppRouter resolve.
//

import Foundation
import CinemaTVCore

enum DeepLink: Equatable {
    case boxes
    case box(editionID: UUID)
    case movie(id: Int)
    case tvShow(id: Int)
    case tvSeason(showID: Int, seasonNumber: Int)
    case watchlist
    case lifetime
    case discover
    case search(query: String?)

    init?(url: URL) {
        if let editionID = BoxShareLink.editionID(from: url, allowedHost: BoxSharingConfiguration.baseURL?.host) {
            self = .box(editionID: editionID)
            return
        }
        guard url.scheme == "cinematv" else { return nil }

        switch url.host() {
        case "boxes":
            guard url.path.isEmpty || url.path == "/" else { return nil }
            self = .boxes
        case "movie":
            let idComponent = url.pathComponents.dropFirst().first
            guard let idComponent, let id = Int(idComponent) else { return nil }
            self = .movie(id: id)
        case "tvshow":
            // cinematv://tvshow/{id} ou cinematv://tvshow/{id}/season/{n}
            let components = Array(url.pathComponents.dropFirst())
            guard let idComponent = components.first, let id = Int(idComponent) else { return nil }
            // Segmentos extras não reconhecidos continuam abrindo a série.
            if components.count == 3, components[1] == "season",
               let seasonNumber = Int(components[2]), seasonNumber >= 0 {
                self = .tvSeason(showID: id, seasonNumber: seasonNumber)
            } else {
                self = .tvShow(id: id)
            }
        case "watchlist":
            self = .watchlist
        case "lifetime":
            self = .lifetime
        case "discover":
            self = .discover
        case "search":
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let query = components?.queryItems?.first(where: { $0.name == "q" })?.value
            self = .search(query: query)
        default:
            return nil
        }
    }

    /// URL correspondente — usada em widgetURL e Spotlight.
    var url: URL {
        switch self {
        case .boxes:
            return URL(string: "cinematv://boxes")!
        case .box(let id):
            return BoxShareLink.deepLink(for: id)
        case .movie(let id):
            return URL(string: "cinematv://movie/\(id)")!
        case .tvShow(let id):
            return URL(string: "cinematv://tvshow/\(id)")!
        case .tvSeason(let showID, let seasonNumber):
            return URL(string: "cinematv://tvshow/\(showID)/season/\(seasonNumber)")!
        case .watchlist:
            return URL(string: "cinematv://watchlist")!
        case .lifetime:
            return URL(string: "cinematv://lifetime")!
        case .discover:
            return URL(string: "cinematv://discover")!
        case .search(let query):
            var components = URLComponents(string: "cinematv://search")!
            if let query {
                components.queryItems = [URLQueryItem(name: "q", value: query)]
            }
            return components.url!
        }
    }
}
