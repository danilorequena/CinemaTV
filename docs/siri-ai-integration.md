# Siri AI (iOS 27.3) — como o CinemaTV se integra

Notas de engenharia da integração com o Siri AI Developer Preview. Tudo aqui
foi verificado no aparelho (iPhone Air, iOS 27.3 beta 24C5058a) com logs do
sistema e SiriEvaluations, não só na documentação.

## Arquitetura

| Camada | Onde | Papel |
|---|---|---|
| Entities `.video` | `CinemaTV/Intents/MovieEntity.swift`, `TVShowEntity.swift`, `TVSeasonEpisodeEntities.swift`, `VideoSchemaSupport.swift` | Filme, série, temporada, episódio, pessoa e imagem nos schemas do domínio de vídeo |
| Intents de schema | `CinemaTV/Intents/VideoSchemaIntents.swift` | `playContent` (onde assistir, inline), `playTrailer`, `addToWatchList`, `removeFromWatchList` |
| Tools (`@AppIntent(.tool)`) | `CinemaTV/Intents/TrackingTools.swift`, `LifetimeTools.swift` e os intents antigos marcados | Próximo episódio, marcar episódio/temporada, progresso, deixar de acompanhar, desmarcar filme, tempo assistido, abrir telas |
| Cards | `Snippets.swift`, `WhereToWatchSnippet.swift`, cards em `TrackingTools.swift`/`LifetimeTools.swift` | Respostas dentro da Siri; o app só abre se a pessoa tocar |
| Spotlight | `SpotlightIndexer.swift` | Biblioteca inteira indexada na abertura e após cada save |
| Placar | `CinemaTVUITests/SiriEvaluationTests.swift`, `scripts/siri-scorecard.sh` | Precisão por fluxo e idioma, em várias rodadas |

Princípio: **resolver dentro da Siri**. Toda resposta é fala + card; só o
trailer abre o app (card não reproduz vídeo).

## O que aprendemos (27.3 beta)

1. **Pedidos de vídeo só vão para apps de reprodução.** "Tocar", "trailer",
   "watchlist" passam por um seletor de apps de vídeo. Sem adotar
   `.video.playContent`, o CinemaTV nunca é candidato — nem citado pelo nome
   (o app TV ou o YouTube ganham). Com `playContent`, o log mostra
   `Explicit app mention adopts the video schema, resolving to mentioned app`.
2. **A metade "busca" do grupo de reprodução ainda não dá para implementar.**
   O grupo é `playContent` + `IntentValueQuery`, mas `VideoSearch` não é
   `_IntentValue` no SDK. A Siri registra `Expected query of type
   IntentValueQuery that accepts provided input value` e cai na busca por
   texto de cada tipo da união.
3. **Essa busca por texto tem orçamento de tempo.** Com 11 resultados e ~40
   imagens a Siri levava 11–18 s para ingerir e desistia (`Resolution
   failed`). Regras: no máximo 4 resultados por tipo, só pôster nas versões
   leves, temporada/episódio só quando o texto traz o número.
4. **Resolução de ids precisa ser instantânea.** `entities(for:)` serve a
   biblioteca do SwiftData sem rede e busca só o detalhe do TMDB para o resto.
5. **Sem índice no Spotlight a Siri não acha nada.** As SiriEvaluations
   acusavam `No App Entities indexed`. Com a biblioteca indexada, "Severance"
   passa a ser a série acompanhada, não um dos filmes homônimos.
6. **Descrição de tool decide a escolha.** "Quantas horas de filme" abria a
   tela Lifetime até a descrição de *Open Lifetime* dizer quando **não** usá-la.
7. **Parâmetro opcional é ignorado.** Com `show` opcional, "próximo episódio
   de Silo" chamava o tool sem a série. Dividir em dois tools (todas as séries
   / uma série com parâmetro obrigatório) levou o fluxo a 100% no placar.
8. **Biblioteca primeiro na busca por texto.** Se o texto é exatamente o nome
   de um título da pessoa, só ele volta; filmes homônimos não competem com a
   série acompanhada ("qual Silo?" sumiu: onde assistir 47% → 93%).
