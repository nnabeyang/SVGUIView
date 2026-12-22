#!/usr/bin/env bash
#
# Builds and runs the package tests in the iOS simulator for CI, and keeps their output and result bundle.
#
#   scripts/test-in-simulator.sh --create
#   scripts/test-in-simulator.sh --build [xcodebuild arguments...]
#   scripts/test-in-simulator.sh --wait
#   scripts/test-in-simulator.sh <name> [xcodebuild arguments...]
#
# The first boot of a simulator on a new machine keeps its few processors busy for minutes, which slows down everything
# that runs with it. So the tests build first, and they run once the simulator has booted and the machine is idle
# again:
#
# With --create, the script creates the simulator of the tests if it doesn't exist, and prepares it with
# prepare-ui-test-simulator.sh for the UI tests of typing text, which boots it and shuts it down.
#
# With --build, the script builds the tests for any simulator, which doesn't wait for one. The arguments are passed
# to xcodebuild before the action, such as `clean` or build settings. The output goes to <results>/build.log.
#
# With --wait, the script boots the simulator of the tests if it isn't booted, and waits until it has booted. Then it
# waits until half of the processors' time is idle, for five minutes at most, so that the tests that wait for a time
# don't fail because the machine is busy.
#
# With a name, the script runs the tests that --build built. The output goes to <results>/<name>.log and the result
# bundle to <results>/<name>.xcresult. The arguments are passed to xcodebuild before the action, such as
# `-only-testing:`.
#
# <results> is $TEST_RESULTS_DIR.
#
# The tests are those of the package by default. To run the UI tests of typing text in the demo app, set
# TEST_PROJECT to its project, TEST_SCHEME to its scheme, and TEST_DEVICE_NAME to the name of the simulator that
# --create makes, and pass -testPlan to the runs. To run the snapshot tests of the app, set TEST_WORKSPACE to its
# workspace and TEST_SCHEME to its scheme.
#
# With TEST_OUTPUT=hidden, the runs write the output of the tests only to <results>/<name>.log and
# <results>/<name>-errors.log, and print how many tests passed and failed, and the names of the test functions that
# failed. The snapshot tests need it, because the names of the private assets are in their output, and anyone can read
# the logs of this public repository.
#
# The simulator sometimes fails to start the test runner, and xcodebuild reports "The test runner hung before
# establishing connection." instead of running a test target, or loses the connection to the runner before it runs
# a test, and reports "Failed to establish communication with the test runner." When that is the only failure, the
# tests run once more, as <name>-retry. A test that fails isn't run again by the script, so that flaky tests still
# fail. The test plan of the UI tests of typing text runs a failing test again itself.

set -uo pipefail

# The package tests run on the simulator of iOS 27.2 that the runner image of Xcode 27.2 has, which the snapshot
# tests of the app run on too.
device_name="${TEST_DEVICE_NAME:-iPhone 17e}"
device_type="com.apple.CoreSimulator.SimDeviceType.iPhone-17e"
runtime="com.apple.CoreSimulator.SimRuntime.iOS-27-2"
destination="platform=iOS Simulator,name=${device_name},OS=27.2"
scheme="${TEST_SCHEME:-SVGUIView-Package}"
container=()
if [[ -n "${TEST_WORKSPACE:-}" ]]; then
  container=(-workspace "${TEST_WORKSPACE}")
elif [[ -n "${TEST_PROJECT:-}" ]]; then
  container=(-project "${TEST_PROJECT}")
fi

# Prints the identifier of the simulator of the tests, or warns and prints nothing if it isn't available.
simulator() {
  local udid
  udid=$(xcrun simctl list devices available --json \
    | jq -r --arg runtime "${runtime}" --arg name "${device_name}" \
      'first(.devices[$runtime][]? | select(.name == $name) | .udid) // empty')
  if [[ -z "${udid}" ]]; then
    echo "::warning title=Simulator not found::${device_name} with ${runtime} isn't available, so it boots with the tests." >&2
  fi
  echo "${udid}"
}

