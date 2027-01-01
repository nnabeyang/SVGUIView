import CoreGraphics
import Foundation
import Observation
import Testing

@testable import SVGUIView

#if canImport(UIKit)
import UIKit
#endif

/// Tests the state of the editing of text that a SwiftUI app observes, against the view that edits the text.
@MainActor
@Suite("State of text editing", .serialized, .endsAfterPatience)
struct SVGTextEditingTests {
  private let window = TestWindow(width: 400, height: 300)

  private func view(_ content: String, editing: SVGTextEditing?) -> SVGUIView {
    let view = SVGUIView(
      frame: CGRect(x: 0, y: 0, width: 400, height: 300),
      data: Data(
        (##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 300" font-family="Helvetica" font-size="40">"##
          + content + "</svg>").utf8))
    view.configuration = SVGUIViewConfiguration(timeoutDuration: patience, animation: .none)
    view.textEditingState = editing
    window.addSubview(view)
    return view
  }

  private func element(_ id: String, in view: SVGUIView) throws -> SVGDocument.Element {
    try #require(view.document.element(id: id))
  }

  /// Counts the changes that an observer of one value hears of.
  @MainActor
  private final class Observer {
    private(set) var count = 0
    private let read: @MainActor () -> Void

    init(_ read: @escaping @MainActor () -> Void) {
      self.read = read
      observe()
    }

    private func observe() {
      withObservationTracking(read) { [weak self] in
        MainActor.assumeIsolated {
          self?.count += 1
          self?.observe()
        }
      }
    }
  }

  /// Holds the next beginning of an editing before it finds where the text is.
  @MainActor
  private final class HeldBeginning {
    private var continuation: CheckedContinuation<Void, Never>?

    init(of editing: SVGTextEditing) {
      editing.willFindTransform = { [weak editing] in
        // The beginnings after this one aren't held.
        editing?.willFindTransform = nil
        await withCheckedContinuation { self.continuation = $0 }
      }
    }

    func waitUntilHeld() async {
      while continuation == nil { await Task.yield() }
    }

    func release() {
      continuation?.resume()
      continuation = nil
    }
  }

