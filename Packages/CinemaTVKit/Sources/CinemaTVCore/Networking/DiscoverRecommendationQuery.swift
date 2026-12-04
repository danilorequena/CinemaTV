//
//  DiscoverRecommendationQuery.swift
//  CinemaTVKit
//
//  "O que eu assisto hoje?" — monta a busca /discover do TMDB a partir do
//  filtro que a Siri preenche (tipo, gênero, duração, ano, streaming). Puro
//  e testável: a rede fica com quem chama.
//

import Foundation

public enum DiscoverRecommendationGenre {
    /// Nome (pt-BR ou en, como a Siri entregar) → id do gênero no TMDB.
    /// Filmes e séries têm ids diferentes para ação/aventura e sci-fi/fantasia.
    public static func id(for name: String?, kind: StreamingMediaKind) -> Int? {
        guard let name else { return nil }
        let key = normalized(name)
        guard !key.isEmpty else { return nil }
        let table = kind == .movie ? movieGenres : tvGenres
        if let exact = table.first(where: { $0.names.contains(key) }) { return exact.id }
        return table.first(where: { entry in entry.names.contains(where: { key.contains($0) }) })?.id
    }

    /// Filtro de gênero do /discover: `with_genres` (todos obrigatórios) e
    /// `without_genres`. Terror em séries não existe no TMDB: vira mistério +
    /// sci-fi/fantasia sem policial (senão "série de terror" trazia
    /// procedurais como Law & Order).
    public static func filter(for name: String?, kind: StreamingMediaKind) -> (include: [Int], exclude: [Int])? {
        if kind == .tv, let name, ["horror", "terror", "scary", "assustador"].contains(where: { normalized(name).contains($0) }) {
            return ([9648, 10765], [80])
        }
        return id(for: name, kind: kind).map { ([$0], []) }
    }

    private struct Entry {
        let id: Int
        let names: [String]
    }

    private static let movieGenres: [Entry] = [
        Entry(id: 28, names: ["action", "acao"]),
        Entry(id: 12, names: ["adventure", "aventura"]),
        Entry(id: 16, names: ["animation", "animacao", "animated", "anime", "desenho"]),
        Entry(id: 35, names: ["comedy", "comedia", "funny", "engracado"]),
        Entry(id: 80, names: ["crime", "policial"]),
        Entry(id: 99, names: ["documentary", "documentario"]),
        Entry(id: 18, names: ["drama"]),
        Entry(id: 10751, names: ["family", "familia", "kids", "infantil"]),
        Entry(id: 14, names: ["fantasy", "fantasia"]),
        Entry(id: 36, names: ["history", "historia", "historical", "historico"]),
        Entry(id: 27, names: ["horror", "terror", "scary"]),
        Entry(id: 10402, names: ["music", "musica", "musical"]),
        Entry(id: 9648, names: ["mystery", "misterio"]),
        Entry(id: 10749, names: ["romance", "romantic", "romantico"]),
        Entry(id: 878, names: ["science fiction", "sci fi", "scifi", "ficcao cientifica"]),
        Entry(id: 53, names: ["thriller", "suspense"]),
        Entry(id: 10752, names: ["war", "guerra"]),
        Entry(id: 37, names: ["western", "faroeste"]),
    ]

