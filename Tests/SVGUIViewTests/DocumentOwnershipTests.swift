import CoreGraphics
import Foundation
import Observation
import Testing

@testable import SVGUIView

@MainActor
@Suite("Documents that an app keeps")
struct DocumentOwnershipTests {
  private static func svg(_ content: String) -> String { document(content) }
  private static let square = svg(##"<rect id="r" width="20" height="20" fill="#00ff00"/>"##)
  private let window = TestWindow(width: 60, height: 60)

  private func makeView(_ document: SVGDocument? = nil, animation: SVGUIViewConfiguration.AnimationMode = .none)
    -> SVGUIView
  {
    let view = SVGUIView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
    view.configuration = SVGUIViewConfiguration(timeoutDuration: patience, animation: animation)
    view.isReduceMotionEnabled = { false }
    if let document { view.document = document }
    return view
  }

  private func rect(_ document: SVGDocument) throws -> SVGDocument.Element {
    try #require(document.element(id: "r"))
  }

  @Test("a view shows a document that an app created, with the changes made before")
  func shows() async throws {
    let document = SVGDocument(data: Data(Self.square.utf8))
    try rect(document).setAttribute("fill", to: "#004000")
    let view = makeView(document)
    window.addSubview(view)
    #expect(view.document === document)
    #expect(view.data.isEmpty)
    try await waitForGreen(in: view) { $0 == 0x40 }
    try rect(document).setAttribute("fill", to: "#008000")
    try await waitForGreen(in: view) { $0 == 0x80 }
  }

  @Test("documents are loaded off the main actor, from data and from files")
  func loads() async throws {
    let offMain = SVGUIView.$parseObserver
    let base = URL(filePath: "/documents/image.svg")
    let document = await offMain.withValue({ #expect(pthread_main_np() == 0) }) {
      await SVGDocument.load(Data(Self.square.utf8), baseURL: base)
    }
    #expect(document.element(id: "r") != nil)
    #expect(makeView(document).baseURL == base)
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).svg")
    try Data(Self.square.utf8).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    let read = try await SVGDocument.load(contentsOf: url)
    #expect(read.element(id: "r") != nil)
    #expect(makeView(read).baseURL == url)
    await #expect(throws: (any Error).self) {
      try await SVGDocument.load(contentsOf: url.appendingPathExtension("missing"))
    }
    #expect(SVGDocument(data: Data()).rootElement == nil)
  }

  @Test("the data that a view showed before a document replaces it")
  func dataAfterDocument() async throws {
    let data = Data(Self.square.utf8)
    let view = SVGUIView(frame: CGRect(x: 0, y: 0, width: 20, height: 20), data: data)
    let document = SVGDocument(data: Data())
    view.document = document
    #expect(document.host === view)
    view.data = data
    #expect(view.document !== document)
    #expect(view.document.element(id: "r") != nil)
    #expect(document.host == nil)
    view.document = document
    await view.setData(data)
    #expect(view.document.element(id: "r") != nil)
  }

  @Test("a document discards the data that the view is parsing")
  func documentWhileParsing() async throws {
    let view = makeView()
    let document = SVGDocument(data: Data())
    await SVGUIView.$parseObserver.withValue({ @MainActor in view.document = document }) {
      await view.setData(Data(Self.square.utf8))
    }
    #expect(view.document === document)
  }

  @Test("a view that a document leaves can show it again with its changes and its time")
  func returnsToView() throws {
    let view = SVGUIView(frame: CGRect(x: 0, y: 0, width: 20, height: 20), data: Data(Self.square.utf8))
    let first = view.document
    view.seek(to: .seconds(2))
    view.data = Data()
    #expect(first.host == nil)
    try rect(first).setAttribute("fill", to: "#000000")
    #expect(view.currentTime == .zero)
    view.document = first
    #expect(view.currentTime == .seconds(2))
    #expect(try rect(first).computedStyle.property("fill") == "rgb(0, 0, 0)")
  }

