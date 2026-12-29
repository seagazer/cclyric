#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

DEVECO_HOME="${DEVECO_HOME:-/Applications/DevEco-Studio.app/Contents}"
export DEVECO_SDK_HOME="${DEVECO_SDK_HOME:-$DEVECO_HOME/sdk}"
export OHOS_BASE_SDK_HOME="${OHOS_BASE_SDK_HOME:-$HOME/Library/OpenHarmony/Sdk}"
export NODE_HOME="${NODE_HOME:-$DEVECO_HOME/tools/node}"
export PATH="$NODE_HOME/bin:$DEVECO_HOME/tools/ohpm/bin:$PATH"

HVIGORW="${HVIGORW:-$DEVECO_HOME/tools/hvigor/bin/hvigorw}"
CODELINTER_CLI="${CODELINTER_CLI:-$DEVECO_HOME/plugins/codelinter/run/index.js}"
TEST_RESULT="entry/.test/default/intermediates/test/coverage_data/test_result.txt"

step() {
  printf '\n==> %s\n' "$1"
}

step "ohpm install"
ohpm install --all

step "build lib HAR (HarmonyOS, API 26)"
"$HVIGORW" --no-daemon --mode module -p product=default -p module=lib@default -p buildMode=debug assembleHar

step "build lib HAR (OpenHarmony, API 23)"
if [ ! -d "$OHOS_BASE_SDK_HOME/23" ]; then
  echo "OpenHarmony SDK API 23 not found at $OHOS_BASE_SDK_HOME/23" >&2
  echo "Set OHOS_BASE_SDK_HOME to the OpenHarmony SDK root (contains 23/)." >&2
  exit 1
fi
"$HVIGORW" --no-daemon --mode module -p product=openharmony -p module=lib@default -p buildMode=debug assembleHar

step "build entry HAP (HarmonyOS, API 26)"
"$HVIGORW" --no-daemon --mode module -p product=default -p module=entry@default -p buildMode=debug assembleHap

step "local unit tests"
rm -f "$TEST_RESULT"
"$HVIGORW" --no-daemon --mode module -p product=default -p module=entry@default test
if [ ! -f "$TEST_RESULT" ] || ! grep -q "Failure: 0, Error: 0" "$TEST_RESULT"; then
  echo "Unit tests failed or result missing: $TEST_RESULT" >&2
  if [ -f "$TEST_RESULT" ]; then
    tail -20 "$TEST_RESULT" >&2
  fi
  exit 1
fi
tail -1 "$TEST_RESULT"

step "codelinter"
node "$CODELINTER_CLI" -c code-linter.json5 -f default -e error "$ROOT_DIR"

step "verify done"
