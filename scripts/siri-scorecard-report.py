#!/usr/bin/env python3
"""Consolida as rodadas do placar da Siri (saída de siri-scorecard.sh).

Lê os relatórios .xcevalresult de cada rodada e imprime, em Markdown:
- taxa de acerto por fluxo e idioma;
- frases que falharam, com o que a Siri fez em cada falha.

Uso: siri-scorecard-report.py <pasta-com-round-N>
"""
import glob
import json
import os
import re
import sys
from collections import defaultdict

root = sys.argv[1]
results = defaultdict(list)          # (fluxo, frase) -> [(passou, detalhe)]


def language(utterance):
    return "en" if re.search(r"\bin CinemaTV\b|^(what|how|which|show|play|watch|i want|open)\b",
                             utterance, re.I) else "pt"


def collect(node, flow):
    """Acha as linhas de amostra (dicts com Input + métricas) no relatório."""
    if isinstance(node, dict):
        if "Input" in node and ("Intents" in node or "Siri Response" in node):
            try:
                utterance = json.loads(node["Input"])["input"].strip('"')
            except (TypeError, ValueError, KeyError):
                utterance = str(node["Input"])[:80]
            graded = [node.get(k) for k in ("Intents", "Siri Response")]
            graded = [g for g in graded if isinstance(g, dict) and g.get("kind") != "ignore"]
            passed = bool(graded) and all(g.get("value") is True for g in graded)
            detail = ""
            response = node.get("Response")
            if isinstance(response, dict) and response.get("typeName") == "ScenarioReport":
                try:
                    turn = json.loads(response["value"]).get("Turn 1", {})
                    call = turn.get("2 · Intent Call", {})
                    said = str(turn.get("3 · Siri Response", ""))
                    detail = f"{json.dumps(call, ensure_ascii=False)} · Siri: {said[:160]}"
                except (TypeError, ValueError):
                    pass
            results[(flow, utterance)].append((passed, detail))
            return
        for value in node.values():
            collect(value, flow)
    elif isinstance(node, list):
        for value in node:
            collect(value, flow)


rounds = sorted(r for r in glob.glob(os.path.join(root, "round-*"))
                if os.path.isdir(r) and re.fullmatch(r"round-\d+", os.path.basename(r)))
for round_dir in rounds:
    for path in glob.glob(os.path.join(round_dir, "*.xcevalresult")):
        with open(path) as handle:
            report = json.load(handle)
        collect(report, report.get("evaluationID", "?"))

if not results:
    print("Nenhum resultado encontrado.")
    sys.exit(1)

flows = defaultdict(lambda: defaultdict(lambda: [0, 0]))
for (flow, utterance), runs in results.items():
    lang = language(utterance)
    for passed, _ in runs:
        flows[flow][lang][0] += passed
        flows[flow][lang][1] += 1
        flows[flow]["total"][0] += passed
        flows[flow]["total"][1] += 1


def pct(cell):
    hits, total = cell
    return f"{100 * hits / total:.0f}% ({hits}/{total})" if total else "—"


print(f"# Placar da Siri AI — {len(rounds)} rodada(s)\n")
print("| Fluxo | pt-BR | en | Total |")
print("|---|---|---|---|")
overall = [0, 0]
for flow in sorted(flows):
    cells = flows[flow]
    overall[0] += cells["total"][0]
    overall[1] += cells["total"][1]
    print(f"| {flow} | {pct(cells['pt'])} | {pct(cells['en'])} | {pct(cells['total'])} |")
print(f"| **Geral** | | | **{pct(overall)}** |\n")

print("## Frases com falha\n")
for (flow, utterance), runs in sorted(results.items()):
    misses = [detail for passed, detail in runs if not passed]
    if misses:
        print(f"- **{flow}** · “{utterance}” — {len(runs) - len(misses)}/{len(runs)}")
        for detail in sorted(set(misses))[:2]:
            print(f"  - {detail}")
