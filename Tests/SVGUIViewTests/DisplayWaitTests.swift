import CoreGraphics
import Foundation
import Testing

@testable import SVGUIView

@MainActor
@Suite("Waiting until the view shows the changes", .endsAfterPatience)
struct DisplayWaitTests {
  /// A view that has shown a document of a green square, whose changes are continuous if `continuous` is `true`.
  private func makeView(continuous: Bool = false) async throws -> SVGUIView {
    let view = SVGUIView(
      frame: CGRect(x: 0, y: 0, width: 20, height: 20),
      data: Data(document(##"<rect id="r" width="20" height="20" fill="#00ff00"/>"##).utf8))
    view.configuration = SVGUIViewConfiguration(timeoutDuration: patience, animation: .none)
    view.continuousChangeInterval = continuous ? .seconds(600) : .zero
    view.viewLayer.displayIfNeeded()
    try await waitForRendering(of: view)
    return view
  }

  /// A view in a window that has shown a document of a green square.
  private func makeViewInWindow() async throws -> (view: SVGUIView, window: TestWindow) {
    let window = TestWindow(width: 60, height: 60)
    let view = try await makeView()
    window.addSubview(view)
    try await waitForRendering(of: view)
    return (view, window)
  }

  /// A task that waits until the view shows the changes, and tells whether it has returned.
  @MainActor
  private final class Waiter {
    private(set) var returned = false
    private(set) var task: Task<Void, Never>?

    init(_ view: SVGUIView) {
      task = Task { @MainActor [weak self] in
        await view.waitUntilDisplayed()
        self?.returned = true
      }
    }

    /// Waits for the view of a document, or for the view itself, from before this returns, so that the run loop doesn't
    /// display a view in a window first.
    @available(iOS 26.0, macOS 26.0, *)
    init(immediately wait: @escaping @MainActor () async -> Void) {
      task = Task.immediate { [weak self] in
        await wait()
        self?.returned = true
      }
    }
  }

  /// Lets the tasks on the main actor run for a while.
  private func yield() async {
    for _ in 0..<20 {
      await Task.yield()
    }
  }

  @Test("waiting returns once the view shows the change, and not before")
  func change() async throws {
    let view = try await makeView()
    try #require(view.document.element(id: "r")).setAttribute("fill", to: "#000000")
    let waiter = Waiter(view)
    await yield()
    #expect(!waiter.returned)
    view.viewLayer.displayIfNeeded()
    await waiter.task?.value
    #expect(green(in: view) == 0)
  }

  @Test("waiting returns at once when the view shows every change")
  func noChange() async throws {
    let view = try await makeView()
    await view.waitUntilDisplayed()
    #expect(view.displayWaiters.isEmpty)
  }

  @Test("waiting returns once the view shows the changes in layers, while the document changes continuously")
  func continuousChanges() async throws {
    let view = try await makeView(continuous: true)
    let rect = try #require(view.document.element(id: "r"))
    for value in [0x40, 0x80, 0x00] {
      rect.setAttribute("fill", to: "#00" + String(format: "%02x", value) + "00")
      let waiter = Waiter(view)
      view.viewLayer.displayIfNeeded()
      await waiter.task?.value
      #expect(green(in: view) == UInt8(value))
    }
    #expect(view.isChangingContinuously)
  }

  @Test("a change made while the view renders an earlier one waits for the rendering after it")
  func changeWhileRendering() async throws {
    let view = try await makeView(continuous: true)
    let rect = try #require(view.document.element(id: "r"))
    rect.setAttribute("fill", to: "#004000")
    view.viewLayer.displayIfNeeded()
    #expect(view.isRendering)
    rect.setAttribute("fill", to: "#000000")
    let waiter = Waiter(view)
    view.viewLayer.displayIfNeeded()
    await waiter.task?.value
    #expect(green(in: view) == 0)
  }

  @Test("waiting returns when the rendering of the change fails")
  func failure() async throws {
    let view = try await makeView()
    try #require(view.document.element(id: "r")).setAttribute("fill", to: "#000000")
    let waiter = Waiter(view)
    await yield()
    // A view without a pixel can't render the document.
    view.frame = .zero
    view.viewLayer.displayIfNeeded()
    await waiter.task?.value
    #expect(view.displayWaiters.isEmpty)
  }

  @Test("waiting returns when new data replaces the document")
  func newData() async throws {
    let view = try await makeView()
    try #require(view.document.element(id: "r")).setAttribute("fill", to: "#000000")
    let waiter = Waiter(view)
    await yield()
    view.data = Data(document("").utf8)
    await waiter.task?.value
    #expect(view.displayWaiters.isEmpty)
  }

  @available(iOS 26.0, macOS 26.0, *)
  @Test("waiting for the view of a document returns once it shows the change, and not before")
  func documentChange() async throws {
    let (view, window) = try await makeViewInWindow()
    let document = view.document
    try #require(document.element(id: "r")).setAttribute("fill", to: "#000000")
    let waiter = Waiter(immediately: document.waitUntilDisplayed)
    #expect(!waiter.returned)
    #expect(view.displayWaiters.count == 1)
    await waiter.task?.value
    #expect(green(in: view) == 0)
    await document.waitUntilDisplayed()
    #expect(view.displayWaiters.isEmpty)
    withExtendedLifetime(window) {}
  }

  @Test("waiting for the view of a document returns at once without a view in a window")
  func documentWithoutWindow() async throws {
    let document = SVGDocument(data: Data(document(##"<rect id="r" width="20" height="20"/>"##).utf8))
    try #require(document.element(id: "r")).setAttribute("fill", to: "#004000")
    await document.waitUntilDisplayed()
    let view = try await makeView()
    view.document = document
    try #require(document.element(id: "r")).setAttribute("fill", to: "#000000")
    await document.waitUntilDisplayed()
    #expect(view.displayWaiters.isEmpty)
  }

  @available(iOS 26.0, macOS 26.0, *)
  @Test("waiting for the view of a document returns when the view leaves its window, unlike waiting for the view")
  func documentLeavesWindow() async throws {
    let (view, window) = try await makeViewInWindow()
    let document = view.document
    try #require(document.element(id: "r")).setAttribute("fill", to: "#000000")
    let waiter = Waiter(immediately: document.waitUntilDisplayed)
    let viewWaiter = Waiter(immediately: view.waitUntilDisplayed)
    #expect(view.displayWaiters.count == 2)
    view.removeFromSuperview()
    #expect(view.displayWaiters.count == 1)
    await waiter.task?.value
    #expect(!viewWaiter.returned)
    viewWaiter.task?.cancel()
    await viewWaiter.task?.value
    #expect(view.displayWaiters.isEmpty)
    withExtendedLifetime(window) {}
  }

  @available(iOS 26.0, macOS 26.0, *)
  @Test("a view that a task of its document waits for can be released")
  func documentReleasesView() async throws {
    let document: SVGDocument
    let waiter: Waiter
    weak var released: SVGUIView?
    do {
      let window = PlatformWindow(frame: CGRect(x: 0, y: 0, width: 60, height: 60))
      let view = try await makeView()
      window.addSubview(view)
      released = view
      document = view.document
      try #require(document.element(id: "r")).setAttribute("fill", to: "#000000")
      waiter = Waiter(immediately: document.waitUntilDisplayed)
      #expect(view.displayWaiters.count == 1)
      #if !canImport(UIKit)
      // AppKit keeps the windows on the screen.
      window.close()
      #endif
    }
    await waiter.task?.value
    try await waitUntil("The view isn't released") { released == nil }
  }

  @available(iOS 26.0, macOS 26.0, *)
  @Test("waiting returns when another view takes the document")
  func takenDocument() async throws {
    let (view, window) = try await makeViewInWindow()
    let document = view.document
    let other = try await makeView()
    window.addSubview(other)
    try #require(document.element(id: "r")).setAttribute("fill", to: "#000000")
    let waiter = Waiter(immediately: document.waitUntilDisplayed)
    let viewWaiter = Waiter(immediately: view.waitUntilDisplayed)
    #expect(view.displayWaiters.count == 2)
    other.document = document
    #expect(view.displayWaiters.isEmpty)
    await waiter.task?.value
    await viewWaiter.task?.value
  }

  @available(iOS 26.0, macOS 26.0, *)
  @Test("waiting for the view of a document returns when the task is cancelled, also before it waits")
  func documentCancellation() async throws {
    let (view, window) = try await makeViewInWindow()
    let document = view.document
    try #require(document.element(id: "r")).setAttribute("fill", to: "#000000")
    let waiter = Waiter(immediately: document.waitUntilDisplayed)
    #expect(view.displayWaiters.count == 1)
    waiter.task?.cancel()
    await waiter.task?.value
    try #require(document.element(id: "r")).setAttribute("fill", to: "#004000")
    let early = Waiter(immediately: {
      withUnsafeCurrentTask { $0?.cancel() }
      await document.waitUntilDisplayed()
    })
    #expect(view.displayWaiters.isEmpty)
    await early.task?.value
    withExtendedLifetime(window) {}
  }

  @Test("waiting returns when the task is cancelled")
  func cancellation() async throws {
    let view = try await makeView()
    try #require(view.document.element(id: "r")).setAttribute("fill", to: "#000000")
    let waiter = Waiter(view)
    await yield()
    waiter.task?.cancel()
    await waiter.task?.value
    #expect(view.displayWaiters.isEmpty)
  }
}
