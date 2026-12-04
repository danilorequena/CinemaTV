//
//  AppEnvironment.swift
//  CinemaTV
//
//  Injeção do TMDBClient via environment — sem singletons.
//

import SwiftUI
import SwiftData
import CinemaTVCore

// Default estável (struct Sendable): criado uma vez, não invalida dependentes.
private let defaultTMDBClient: TMDBClient = {
#if DEBUG
    if ProcessInfo.processInfo.environment["CINEMATV_UI_TEST_STORE"] != nil,
       ProcessInfo.processInfo.environment["CINEMATV_UI_TEST_STREAMING_FIXTURES"] != nil {
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [StreamingFixtureURLProtocol.self]
        return TMDBClient(
            configuration: TMDBConfiguration(apiKey: "", baseURL: URL(string: "https://cinematv-fixtures.invalid/3")!),
            session: URLSession(configuration: sessionConfiguration)
        )
    }
#endif
    return TMDBClient(
        configuration: (try? TMDBConfiguration.fromBundle(.main)) ?? TMDBConfiguration(apiKey: "")
    )
}()

#if DEBUG
private final class StreamingFixtureURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        if ProcessInfo.processInfo.environment["CINEMATV_UI_TEST_STREAMING_FIXTURES"] == "offline" {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }

        let emptyPage = #"{"page":1,"results":[],"total_pages":1,"total_results":0}"#
        let body: String
        switch url.path {
        case "/3/watch/providers/movie":
            body = """
            {"results":[
              {"provider_id":9,"provider_name":"Prime Video","display_priority":1},
              {"provider_id":8,"provider_name":"Netflix","display_priority":2}
            ]}
            """
        case "/3/watch/providers/tv":
            body = """
            {"results":[
              {"provider_id":337,"provider_name":"Disney Plus","display_priority":1},
              {"provider_id":8,"provider_name":"Netflix","display_priority":2}
            ]}
            """
        case "/3/discover/movie", "/3/discover/tv":
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            if let providerID = query?.first(where: { $0.name == "with_watch_providers" })?.value.flatMap(Int.init) {
                let titleKey = url.path.hasSuffix("/movie") ? "title" : "name"
                if ProcessInfo.processInfo.environment["CINEMATV_UI_TEST_STREAMING_FIXTURES"] == "pagination" {
                    let page = query?.first(where: { $0.name == "page" })?.value.flatMap(Int.init) ?? 1
                    body = paginatedTitles(providerID: providerID, titleKey: titleKey, page: page)
                } else {
                    body = """
                    {"page":1,"results":[{"id":\(providerID),"\(titleKey)":"Streaming title \(providerID)"}],"total_pages":1,"total_results":1}
                    """
                }
            } else {
                body = emptyPage
            }
        default:
            body = emptyPage
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private func paginatedTitles(providerID: Int, titleKey: String, page: Int) -> String {
        let numbers: [Int] = switch page {
        case 1: Array(1...20)
        case 2: [20]
        case 3: [21, 22]
        default: []
        }
        let titles = numbers.map { number in
            """
            {"id":\(providerID * 100 + number),"\(titleKey)":"Streaming title \(number)"}
            """
        }
        return """
        {"page":\(page),"results":[\(titles.joined(separator: ","))],"total_pages":3,"total_results":22}
        """
    }
}
#endif

/// Feedback via GitHub Issues: sem GitHub.plist (ou com placeholder),
/// vira somente leitura e a tela de request cai no e-mail.
private let defaultFeedbackClient = GitHubFeedbackClient(
    configuration: .fromBundle(.main)
)

/// Motor de IA (FoundationModels): stateless, roteia on-device vs Private
/// Cloud Compute por chamada — nenhum estado mutável no default.
private let defaultAgentEngine = AgentEngine()

/// Catálogo do Apple Music (MusicKit): busca de trilhas + hidratação de álbum.
private let defaultAppleMusicCatalog = AppleMusicCatalog()

