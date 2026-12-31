import Foundation

/// The font server of the system, which Core Text asks for what it doesn't know yet of a font.
enum FontServer {
  #if os(macOS)
  private static let lock = NSRecursiveLock()
  #endif

  /// Returns what a function of Core Text that can ask the font server returns.
  ///
  /// On a Mac, the calls are made one at a time. Core Text blocks the thread until the server replies. When several
  /// threads wait for it while every other thread that the process can have is busy or blocked too, as when an app
  /// renders more documents than the machine has cores just after its launch, the replies never come. One call at a
  /// time gets its reply, also while the other threads wait for the lock.
  @inline(__always)
  static func ask<Result>(_ body: () throws -> Result) rethrows -> Result {
    #if os(macOS)
    lock.lock()
    defer { lock.unlock() }
    #endif
    return try body()
  }
}
