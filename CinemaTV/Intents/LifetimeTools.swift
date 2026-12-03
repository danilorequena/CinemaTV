//
//  LifetimeTools.swift
//  CinemaTV
//
//  Tools da Siri AI para o Lifetime ("quantas horas de filme eu já vi?") e
//  para abrir telas do app. O histórico de quem assiste é pessoal: o tool
//  de estatísticas exige o iPhone desbloqueado antes de responder.
//

import Foundation
import AppIntents
import SwiftUI
import CinemaTVCore

enum LifetimeScopeValue: String, AppEnum {
    case all
    case movies
    case tvShows

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Lifetime Scope"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .all: "Movies and TV shows",
        .movies: "Movies only",
        .tvShows: "TV shows only"
    ]

    var coreScope: LifetimeScope {
        switch self {
        case .all: .all
        case .movies: .movies
        case .tvShows: .tvShows
        }
    }
}

@AppIntent(.tool)
struct GetLifetimeStatsIntent {
    static let title: LocalizedStringResource = "Get Watch Time Stats"
    static let description = IntentDescription(
        "Tells how much time the person has spent watching movies and TV episodes tracked in CinemaTV: total hours, number of movies and episodes, and favorite genre. Use it for requests like \"how many hours of movies have I watched\", \"how many episodes have I watched\", \"show my watch time stats\", \"quantas horas de filme eu já vi\", \"quantos episódios eu já assisti\", \"quanto tempo eu passei vendo séries\"."
    )
    // Histórico de visualização é dado pessoal.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(
        title: "Scope",
        description: "Which part of the history to count. Movies only when the person asks about movies or films (filmes). TV shows only when they ask about TV shows, series or episodes (séries, episódios). Movies and TV shows together when they ask about everything or don't say.",
        default: .all
    )
    var scope: LifetimeScopeValue

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let summary = try await LifetimeSummaryService(context: AppContainer.shared.mainContext).summary(
            scope: scope.coreScope,
            client: IntentSupport.makeTMDBClient(),
            // Pouca rede: a Siri tem tempo curto. A tela completa o resto.
            networkBudget: 6
        )
        let snapshot = summary.snapshot
        let hours = snapshot.totalKnownMinutes / 60
        let snippet = LifetimeSnippetIntent(scope: scope)

        guard snapshot.totalItemCount > 0 else {
            return .result(dialog: "You haven't tracked anything as watched in CinemaTV yet.", snippetIntent: snippet)
        }
        switch scope {
        case .all:
            return .result(
                dialog: "You've watched about \(hours) hours: \(snapshot.movieCount) movies and \(snapshot.episodeCount) episodes.",
                snippetIntent: snippet
            )
        case .movies:
            return .result(dialog: "You've watched \(snapshot.movieCount) movies, about \(hours) hours.", snippetIntent: snippet)
        case .tvShows:
            return .result(dialog: "You've watched \(snapshot.episodeCount) episodes, about \(hours) hours.", snippetIntent: snippet)
        }
    }
}

struct LifetimeSnippetIntent: SnippetIntent {
    static let title: LocalizedStringResource = "Lifetime Snippet"
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Scope") var scope: LifetimeScopeValue

    init() {}
    init(scope: LifetimeScopeValue) {
        self.scope = scope
    }

    @MainActor
    func perform() async throws -> some IntentResult & ShowsSnippetView {
        // Só cache: o redraw do card não pode depender de rede.
        let summary = try await LifetimeSummaryService(context: AppContainer.shared.mainContext).summary(scope: scope.coreScope)
        return .result(view: LifetimeSnippetView(summary: summary))
    }
}

struct LifetimeSnippetView: View {
    let summary: LifetimeSummary

    private var snapshot: LifetimeSnapshot { summary.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Lifetime", systemImage: "chart.bar.xaxis")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(verbatim: LifetimeDurationLabel.primary(snapshot.totalKnownMinutes))
                .font(.title.weight(.bold))
                .monospacedDigit()
            HStack(spacing: 16) {
                stat(snapshot.movieCount, label: "Movies", systemImage: "film")
                stat(snapshot.episodeCount, label: "Episodes", systemImage: "tv")
            }
            if let genre = snapshot.topGenres.first?.name {
                Text("Favorite genre: \(genre)")
                    .font(.subheadline)
            }
            if let show = snapshot.topShows.first {
                Text("Most watched show: \(show.name)")
                    .font(.subheadline)
            }
            if let percentage = summary.lifePercentage {
                Text("\(percentage.formatted(.number.precision(.fractionLength(2))))% of your life")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if summary.pendingMetadataCount > 0 {
                Text("Runtimes still loading for \(summary.pendingMetadataCount) titles. Open Lifetime for the full count.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Button(intent: OpenLifetimeIntent()) {
                Label("Open Lifetime", systemImage: "arrow.up.forward.app")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.12), in: .capsule)
            }
            .buttonStyle(.plain)
        }
        .padding(16)
    }

    private func stat(_ value: Int, label: LocalizedStringKey, systemImage: String) -> some View {
        Label {
            HStack(spacing: 4) {
                Text(value.formatted()).font(.headline).monospacedDigit()
                Text(label).font(.subheadline).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: systemImage).foregroundStyle(Color.accentColor)
        }
    }
}

// MARK: - Abrir telas

@AppIntent(.tool)
struct OpenLifetimeIntent {
    static let title: LocalizedStringResource = "Open Lifetime"
    static let description = IntentDescription(
        "Opens the Lifetime screen in CinemaTV. Use it only when the person explicitly asks to open or show that screen. For questions about how much or how many hours they have watched, use Get Watch Time Stats instead, which answers directly."
    )
    static var supportedModes: IntentModes { .foreground }

    @Dependency
    private var router: AppRouter

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        router.open(.lifetime)
        return .result()
    }
}
