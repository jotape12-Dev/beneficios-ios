#!/usr/bin/env bash
# Resolve dinamicamente um simulador iPhone do runtime iOS mais novo, sobe e roda os testes.
# Saída: $OUT_DIR/xcodebuild.log, $OUT_DIR/Test.xcresult e $OUT_DIR/DerivedData (cobertura; OUT_DIR padrão:
# $RUNNER_TEMP ou /tmp).
# SCHEME escolhe o scheme (padrão: BeneficiosApp). ONLY_TESTING limita a um teste ou classe, sem cobertura e em série.
set -uo pipefail
OUT_DIR="${OUT_DIR:-${RUNNER_TEMP:-/tmp}}"
LOG="$OUT_DIR/xcodebuild.log"; RESULT="$OUT_DIR/Test.xcresult"; DERIVED="$OUT_DIR/DerivedData"
SCHEME="${SCHEME:-BeneficiosApp}"; ONLY_TESTING="${ONLY_TESTING:-}"
if [ -n "$ONLY_TESTING" ]; then
  OPTIONS=("-only-testing:$ONLY_TESTING" -parallel-testing-enabled NO)
else
  OPTIONS=(-enableCodeCoverage YES)
fi
: > "$LOG"

echo "== Auditoria do ambiente ==" | tee -a "$LOG"
{ xcodebuild -version; xcrun simctl list runtimes; xcrun simctl list devices available; } 2>&1 | tee -a "$LOG"

pick_udid() {
  xcrun simctl list devices available -j | python3 -c '
import json,sys
d=json.load(sys.stdin)["devices"]
def ver(k):
    try: return tuple(int(x) for x in k.split("iOS-")[1].split("-"))
    except Exception: return ()
best=None
for rt in sorted((k for k in d if "SimRuntime.iOS-" in k), key=ver, reverse=True):
    phones=[x for x in d[rt] if x.get("isAvailable") and x["name"].startswith("iPhone")]
    pro=[x for x in phones if "Pro" in x["name"] and "Max" not in x["name"]]
    pick=(pro or phones or [None])[0]
    if pick: print(pick["udid"]); break
'
}

UDID="$(pick_udid)"
if [ -z "$UDID" ]; then
  echo "Nenhum iPhone disponível; criando um." | tee -a "$LOG"
  RT="$(xcrun simctl list runtimes -j | python3 -c 'import json,sys;r=[x for x in json.load(sys.stdin)["runtimes"] if x["identifier"].startswith("com.apple.CoreSimulator.SimRuntime.iOS") and x.get("isAvailable")];print(r[-1]["identifier"])')"
  UDID="$(xcrun simctl create "CI iPhone" "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro" "$RT")"
fi
echo "Simulador escolhido: $UDID" | tee -a "$LOG"
xcrun simctl boot "$UDID" 2>&1 | tee -a "$LOG" || true
xcrun simctl bootstatus "$UDID" -b 2>&1 | tee -a "$LOG"

run() {
  rm -rf "$RESULT"
  xcodebuild test -project BeneficiosApp.xcodeproj -scheme "$SCHEME" \
    -destination "id=$UDID" "${OPTIONS[@]}" -derivedDataPath "$DERIVED" \
    -resultBundlePath "$RESULT" 2>&1 | tee -a "$LOG"
  return "${PIPESTATUS[0]}"
}

run; status=$?
if [ $status -ne 0 ] && tail -n 80 "$LOG" | grep -q "Unable to find a device"; then
  echo "== Repetição única: destino não encontrado ==" | tee -a "$LOG"
  sleep 15; xcrun simctl bootstatus "$UDID" -b 2>&1 | tee -a "$LOG"
  run; status=$?
fi
# Um filtro que não acha testes (classe renomeada, por exemplo) não pode passar por verde.
if [ $status -eq 0 ] && [ -n "$ONLY_TESTING" ] && ! grep -Eq "Executed [1-9][0-9]* tests?" "$LOG"; then
  echo "Nenhum teste executado para $ONLY_TESTING." | tee -a "$LOG"
  status=1
fi
exit $status