extension EnvironmentValues {
    @Entry var tmdbClient: TMDBClient = defaultTMDBClient
    @Entry var feedbackClient: GitHubFeedbackClient = defaultFeedbackClient
    @Entry var agentEngine: AgentEngine = defaultAgentEngine
    @Entry var appleMusicCatalog: AppleMusicCatalog = defaultAppleMusicCatalog
}
/// UserDefaults do processo. Em UI tests (DEBUG) os dois apontam para a mesma
/// suíte isolada por execução, para não vazar estado entre testes.
enum AppDefaults {
    /// Preferências locais do app (`.defaultAppStorage`).
    // UserDefaults é thread-safe (documentado), só não é marcado Sendable.
    nonisolated(unsafe) static let local: UserDefaults = {
#if DEBUG
        if let suite = uiTestSuite { return suite }
#endif
        return .standard
    }()

    /// Preferências que App Intents e widget também leem (App Group).
    nonisolated(unsafe) static let shared: UserDefaults = {
#if DEBUG
        if let suite = uiTestSuite { return suite }
#endif
        return TMDBRegion.store
    }()

#if DEBUG
    nonisolated(unsafe) private static let uiTestSuite: UserDefaults? = {
        guard let token = ProcessInfo.processInfo.environment["CINEMATV_UI_TEST_STORE"],
              let id = UUID(uuidString: token) else { return nil }
        return UserDefaults(suiteName: "CinemaTV.UITests.\(id.uuidString)")
    }()
#endif

    /// Move valores que versões antigas gravavam só no `.standard`.
    static func migrateToSharedStore() {
        StreamingServicePreferences.migrateLegacyValue(from: local, to: shared)
    }
}

/// Container único do processo — compartilhado entre o app e os App Intents
/// (o ModelContainer é caro; criar um por intent duplicaria stores).
enum AppContainer {
    /// Container dos App Intents/Siri. Em Debug, durante uma avaliação da
    /// Siri (SiriEvaluations), aponta para a biblioteca de teste; a interface
    /// do app usa sempre `real`.
    static var shared: ModelContainer {
#if DEBUG
        if SiriEvaluationSandbox.isActive { return SiriEvaluationSandbox.container }
#endif
        return real
    }

    /// A biblioteca do usuário (app group + CloudKit).
    static let real: ModelContainer = {
#if DEBUG
        // The Canvas launches the app before injecting its preview content.
        // Keep that launch independent of the personal CloudKit store as well.
        if ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1" {
            return try! ModelContainerFactory.makeInMemory()
        }
        // A dedicated on-disk store lets UI tests relaunch without touching personal data.
        if let token = ProcessInfo.processInfo.environment["CINEMATV_UI_TEST_STORE"], let id = UUID(uuidString: token) {
            let url = FileManager.default.temporaryDirectory.appending(path: "boxes-ui-\(id.uuidString).store")
            let config = ModelConfiguration(schema: ModelContainerFactory.schema, url: url, cloudKitDatabase: .none)
            let container = try! ModelContainer(for: ModelContainerFactory.schema, configurations: config)
            if ProcessInfo.processInfo.environment["CINEMATV_UI_TEST_SEED_LIFETIME"] == "1" {
                MainActor.assumeIsolated {
                    let context = container.mainContext
                    let watchedAt = ISO8601DateFormatter().date(from: "2024-03-02T12:00:00Z")
                    context.insert(MoviesWatched(id: 603, name: "The Matrix", watchedAt: watchedAt))
                    let show = TVShowWatchingModel(id: 100, name: "A Long Story", firstAirDate: "2020-01-01", totalEpisodes: 2)
                    context.insert(show)
                    let season = SeasonSD(episodeCount: 2, seasonNumber: 1, tvShow: show)
                    context.insert(season)
                    context.insert(EpisodeSD(episodeNumber: 1, name: "Pilot", runtime: 45, seasonNumber: 1, showID: 100, watchedAt: watchedAt, season: season))
                    context.insert(MovieReview(movieID: 603, rating: 5, movieTitle: "The Matrix", updatedAt: watchedAt))
                    context.insert(LifetimeProfile(birthDateISO: "1990-05-14", updatedAt: watchedAt))
                    try! context.save()
                }
            }
            return container
        }
#endif
        CloudSyncDiagnostics.start()
        let result = ModelContainerFactory.makeResilientShared()
        CloudSyncDiagnostics.recordContainerResult(result)
        return result.container
    }()
}
