//
//  CinemaTVShortcuts.swift
//  CinemaTV
//
//  Frases de Siri/Shortcuts. Localizáveis via String Catalog (EN/pt-BR).
//

import AppIntents

struct CinemaTVShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ImportTitlesIntent(),
            phrases: [
                "Add movies and shows to \(.applicationName)",
                "Import a list into \(.applicationName)"
            ],
            shortTitle: "Add Movies and Shows",
            systemImageName: "text.badge.plus"
        )
        AppShortcut(
            intent: ImportScreenshotsIntent(),
            phrases: [
                "Import screenshots into \(.applicationName)"
            ],
            shortTitle: "Import Screenshots",
            systemImageName: "photo.badge.plus"
        )
        AppShortcut(
            intent: OpenWatchlistIntent(),
            phrases: [
                "Open my \(.applicationName) watchlist",
                "Show my \(.applicationName) watchlist"
            ],
            shortTitle: "Open Watchlist",
            systemImageName: "bookmark"
        )
        AppShortcut(
            intent: AddMovieToWatchlistIntent(),
            phrases: [
                "Add a movie to my \(.applicationName) watchlist"
            ],
            shortTitle: "Add to Watchlist",
            systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: SearchMoviesIntent(),
            phrases: [
                "Search movies in \(.applicationName)",
                "Find a movie in \(.applicationName)"
            ],
            shortTitle: "Search Movies",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: MarkMovieWatchedIntent(),
            phrases: [
                "Mark a movie as watched in \(.applicationName)"
            ],
            shortTitle: "Mark Watched",
            systemImageName: "checkmark.circle"
        )
        AppShortcut(
            intent: FollowShowIntent(),
            phrases: [
                "Follow a show in \(.applicationName)",
                "Track a show in \(.applicationName)"
            ],
            shortTitle: "Follow Show",
            systemImageName: "tv"
        )
        AppShortcut(
            intent: GetUpNextIntent(),
            phrases: [
                "What's next in \(.applicationName)",
                "Show my next episodes in \(.applicationName)"
            ],
            shortTitle: "Up Next",
            systemImageName: "play.square.stack"
        )
        AppShortcut(
            intent: GetLifetimeStatsIntent(),
            phrases: [
                "Show my \(.applicationName) stats",
                "How much have I watched in \(.applicationName)"
            ],
            shortTitle: "Watch Time",
            systemImageName: "chart.bar.xaxis"
        )
        AppShortcut(
            intent: ShowSearchResultsIntent(),
            phrases: [
                "Search \(.applicationName)"
            ],
            shortTitle: "Search",
            systemImageName: "magnifyingglass"
        )
    }
}
