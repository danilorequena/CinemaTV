//
//  IntentSupport.swift
//  CinemaTV
//
//  Utilidades compartilhadas pelos App Intents e entity queries.
//

import Foundation
import CinemaTVCore

enum IntentSupport {
    /// Cliente TMDB para intents/queries. O fallback de chave vazia mantém o
    /// intent utilizável (retorna vazio) mesmo se o TMDB.plist faltar no bundle.
    static func makeTMDBClient() -> TMDBClient {
        TMDBClient(configuration: (try? .fromBundle(.main)) ?? TMDBConfiguration(apiKey: ""))
    }
}

/// Biblioteca primeiro: quando o texto da Siri é exatamente o nome de um
/// título que a pessoa tem (watchlist, vistos, séries acompanhadas), só ele
/// entra na resposta. Sem isso a Siri perguntava "qual Silo?" entre a série
/// acompanhada e filmes homônimos que a pessoa nunca adicionou.
enum LibraryTitleMatch {
    struct Matches: Sendable {
        let movies: [MovieEntity]
        let shows: [TVShowEntity]
    }

    static func matches(for text: String) async -> Matches {
        let key = normalized(text)
        guard !key.isEmpty else { return Matches(movies: [], shows: []) }
        let movies = await MainActor.run { (try? MovieQuery().libraryEntities()) ?? [] }
        let shows = (try? await TVShowQuery().suggestedEntities()) ?? []
        return Matches(
            movies: movies.filter { normalized($0.title) == key },
            shows: shows.filter { normalized($0.title) == key }
        )
    }

    /// Minúsculas, sem acento e sem pontuação: "Dune: Part Two" == "dune part two".
    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
