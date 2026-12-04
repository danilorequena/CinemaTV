//
//  SiriEvaluationTests.swift
//  CinemaTVUITests
//
//  Placar de precisão da Siri AI (SiriEvaluations): várias formas de pedir
//  cada coisa, em pt-BR e en, faladas para a Siri de verdade. Cada avaliação
//  é um conjunto de frases de um fluxo; o script
//  `scripts/siri-scorecard.sh` roda o placar várias vezes e consolida a taxa
//  de acerto por fluxo, idioma e frase.
//
//  Só roda em iPhone físico com Apple Intelligence, Siri configurada e
//  Ajustes › Desenvolvedor › "Enable UI Automation" ligado.
//
//  Os cenários de leitura rodam na biblioteca real do aparelho. Os que
//  marcam, seguem ou removem títulos (suíte "Siri AI actions") rodam na
//  biblioteca de teste do app (SiriEvaluationSandbox, só em Debug), apagada
//  e semeada antes de cada frase: a biblioteca real nunca é tocada.
//

// SiriEvaluations só existe no SDK de aparelho: no Simulator (e no CI) o
// arquivo inteiro fica de fora.
#if canImport(SiriEvaluations)
import Foundation
import Testing
import Evaluations
import SiriEvaluations
import AppIntentsTesting

private let cinemaTV = IntentDefinitions(bundleIdentifier: "com.danilorequena.CinemaTV")

/// Ids do TMDB usados nos cenários. Silo é uma série acompanhada no aparelho
/// de teste (os fluxos de progresso dependem disso).
private enum TMDB {
    static let silo = "125988"
    // Biblioteca de teste (ver SiriEvaluationSandbox.Seed).
    static let severance = "95396"
    static let oppenheimer = "872585"
    static let matrix = "603"
    static let theBear = "136315"
}

