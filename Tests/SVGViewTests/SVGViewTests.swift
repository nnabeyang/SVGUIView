import SwiftUI
import Testing

@testable import SVGUIView
@testable import SVGView

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The tests run one after another, because the views that they edit share the keyboard.
@MainActor
@Suite("SVGView", .serialized)
struct SVGViewTests {
  /// A document whose size is 200 × 200 points, from its view box.
  nonisolated fileprivate static let document = Data(
    #"<svg width="200" height="200" viewBox="0 0 200 200" xmlns="http://www.w3.org/2000/svg"><rect width="200" height="200"/></svg>"#
      .utf8)

  /// Lays out a SwiftUI view in a window and returns the size of the SVGUIView in it, after it shows its data, which
  /// it parses off the main actor, and gets the expected size. SwiftUI makes the views of a representable only in a
  /// window, and can take the new size of one later than in the next layout.
  private func sizeOfSVGUIView(in rootView: some View, expected: CGSize) async throws -> CGSize {
    let window = HostingWindow(rootView: rootView)
    defer { window.hide() }
    window.layoutIfNeeded()
    let view = try #require(Self.svgUIView(in: window.root))
    // The limit only catches a size that never comes, also while the machine is busy.
    let deadline = ContinuousClock.now + .seconds(60)
    while view.data.isEmpty || view.bounds.size != expected, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(10))
      window.layoutIfNeeded()
    }
    return view.bounds.size
  }

  private static func svgUIView(in view: _PlatformView) -> SVGUIView? {
    if let view = view as? SVGUIView { return view }
    return view.subviews.lazy.compactMap(svgUIView(in:)).first
  }

  @Test("the action for link taps is the handler of the view, which has none without it")
  func linkTaps() throws {
    func handler(in rootView: some View) throws -> ((SVGUIView.Link) -> Void)? {
      let window = HostingWindow(rootView: rootView)
      defer { window.hide() }
      window.layoutIfNeeded()
      return try #require(Self.svgUIView(in: window.root)).onLinkTap
    }
    #expect(try handler(in: SVGView(data: Self.document)) == nil)
    #expect(try handler(in: VStack { SVGView(data: Self.document) }.onSVGLinkTap { _ in }) != nil)
  }

  @Test("a view takes the size of a frame smaller or larger than its document", arguments: [CGFloat(80), 150, 300])
  func takesFrameSize(side: CGFloat) async throws {
    let expected = CGSize(width: side, height: side)
    let size = try await sizeOfSVGUIView(
      in: SVGView(data: Self.document).frame(width: side, height: side), expected: expected)
    #expect(size == expected)
  }

  @Test(
    "a view without a proposed size takes the size of its document",
    arguments: [
      (Self.document, CGSize(width: 200, height: 200)),
      // A document with only a view box fits its ratio in 300 × 150, as an img element without a size does.
      (
        Data(#"<svg viewBox="0 0 200 200" xmlns="http://www.w3.org/2000/svg"><rect width="200" height="200"/></svg>"#.utf8),
        CGSize(width: 150, height: 150)
      ),
    ])
  func takesDocumentSizeWithoutProposal(document: Data, expected: CGSize) async throws {
    let size = try await sizeOfSVGUIView(in: SVGView(data: document).fixedSize(), expected: expected)
    #expect(size == expected)
  }

  @Test("the content that the view loads last is shown, and loading the same content again does nothing")
  func loadsLatestContent() async throws {
    let coordinator = SVGView.Coordinator()
    let uiView = SVGUIView()
    let other = Data(#"<svg viewBox="0 0 10 10" xmlns="http://www.w3.org/2000/svg"/>"#.utf8)
    coordinator.load(.data(other, baseURL: nil), into: uiView)
    let first = try #require(coordinator.task)
    coordinator.load(.data(Self.document, baseURL: nil), into: uiView)
    let second = try #require(coordinator.task)
    await first.value
    await second.value
    #expect(uiView.data == Self.document)
    coordinator.load(.data(Self.document, baseURL: nil), into: uiView)
    #expect(coordinator.task == second)
  }

  @Test("a file is read off the main actor with its URL as the base URL, and isn't read again for the same URL")
  func readsFile() async throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).svg")
    try Self.document.write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    let coordinator = SVGView.Coordinator()
    let uiView = SVGUIView()
    coordinator.load(.file(url), into: uiView)
    let task = try #require(coordinator.task)
    await task.value
    #expect(uiView.data == Self.document)
    #expect(uiView.baseURL == url)
    try Data().write(to: url)
    coordinator.load(.file(url), into: uiView)
    #expect(coordinator.task == task)
    #expect(uiView.data == Self.document)
  }

  @Test("data is shown with the base URL that it's given")
  func dataWithBaseURL() async throws {
    let coordinator = SVGView.Coordinator()
    let uiView = SVGUIView()
    let url = URL(filePath: "/documents/image.svg")
    coordinator.load(.data(Self.document, baseURL: url), into: uiView)
    await coordinator.task?.value
    #expect(uiView.baseURL == url)
    coordinator.load(.data(Self.document, baseURL: nil), into: uiView)
    await coordinator.task?.value
    #expect(uiView.data == Self.document)
    #expect(uiView.baseURL == nil)
  }

  @Test("a view shows a document that the app keeps at once, and showing data after it cancels nothing of the other")
  func document() async throws {
    let coordinator = SVGView.Coordinator()
    let uiView = SVGUIView()
    let document = SVGDocument(data: Self.document)
    coordinator.load(.data(Self.document, baseURL: nil), into: uiView)
    let loading = try #require(coordinator.task)
    coordinator.load(.document(document), into: uiView)
    #expect(coordinator.task == nil)
    await loading.value
    #expect(uiView.document === document)
    coordinator.load(.data(Self.document, baseURL: nil), into: uiView)
    await coordinator.task?.value
    #expect(uiView.document !== document)
    #expect(uiView.data == Self.document)
    coordinator.load(.document(document), into: uiView)
    #expect(uiView.document === document)
  }

  /// The document and what the views of a test show.
  @MainActor
  @Observable
  final class Model {
    let document = SVGDocument(data: SVGViewTests.document)
    var showsSecond = false
    var updates = 0
    @ObservationIgnored var bodies = 0
  }

  private struct Views: View {
    let model: Model

    var body: some View {
      VStack {
        Text("\(model.updates)")
        SVGView(document: model.document).fixedSize().frame(height: 100 + CGFloat(model.updates))
        if model.showsSecond {
          SVGView(document: model.document).frame(height: 50 + CGFloat(model.updates))
        }
        Reader(model: model)
      }
    }
  }

  /// A view that reads the document.
  private struct Reader: View {
    let model: Model

    var body: some View {
      model.bodies += 1
      return Text(model.document.rootElement?.attribute("width") ?? "")
    }
  }

  @Test("two views of a document don't take it from each other when they're updated, and the first goes on alone")
  func twoViews() async throws {
    let model = Model()
    let window = HostingWindow(rootView: Views(model: model))
    defer { window.hide() }
    func views() -> [SVGUIView] {
      func find(in view: _PlatformView) -> [SVGUIView] {
        (view as? SVGUIView).map { [$0] } ?? view.subviews.flatMap(find(in:))
      }
      return find(in: window.root)
    }
    func settle(sourceLocation: SourceLocation = #_sourceLocation, until condition: () -> Bool) async throws {
      // The limit only catches an update that never comes, also while the machine is busy.
      let deadline = ContinuousClock.now + .seconds(60)
      while !condition(), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
        window.layoutIfNeeded()
      }
      #expect(
        condition(),
        "\(model.bodies) bodies, \(model.updates) updates, views of \(views().map(\.bounds.size))",
        sourceLocation: sourceLocation)
    }
    /// The view that shows a new element, which only the view that shows the document finds.
    func isShown(in view: SVGUIView) async -> Bool {
      #if canImport(UIKit)
      let tapped = await view.beginTextEditing(of: text)
      view.endTextEditing()
      return tapped
      #else
      return view.holdsDocument
      #endif
    }
    window.layoutIfNeeded()
    let first = try #require(views().first)
    #expect(first.document === model.document)
    #expect(first.bounds.size == CGSize(width: 200, height: 200))
    let text = model.document.createElement("text")
    text.textContent = "a"
    try model.document.rootElement?.append(text)
    #expect(await isShown(in: first))
    // A change of the document updates the view that reads it, and the size of the view that shows it.
    try await Task.sleep(for: .milliseconds(50))
    let bodies = model.bodies
    model.document.rootElement?.setAttribute("width", to: "120")
    try await settle { model.bodies > bodies && first.bounds.width == 120 }
    model.showsSecond = true
    try await settle { views().count == 2 }
    let second = try #require(views().first { $0 !== first })
    for _ in 0..<3 {
      let height = second.bounds.height
      model.updates += 1
      try await settle { second.bounds.height != height }
      #expect(await !isShown(in: first))
      #expect(await isShown(in: second))
    }
    model.showsSecond = false
    try await settle { views().count == 1 }
    #expect(await isShown(in: first))
  }

  /// What the views of a test of the editing show, and what their actions hear.
  @MainActor
  @Observable
  final class EditingModel {
    let documents = ["ab", ""].map { text in
      SVGDocument(
        data: Data(
          ##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100"><text id="t" x="10" y="50">\##(text)</text></svg>"##
            .utf8))
    }
    let editing = SVGTextEditing()
    var isBound = true
    var shown = [0, 1]
    var updates = 0
    var events = [String]()
    @ObservationIgnored weak var view: SVGUIView?

    func text(_ index: Int) throws -> SVGDocument.Element {
      try #require(documents[index].element(id: "t"))
    }
  }

  private struct EditingViews: View {
    let model: EditingModel
    /// The action changes the state of the view, as an app's does.
    @State private var count = 0

    var body: some View {
      VStack {
        Text("\(count) \(model.updates) \(model.editing.text ?? "") \(model.editing.caretFrame?.minX ?? 0)")
        ForEach(model.shown, id: \.self) { SVGView(document: model.documents[$0]).frame(height: 100) }
      }
      .svgTextEditing(model.isBound ? model.editing : nil)
      .onSVGTextChange { change in
        count += 1
        model.events.append("change \(change.oldText.string) \(TextEditingEvents.updates)")
      }
      .onSVGTextEditingEnd { element in
        count += 1
        model.events.append("end \(element.textContent) \(TextEditingEvents.updates)")
      }
    }
  }

  /// Runs a test of the editing in a window, with what waits until a condition holds.
  private func withEditingViews(
    _ test: @MainActor (EditingModel, HostingWindow, @MainActor (@MainActor () -> Bool) async throws -> Void) async throws -> Void
  ) async throws {
    let model = EditingModel()
    let window = HostingWindow(rootView: EditingViews(model: model))
    defer { window.hide() }
    window.layoutIfNeeded()
    try await test(model, window) { condition in
      let deadline = ContinuousClock.now + .seconds(20)
      while !condition(), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
        window.layoutIfNeeded()
      }
      #expect(condition(), "\(model.events)")
    }
  }

  private static func editor(in view: _PlatformView) -> SVGUIView? {
    if let view = view as? SVGUIView, view.editedTextElement != nil { return view }
    return view.subviews.lazy.compactMap(editor(in:)).first
  }

  /// Marks a character after the text of a view, as a keyboard that composes it does.
  ///
  /// A Japanese keyboard of iOS 18 removes the characters that it didn't mark itself as it gets ready, from a text view
  /// too, so this marks the character again until the keyboard leaves it.
  private func markCharacter(in view: SVGUIView) async throws {
    let deadline = ContinuousClock.now + .seconds(20)
    var start = ContinuousClock.now
    view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
    while ContinuousClock.now < min(start + .milliseconds(300), deadline) {
      try await Task.sleep(for: .milliseconds(10))
      if view.markedTextRange == nil {
        start = ContinuousClock.now
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
      }
    }
  }

  @Test("a view that disappears tells the change that it commits and the end, once and after the update")
  func disappearingWhileEditing() async throws {
    try await withEditingViews { model, window, settle in
      #expect(await model.editing.begin(try model.text(0)))
      model.view = Self.editor(in: window.root)
      try await markCharacter(in: try #require(model.view))
      model.shown = [1]
      try await settle { model.events.count >= 2 }
      #expect(model.events == ["change ab 0", "end abか 0"])
      #expect(model.editing.element == nil)
      // An empty text, which an app removes at the end.
      #expect(await model.editing.begin(try model.text(1)))
      // UIKit keeps the view that was edited last until the editing of another one, a text view too, on iOS 18.
      try await settle { model.view == nil }
      model.events = []
      model.shown = []
      try await settle { !model.events.isEmpty }
      #expect(model.events == ["end  0"])
    }
  }

  @Test("the updates of the views keep the characters that the keyboard marks, and a view without the state ends")
  func updatingWhileEditing() async throws {
    try await withEditingViews { model, window, settle in
      #expect(await model.editing.begin(try model.text(0)))
      let view = try #require(Self.editor(in: window.root))
      try await markCharacter(in: view)
      for _ in 0..<3 {
        model.updates += 1
        try await Task.sleep(for: .milliseconds(30))
        window.layoutIfNeeded()
      }
      #expect(model.editing.markedRange == 2..<3)
      // The view that doesn't edit disappears, and the editing of the other one goes on.
      model.shown = [0]
      try await Task.sleep(for: .milliseconds(50))
      window.layoutIfNeeded()
      #expect(model.editing.markedRange == 2..<3)
      #expect(model.events.isEmpty)
      model.isBound = false
      try await settle { model.events.count >= 2 }
      #expect(model.events == ["change ab 0", "end abか 0"])
      #expect(await !model.editing.begin(try model.text(0)))
    }
  }

  @Test("the actions of one view are in the order of its events, also of the ones that an action causes")
  func orderOfEvents() async throws {
    let events = TextEditingEvents()
    let document = SVGDocument(data: Self.document)
    var heard = [String]()
    events.onEnd = { element in
      heard.append(element.localName)
      if heard.count == 1 { events.send(.end(document.createElement("c"))) }
    }
    TextEditingEvents.updates += 1
    events.send(.end(document.createElement("a")))
    events.send(.end(document.createElement("b")))
    TextEditingEvents.updates -= 1
    #expect(heard.isEmpty)
    while heard.count < 3 { await Task.yield() }
    #expect(heard == ["a", "b", "c"])
    events.send(.end(document.createElement("d")))
    #expect(heard.last == "d")
  }

  #if !canImport(UIKit)
  @Test("the window gives the keys and the clicks to the text that is edited in a SwiftUI view")
  func typingInWindow() async throws {
    try await withEditingViews { model, window, settle in
      #expect(await model.editing.begin(try model.text(0), selecting: 0..<1))
      model.editing.allowsEditingTextAttributes = true
      let view = try #require(Self.editor(in: window.root))
      try window.press("b", keyCode: 11, .command)
      #expect(model.editing.attributes() == ["font-weight": "bold"])
      try window.press("x", keyCode: 7)
      #expect(model.editing.text == "xb")
      try await settle { model.events.count == 2 }
      #expect(model.events == ["change ab 0", "change ab 0"])
      let caret = try #require(model.editing.frame(of: 0..<0))
      try window.click(view.convert(CGPoint(x: caret.midX, y: caret.midY), to: nil))
      #expect(model.editing.selection == 0..<0)
      try window.click(view.convert(CGPoint(x: view.bounds.maxX - 2, y: view.bounds.maxY - 2), to: nil))
      try await settle { model.editing.element == nil }
    }
  }
  #endif
}