  @Test("the time and the CSS animations go on in another view, also after the view that showed them is released")
  func handsOverAnimations() throws {
    let document = SVGDocument(
      data: Data(
        Self.svg(
          ##"<style>@keyframes k { to { opacity: 0 } } .on { animation: k 10s linear }</style><rect id="r" width="20" height="20"/>"##
        ).utf8))
    try autoreleasepool {
      let first = makeView(document, animation: .paused)
      first.seek(to: .seconds(3))
      try rect(document).classList.add("on")
      #expect(document.animations.first?.currentTime == .zero)
      first.seek(to: .seconds(5))
      #expect(document.animations.first?.currentTime == .seconds(2))
    }
    #expect(document.host == nil)
    #expect(document.animations.isEmpty)
    let second = makeView(document, animation: .paused)
    #expect(second.currentTime == .seconds(5))
    #expect(document.animations.first?.currentTime == .seconds(2))
  }

  @Test("the changes made while no view shows the document start no transitions")
  func noTransitions() throws {
    let document = SVGDocument(
      data: Data(
        Self.svg(
          ##"<style>rect { transition: opacity 10s }</style><rect id="r" width="20" height="20"/>"##
        ).utf8))
    try rect(document).style.setProperty("opacity", to: "0")
    let view = makeView(document, animation: .paused)
    #expect(try rect(document).computedStyle.property("opacity") == "0")
    // One that the view shows does.
    try rect(document).style.setProperty("opacity", to: "1")
    #expect(try rect(document).computedStyle.property("opacity") == "0")
    #expect(view.currentTime == .zero)
  }

  @Test("the view has the size of the document with the changes made before")
  func size() throws {
    let document = SVGDocument(data: Data(Self.square.utf8))
    document.rootElement?.setAttribute("width", to: "70")
    document.rootElement?.setAttribute("height", to: "30")
    #expect(makeView(document).intrinsicContentSize == CGSize(width: 70, height: 30))
  }

  @Test("the view that enters a window last shows the document, and the one before it goes on when it leaves")
  func sheet() async throws {
    let document = SVGDocument(data: Data(Self.square.utf8))
    let under = makeView(document)
    window.addSubview(under)
    try await waitForGreen(in: under) { $0 == 0xff }
    let over = makeView()
    over.document = document
    // A view that isn't in a window doesn't take the document from one that is.
    #expect(document.host === under)
    #expect(over.intrinsicContentSize == under.intrinsicContentSize)
    window.addSubview(over)
    #expect(document.host === over)
    try rect(document).setAttribute("fill", to: "#004000")
    try await waitForGreen(in: over) { $0 == 0x40 }
    // The view under it keeps its last image, and leaves the changes to the other one, also when its size changes.
    try rect(document).setAttribute("fill", to: "#008000")
    under.frame.size = CGSize(width: 30, height: 30)
    under.layoutIfNeeded()
    try await waitForRendering(of: under)
    #expect(green(in: under) == 0xff)
    try await waitForGreen(in: over) { $0 == 0x80 }
    over.removeFromSuperview()
    #expect(document.host === under)
    try await waitForGreen(in: under) { $0 == 0x80 }
    try rect(document).setAttribute("fill", to: "#002000")
    try await waitForGreen(in: under) { $0 == 0x20 }
  }

  @Test("a swipe back that is cancelled leaves the document in the view on top")
  func cancelledSwipe() throws {
    let document = SVGDocument(data: Data(Self.square.utf8))
    let first = makeView(document)
    window.addSubview(first)
    let second = makeView(document)
    window.addSubview(second)
    first.removeFromSuperview()
    #expect(document.host === second)
    window.addSubview(first)
    #expect(document.host === first)
    first.removeFromSuperview()
    #expect(document.host === second)
    // The swipe that isn't cancelled.
    window.addSubview(first)
    second.removeFromSuperview()
    #expect(document.host === first)
  }