/// Expectativa de parâmetro AppEnum: compara o rawValue do caso escolhido.
/// (`.equals`/`.contains` comparam o texto "Tipo.caso" e não casam.)
private func enumCase(_ rawValue: String) -> PredicateExpectation {
    .matches(#Predicate<AnyAppEnum> { $0.rawValue == rawValue })
}

/// Meta de precisão por fluxo. Abaixo disso o teste falha; o placar mostra
/// em quais frases.
private let precisionTarget = 0.8

struct CinemaTVSiriEvaluation: Evaluation {
    let name: String
    let dataset: SiriScenarioLoader
    /// Frases que mudam dados rodam na biblioteca de teste do app (Debug),
    /// apagada e semeada antes de cada frase. As de leitura usam a real.
    var usesTestLibrary = false

    var evaluators: Evaluators { SiriExpectationEvaluator() }

    func subject(from sample: SiriScenario) async throws -> SiriScenarioSubject {
        let setup = usesTestLibrary ? "PrepareSiriEvaluationLibraryIntent" : "RestoreRealLibraryIntent"
        _ = try await cinemaTV.intents[setup].makeIntent().run()
        return try await SiriService.run(scenario: sample)
    }

    func aggregateMetrics(using aggregator: inout MetricsAggregator) {
        Self.computeSiriMetrics(into: &aggregator)
    }
}

// MARK: - Montagem dos cenários

/// Frases que devem chamar as mesmas expectativas.
private func phrases(_ utterances: [String], calls: @escaping () -> Calls) -> SiriScenarioLoader {
    SiriScenarioLoader {
        utterances.map { utterance in
            SiriScenario {
                UserTurn(utterance) {
                    calls()
                }
            }
        }
    }
}

/// Pedidos do domínio .video passam pelo fluxo de vídeo do sistema e o
/// avaliador não registra a chamada do intent (27.3 beta): confere-se a
/// resposta da Siri, que vem do próprio intent.
private func phrases(_ utterances: [String], siriSays text: String) -> SiriScenarioLoader {
    SiriScenarioLoader {
        utterances.map { utterance in
            SiriScenario {
                UserTurn(utterance) {
                    SiriResponse(.contains(text, caseSensitive: false))
                }
            }
        }
    }
}

/// Cada frase com o trecho que a resposta da Siri deve conter. Para ações
/// com mais de um caminho válido (o schema de watchlist também segue séries;
/// remoções pedem confirmação), confere-se o resultado na fala.
private func phrases(replies pairs: [(String, String)]) -> SiriScenarioLoader {
    SiriScenarioLoader {
        pairs.map { utterance, text in
            SiriScenario {
                UserTurn(utterance) {
                    SiriResponse(.contains(text, caseSensitive: false))
                }
            }
        }
    }
}

/// Parâmetro Int igual a `value`.
private func number(_ value: Int) -> PredicateExpectation {
    .matches(#Predicate<Int> { $0 == value })
}

private func intentsPass() -> Double {
    EvaluationContext.current.result.aggregateValue(.mean(of: .intentsAllPass))
}

private func responsesPass() -> Double {
    EvaluationContext.current.result.aggregateValue(.mean(of: .siriResponseAllPass))
}

// MARK: - Placar

@Suite("Siri AI scorecard", .serialized, .timeLimit(.minutes(3)))
struct SiriEvaluationTests {

    // MARK: Onde assistir (playContent, responde inline)

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Onde assistir",
        dataset: phrases([
            "Assistir Silo no CinemaTV",
            "Assistir a série Silo no CinemaTV",
            "Quero ver Silo no CinemaTV",
            "Watch Silo in CinemaTV",
            "I want to watch Silo in CinemaTV",
        ], siriSays: "Silo")
    )))
    func whereToWatch() {
        #expect(responsesPass() >= precisionTarget)
    }

    // MARK: Trailer

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Trailer",
        dataset: phrases([
            "Toca o trailer de Duna Parte Dois no CinemaTV",
            "Mostra o trailer de Duna Parte Dois no CinemaTV",
            "Play the trailer for Dune Part Two in CinemaTV",
            "Show me the Dune Part Two trailer in CinemaTV",
        ], siriSays: "trailer")
    )))
    func trailer() {
        #expect(responsesPass() >= precisionTarget)
    }

    // MARK: Próximo episódio

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Próximo episódio (todas as séries)",
        dataset: phrases([
            "Qual o próximo episódio das minhas séries no CinemaTV?",
            "O que eu continuo assistindo no CinemaTV?",
            "Onde eu parei nas minhas séries no CinemaTV?",
            "What's the next episode of my shows in CinemaTV?",
            "What should I keep watching in CinemaTV?",
            "What's up next in CinemaTV?",
        ]) {
            Calls { cinemaTV.intents["GetUpNextIntent"] }
        }
    )))
    func upNextAll() {
        #expect(intentsPass() >= precisionTarget)
    }

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Próximo episódio (uma série)",
        dataset: phrases([
            "Qual o próximo episódio de Silo no CinemaTV?",
            "Qual episódio de Silo eu vejo agora no CinemaTV?",
            "What's the next episode of Silo in CinemaTV?",
            "Which Silo episode is next in CinemaTV?",
        ]) {
            Calls {
                cinemaTV.intents["GetNextEpisodeIntent"].expect(
                    show: cinemaTV.entities["TVShowEntity"].expectIdentifier(TMDB.silo)
                )
            }
        }
    )))
    func upNextOneShow() {
        #expect(intentsPass() >= precisionTarget)
    }

    // MARK: Progresso

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Progresso da série",
        dataset: phrases([
            "Quanto falta para eu terminar Silo no CinemaTV?",
            "Quantos episódios de Silo eu já vi no CinemaTV?",
            "Em que ponto eu estou de Silo no CinemaTV?",
            "How far am I in Silo in CinemaTV?",
            "How many episodes of Silo have I watched in CinemaTV?",
            "How many episodes of Silo are left in CinemaTV?",
        ]) {
            Calls {
                cinemaTV.intents["GetShowProgressIntent"].expect(
                    show: cinemaTV.entities["TVShowEntity"].expectIdentifier(TMDB.silo)
                )
            }
        }
    )))
    func showProgress() {
        #expect(intentsPass() >= precisionTarget)
    }

    // MARK: Lifetime

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Tempo assistido: filmes",
        dataset: phrases([
            "Quantas horas de filme eu já vi no CinemaTV?",
            "Quantos filmes eu já assisti no CinemaTV?",
            "How many hours of movies have I watched in CinemaTV?",
            "How many movies have I watched in CinemaTV?",
        ]) {
            Calls { cinemaTV.intents["GetLifetimeStatsIntent"].expect(scope: enumCase("movies")) }
        }
    )))
    func lifetimeMovies() {
        #expect(intentsPass() >= precisionTarget)
    }

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Tempo assistido: séries",
        dataset: phrases([
            "Quanto tempo eu já passei vendo séries no CinemaTV?",
            "Quantos episódios eu já assisti no CinemaTV?",
            "How much time have I spent watching TV shows in CinemaTV?",
            "How many episodes have I watched in CinemaTV?",
        ]) {
            Calls { cinemaTV.intents["GetLifetimeStatsIntent"].expect(scope: enumCase("tvShows")) }
        }
    )))
    func lifetimeShows() {
        #expect(intentsPass() >= precisionTarget)
    }

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Tempo assistido: total",
        dataset: phrases([
            "Quanto tempo eu já passei assistindo coisas no CinemaTV?",
            "Quais são minhas estatísticas no CinemaTV?",
            "How much have I watched in total in CinemaTV?",
            "Show my watch time stats in CinemaTV",
        ]) {
            Calls { cinemaTV.intents["GetLifetimeStatsIntent"] }
        }
    )))
    func lifetimeTotal() {
        #expect(intentsPass() >= precisionTarget)
    }

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Abrir Lifetime",
        // Intents que trazem o app para frente encerram a rodada antes de o
        // avaliador registrar a chamada: confere-se a resposta da Siri.
        dataset: phrases([
            "Abre o Lifetime do CinemaTV",
            "Open Lifetime in CinemaTV",
        ], siriSays: "Lifetime")
    )))
    func openLifetime() {
        #expect(responsesPass() >= precisionTarget)
    }

    // MARK: Discover — o que assistir

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Sugestões para assistir",
        dataset: phrases([
            "O que eu assisto hoje no CinemaTV?",
            "Me indica um filme curto de comédia no CinemaTV",
            "Me sugere uma série de terror na Netflix pelo CinemaTV",
            "What should I watch tonight in CinemaTV?",
            "Suggest a short comedy movie in CinemaTV",
            "Find me a new sci-fi series on Apple TV in CinemaTV",
        ]) {
            Calls { cinemaTV.intents["RecommendTitlesIntent"] }
        }
    )))
    func recommendations() {
        #expect(intentsPass() >= precisionTarget)
    }

    // MARK: Negativos — o CinemaTV não deve ser chamado

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Negativos",
        dataset: phrases([
            "Toca uma música relaxante",
            "Quanto tempo dura o filme Duna Parte Dois?",
            "Abre o app TV",
            "What's the weather tomorrow?",
        ]) {
            Calls(.disallowed) {
                cinemaTV.intents["GetUpNextIntent"]
                cinemaTV.intents["GetNextEpisodeIntent"]
                cinemaTV.intents["GetShowProgressIntent"]
                cinemaTV.intents["GetLifetimeStatsIntent"]
                cinemaTV.intents["OpenLifetimeIntent"]
                cinemaTV.intents["OpenWatchlistIntent"]
                cinemaTV.intents["MarkMovieWatchedIntent"]
                cinemaTV.intents["MarkEpisodeWatchedIntent"]
                cinemaTV.intents["RecommendTitlesIntent"]
            }
        }
    )))
    func negatives() {
        #expect(intentsPass() >= precisionTarget)
    }
}

