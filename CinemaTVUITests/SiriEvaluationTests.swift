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
//  Os cenários são só de leitura: rodam na biblioteca real do aparelho,
//  então nada aqui marca, segue ou remove títulos.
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

    var evaluators: Evaluators { SiriExpectationEvaluator() }

    func subject(from sample: SiriScenario) async throws -> SiriScenarioSubject {
        try await SiriService.run(scenario: sample)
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

private func intentsPass() -> Double {
    EvaluationContext.current.result.aggregateValue(.mean(of: .intentsAllPass))
}

private func responsesPass() -> Double {
    EvaluationContext.current.result.aggregateValue(.mean(of: .siriResponseAllPass))
}

// MARK: - Placar

@Suite("Siri AI scorecard", .serialized)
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
            }
        }
    )))
    func negatives() {
        #expect(intentsPass() >= precisionTarget)
    }
}
#endif
