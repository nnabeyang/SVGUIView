#!/usr/bin/env bash
#
# Builds the package and runs its tests on this Mac, where SVGUIView is a view of AppKit. Warnings fail the build.
#
#   scripts/test-on-mac.sh [swift test arguments...]
#
# The arguments, such as `--filter SVGCoreTests`, are passed to the tests of the first run. Without arguments, the tests
# of the views run again with one thread in the cooperative thread pool, where a rendering that never lets other tasks
# run keeps the tests from cancelling it on time.
#
# The tests open small windows for a moment. The output goes to $TEST_RESULTS_DIR too, if it's set.

set -euo pipefail

cd "$(dirname "$0")/.."
results="${TEST_RESULTS_DIR:-}"
if [[ -n "$results" ]]; then
  mkdir -p "$results"
fi

# Runs a command, and keeps its output as <results>/<name>.log.
run() {
  local name="$1"
  shift
  if [[ -n "$results" ]]; then
    "$@" 2>&1 | tee "$results/$name.log"
  else
    "$@"
  fi
}

flags=(-Xswiftc -warnings-as-errors)
run mac-build swift build --build-tests "${flags[@]}"
# The second run tells more also when the first one fails.
status=0
run mac-tests swift test --skip-build "${flags[@]}" "$@" || status=1
if [[ $# -eq 0 ]]; then
  LIBDISPATCH_COOPERATIVE_POOL_STRICT=1 run mac-tests-one-thread \
    swift test --skip-build "${flags[@]}" --filter SVGUIViewTests || status=1
fi
exit "$status"
