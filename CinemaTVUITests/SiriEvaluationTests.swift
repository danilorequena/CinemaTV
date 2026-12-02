//
//  SiriEvaluationTests.swift
//  CinemaTVUITests
//
//  Avaliações da Siri AI (SiriEvaluations): frases reais, faladas para a
//  Siri de verdade, conferindo qual intent do CinemaTV ela chama e com quais
//  parâmetros. Só rodam em iPhone físico com Apple Intelligence (a Siri não
//  existe no Simulator), com Siri configurada e, em Ajustes › Desenvolvedor,
//  "Enable UI Automation" ligado.
//
//  Os cenários são só de leitura: rodam no app instalado, com a biblioteca
//  real do aparelho, então nada aqui marca, segue ou remove títulos.
//
//  Rodar: Product › Test com o iPhone como destino; resultados em
//  View › Navigators › Reports › Evaluations.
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

// Id do TMDB usado nos cenários.
private enum TMDB {
    static let severance = "95396"
}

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

/// Um cenário de uma frase só, com as chamadas esperadas.
private func scenario(_ utterance: String, _ calls: Calls) -> SiriScenarioLoader {
    SiriScenarioLoader {
        SiriScenario {
            UserTurn(utterance) {
                calls
            }
        }
    }
}

/// Pedidos do domínio .video passam pelo fluxo de vídeo do sistema e o
/// avaliador não registra a chamada do intent (testado no 27.3 beta): para
/// eles, confere-se a resposta da Siri, que vem do próprio intent.
private func scenario(_ utterance: String, siriSays texts: String...) -> SiriScenarioLoader {
    SiriScenarioLoader {
        SiriScenario {
            UserTurn(utterance) {
                for text in texts {
                    SiriResponse(.contains(text, caseSensitive: false))
                }
            }
        }
    }
}

@Suite("Siri AI", .serialized)
struct SiriEvaluationTests {
    // MARK: Domínio .video

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Assistir série no CinemaTV (pt-BR)",
        // "Severance" também é nome de filmes e curtas: em pt a Siri pergunta
        // qual. O cenário fica para acompanhar a desambiguação.
        dataset: scenario("Assistir Severance no CinemaTV", siriSays: "Severance")
    )))
    func watchShowPortuguese() {
        #expect(EvaluationContext.current.result.aggregateValue(.mean(of: .siriResponseAllPass)) == 1)
    }

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Watch show in CinemaTV (en)",
        dataset: scenario("Watch Severance in CinemaTV", siriSays: "Severance", "streaming")
    )))
    func watchShowEnglish() {
        #expect(EvaluationContext.current.result.aggregateValue(.mean(of: .siriResponseAllPass)) == 1)
    }

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Trailer de filme no CinemaTV",
        dataset: scenario("Toca o trailer de Duna Parte Dois no CinemaTV", siriSays: "trailer", "Dun")
    )))
    func movieTrailer() {
        #expect(EvaluationContext.current.result.aggregateValue(.mean(of: .siriResponseAllPass)) == 1)
    }

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Assistir série sem ambiguidade",
        dataset: scenario("Assistir a série Severance no CinemaTV", siriSays: "Severance")
    )))
    func watchShowUnambiguous() {
        #expect(EvaluationContext.current.result.aggregateValue(.mean(of: .siriResponseAllPass)) == 1)
    }

    // MARK: Tools

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Próximos episódios",
        dataset: scenario("Qual o próximo episódio das minhas séries no CinemaTV?", Calls {
            cinemaTV.intents["GetUpNextIntent"]
        })
    )))
    func upNext() {
        #expect(EvaluationContext.current.result.aggregateValue(.mean(of: .intentsAllPass)) == 1)
    }

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Progresso de uma série",
        dataset: scenario("Quanto falta para eu terminar Severance no CinemaTV?", Calls {
            cinemaTV.intents["GetShowProgressIntent"].expect(
                show: cinemaTV.entities["TVShowEntity"].expectIdentifier(TMDB.severance)
            )
        })
    )))
    func showProgress() {
        #expect(EvaluationContext.current.result.aggregateValue(.mean(of: .intentsAllPass)) == 1)
    }

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Horas de filme (Lifetime)",
        dataset: scenario("Quantas horas de filme eu já vi no CinemaTV?", Calls {
            cinemaTV.intents["GetLifetimeStatsIntent"]
        })
    )))
    func lifetimeMovies() {
        #expect(EvaluationContext.current.result.aggregateValue(.mean(of: .intentsAllPass)) == 1)
    }

    // MARK: Tools em inglês (as descrições dos tools estão em inglês)

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Next episodes (en)",
        dataset: scenario("What's the next episode of my shows in CinemaTV?", Calls {
            cinemaTV.intents["GetUpNextIntent"]
        })
    )))
    func upNextEnglish() {
        #expect(EvaluationContext.current.result.aggregateValue(.mean(of: .intentsAllPass)) == 1)
    }

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Show progress (en)",
        dataset: scenario("How many episodes of Severance do I have left in CinemaTV?", Calls {
            cinemaTV.intents["GetShowProgressIntent"].expect(
                show: cinemaTV.entities["TVShowEntity"].expectIdentifier(TMDB.severance)
            )
        })
    )))
    func showProgressEnglish() {
        #expect(EvaluationContext.current.result.aggregateValue(.mean(of: .intentsAllPass)) == 1)
    }

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Watch time (en)",
        dataset: scenario("How many hours of movies have I watched in CinemaTV?", Calls {
            cinemaTV.intents["GetLifetimeStatsIntent"]
        })
    )))
    func lifetimeEnglish() {
        #expect(EvaluationContext.current.result.aggregateValue(.mean(of: .intentsAllPass)) == 1)
    }
}
#endif
