#!/bin/sh
#
# Placar de precisão da Siri AI.
#
# Roda as SiriEvaluations (CinemaTVUITests: SiriEvaluationTests, de leitura,
# e SiriActionEvaluationTests, na biblioteca de teste do app) N vezes no
# iPhone conectado e consolida a taxa de acerto por fluxo, idioma e frase.
# A Siri beta varia entre rodadas, então o número que importa é a média.
#
# Uso:
#   scripts/siri-scorecard.sh [rodadas] [UDID] [pasta-de-saída]
#
# Pré-requisitos no iPhone: Apple Intelligence, Siri configurada, Developer
# Mode e Ajustes › Desenvolvedor › "Enable UI Automation". Deixe o aparelho
# desbloqueado: a Siri é acionada sozinha.
#
set -eu

ROUNDS="${1:-3}"
UDID="${2:-$(xcrun devicectl list devices 2>/dev/null | awk '/connected/ && /physical/ {print $3; exit}')}"
OUT="${3:-$(pwd)/build/siri-scorecard/$(date +%Y%m%d-%H%M%S)}"
DERIVED="$(pwd)/build/siri-scorecard/DerivedData"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode-beta.app/Contents/Developer}"

if [ -z "$UDID" ]; then
    echo "Nenhum iPhone conectado." >&2
    exit 1
fi
mkdir -p "$OUT"
echo "Aparelho: $UDID · rodadas: $ROUNDS · saída: $OUT"

xcodebuild build-for-testing \
    -project CinemaTV.xcodeproj -scheme CinemaTV \
    -destination "id=$UDID" -derivedDataPath "$DERIVED" \
    -allowProvisioningUpdates -quiet

# Abre o app uma vez: ele indexa a biblioteca no Spotlight ao iniciar, e é
# lá que a Siri procura séries e filmes primeiro.
xcrun devicectl device install app --device "$UDID" \
    "$DERIVED/Build/Products/Debug-iphoneos/CinemaTV.app" >/dev/null
if ! xcrun devicectl device process launch --device "$UDID" com.danilorequena.CinemaTV >/dev/null 2>&1; then
    echo "Não consegui abrir o CinemaTV no iPhone. Ele está desbloqueado?" >&2
    echo "Desbloqueie e deixe a tela ligada (Ajustes › Tela › Bloqueio Automático: Nunca, durante o placar)." >&2
    exit 1
fi
sleep 5

i=1
while [ "$i" -le "$ROUNDS" ]; do
    echo "Rodada ${i}/${ROUNDS}..."
    RESULT="$OUT/round-$i.xcresult"
    xcodebuild test-without-building \
        -project CinemaTV.xcodeproj -scheme CinemaTV \
        -destination "id=$UDID" -derivedDataPath "$DERIVED" \
        -only-testing:CinemaTVUITests/SiriEvaluationTests \
        -only-testing:CinemaTVUITests/SiriActionEvaluationTests \
        -resultBundlePath "$RESULT" -quiet >/dev/null 2>&1 || true
    mkdir -p "$OUT/round-$i"
    xcrun xcresulttool export attachments --path "$RESULT" --output-path "$OUT/round-$i" >/dev/null 2>&1 || true
    i=$((i + 1))
done

python3 "$(dirname "$0")/siri-scorecard-report.py" "$OUT" | tee "$OUT/scorecard.md"