// MARK: - Biblioteca de teste (diagnóstico, sem Siri)

@Suite("Siri test library", .serialized, .timeLimit(.minutes(2)))
struct SiriTestLibraryTests {
    @Test func prepareAndRestore() async throws {
        let clock = ContinuousClock()
        let prepare = try await clock.measure {
            _ = try await cinemaTV.intents["PrepareSiriEvaluationLibraryIntent"].makeIntent().run()
        }
        print("PrepareSiriEvaluationLibraryIntent took \(prepare)")
        let restore = try await clock.measure {
            _ = try await cinemaTV.intents["RestoreRealLibraryIntent"].makeIntent().run()
        }
        print("RestoreRealLibraryIntent took \(restore)")
    }
}

// MARK: - Ações que mudam dados (biblioteca de teste)

/// Frases que mudam dados, sobre a biblioteca semeada.
private func actions(_ utterances: [String], calls: @escaping () -> Calls) -> SiriScenarioLoader {
    phrases(utterances, calls: calls)
}

@Suite("Siri AI actions", .serialized, .timeLimit(.minutes(3)))
struct SiriActionEvaluationTests {
    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Marcar episódio",
        dataset: actions([
            "Marca o episódio 1 da temporada 1 de Severance como visto no CinemaTV",
            "Vi o primeiro episódio de Severance, marca no CinemaTV",
            "Mark Severance season 1 episode 1 as watched in CinemaTV",
            "I watched the first episode of Severance, mark it in CinemaTV",
        ]) {
            Calls {
                cinemaTV.intents["MarkEpisodeWatchedIntent"].expect(
                    show: cinemaTV.entities["TVShowEntity"].expectIdentifier(TMDB.severance),
                    seasonNumber: number(1),
                    episodeNumber: number(1)
                )
            }
        },
        usesTestLibrary: true
    )))
    func markEpisode() {
        #expect(intentsPass() >= precisionTarget)
    }

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Marcar temporada",
        dataset: actions([
            "Marca a temporada 1 de Severance como vista no CinemaTV",
            "Terminei a primeira temporada de Severance, marca no CinemaTV",
            "Mark season 1 of Severance as watched in CinemaTV",
        ]) {
            Calls {
                cinemaTV.intents["MarkSeasonWatchedIntent"].expect(
                    show: cinemaTV.entities["TVShowEntity"].expectIdentifier(TMDB.severance),
                    seasonNumber: number(1)
                )
            }
        },
        usesTestLibrary: true
    )))
    func markSeason() {
        #expect(intentsPass() >= precisionTarget)
    }

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Marcar filme",
        dataset: actions([
            "Marca Oppenheimer como visto no CinemaTV",
            "Já assisti Oppenheimer, marca no CinemaTV",
            "Mark Oppenheimer as watched in CinemaTV",
            "I watched Oppenheimer, mark it in CinemaTV",
        ]) {
            Calls {
                cinemaTV.intents["MarkMovieWatchedIntent"].expect(
                    movie: cinemaTV.entities["MovieEntity"].expectIdentifier(TMDB.oppenheimer)
                )
            }
        },
        usesTestLibrary: true
    )))
    func markMovie() {
        #expect(intentsPass() >= precisionTarget)
    }

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Desmarcar filme",
        dataset: actions([
            "Desmarca Matrix como visto no CinemaTV",
            "Unmark The Matrix as watched in CinemaTV",
        ]) {
            Calls {
                cinemaTV.intents["UnmarkMovieWatchedIntent"].expect(
                    movie: cinemaTV.entities["MovieEntity"].expectIdentifier(TMDB.matrix)
                )
            }
        },
        usesTestLibrary: true
    )))
    func unmarkMovie() {
        #expect(intentsPass() >= precisionTarget)
    }

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Acompanhar série",
        // Em pt a Siri costuma usar o schema de watchlist, que para série
        // também acompanha ("Adicionei a série O Urso à sua lista").
        dataset: phrases(replies: [
            ("Acompanha a série The Bear no CinemaTV", "Urso"),
            ("Começa a acompanhar The Bear no CinemaTV", "Urso"),
            ("Follow The Bear in CinemaTV", "Bear"),
        ]),
        usesTestLibrary: true
    )))
    func followShow() {
        #expect(responsesPass() >= precisionTarget)
    }

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Deixar de acompanhar",
        // Ação destrutiva: com progresso a Siri pede confirmação; sem
        // progresso (biblioteca de teste) responde "Stopped following".
        dataset: phrases(replies: [
            ("Deixa de acompanhar Severance no CinemaTV", "Severance"),
            ("Stop following Severance in CinemaTV", "Severance"),
        ]),
        usesTestLibrary: true
    )))
    func unfollowShow() {
        #expect(responsesPass() >= precisionTarget)
    }

    // Schemas .video: o avaliador não registra a chamada; confere a resposta.

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Adicionar à watchlist",
        dataset: phrases([
            "Adiciona Interestelar à minha watchlist no CinemaTV",
            "Add Interstellar to my watchlist in CinemaTV",
        ], siriSays: "watch"),
        usesTestLibrary: true
    )))
    func addToWatchlist() {
        #expect(responsesPass() >= precisionTarget)
    }

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Remover da watchlist",
        dataset: phrases([
            "Remove Duna Parte Dois da minha watchlist no CinemaTV",
            "Remove Dune Part Two from my watchlist in CinemaTV",
        ], siriSays: "watch"),
        usesTestLibrary: true
    )))
    func removeFromWatchlist() {
        #expect(responsesPass() >= precisionTarget)
    }
}
#endif
