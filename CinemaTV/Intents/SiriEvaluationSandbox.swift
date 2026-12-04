//
//  SiriEvaluationSandbox.swift
//  CinemaTV
//
//  Biblioteca de teste das SiriEvaluations (só em Debug). As avaliações que
//  marcam, seguem ou removem títulos rodam num store separado, semeado do
//  zero antes de cada frase, para que a biblioteca real do aparelho nunca
//  seja tocada.
//
//  Quem executa os intents é a Siri, num processo do app que o teste não
//  controla; por isso o modo é ligado por dentro do app (intent de preparo)
//  e guardado no App Group com prazo de validade. A interface do app usa
//  sempre o container real (AppContainer.real).
//

#if DEBUG
import Foundation
import AppIntents
import SwiftData
import CinemaTVCore

enum SiriEvaluationSandbox {
    private static let untilKey = "siriEvaluationSandboxUntil"
    /// Expira sozinho: se uma avaliação for interrompida, a biblioteca real
    /// volta a valer em poucos minutos.
    private static let lifetime: TimeInterval = 15 * 60

    static var isActive: Bool {
        TMDBRegion.store.double(forKey: untilKey) > Date.now.timeIntervalSince1970
    }

    static func activate() {
        TMDBRegion.store.set(Date.now.addingTimeInterval(lifetime).timeIntervalSince1970, forKey: untilKey)
    }

    static func deactivate() {
        TMDBRegion.store.removeObject(forKey: untilKey)
    }

    /// Store local (sem CloudKit) em Caches, separado da biblioteca real.
    nonisolated(unsafe) static let container: ModelContainer = {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let configuration = ModelConfiguration(
            schema: ModelContainerFactory.schema,
            url: directory.appending(path: "siri-evaluation.store"),
            cloudKitDatabase: .none
        )
        return try! ModelContainer(for: ModelContainerFactory.schema, configurations: configuration)
    }()

    /// Ids do TMDB da biblioteca semeada (os cenários contam com eles).
    enum Seed {
        static let duneTwo = 693134
        static let oppenheimer = 872585
        static let matrix = 603
        static let silo = 125988
        static let severance = 95396
    }

    /// Apaga tudo e semeia: Duna Parte Dois e Oppenheimer na watchlist,
    /// Matrix assistido, Silo acompanhada com S1E1–E3 vistos, Severance
    /// acompanhada sem progresso.
    @MainActor
    static func resetAndSeed() async throws {
        let context = container.mainContext
        try context.delete(model: EpisodeSD.self)
        try context.delete(model: SeasonSD.self)
        try context.delete(model: TVShowWatchingModel.self)
        try context.delete(model: TVShowWatchedModel.self)
        try context.delete(model: MoviesToWatch.self)
        try context.delete(model: MoviesWatched.self)
        try context.delete(model: MovieReview.self)
        try context.save()

        let client = IntentSupport.makeTMDBClient()
        async let dune: MovieDetails = client.fetch(.movieDetail(id: Seed.duneTwo))
        async let oppenheimer: MovieDetails = client.fetch(.movieDetail(id: Seed.oppenheimer))
        async let matrix: MovieDetails = client.fetch(.movieDetail(id: Seed.matrix))
        async let silo: TVShowDetails = client.fetch(.tvShowDetail(id: Seed.silo))
        async let severance: TVShowDetails = client.fetch(.tvShowDetail(id: Seed.severance))
        async let siloSeasonOne: SeasonDetails = client.fetch(.tvShowSeason(id: Seed.silo, season: 1))

        let watchlist = WatchlistStore(container: container)
        try watchlist.addToWatchlist(try await dune.mediaItem)
        try watchlist.addToWatchlist(try await oppenheimer.mediaItem)
        try watchlist.markWatched(try await matrix.mediaItem)

        let tracking = TVShowTrackingStore(container: container)
        try tracking.follow(try await silo)
        try tracking.follow(try await severance)
        for episode in try await siloSeasonOne.episodes.prefix(3) {
            try tracking.markEpisodeWatched(episode, showID: Seed.silo)
        }
    }
}

/// Chamado pelas SiriEvaluations antes de cada frase que muda dados.
struct PrepareSiriEvaluationLibraryIntent: AppIntent {
    static let title: LocalizedStringResource = "Prepare Siri Evaluation Library"
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        SiriEvaluationSandbox.activate()
        try await SiriEvaluationSandbox.resetAndSeed()
        // A Siri procura títulos no Spotlight: indexa os da biblioteca de teste.
        await SpotlightIndexer.reindexLibrary()
        return .result()
    }
}

/// Chamado pelas avaliações de leitura: garante a biblioteca real.
struct RestoreRealLibraryIntent: AppIntent {
    static let title: LocalizedStringResource = "Restore Real Library"
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        guard SiriEvaluationSandbox.isActive else { return .result() }
        SiriEvaluationSandbox.deactivate()
        await SpotlightIndexer.reindexLibrary()
        return .result()
    }
}
#endif