  @Test("a view that shows another document gives the document back to the view under it")
  func givesBack() throws {
    let document = SVGDocument(data: Data(Self.square.utf8))
    let under = makeView(document)
    window.addSubview(under)
    let over = makeView(document)
    window.addSubview(over)
    #expect(document.host === over)
    over.data = Data(Self.square.utf8)
    #expect(document.host === under)
    #expect(over.document !== document)
    #expect(over.document.host === over)
  }

  @Test("layers show the changes that another view made to the document")
  func layersAfterOtherView() async throws {
    let document = SVGDocument(data: Data(Self.square.utf8))
    let under = makeView(document, animation: .paused)
    under.showsStillFramesInLayers = true
    window.addSubview(under)
    try await waitForGreen(in: under) { $0 == 0xff }
    let hits = await document.elements(at: CGPoint(x: 10, y: 10))
    #expect(hits.count == 1)
    let over = makeView(document, animation: .paused)
    window.addSubview(over)
    try rect(document).setAttribute("fill", to: "#004000")
    try rect(document).setAttribute("width", to: "15")
    try await waitForGreen(in: over) { $0 == 0x40 }
    over.removeFromSuperview()
    try await waitForGreen(in: under) { $0 == 0x40 }
    let missed = await document.elements(at: CGPoint(x: 18, y: 10))
    #expect(missed.isEmpty)
  }

