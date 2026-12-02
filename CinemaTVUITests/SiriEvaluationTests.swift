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

// Ids do TMDB usados nos cenários.
private enum TMDB {
    static let severance = "95396"
    static let duneTwo = "693134"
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

@Suite("Siri AI", .serialized)
struct SiriEvaluationTests {
    // MARK: Domínio .video

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Assistir série no CinemaTV (pt-BR)",
        dataset: scenario("Assistir Severance no CinemaTV", Calls {
            cinemaTV.intents["PlayContentVideoIntent"].expect(
                content: cinemaTV.entities["TVShowEntity"].expectIdentifier(TMDB.severance)
            )
        })
    )))
    func watchShowPortuguese() {
        #expect(EvaluationContext.current.result.aggregateValue(.mean(of: .intentsAllPass)) == 1)
    }

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Watch show in CinemaTV (en)",
        dataset: scenario("Watch Severance in CinemaTV", Calls {
            cinemaTV.intents["PlayContentVideoIntent"].expect(
                content: cinemaTV.entities["TVShowEntity"].expectIdentifier(TMDB.severance)
            )
        })
    )))
    func watchShowEnglish() {
        #expect(EvaluationContext.current.result.aggregateValue(.mean(of: .intentsAllPass)) == 1)
    }

    @Test(.evaluates(CinemaTVSiriEvaluation(
        name: "Trailer de filme no CinemaTV",
        dataset: scenario("Toca o trailer de Duna Parte Dois no CinemaTV", Calls {
            cinemaTV.intents["PlayTrailerVideoIntent"].expect(
                content: cinemaTV.entities["MovieEntity"].expectIdentifier(TMDB.duneTwo)
            )
        })
    )))
    func movieTrailer() {
        #expect(EvaluationContext.current.result.aggregateValue(.mean(of: .intentsAllPass)) == 1)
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
}
#endif