# Waits until half of the processors' time is idle twice in a row, for five minutes at most, and prints how idle the
# machine is, so that the log tells whether the tests started on a busy one.
wait_until_idle() {
  local deadline=$((SECONDS + 300)) idle_samples=0 idle
  while true; do
    # The first sample of top is since the machine started.
    idle=$(top -l 2 -s 5 -n 0 | sed -nE 's/^CPU usage:.* ([0-9]+)(\.[0-9]+)?% idle.*/\1/p' | tail -1)
    echo "$(date +%T) idle: ${idle:-unknown}%, load: $(sysctl -n vm.loadavg)"
    if [[ "${idle:-0}" -ge 50 ]]; then
      idle_samples=$((idle_samples + 1))
      [[ ${idle_samples} -ge 2 ]] && return
    else
      idle_samples=0
    fi
    if [[ ${SECONDS} -ge ${deadline} ]]; then
      echo "::warning title=Busy machine::The machine is still busy after five minutes, so the tests run on a busy machine."
      return
    fi
  done
}

case "${1:-}" in
  --create)
    udid=$(simulator 2>/dev/null)
    if [[ -z "${udid}" ]]; then
      udid=$(xcrun simctl create "${device_name}" "${device_type}" "${runtime}") || exit
    fi
    exec "$(dirname "$0")/prepare-ui-test-simulator.sh" "${udid}"
    ;;
  --wait)
    udid=$(simulator)
    [[ -z "${udid}" ]] && exit 0
    xcrun simctl bootstatus "${udid}" -b || exit
    wait_until_idle
    exit 0
    ;;
esac

results="${TEST_RESULTS_DIR:?set TEST_RESULTS_DIR to the directory for the results}"
mkdir -p "${results}"

if [[ "${1:-}" == "--build" ]]; then
  shift
  # xcpretty hides the output of Swift Testing, so keep the whole output as well. Without pipefail, the exit status
  # of xcpretty would hide a failing xcodebuild.
  xcodebuild "$@" build-for-testing \
    ${container[@]+"${container[@]}"} -scheme "${scheme}" \
    -destination "generic/platform=iOS Simulator" \
    | tee "${results}/build.log" \
    | xcpretty
  exit
fi

name="$1"
shift

# Prints the output of a run of the tests, or nothing of it when it's hidden.
show_output() {
  if [[ "${TEST_OUTPUT:-}" == "hidden" ]]; then
    cat > /dev/null
  else
    xcpretty
  fi
}

# Prints the counts of a result bundle, and the test functions that failed, without their arguments and messages.
print_counts() {
  xcrun xcresulttool get test-results summary --path "$1" \
    | jq -r '"Passed: \(.passedTests), failed: \(.failedTests), skipped: \(.skippedTests)",
      (.testFailures | group_by(.testIdentifierString)[]
        | "Failed: \(.[0].testIdentifierString)",
          "::error title=\(.[0].testIdentifierString)::\(length) failures")'
}

run_tests() {
  local run="$1"
  shift
  rm -rf "${results}/${run}.xcresult"
  local errors=/dev/stderr
  if [[ "${TEST_OUTPUT:-}" == "hidden" ]]; then
    errors="${results}/${run}-errors.log"
  fi
  xcodebuild "$@" test-without-building \
    ${container[@]+"${container[@]}"} -scheme "${scheme}" \
    -destination "${destination}" \
    -resultBundlePath "${results}/${run}.xcresult" \
    -collect-test-diagnostics never \
    2> "${errors}" \
    | tee "${results}/${run}.log" \
    | show_output
  local status=$?
  if [[ "${TEST_OUTPUT:-}" == "hidden" ]]; then
    print_counts "${results}/${run}.xcresult"
  fi
  return "${status}"
}

# Succeeds when every failure in the result bundle is a test runner that didn't start or lost its connection
# before it ran a test.
only_runner_failed_to_start() {
  xcrun xcresulttool get test-results summary --path "$1" \
    | jq -e '(.testFailures | length) > 0
      and all(.testFailures[]; .failureText
        | test("hung before establishing connection|Failed to establish communication with the test runner"))' \
      > /dev/null
}

run_tests "${name}" "$@"
status=$?
[[ ${status} -eq 0 ]] && exit 0
only_runner_failed_to_start "${results}/${name}.xcresult" || exit "${status}"

echo "::warning title=Tests run again::The test runner didn't start in the simulator or lost its connection, so the tests of ${name} run again."
run_tests "${name}-retry" "$@"