9. **Descrições com exemplos nos dois idiomas e "use em vez de responder de
   memória".** Em pt-BR a Siri respondia próximo episódio e progresso com o
   contexto da conversa; com os exemplos, pt-BR foi de 22% para 100%.
10. **Adicionar qualquer tool tira os App Shortcuts da Siri** (continuam no
   Spotlight e no Botão de Ação).
11. **Tool e schema são exclusivos.** `.tool` num intent de schema suportado
   pela Siri é erro de build.

## Como medir

```sh
scripts/siri-scorecard.sh 3            # 3 rodadas no iPhone conectado
```

Gera `build/siri-scorecard/<data>/scorecard.md` com a taxa de acerto por
fluxo e idioma e, para cada falha, o que a Siri fez. A Siri beta varia entre
rodadas: compare médias, não uma rodada.

Os cenários são só de leitura (rodam na biblioteca real do aparelho).

### Histórico do placar (3 rodadas, 43 frases)

| Versão | Geral | Destaques |
|---|---|---|
| Base | 53% | pt-BR respondia de memória; "qual Silo?"; escopo do Lifetime mal medido |
| Ajuste 1 | 64% | biblioteca primeiro, descrições bilíngues |
| Ajuste 2 | 87% | próximo episódio dividido em dois tools, título do progresso |

### Ações que mudam dados (biblioteca de teste) e Discover

Rodam sobre `SiriEvaluationSandbox` (Debug): um store separado, apagado e
semeado antes de cada frase; a biblioteca real nunca é tocada. Precisão nas
frases que a Siri chegou a processar:

| Versão | Ações | Marcar episódio | Marcar temporada | Discover |
|---|---|---|---|---|
| Entity composta (T1E1) | 72%* | 0/3 | 1/3 | — |
| Série + números | 79% | 5/8 | 4/6 | 12/12 |
| + busca devolve títulos | 82% | 7/8 | 5/6 | 12/12 |

\* primeira rodada, com os critérios antigos do teste.

Lição: **parâmetros simples batem entidades compostas.** A Siri resolve bem
"Severance" + "temporada 1" + "episódio 1"; montar a entity "Severance T1E1"
a partir do texto ela não conseguia.

Depois de centenas de pedidos seguidos a Siri passa a responder "The turn
did not run" em boa parte das frases; nessas horas o placar mede a Siri, não
o app. O relatório conta essas frases como falha — compare rodadas com
número parecido de frases processadas.

Limites conhecidos (27.3 beta): "how many episodes of Silo are left" vai para
a web (frase ambígua entre a série e a pessoa); o trailer abre o app e a Siri
às vezes só diz "Done."; "The turn did not run" aparece aleatoriamente.

## Rascunhos de Feedback para a Apple

**1. `VideoSearch` não pode ser usado em `IntentValueQuery` (iOS 27.3 beta).**
A documentação do domínio de vídeo pede o grupo de reprodução
(`playContent` + `IntentValueQuery`). `MediaIntents.VideoSearch` não conforma
a `_IntentValue` no SDK (só `AudioSearch` tem a ponte em
`_MediaIntents_AppIntents`), então `struct Q: IntentValueQuery { func
values(for input: VideoSearch) … }` não compila. Em runtime a Siri tenta a
query (`#executeIntentValueQuery`) e registra `Expected query of type
IntentValueQuery that accepts provided input value`. O Xcode também não emite
o aviso de grupo incompleto prometido na documentação.

**2. SiriEvaluations não registra intents de schema `.video` executados pelo
fluxo de vídeo.** `playContent`/`playTrailer` rodam (a resposta da Siri vem
do intent), mas o relatório marca `No — not called` e `Calls` falha.

**3. Memória de conversa vaza entre cenários do SiriEvaluations.** Um cenário
recebeu "In your conversation history, you mentioned watching season 2,
episode 3", frase de outro cenário da mesma suíte.
