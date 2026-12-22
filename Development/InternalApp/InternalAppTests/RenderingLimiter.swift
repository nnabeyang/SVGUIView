import Foundation

/// Limits how many renderings of the tests run at the same time to the number of the processors.
///
/// Swift Testing starts all the cases of a parameterized test at once, thousands for the files of the test suite. The
/// time that a rendering may take, ``renderingPatience``, starts when it starts, so on a machine with few processors
/// the renderings would time out while they wait for each other.
@MainActor
final class RenderingLimiter {
  static let shared = RenderingLimiter(limit: ProcessInfo.processInfo.activeProcessorCount)

  /// How many more renderings can start.
  private var available: Int
  /// The renderings that wait for another one to end, in the order in which they start.
  private var waiting = [CheckedContinuation<Void, Never>]()

  init(limit: Int) {
    available = limit
  }

  /// Runs a rendering once fewer than the limit of them run. A rendering must not run another one through the limiter.
  func run<Value>(_ render: @MainActor () async throws -> Value) async rethrows -> Value {
    if available > 0 {
      available -= 1
    } else {
      await withCheckedContinuation { waiting.append($0) }
    }
    defer {
      // The next rendering takes the place of this one.
      if waiting.isEmpty {
        available += 1
      } else {
        waiting.removeFirst().resume()
      }
    }
    return try await render()
  }
}