  #if canImport(UIKit)
  @Test("a view that loses its document ends the editing of its text, and can't edit or tap it")
  func losesEditing() async throws {
    let document = SVGDocument(
      data: Data(Self.svg(##"<text id="r" x="2" y="12" font-size="8">Hi</text>"##).utf8))
    let first = makeView(document)
    window.addSubview(first)
    let text = try rect(document)
    #expect(await first.beginTextEditing(of: text))
    first.insertText("!")
    let second = makeView(document)
    window.addSubview(second)
    #expect(first.editedTextElement == nil)
    #expect(text.textContent == "Hi!")
    #expect(await !first.beginTextEditing(of: text))
    #expect(!first.respondsToTaps)
    #expect(await second.beginTextEditing(of: text))
    second.endTextEditing()
  }
  #endif

  @Test("a snapshot of a view has the changes of the document that another view shows")
  func snapshotWithoutDocument() async throws {
    func green(of view: SVGUIView) async throws -> UInt8 {
      let image = try await view.takeCGImageSnapshot(scale: 1)
      return Rendering(components: try pixels(of: image), width: image.width, scale: 1).pixel(x: 10, y: 10)[1]
    }
    let document = SVGDocument(data: Data(Self.square.utf8))
    var shown: SVGUIView? = makeView(document)
    let exporting = makeView()
    do {
      let window = TestWindow(width: 60, height: 60)
      window.addSubview(try #require(shown))
      // The view on the screen hasn't rendered the change when the other one is given the document.
      try rect(document).setAttribute("fill", to: "#004000")
      exporting.document = document
      #expect(document.host === shown)
      #expect(try await green(of: exporting) == 0x40)
      try rect(document).setAttribute("fill", to: "#008000")
      #expect(try await green(of: exporting) == 0x80)
      #expect(document.host === shown)
      shown?.removeFromSuperview()
    }
    // Without the other view, this one shows the document.
    shown = nil
    try await waitUntil("The view isn't released") { document.host == nil }
    try rect(document).setAttribute("fill", to: "#002000")
    #expect(try await green(of: exporting) == 0x20)
    #expect(document.host === exporting)
  }

  @Test("a view that plays no animations leaves the time of the document as it is")
  func keepsTimeUnderStillView() throws {
    let document = SVGDocument(data: Data(Self.square.utf8))
    let under = makeView(document, animation: .paused)
    window.addSubview(under)
    under.seek(to: .seconds(5))
    let over = makeView(document)
    window.addSubview(over)
    #expect(document.host === over)
    #expect(over.currentTime == .zero)
    over.removeFromSuperview()
    #expect(under.currentTime == .seconds(5))
  }

  @Test("the clock of a view stops when another view takes its document")
  func clockStops() throws {
    let document = SVGDocument(
      data: Data(
        Self.svg(
          ##"<rect id="r" width="20" height="20"><animate attributeName="x" to="9" dur="10s"/></rect>"##
        ).utf8))
    let clocks = [ManualClock(), ManualClock()]
    let views = clocks.map { clock in
      let view = makeView(animation: .play)
      view.clock = clock
      view.isReduceMotionEnabled = { false }
      view.document = document
      window.addSubview(view)
      view.layoutIfNeeded()
      return view
    }
    #expect(clocks.map(\.isRunning) == [false, true])
    clocks[1].advance(by: .seconds(1))
    #expect(views.map(\.currentTime) == [.zero, .seconds(1)])
    views[1].removeFromSuperview()
    #expect(clocks.map(\.isRunning) == [true, false])
    #expect(views[0].currentTime == .seconds(1))
  }

  // MARK: Observation

  private final class Flag: @unchecked Sendable {
    var isSet = false
  }

  /// Whether a change tells an observer of what is read.
  private func notifies<Value>(reading read: () -> Value, _ change: () throws -> Void) rethrows -> Bool {
    let flag = Flag()
    withObservationTracking {
      _ = read()
    } onChange: {
      flag.isSet = true
    }
    try change()
    return flag.isSet
  }

  @Test("reading the document is told about every change of it")
  func observesChanges() throws {
    let document = SVGDocument(data: Data(Self.square.utf8))
    let rect = try rect(document)
    let root = try #require(document.rootElement)
    #expect(notifies(reading: { rect.attribute("fill") }) { rect.setAttribute("fill", to: "red") })
    #expect(notifies(reading: { document.svgData() }) { rect.setAttribute("fill", to: "blue") })
    #expect(notifies(reading: { document.element(id: "r") }) { rect.setAttribute("id", to: "s") })
    #expect(notifies(reading: { rect.computedStyle.property("fill") }) { rect.setAttribute("fill", to: "red") })
    #expect(notifies(reading: { rect.styledText }) { rect.setAttribute("fill", to: "blue") })
    let created = document.createElement("g")
    #expect(notifies(reading: { created.attribute("class") }) { created.classList.add("a") })
    #expect(try notifies(reading: { root.children.count }) { try root.append(created) })
    #expect(notifies(reading: { created.isConnected }) { created.remove() })
    let view = makeView(document)
    #expect(notifies(reading: { document.animations.count }) { rect.setAttribute("x", to: "1") })
    #expect(notifies(reading: { rect.totalLength() }) { rect.setAttribute("x", to: "2") })
    view.data = Data()
  }

  @Test("what changes nothing in the document tells no observer, and neither does rendering")
  func noNotification() throws {
    let document = SVGDocument(data: Data(Self.square.utf8))
    let rect = try rect(document)
    let created = document.createElement("g")
    created.setAttribute("id", to: "g")
    #expect(!notifies(reading: { document.svgData() }) { rect.setAttribute("fill", to: "#00ff00") })
    #expect(!notifies(reading: { created.attribute("id") }) { created.setAttribute("id", to: "g") })
    rect.setAttribute("x", to: "1")
    #expect(!notifies(reading: { document.svgData() }) { makeView(document).viewLayer.displayIfNeeded() })
    // Showing the document and taking its changes, as an update of a SwiftUI view does, reads nothing.
    let view = makeView()
    #expect(
      !notifies(reading: {
        view.document = document
        view.applyDocumentChanges()
        _ = view.intrinsicContentSize
      }) { rect.setAttribute("x", to: "2") })
  }
}