    private static let tvGenres: [Entry] = [
        Entry(id: 10759, names: ["action", "acao", "adventure", "aventura"]),
        Entry(id: 16, names: ["animation", "animacao", "animated", "anime", "desenho"]),
        Entry(id: 35, names: ["comedy", "comedia", "sitcom", "funny", "engracado"]),
        Entry(id: 80, names: ["crime", "policial"]),
        Entry(id: 99, names: ["documentary", "documentario"]),
        Entry(id: 18, names: ["drama"]),
        Entry(id: 10751, names: ["family", "familia"]),
        Entry(id: 10762, names: ["kids", "infantil"]),
        Entry(id: 9648, names: ["mystery", "misterio", "thriller", "suspense"]),
        Entry(id: 10764, names: ["reality", "reality show"]),
        Entry(id: 10765, names: ["science fiction", "sci fi", "scifi", "ficcao cientifica", "fantasy", "fantasia"]),
        Entry(id: 10768, names: ["war", "guerra", "politics", "politica"]),
        Entry(id: 37, names: ["western", "faroeste"]),
    ]

    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

public struct DiscoverRecommendationQuery: Hashable, Sendable {
    public let kind: StreamingMediaKind
    public let region: String
    /// Vazio = qualquer serviço.
    public let providerIDs: [Int]
    public let includeGenres: [Int]
    public let excludeGenres: [Int]
    public let maxRuntimeMinutes: Int?
    public let releasedAfterYear: Int?
    public let today: String

    public init(
        kind: StreamingMediaKind,
        region: String,
        providerIDs: [Int],
        includeGenres: [Int] = [],
        excludeGenres: [Int] = [],
        maxRuntimeMinutes: Int?,
        releasedAfterYear: Int?,
        today: String
    ) {
        self.kind = kind
        self.region = region
        self.providerIDs = providerIDs
        self.includeGenres = includeGenres
        self.excludeGenres = excludeGenres
        self.maxRuntimeMinutes = maxRuntimeMinutes
        self.releasedAfterYear = releasedAfterYear
        self.today = today
    }

    public var endpoint: TMDBEndpoint {
        switch kind {
        case .movie: .discoverMovies
        case .tv: .discoverTVShows
        }
    }

    /// Bem avaliados e populares, já lançados, disponíveis para assistir
    /// (assinatura, grátis ou com anúncios) nos serviços pedidos.
    public var parameters: [String: String] {
        var parameters = [
            "watch_region": region,
            "with_watch_monetization_types": "flatrate|free|ads",
            "sort_by": "popularity.desc",
            "vote_average.gte": "6.5",
            "vote_count.gte": kind == .movie ? "300" : "100",
        ]
        if !providerIDs.isEmpty {
            // "|" = qualquer um dos serviços.
            parameters["with_watch_providers"] = providerIDs.map(String.init).joined(separator: "|")
        }
        if !includeGenres.isEmpty {
            // "," = todos os gêneros.
            parameters["with_genres"] = includeGenres.map(String.init).joined(separator: ",")
        }
        if !excludeGenres.isEmpty {
            parameters["without_genres"] = excludeGenres.map(String.init).joined(separator: ",")
        }
        if let maxRuntimeMinutes, maxRuntimeMinutes > 0 {
            parameters["with_runtime.lte"] = String(maxRuntimeMinutes)
        }
        switch kind {
        case .movie:
            parameters["primary_release_date.lte"] = today
            if let releasedAfterYear { parameters["primary_release_date.gte"] = "\(releasedAfterYear)-01-01" }
        case .tv:
            parameters["first_air_date.lte"] = today
            if let releasedAfterYear { parameters["first_air_date.gte"] = "\(releasedAfterYear)-01-01" }
        }
        return parameters
    }

    /// Serviço citado pela pessoa ("netflix", "prime", "max") → provedor do
    /// catálogo da região. Compara nomes sem acento/pontuação, nos dois sentidos.
    public static func provider(named name: String, in catalog: [WatchProvider]) -> WatchProvider? {
        var key = DiscoverRecommendationGenre.normalized(name)
        if key == "hbo" || key == "hbo max" { key = "max" }
        guard !key.isEmpty else { return nil }
        let normalizedCatalog = catalog.map { ($0, DiscoverRecommendationGenre.normalized($0.providerName)) }
        if let exact = normalizedCatalog.first(where: { $0.1 == key }) { return exact.0 }
        return normalizedCatalog.first(where: { $0.1.contains(key) || key.contains($0.1) })?.0
    }
}