#if !canImport(UIKit)
extension SVGUIView {
  /// The characters that the input method composes, or `nil`, as with the property of UIKit.
  fileprivate var markedTextRange: NSRange? {
    hasMarkedText() ? markedRange() : nil
  }

  /// Marks the characters that the input method composes, as with the method of UIKit.
  fileprivate func setMarkedText(_ text: String, selectedRange: NSRange) {
    setMarkedText(text, selectedRange: selectedRange, replacementRange: NSRange(location: NSNotFound, length: 0))
  }
}
#endif

/// A window that shows a SwiftUI view.
@MainActor
struct HostingWindow {
  #if canImport(UIKit)
  private let window: UIWindow

  init(rootView: some View) {
    window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
    window.rootViewController = UIHostingController(rootView: rootView)
    window.makeKeyAndVisible()
  }

  /// The view that has the others in it.
  var root: _PlatformView { window }

  func layoutIfNeeded() {
    window.layoutIfNeeded()
  }

  func hide() {
    window.isHidden = true
  }
  #else
  private let window: NSWindow

  init(rootView: some View) {
    window = NSWindow(
      contentRect: CGRect(x: 0, y: 0, width: 400, height: 800), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.ignoresMouseEvents = true
    let root = NSHostingView(rootView: rootView)
    root.sizingOptions = []
    window.contentView = root
    window.orderFrontRegardless()
  }

  /// The view that has the others in it.
  var root: _PlatformView { window.contentView! }

  func layoutIfNeeded() {
    root.layoutSubtreeIfNeeded()
  }

  func hide() {
    window.orderOut(nil)
  }

  /// Presses a key in the window.
  func press(_ key: String, keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags = []) throws {
    window.sendEvent(
      try #require(
        NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber,
          context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: keyCode)))
  }

  /// Clicks a point of the window.
  func click(_ point: CGPoint) throws {
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      window.sendEvent(
        try #require(
          NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
    }
  }
  #endif
}
