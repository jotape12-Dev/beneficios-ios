#!/usr/bin/env bash
# Falha se o Info-Release.plist tiver qualquer exceção de ATS.
set -euo pipefail
plist="$(dirname "$0")/../Config/Info-Release.plist"
if grep -q "NSAppTransportSecurity\|NSAllowsArbitraryLoads\|NSAllowsLocalNetworking\|NSExceptionDomains" "$plist"; then
  echo "ERRO: Info-Release.plist contém exceção de ATS" >&2; exit 1
fi
grep -q "^API_BASE_URL = https:" "$(dirname "$0")/../Config/Release.xcconfig" || { echo "ERRO: Release.xcconfig sem https" >&2; exit 1; }
echo "OK: Release sem exceção ATS e com https"