  @Test("the editing begins only in a view in a window with the state, and in an element whose text is edited")
  func begin() async throws {
    let editing = SVGTextEditing()
    let bound = view(##"<text id="t" x="10" y="50">ab</text><rect id="r" width="1" height="1"/>"##, editing: editing)
    let other = view(##"<text id="t" x="10" y="50">cd</text>"##, editing: nil)
    #expect(await !editing.begin(try element("r", in: bound)))
    #expect(await !editing.begin(try element("t", in: other)))
    #expect(editing.element == nil && editing.text == nil && editing.styledText == nil)
    #expect(editing.selection == nil && editing.markedRange == nil && editing.caretFrame == nil)
    #expect(editing.frame(of: 0..<1) == nil && editing.attributes().isEmpty)
    let text = try element("t", in: bound)
    #expect(await editing.begin(text, selecting: 0..<9))
    #expect(editing.element == text)
    #expect(editing.text == "ab")
    #expect(editing.selection == 0..<2)
    editing.end()
    #expect(editing.element == nil)
    #expect(bound.editedTextElement == nil)
    // Without a window, the beginning gives up after a moment.
    bound.removeFromSuperview()
    #expect(await !editing.begin(text))
  }

  @Test("the editing begins in a view that enters a window a moment later, unless it ends before")
  func beginBeforeWindow() async throws {
    let editing = SVGTextEditing()
    let view = view(##"<text id="t" x="10" y="50">ab</text>"##, editing: editing)
    let text = try element("t", in: view)
    editing.appearanceLimit = patience
    view.removeFromSuperview()
    let first = Task { await editing.begin(text, selecting: 0..<1) }
    while editing.requests < 1 { await Task.yield() }
    let second = Task { await editing.begin(text) }
    while editing.requests < 2 { await Task.yield() }
    window.addSubview(view)
    // The later beginning is the one that counts.
    #expect(await !first.value)
    #expect(await second.value)
    #expect(editing.selection == 2..<2)
    editing.end()
    view.removeFromSuperview()
    let requests = editing.requests
    let ended = Task { await editing.begin(text) }
    while editing.requests == requests { await Task.yield() }
    editing.end()
    window.addSubview(view)
    #expect(await !ended.value)
    #expect(editing.element == nil)
  }

  @Test("an end and a later beginning in another view stop an editing that is still beginning")
  func endWhileBeginning() async throws {
    let editing = SVGTextEditing()
    let first = view(##"<text id="t" x="10" y="50">ab</text>"##, editing: editing)
    let second = view(##"<text id="t" x="10" y="50">cd</text>"##, editing: editing)
    var ends = 0
    first.onTextEditingEnd = { _ in ends += 1 }
    let text = try element("t", in: first)
    let other = try element("t", in: second)
    // The view has its session, and is about to find the transform of the text.
    let ending = HeldBeginning(of: editing)
    let ended = Task { await editing.begin(text) }
    await ending.waitUntilHeld()
    #expect(first.textEditing != nil)
    #expect(editing.element == nil)
    editing.end()
    ending.release()
    #expect(await !ended.value)
    #expect(first.editedTextElement == nil)

    let replacing = HeldBeginning(of: editing)
    let earlier = Task { await editing.begin(text) }
    await replacing.waitUntilHeld()
    #expect(await editing.begin(other))
    replacing.release()
    #expect(await !earlier.value)
    #expect(editing.element == other)
    #expect(first.editedTextElement == nil)
    #expect(ends == 0, "An editing that didn't begin has no end.")
  }

  @Test("an app that ends the editing when it hears of the change that the end commits hears of one end")
  func endingInChange() async throws {
    let editing = SVGTextEditing()
    let view = view(##"<text id="t" x="10" y="50">ab</text>"##, editing: editing)
    var events = [String]()
    view.onTextChange = {
      events.append("change \($0.oldText.string)")
      editing.end()
    }
    view.onTextEditingEnd = { events.append("end \($0.textContent)") }
    #expect(await editing.begin(try element("t", in: view)))
    view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
    editing.end()
    #expect(events == ["change ab", "end abか"])
  }

  @Test("the values are the ones of the view while a person types, composes and selects, and an app changes the text")
  func values() async throws {
    let editing = SVGTextEditing()
    let view = view(##"<text id="t" x="10" y="50">ab</text>"##, editing: editing)
    let text = try element("t", in: view)
    #expect(await editing.begin(text))
    func check(_ expected: String, _ selection: Range<Int>, marked: Range<Int>? = nil, line: Int = #line) {
      let location = SourceLocation(fileID: #fileID, filePath: #filePath, line: line, column: 1)
      #expect(editing.text == expected, sourceLocation: location)
      #expect(editing.styledText == view.editedStyledText, sourceLocation: location)
      #expect(editing.selection == selection, sourceLocation: location)
      #expect(editing.markedRange == marked, sourceLocation: location)
    }
    check("ab", 2..<2)
    view.insertText("c")
    check("abc", 3..<3)
    view.setMarkedText("かな", selectedRange: NSRange(location: 1, length: 0))
    check("abcかな", 4..<4, marked: 3..<5)
    // The selection and the attributes stay while the keyboard marks characters.
    editing.select(0..<1)
    editing.setAttribute("fill", to: "red", in: 0..<1)
    editing.toggleBold()
    check("abcかな", 4..<4, marked: 3..<5)
    #expect(editing.styledText == SVGStyledText("abcかな"))
    view.unmarkText()
    check("abcかな", 4..<4)
    editing.select(1..<99)
    check("abcかな", 1..<5)
    text.setStyledText(SVGStyledText("x\ny"), selecting: 0..<1)
    check("x\ny", 0..<1)
  }

  @Test("the frames are around the characters and the caret in the view, also of a turned and of an empty text")
  func frames() async throws {
    let editing = SVGTextEditing()
    let view = view(
      ##"<text id="t" x="10" y="50">abc</text><text id="v" x="200" y="50" transform="rotate(90 200 50)">abc</text>"##
        + ##"<text id="e" x="10" y="200"></text>"##, editing: editing)
    #expect(await editing.begin(try element("t", in: view)))
    let whole = try #require(editing.frame(of: 0..<3))
    let caret = try #require(editing.caretFrame)
    #expect(abs(whole.minX - 10) < 1 && whole.minY < 30 && whole.maxY > 50)
    #expect(abs(caret.midX - whole.maxX) < 2)
    #expect(editing.frame(of: 3..<3) == caret)
    #expect(try #require(editing.frame(of: 0..<1)).maxX < whole.maxX)
    // The caret is at the end of the selection.
    editing.select(0..<3)
    #expect(editing.caretFrame == caret)
    #expect(await editing.begin(try element("v", in: view)))
    let turned = try #require(editing.frame(of: 0..<3))
    #expect(turned.height > turned.width)
    let turnedCaret = try #require(editing.caretFrame)
    #expect(turned.insetBy(dx: -2, dy: -4).contains(turnedCaret), "\(turned) \(turnedCaret)")
    #expect(turnedCaret.width > turnedCaret.height)
    #expect(await editing.begin(try element("e", in: view)))
    let empty = try #require(editing.frame(of: 0..<0))
    #expect(empty.height > 20 && empty.contains(CGPoint(x: empty.midX, y: 190)))
    #expect(editing.caretFrame == empty)
  }

  @Test("an observer hears of the value that it reads, once for a change, and of the beginning and the end")
  func observation() async throws {
    let editing = SVGTextEditing()
    let view = view(##"<text id="t" x="10" y="50">abcdefghij</text>"##, editing: editing)
    let text = try element("t", in: view)
    let characters = Observer { _ = editing.text }
    let selection = Observer { _ = editing.selection }
    let marked = Observer { _ = editing.markedRange }
    let frame = Observer { _ = editing.caretFrame }
    let attributes = Observer { _ = editing.attributes() }
    func counts() -> [Int] { [characters, selection, marked, frame, attributes].map(\.count) }
    // The observers read nothing before the editing begins.
    #expect(await editing.begin(text))
    #expect(counts().allSatisfy { $0 == 1 })
    try await Task.sleep(for: .milliseconds(50))

    var before = counts()
    func changes() -> [Int] {
      defer { before = counts() }
      return zip(counts(), before).map(-)
    }
    _ = changes()
    editing.select(0..<10)
    #expect(changes() == [0, 1, 0, 1, 1])
    // Each character takes the attribute, and the observers hear of one change.
    editing.setAttribute("fill", to: "red")
    let filled = changes()
    #expect(filled[0] == 1 && filled[1] == 0 && filled[4] == 1)
    #expect(editing.attributes() == ["fill": "red"])
    editing.select(10..<10)
    _ = changes()
    editing.setAttribute("fill", to: "blue")
    #expect(changes() == [0, 0, 0, 0, 1])
    #expect(editing.attributes() == ["fill": "blue"])
    view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
    let composed = changes()
    #expect(composed[0] == 1 && composed[2] == 1)
    view.unmarkText()
    _ = changes()

    // The frame moves with the text and with the size of the view.
    let caret = try #require(editing.caretFrame)
    text.setAttribute("transform", to: "translate(0 50)")
    try await waitUntil("The caret stays at \(String(describing: editing.caretFrame))") {
      (editing.caretFrame?.minY ?? 0) > caret.minY + 40
    }
    #expect(changes()[3] > 0)
    view.frame.size = CGSize(width: 200, height: 150)
    try await waitUntil("The caret stays at \(String(describing: editing.caretFrame))") {
      (editing.caretFrame?.height ?? 100) < caret.height * 0.6
    }
    let resized = changes()
    #expect(resized[3] > 0 && resized[0] == 0 && resized[1] == 0)

    view.endTextEditing()
    #expect(changes().allSatisfy { $0 == 1 })
  }

  @Test("the caret moves with a size that a rendering takes before the layout of the view")
  func renderingBeforeLayout() async throws {
    let editing = SVGTextEditing()
    let view = view(##"<text id="t" x="10" y="50">ab</text>"##, editing: editing)
    #expect(await editing.begin(try element("t", in: view)))
    try await waitForRendering(of: view)
    let caret = try #require(editing.caretFrame)
    view.frame.size = CGSize(width: 200, height: 150)
    // A rendering that follows the one in progress starts when that one ends, which can be before the layout.
    #if canImport(UIKit)
    view.display(view.layer)
    #else
    view.updateLayer()
    #endif
    view.layoutIfNeeded()
    try await waitUntil("The caret stays at \(String(describing: editing.caretFrame))") {
      (editing.caretFrame?.height ?? 100) < caret.height * 0.6
    }
    editing.end()
  }

  @Test("the attributes change with the methods, and with the edit menu only where the state allows it")
  func attributes() async throws {
    let editing = SVGTextEditing()
    let view = view(##"<text id="t" x="10" y="50">abc</text>"##, editing: editing)
    #expect(await editing.begin(try element("t", in: view), selecting: 0..<2))
    editing.toggleBold()
    editing.toggleItalic()
    editing.toggleUnderline()
    #expect(
      editing.attributes() == ["font-weight": "bold", "font-style": "italic", "text-decoration": "underline"])
    #expect(editing.attributes(in: 0..<3).isEmpty)
    editing.toggleBold()
    #expect(editing.attributes()["font-weight"] == nil)

    #if canImport(UIKit)
    let bold = #selector(UIResponderStandardEditActions.toggleBoldface(_:))
    let underline = #selector(UIResponderStandardEditActions.toggleUnderline(_:))
    #expect(!view.canPerformAction(bold, withSender: nil))
    view.toggleBoldface(nil)
    #expect(editing.attributes()["font-weight"] == nil)
    editing.allowsEditingTextAttributes = true
    #expect(view.canPerformAction(bold, withSender: nil) && view.canPerformAction(underline, withSender: nil))
    view.toggleBoldface(nil)
    #expect(editing.attributes()["font-weight"] == "bold")
    #else
    #expect(!view.offersTextAttributes)
    editing.allowsEditingTextAttributes = true
    #expect(view.offersTextAttributes)
    #endif
    editing.setAttribute("font-weight", to: nil)
    // At a caret, the attribute is of the characters that are typed next.
    editing.select(3..<3)
    editing.toggleBold()
    #expect(editing.attributes() == ["font-weight": "bold"])
    view.insertText("d")
    #expect(editing.styledText?.runs.last == .init("d", attributes: ["font-weight": "bold"]))
  }

  @Test("a change gives what undoes it, once for the characters that the keyboard commits")
  func undo() async throws {
    let editing = SVGTextEditing()
    let view = view(##"<text id="t" x="10" y="50">abc</text>"##, editing: editing)
    let text = try element("t", in: view)
    var changes = [SVGTextChange]()
    view.onTextChange = { changes.append($0) }
    #expect(await editing.begin(text, selecting: 0..<2))
    view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
    view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0))
    #expect(changes.isEmpty)
    view.unmarkText()
    editing.select(0..<1)
    editing.setAttribute("fill", to: "red")
    #expect(changes.map(\.oldText.string) == ["abc", "かなc"])
    #expect(changes.map(\.oldSelection) == [0..<2, 0..<1])
    #expect(changes.allSatisfy { $0.element == text })
    while let change = changes.popLast() {
      change.element.setStyledText(change.oldText, selecting: change.oldSelection)
    }
    #expect(changes.isEmpty, "Undoing isn't a change that a person makes.")
    #expect(editing.styledText == SVGStyledText("abc"))
    #expect(editing.selection == 0..<2)
  }

  @Test("another state, another document and the editing in another view end the editing, and tell its end once")
  func ending() async throws {
    let editing = SVGTextEditing()
    let first = view(##"<text id="t" x="10" y="50">ab</text>"##, editing: editing)
    let second = view(##"<text id="t" x="10" y="50">cd</text>"##, editing: editing)
    var events = [String]()
    for view in [first, second] {
      view.onTextChange = { events.append("change \($0.oldText.string)") }
      view.onTextEditingEnd = { events.append("end \($0.textContent)") }
    }
    let text = try element("t", in: first)
    let other = try element("t", in: second)
    #expect(await editing.begin(text))
    first.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
    // The editing of the second view ends the one of the first, which stays the one of the state.
    #expect(await editing.begin(other))
    #expect(events == ["change ab", "end abか"])
    #expect(first.editedTextElement == nil)
    #expect(editing.element == other)
    // The view that doesn't edit doesn't end the editing of the other one.
    first.textEditingState = nil
    first.removeFromSuperview()
    #expect(editing.element == other)

    events = []
    second.textEditingState = SVGTextEditing()
    #expect(editing.element == nil)
    #expect(events == ["end cd"])
    second.textEditingState = editing
    #expect(await editing.begin(other))
    events = []
    second.document = SVGDocument(data: Data())
    #expect(editing.element == nil)
    #expect(events == ["end cd"])
  }

  @Test("removing the edited element or one around it ends the editing once, after the change", arguments: ["t", "g"])
  func removal(of id: String) async throws {
    let editing = SVGTextEditing()
    let view = view(##"<g id="g"><text id="t" x="10" y="50">ab</text></g>"##, editing: editing)
    let delegate = EndCounter()
    view.textEditingDelegate = delegate
    var events = [String]()
    view.onTextChange = { events.append("change \($0.oldText.string)") }
    view.onTextEditingEnd = { events.append("end \($0.textContent) \($0.isConnected)") }
    let text = try element("t", in: view)
    #expect(await editing.begin(text))
    view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
    try element(id, in: view).remove()
    #expect(events.isEmpty, "The change goes on before the editing ends.")
    try await waitUntil("The editing goes on") { editing.element == nil }
    #expect(events == ["change ab", "end abか false"])
    #expect(delegate.ended == [text])
    #expect(view.editedTextElement == nil && !view.takesKeys)
    try await Task.sleep(for: .milliseconds(50))
    #expect(events.count == 2 && delegate.ended.count == 1)
  }

  @Test("moving the edited element in the document goes on with the editing")
  func reordering() async throws {
    let editing = SVGTextEditing()
    let view = view(##"<g id="g"/><text id="t" x="10" y="50">ab</text><rect/>"##, editing: editing)
    var ends = 0
    view.onTextEditingEnd = { _ in ends += 1 }
    let text = try element("t", in: view)
    #expect(await editing.begin(text))
    let root = try #require(text.parent)
    try root.append(text)
    try await Task.sleep(for: .milliseconds(50))
    // An app can also take the element out and put it back before the run loop turns.
    text.remove()
    try element("g", in: view).append(text)
    try await Task.sleep(for: .milliseconds(50))
    #expect(editing.element == text)
    #expect(ends == 0)
    view.insertText("c")
    #expect(text.textContent == "abc")
  }

  @Test("the state changes before the keyboard hides, which lays out the views that read it")
  func stateBeforeKeyboard() async throws {
    let editing = SVGTextEditing()
    let svg = Data(##"<svg xmlns="http://www.w3.org/2000/svg"><text id="t" x="10" y="50">ab</text></svg>"##.utf8)
    let view = ResigningView(
      frame: CGRect(x: 0, y: 0, width: 400, height: 300), baseContext: SVGUIView.parse(svg), data: svg)
    view.textEditingState = editing
    window.addSubview(view)
    var elements = [SVGDocument.Element?]()
    #expect(await editing.begin(try element("t", in: view)))
    view.onResigning = { elements.append(editing.element) }
    editing.end()
    #expect(elements == [nil])
  }

  /// A view that tells when it hides the keyboard.
  private final class ResigningView: SVGUIView {
    var onResigning: (() -> Void)?

    override func resignFirstResponder() -> Bool {
      onResigning?()
      return super.resignFirstResponder()
    }
  }

  /// Remembers the elements whose editing the view told its delegate the end of.
  private final class EndCounter: SVGUIViewTextEditingDelegate {
    private(set) var ended = [SVGDocument.Element]()

    func svgViewDidEndTextEditing(_: SVGUIView, element: SVGDocument.Element) {
      ended.append(element)
    }
  }
}
