#if canImport(UIKit)
import CoreGraphics
import Foundation
import Testing
import UIKit

@testable import SVGUIView

/// Tests that a person types into a `text` element of the document that a view shows, as into a text field.
@MainActor
@Suite("Text editing", .serialized, .endsAfterPatience)
struct TextEditingTests {
  private let window = TestWindow(width: 400, height: 300)

  private func view(_ content: String) -> SVGUIView {
    let view = SVGUIView(
      frame: CGRect(x: 0, y: 0, width: 400, height: 300),
      data: Data(
        (##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 300" font-family="Helvetica" font-size="40">"##
          + content + "</svg>").utf8))
    view.configuration = SVGUIViewConfiguration(timeoutDuration: patience, animation: .none)
    window.addSubview(view)
    return view
  }

  private func element(_ id: String, in view: SVGUIView) throws -> SVGDocument.Element {
    try #require(view.document.element(id: id))
  }

  private func written(_ view: SVGUIView) -> String {
    String(decoding: view.document.svgData(), as: UTF8.self)
  }

  /// Records what the delegate hears.
  private final class Recorder: SVGUIViewTextEditingDelegate {
    var events = [String]()
    var endsAtTaps = true
    /// What the delegate does when it hears of marked characters, after it records them.
    var onMarkedText: ((SVGUIView, SVGDocument.Element) -> Void)?

    func svgViewDidBeginTextEditing(_: SVGUIView, element: SVGDocument.Element) {
      events.append("begin \(element.attribute("id") ?? "")")
    }

    func svgView(_: SVGUIView, didChangeTextOf _: SVGDocument.Element, from oldText: String) {
      events.append("change from \(oldText)")
    }

    func svgView(_ view: SVGUIView, didChangeMarkedTextOf element: SVGDocument.Element) {
      events.append("marked \(view.markedTextRange == nil ? "none" : element.textContent)")
      onMarkedText?(view, element)
    }

    func svgViewDidEndTextEditing(_: SVGUIView, element: SVGDocument.Element) {
      events.append("end \(element.attribute("id") ?? "")")
    }

    func svgView(_: SVGUIView, shouldEndTextEditingAt _: CGPoint) -> Bool {
      endsAtTaps
    }
  }

  @Test("editing begins on a text element of character data and runs or of lines of them, and on nothing else")
  func begin() async throws {
    let view = view(
      ##"<text id="a" x="10" y="50">ab</text><text id="l" x="10" y="100"><tspan x="10">c</tspan><tspan x="10" dy="1.2em">d</tspan></text>"##
        + ##"<text id="s" x="10" y="200">e<tspan font-weight="bold">f</tspan></text>"##
        + ##"<text id="p" x="10" y="250">e<tspan dx="5">f</tspan></text><rect id="r" width="1" height="1"/>"##)
    #expect(await view.beginTextEditing(of: try element("a", in: view)))
    #expect(view.editedText == "ab")
    #expect(try element("a", in: view).attribute("xml:space") == "preserve")
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 2..<2)
    #expect(await view.beginTextEditing(of: try element("l", in: view)))
    #expect(view.editedText == "c\nd")
    #expect(await view.beginTextEditing(of: try element("s", in: view)))
    #expect(view.editedText == "ef")
    #expect(await view.beginTextEditing(of: try element("p", in: view)) == false)
    #expect(await view.beginTextEditing(of: try element("r", in: view)) == false)
    let detached = SVGUIView(data: Data(##"<svg xmlns="http://www.w3.org/2000/svg"><text id="t">a</text></svg>"##.utf8))
    #expect(await detached.beginTextEditing(of: try element("t", in: detached)) == false)
  }

  @Test("typing changes the text, a line feed makes lines of tspan elements, and deleting it makes one line again")
  func typing() async throws {
    let view = view(##"<text id="t" x="10" y="50">ab</text>"##)
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    view.insertText("c")
    #expect(text.textContent == "abc")
    view.deleteBackward()
    #expect(text.textContent == "ab")
    view.insertText("\n")
    view.insertText("d")
    #expect(view.editedText == "ab\nd")
    #expect(text.children.map(\.localName) == ["tspan", "tspan"])
    #expect(text.children.map { $0.attribute("x") } == ["10", "10"])
    #expect(text.children.map { $0.attribute("dy") } == ["0", "1.2em"])
    #expect(written(view).contains(##"<tspan dy="1.2em" x="10">d</tspan>"##))
    view.deleteBackward()
    view.deleteBackward()
    #expect(text.children.isEmpty)
    #expect(text.textContent == "ab")
    // A selection is replaced by what is typed.
    view.selectedTextRange = view.textRange(from: view.beginningOfDocument, to: view.endOfDocument)
    view.insertText("x")
    #expect(view.editedText == "x")
  }

  @Test("marked text is in the text until it's committed, which changes the text once")
  func markedText() async throws {
    let view = view(##"<text id="t" x="10" y="50">a</text>"##)
    let recorder = Recorder()
    view.textEditingDelegate = recorder
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
    #expect(text.textContent == "aか")
    #expect(view.markedTextRange != nil)
    view.setMarkedText("漢字", selectedRange: NSRange(location: 2, length: 0))
    #expect(text.textContent == "a漢字")
    view.unmarkText()
    #expect(view.markedTextRange == nil)
    #expect(text.textContent == "a漢字")
    // The delegate hears of the marked characters, and of their commit as one change of the text instead.
    #expect(recorder.events == ["begin t", "marked aか", "marked a漢字", "change from a"])
    let caret = try #require(view.selectedTextRange as? TextEditingRange)
    #expect(caret.range == 3..<3)
    // Typing and the changes of the app don't mark characters.
    view.insertText("b")
    text.setStyledText(SVGStyledText("c"))
    #expect(recorder.events.dropFirst(4) == ["change from a漢字"])
  }

  /// Records the text and the selection that each change changes from, as `text|range`.
  private final class SelectionRecorder: SVGUIViewTextEditingDelegate {
    var changes = [(text: SVGStyledText, selection: Range<Int>)]()

    func svgView(
      _: SVGUIView, didChangeTextOf _: SVGDocument.Element, fromStyledText oldText: SVGStyledText,
      selection: Range<Int>
    ) {
      changes.append((oldText, selection))
    }

    var descriptions: [String] { changes.map { "\($0.text.string)|\($0.selection)" } }
  }

  @Test("the delegate hears the selection before each change, which is the one before marked text that is committed")
  func selectionBeforeChanges() async throws {
    let view = view(##"<text id="t" x="10" y="50">Hello wonderful world</text>"##)
    let recorder = SelectionRecorder()
    view.textEditingDelegate = recorder
    #expect(await view.beginTextEditing(of: try element("t", in: view)))
    view.selectedTextRange = TextEditingRange(6..<15)
    view.insertText("Z")
    view.deleteBackward()
    view.replace(TextEditingRange(0..<5), withText: "Hi")
    view.setTextAttribute("font-weight", to: "bold", in: TextEditingRange(0..<2))
    // The keyboard moves the caret in the marked characters, which isn't the selection before them.
    view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
    view.setMarkedText("漢字", selectedRange: NSRange(location: 2, length: 0))
    view.unmarkText()
    #expect(
      recorder.descriptions == [
        "Hello wonderful world|6..<15", "Hello Z world|7..<7", "Hello  world|6..<6", "Hi  world|2..<2",
        "Hi  world|2..<2",
      ])
  }

  @Test("styled text that an app sets with a selection puts back the text and the selection, and tells the keyboard")
  func undoSelects() async throws {
    let view = view(##"<text id="t" x="10" y="50">Hello wonderful world</text><text id="o" x="10" y="100">o</text>"##)
    let recorder = SelectionRecorder()
    view.textEditingDelegate = recorder
    let text = try element("t", in: view)
    let session = try await beginTextEditingAndTellKeyboard(of: text, in: view)
    view.selectedTextRange = TextEditingRange(6..<15)
    view.insertText("Z")
    let input = InputRecorder()
    session.inputDelegate = input
    let change = try #require(recorder.changes.first)
    text.setStyledText(change.text, selecting: change.selection)
    #expect(view.editedText == "Hello wonderful world")
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 6..<15)
    #expect(input.selections == ["will 7..<7", "did 6..<15"])
    // Without a selection, the selection stays where it is, cut to the text.
    text.setStyledText(SVGStyledText("Hello"))
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 5..<5)
    // A selection past the text is cut to it.
    text.setStyledText(SVGStyledText("Hello world"), selecting: 3..<40)
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 3..<11)
    // The same text with a selection only moves the selection, and the keyboard is told.
    input.selections = []
    text.setStyledText(SVGStyledText("Hello world"), selecting: 0..<5)
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 0..<5)
    #expect(input.selections == ["will 3..<11", "did 0..<5"])
    // A text that the view doesn't edit doesn't move the selection.
    try element("o", in: view).setStyledText(SVGStyledText("other"), selecting: 1..<2)
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 0..<5)
    // The changes of the app aren't changes that the delegate hears of.
    #expect(recorder.changes.count == 1)
  }

  @Test("the underline of marked text, the caret and the layers of the app are above the document in layers")
  func layersAboveDocument() async throws {
    let view = view(##"<text id="t" x="10" y="50">a</text>"##)
    view.continuousChangeInterval = .seconds(600)
    view.layer.displayIfNeeded()
    try await waitForRendering(of: view)
    let appLayer = CALayer()
    view.layer.addSublayer(appLayer)
    #expect(await view.beginTextEditing(of: try element("t", in: view)))
    let session = try #require(view.textEditing)
    // Marked characters that change soon after each other change the document continuously, which the view shows in
    // layers.
    view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
    view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0))
    #expect(view.isChangingContinuously)
    view.layer.displayIfNeeded()
    try await waitForRendering(of: view)
    #expect(view.layer.contents == nil)
    let sublayers = try #require(view.layer.sublayers)
    // The layer that hosts the layers of the document is the one that the view, the editing and the app don't add.
    let hosts = sublayers.filter { $0 !== session.markLayer && $0 !== appLayer && !($0.delegate is UIView) }
    try #require(hosts.count == 1)
    let host = try #require(sublayers.firstIndex { $0 === hosts[0] })
    let others = sublayers.indices.filter { $0 != host }
    #expect(others.contains { sublayers[$0] === session.markLayer })
    #expect(others.contains { sublayers[$0].delegate is UIView }, "The view has the views of the caret.")
    #expect(others.allSatisfy { $0 > host }, "The layers of the document hide the layers above the view.")
  }

  @Test("the underline of marked text has the tint of the view in its appearance, and changes with them")
  func colorOfUnderline() async throws {
    let view = view(##"<text id="t" x="10" y="50">a</text>"##)
    view.tintColor = .systemRed
    view.traitOverrides.userInterfaceStyle = .light
    #expect(await view.beginTextEditing(of: try element("t", in: view)))
    let session = try #require(view.textEditing)
    func color(_ color: UIColor, _ style: UIUserInterfaceStyle) -> CGColor {
      color.resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).cgColor
    }
    #expect(session.markLayer.strokeColor == color(.systemRed, .light))
    view.tintColor = .systemGreen
    #expect(session.markLayer.strokeColor == color(.systemGreen, .light))
    view.traitOverrides.userInterfaceStyle = .dark
    view.updateTraitsIfNeeded()
    #expect(session.markLayer.strokeColor == color(.systemGreen, .dark))
    #expect(color(.systemGreen, .dark) != color(.systemGreen, .light))
  }

  @Test("marked text that ends with the text as it was before it tells the delegate that it ended, and changes nothing")
  func endOfMarkedTextWithoutChange() async throws {
    let view = view(##"<text id="t" x="10" y="50">ab</text>"##)
    let recorder = Recorder()
    view.textEditingDelegate = recorder
    #expect(await view.beginTextEditing(of: try element("t", in: view), selecting: 1..<2))
    // Marked characters that replace the selection, and are committed as the same characters.
    view.setMarkedText("b", selectedRange: NSRange(location: 1, length: 0))
    view.unmarkText()
    // Marked characters that are deleted.
    view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
    view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
    view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
    view.deleteBackward()
    #expect(view.editedText == "ab")
    #expect(
      recorder.events == ["begin t", "marked ab", "marked none", "marked abか", "marked none", "marked abか", "marked none"])
  }

  @Test("ending the editing commits the marked text before the delegate hears that it ended")
  func endingWithMarkedText() async throws {
    let view = view(##"<text id="t" x="10" y="50">ab</text>"##)
    let recorder = Recorder()
    view.textEditingDelegate = recorder
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
    view.endTextEditing()
    #expect(text.textContent == "abか")
    #expect(recorder.events == ["begin t", "marked abか", "change from ab", "end t"])
    recorder.events = []
    #expect(await view.beginTextEditing(of: text, selecting: 2..<3))
    view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
    view.endTextEditing()
    #expect(recorder.events == ["begin t", "marked abか", "marked none", "end t"])
  }

  @Test("a delegate that ends the editing when it hears of marked text hears of one change, from the text before it")
  func endingInMarkedText() async throws {
    let view = view(##"<text id="t" x="10" y="50">a</text>"##)
    let recorder = Recorder()
    view.textEditingDelegate = recorder
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
    recorder.onMarkedText = { view, _ in view.endTextEditing() }
    view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0))
    #expect(view.editedTextElement == nil)
    #expect(text.textContent == "aかな")
    #expect(recorder.events == ["begin t", "marked aか", "marked aかな", "change from a", "end t"])
  }

  @Test("a delegate that changes the width of the lines when it hears of marked text keeps it marked")
  func changingWidthInMarkedText() async throws {
    let view = view(##"<text id="t" x="10" y="50" style="inline-size:300px">a</text>"##)
    let recorder = Recorder()
    view.textEditingDelegate = recorder
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    recorder.onMarkedText = { _, element in element.inlineSize = (element.inlineSize ?? 0) + 10 }
    view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
    view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0))
    #expect(text.inlineSize == 320)
    #expect((view.markedTextRange as? TextEditingRange)?.range == 1..<3)
    view.unmarkText()
    #expect(recorder.events == ["begin t", "marked aか", "marked aかな", "change from a"])
  }

  @Test("the caret shows again after the keyboard begins, changes, and commits marked text")
  func caretOfMarkedText() async throws {
    let view = view(##"<text id="t" x="10" y="50">a</text>"##)
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    let display = try #require(view.textEditing?.display)
    // UIKit deactivates the display of the caret right after the keyboard sets or commits marked text.
    for change in [
      { view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0)) },
      { view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0)) },
      { view.unmarkText() },
    ] {
      change()
      display.isActivated = false
      try await waitUntil("The caret stays hidden") { display.isActivated }
    }
  }

  @Test("the caret and the closest position are where the characters are, also on an empty line")
  func geometry() async throws {
    let view = view(##"<text id="t" x="10" y="50">ab</text>"##)
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    let layout = try #require(await text.textLayout())
    let b = layout.characters[1]
    let caret = view.caretRect(for: TextEditingPosition(1))
    #expect(abs(caret.midX - b.start.x) < 0.01)
    #expect(abs(caret.minY - b.extent.minY) < 0.01 && abs(caret.maxY - b.extent.maxY) < 0.01)
    let point = CGPoint(x: (b.start.x + b.end.x) / 2 + 1, y: 40)
    #expect((view.closestPosition(to: point) as? TextEditingPosition)?.offset == layout.insertionIndex(closestTo: point))
    // An empty line has a caret a line under the line before it.
    view.insertText("\n")
    let empty = view.caretRect(for: TextEditingPosition(3))
    let first = view.caretRect(for: TextEditingPosition(0))
    #expect(abs(empty.minX - first.minX) < 0.01)
    #expect(abs(empty.minY - first.minY - 48) < 0.01)
    let rects = view.selectionRects(for: TextEditingRange(0..<2))
    #expect(rects.count == 1)
    #expect(abs(rects[0].rect.minX - layout.characters[0].extent.minX) < 0.01)
  }

  @Test(
    "the caret of an empty text stands where a character that is typed goes, whatever the units of its position are",
    arguments: [
      #"x="10" y="50""#, #"x="50%" y="50%""#, #"x="2em" y="3em""#, #"x="calc(10px + 25%)" y="calc(100% - 2em)""#,
      #"dx="30" dy="60""#, #"x="50%" y="20" writing-mode="vertical-rl""#,
    ])
  func emptyText(attributes: String) async throws {
    let view = view(##"<text id="t" \##(attributes)></text>"##)
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    let empty = view.caretRect(for: TextEditingPosition(0))
    #expect(text.textContent.isEmpty)
    view.insertText("l")
    let typed = view.caretRect(for: TextEditingPosition(0))
    #expect(abs(empty.midX - typed.midX) < 0.01 && abs(empty.midY - typed.midY) < 0.01)
    #expect(abs(empty.width - typed.width) < 0.01 && abs(empty.height - typed.height) < 0.01)
  }

  @Test(
    "the caret of an empty text stands at its anchor, and in its next line where the lines go",
    arguments: [
      ("horizontal-tb", "middle", CGVector(dx: 0, dy: 48)), ("horizontal-tb", "end", CGVector(dx: 0, dy: 48)),
      ("vertical-rl", "start", CGVector(dx: -48, dy: 0)), ("vertical-lr", "start", CGVector(dx: 48, dy: 0)),
    ])
  func emptyLines(mode: String, anchor: String, line: CGVector) async throws {
    let view = view(##"<text id="t" x="50%" y="20" writing-mode="\##(mode)" text-anchor="\##(anchor)"></text>"##)
    #expect(await view.beginTextEditing(of: try element("t", in: view)))
    let first = view.caretRect(for: TextEditingPosition(0))
    if mode == "horizontal-tb" { #expect(abs(first.midX - 200) < 0.01) }
    view.insertText("\n")
    let start = view.caretRect(for: TextEditingPosition(0))
    #expect(abs(start.midX - first.midX) < 0.01 && abs(start.midY - first.midY) < 0.01)
    let next = view.caretRect(for: TextEditingPosition(1))
    #expect(abs(next.midX - first.midX - line.dx) < 0.01 && abs(next.midY - first.midY - line.dy) < 0.01)
  }

  @Test("the caret and the selection of a turned text turn with it, and a point finds the caret it's on")
  func turnedText() async throws {
    let view = view(##"<text id="t" x="100" y="150" transform="rotate(30 100 150)">abc</text>"##)
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    let angle = CGFloat.pi / 6
    // The caret is an upright rectangle where the turned caret is, without a transform, so that the loupe, which reads
    // the rectangle alone, is at the caret, and the view that draws it turns its bar.
    #expect(view.caretTransform(for: TextEditingPosition(1)) == .identity)
    let display = try #require(view.interactions.lazy.compactMap { $0 as? UITextSelectionDisplayInteraction }.first)
    let cursor = try #require(display.cursorView as? TextCursorView)
    view.addSubview(cursor)
    cursor.layoutIfNeeded()
    let bar = CATransform3DGetAffineTransform(cursor.layer.sublayerTransform)
    #expect(abs(atan2(bar.b, bar.a) - angle) < 0.001)
    // The caret stands across the line, as tall as the line, where the character starts.
    let layout = try #require(await text.textLayout())
    let b = layout.characters[1]
    let rect = view.caretRect(for: TextEditingPosition(1))
    let center = CGPoint(x: rect.midX, y: rect.midY)
    #expect(abs(rect.width - 2) < 0.01)
    let start = b.start.applying(CGAffineTransform(translationX: 100, y: 150).rotated(by: angle).translatedBy(x: -100, y: -150))
    let line = CGPoint(x: b.ascent.x - b.descent.x, y: b.ascent.y - b.descent.y)
    #expect(abs(rect.height - (line.x * line.x + line.y * line.y).squareRoot()) < 0.01)
    let across = CGPoint(x: center.x - start.x, y: center.y - start.y)
    // The center of the caret is on the line through the start of the character across the baseline.
    #expect(abs(across.x * cos(angle) + across.y * sin(angle)) < 0.01)
    let rects = view.selectionRects(for: TextEditingRange(0..<3))
    #expect(rects.count == 1)
    #expect(abs(atan2(rects[0].transform.b, rects[0].transform.a) - angle) < 0.001)
    // The selection is as long as the line, not as the box around the turned line.
    let first = layout.characters[0]
    let last = layout.characters[2]
    #expect(abs(rects[0].rect.width - (last.end.x - first.start.x)) < 0.5)
    // The selection is on the characters, also without its transform.
    let selection = rects[0].rect.applying(rects[0].transform)
    let middle = b.start.applying(CGAffineTransform(translationX: 100, y: 150).rotated(by: angle).translatedBy(x: -100, y: -150))
    #expect(selection.contains(middle))
    #expect(selection.contains(CGPoint(x: rects[0].rect.midX, y: rects[0].rect.midY)))
    #expect(view.firstRect(for: TextEditingRange(0..<3)).contains(middle))
    #expect((view.closestPosition(to: center) as? TextEditingPosition)?.offset == 1)
  }

  @Test("the caret and the selection of a text that isn't turned have no transform")
  func uprightText() async throws {
    let view = view(##"<text id="t" x="100" y="150">abc</text>"##)
    #expect(await view.beginTextEditing(of: try element("t", in: view)))
    let display = try #require(view.interactions.lazy.compactMap { $0 as? UITextSelectionDisplayInteraction }.first)
    let cursor = try #require(display.cursorView as? TextCursorView)
    view.addSubview(cursor)
    cursor.layoutIfNeeded()
    #expect(CATransform3DIsIdentity(cursor.layer.sublayerTransform))
    #expect(view.caretTransform(for: TextEditingPosition(1)) == .identity)
    #expect(view.selectionRects(for: TextEditingRange(0..<3)).map(\.transform) == [.identity])
    view.endTextEditing()
    // The display interaction draws its caret with the view that it had before the editing.
    #expect(!(display.cursorView is TextCursorView))
  }

  /// Records what the view tells the keyboard about its text.
  private final class InputRecorder: NSObject, UITextInputDelegate {
    var selectionChanges = 0
    /// The selections when the view tells that the selection changes, such as `will 11..<11` and `did 0..<3`.
    var selections = [String]()
    /// What the keyboard does when it hears that the selection will change, such as applying an autocorrection.
    var onSelectionWillChange: (() -> Void)?

    private func selection(of textInput: (any UITextInput)?) -> String {
      guard let range = textInput?.selectedTextRange as? TextEditingRange else { return "none" }
      return "\(range.range)"
    }

    func selectionWillChange(_ textInput: (any UITextInput)?) {
      selectionChanges += 1
      selections.append("will \(selection(of: textInput))")
      onSelectionWillChange?()
    }
    func selectionDidChange(_ textInput: (any UITextInput)?) {
      selections.append("did \(selection(of: textInput))")
    }
    func textWillChange(_: (any UITextInput)?) {}
    func textDidChange(_: (any UITextInput)?) {}
    @available(iOS 18.4, *)
    func conversationContext(_: UIConversationContext?, didChange _: (any UITextInput)?) {}
  }

  @Test("selecting text tells the keyboard before and after the selection changes, and only when it changes")
  func selectingTellsKeyboard() async throws {
    let view = view(##"<text id="t" x="10" y="50">Red cat teh</text>"##)
    let session = try await beginTextEditingAndTellKeyboard(of: try element("t", in: view), in: view)
    // The keyboard settles a pending autocorrection when it hears that the selection will change, which a text view
    // tells it when a person selects text. Otherwise it applies the correction later to the new selection.
    let recorder = InputRecorder()
    session.inputDelegate = recorder
    view.selectedTextRange = TextEditingRange(0..<3)
    #expect(recorder.selections == ["will 11..<11", "did 0..<3"])
    view.selectedTextRange = TextEditingRange(0..<3)
    #expect(recorder.selections.count == 2)
  }

  @Test("the keyboard isn't told of a selection that is set in the characters that it marks, which it sets itself")
  func selectingInMarkedTextDoesNotTellKeyboard() async throws {
    let view = view(##"<text id="t" x="10" y="50">a</text>"##)
    let session = try await beginTextEditingAndTellKeyboard(of: try element("t", in: view), in: view)
    view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0))
    let recorder = InputRecorder()
    session.inputDelegate = recorder
    view.selectedTextRange = TextEditingRange(2..<2)
    #expect(recorder.selections.isEmpty)
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 2..<2)
    #expect(view.markedTextRange != nil)
  }

  @Test("characters that the keyboard replaces when it hears that the selection will change move the new selection")
  func replacingBeforeSelecting() async throws {
    let view = view(##"<text id="t" x="10" y="50">Red im cat</text>"##)
    let session = try await beginTextEditingAndTellKeyboard(of: try element("t", in: view), in: view)
    let recorder = InputRecorder()
    session.inputDelegate = recorder
    // The keyboard applies an autocorrection of the word before the caret once, which has a different number of
    // characters. The replacement tells the keyboard of the selection again.
    var corrected = false
    recorder.onSelectionWillChange = { [weak view] in
      guard let view, !corrected else { return }
      corrected = true
      view.replace(TextEditingRange(4..<6), withText: "I'm")
    }
    view.selectedTextRange = TextEditingRange(7..<10)
    #expect(view.editedText == "Red I'm cat")
    // The selection is the word that was selected, after the replaced one.
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 8..<11)
    view.selectedTextRange = TextEditingRange(0..<3)
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 0..<3)
    #expect(view.editedText == "Red I'm cat")
  }

  @Test("a new size of the view moves the selection in the view without telling the keyboard that the selection changes")
  func resizingKeepsSelection() async throws {
    let view = view(##"<text id="t" x="10" y="50">ab cd</text>"##)
    view.contentMode = .scaleAspectFit
    let session = try await beginTextEditingAndTellKeyboard(of: try element("t", in: view), in: view, selecting: 3..<5)
    // The keyboard accepts its autocorrection, and collapses the selection, when it hears that the selection changed.
    let recorder = InputRecorder()
    session.inputDelegate = recorder
    let before = view.caretRect(for: TextEditingPosition(3))
    view.frame = CGRect(x: 0, y: 0, width: 200, height: 300)
    view.layoutIfNeeded()
    try await waitUntil("The caret stays at \(view.caretRect(for: TextEditingPosition(3)))") {
      abs(view.caretRect(for: TextEditingPosition(3)).height - before.height / 2) < 0.01
    }
    #expect(recorder.selectionChanges == 0)
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 3..<5)
  }

  @Test("a transform found for an older size doesn't replace the one of a later finding, whichever ends last")
  func latestTransform() async throws {
    let view = view(##"<text id="t" x="10" y="50">ab</text>"##)
    let session = try #require(await view.beginTextEditing(of: try element("t", in: view)) ? view.textEditing : nil)
    let old = session.beginTransformRequest()
    let new = session.beginTransformRequest()
    let half = CGAffineTransform(scaleX: 0.5, y: 0.5)
    #expect(session.takeTransform(half, of: new))
    #expect(!session.takeTransform(.identity, of: old))
    #expect(session.transform == half)
  }

  @Test("the caret moves with the document when the view changes its size, as the keyboard makes it smaller")
  func resizing() async throws {
    let view = view(##"<text id="t" x="10" y="50">ab</text>"##)
    view.contentMode = .scaleAspectFit
    #expect(await view.beginTextEditing(of: try element("t", in: view)))
    let before = view.caretRect(for: TextEditingPosition(0))
    // A view of half the width shows the document at half its size.
    view.frame = CGRect(x: 0, y: 0, width: 200, height: 300)
    view.layoutIfNeeded()
    try await waitUntil("The caret stays at \(view.caretRect(for: TextEditingPosition(0)))") {
      abs(view.caretRect(for: TextEditingPosition(0)).height - before.height / 2) < 0.01
    }
  }

  @Test("a tap outside the text ends the editing, unless the delegate keeps it, and new data ends it")
  func ending() async throws {
    let view = view(##"<text id="t" x="10" y="50">ab</text>"##)
    let recorder = Recorder()
    view.textEditingDelegate = recorder
    let session = try #require(await view.beginTextEditing(of: try element("t", in: view)) ? view.textEditing : nil)
    recorder.endsAtTaps = false
    #expect(session.interactionShouldBegin(session.interaction, at: CGPoint(x: 300, y: 250)))
    #expect(view.editedTextElement != nil)
    #expect(session.interactionShouldBegin(session.interaction, at: CGPoint(x: 20, y: 40)))
    recorder.endsAtTaps = true
    #expect(!session.interactionShouldBegin(session.interaction, at: CGPoint(x: 300, y: 250)))
    #expect(view.editedTextElement == nil)
    #expect(recorder.events == ["begin t", "end t"])
    #expect(await view.beginTextEditing(of: try element("t", in: view)))
    view.data = Data(##"<svg xmlns="http://www.w3.org/2000/svg"/>"##.utf8)
    #expect(view.editedTextElement == nil)
  }

  @Test("a tap just outside a turned text ends the editing, also where it's inside the bounds of the turned text")
  func endingAwayFromTurnedText() async throws {
    let view = view(##"<text id="t" x="60" y="60" transform="rotate(45 60 60)">abcdefgh</text>"##)
    let text = try element("t", in: view)
    let session = try #require(await view.beginTextEditing(of: text) ? view.textEditing : nil)
    let line = try #require(view.selectionRects(for: TextEditingRange(0..<8)).first)
    let center = CGPoint(x: line.rect.midX, y: line.rect.midY)
    let angle = CGFloat.pi / 4
    // Along the line, and across it.
    func point(along: CGFloat, across: CGFloat) -> CGPoint {
      CGPoint(
        x: center.x + along * cos(angle) - across * sin(angle), y: center.y + along * sin(angle) + across * cos(angle))
    }
    let width = line.rect.width
    let height = line.rect.height
    // In the line, near its edges, the editing goes on.
    #expect(session.interactionShouldBegin(session.interaction, at: point(along: 0, across: height / 2 - 5)))
    #expect(session.interactionShouldBegin(session.interaction, at: point(along: width / 2 - 5, across: 0)))
    #expect(view.editedTextElement != nil)
    // Just across the line is in the bounds of the turned line, but outside the text, so the editing ends.
    let across = point(along: 0, across: height / 2 + 5)
    let bounds = CGMutablePath()
    bounds.addLines(between: TurnedRect(rect: line.rect, transform: line.transform).corners)
    #expect(bounds.boundingBoxOfPath.contains(across))
    #expect(!session.interactionShouldBegin(session.interaction, at: across))
    #expect(view.editedTextElement == nil)
    // Just past the end of the line ends it too, away from the caret.
    let again = try #require(await view.beginTextEditing(of: text, selecting: 0..<0) ? view.textEditing : nil)
    #expect(!again.interactionShouldBegin(again.interaction, at: point(along: width / 2 + 5, across: 0)))
    #expect(view.editedTextElement == nil)
  }

  @Test("a tap beside a short line of a text that isn't turned, within the longer line, goes on editing")
  func tapBesideShortLine() async throws {
    let view = view(##"<text id="t" x="10" y="50">abcdefgh</text>"##)
    let session = try #require(await view.beginTextEditing(of: try element("t", in: view)) ? view.textEditing : nil)
    view.selectedTextRange = TextEditingRange(8..<8)
    view.insertText("\n")
    view.insertText("a")
    let lines = view.selectionRects(for: TextEditingRange(0..<10))
    try #require(lines.count == 2)
    let beside = CGPoint(x: lines[0].rect.maxX - 5, y: lines[1].rect.midY)
    #expect(lines[1].rect.maxX < beside.x - 20)
    #expect(session.interactionShouldBegin(session.interaction, at: beside))
    #expect(view.editedTextElement != nil)
  }

  @Test("a tap on a handle of the selection, which sticks out of the line, doesn't end the editing")
  func handleTap() async throws {
    let view = view(##"<text id="t" x="60" y="60">abcdef</text>"##)
    let session = try #require(
      await view.beginTextEditing(of: try element("t", in: view), selecting: 0..<6) ? view.textEditing : nil)
    let start = view.caret(at: 0, in: session).rect
    // The knob of the start handle is above the line.
    let knob = CGPoint(x: start.midX, y: start.minY - 10)
    #expect(view.selectionHandle(at: knob) == .start)
    #expect(session.interactionShouldBegin(session.interaction, at: knob))
    #expect(view.editedTextElement != nil)
    // A tap away from the handles ends it.
    #expect(view.selectionHandle(at: CGPoint(x: start.midX, y: start.minY - 40)) == nil)
    #expect(!session.interactionShouldBegin(session.interaction, at: CGPoint(x: start.midX, y: start.minY - 40)))
    #expect(view.editedTextElement == nil)
  }

  @Test("a tap near the caret, such as just past the end of the line, doesn't end the editing")
  func caretTap() async throws {
    let view = view(##"<text id="t" x="60" y="60">abcdef</text>"##)
    let text = try element("t", in: view)
    // The caret is at the end of the text.
    let session = try #require(await view.beginTextEditing(of: text) ? view.textEditing : nil)
    let end = view.caret(at: 6, in: session).rect
    let past = CGPoint(x: end.maxX + 1, y: end.midY)
    #expect(!view.editedTextArea(of: session).contains(past))
    #expect(session.interactionShouldBegin(session.interaction, at: past))
    #expect(session.interactionShouldBegin(session.interaction, at: CGPoint(x: end.maxX + 20, y: end.midY)))
    #expect(view.editedTextElement != nil)
    // A selection has handles instead, and a tap past the end of the line, away from them, ends the editing.
    view.selectedTextRange = TextEditingRange(0..<1)
    #expect(view.selectionHandle(at: past) == nil)
    #expect(!session.interactionShouldBegin(session.interaction, at: past))
    #expect(view.editedTextElement == nil)
    // A tap farther from the caret ends it too.
    let again = try #require(await view.beginTextEditing(of: text) ? view.textEditing : nil)
    #expect(!again.interactionShouldBegin(again.interaction, at: CGPoint(x: end.maxX + 30, y: end.midY)))
    #expect(view.editedTextElement == nil)
  }

  @Test("a handle of a turned text is found where it's drawn, and dragging it moves its end along the text")
  func turnedHandles() async throws {
    let view = view(##"<text id="t" x="60" y="60" transform="rotate(45 60 60)">abcdefgh</text>"##)
    let session = try #require(
      await view.beginTextEditing(of: try element("t", in: view), selecting: 0..<8) ? view.textEditing : nil)
    func center(_ offset: Int) -> CGPoint {
      let caret = view.caret(at: offset, in: session).rect
      return CGPoint(x: caret.midX, y: caret.midY)
    }
    #expect(view.selectionHandle(at: center(0)) == .start)
    #expect(view.selectionHandle(at: center(8)) == .end)
    #expect(view.selectionHandle(at: center(4)) == nil)
    // The end moves from the start, which stays.
    #expect(view.moveSelection(from: 0, to: center(3)) == .end)
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 0..<3)
    #expect(view.moveSelection(from: 3, to: center(2)) == .start)
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 2..<3)
    // The dragged end passes the other one, and they swap, as on a text that isn't turned.
    #expect(view.moveSelection(from: 3, to: center(6)) == .end)
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 3..<6)
    // Where they meet, the selection stays.
    #expect(view.moveSelection(from: 3, to: center(3)) == .end)
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 3..<6)
  }

  @Test("the view drags the handles of a turned text, and the other gestures of the view don't begin on them")
  func handleGestures() async throws {
    let view = view(##"<text id="t" x="60" y="60" transform="rotate(45 60 60)">abcdefgh</text>"##)
    let session = try #require(
      await view.beginTextEditing(of: try element("t", in: view), selecting: 0..<8) ? view.textEditing : nil)
    let end = view.caret(at: 8, in: session).rect
    #expect(session.handleDragged(from: CGPoint(x: end.midX, y: end.midY)) == .end)
    let tap = UITapGestureRecognizer()
    view.addGestureRecognizer(tap)
    session.touchedHandle = .end
    #expect(!view.gestureRecognizerShouldBegin(tap))
    session.touchedHandle = nil
    #expect(view.gestureRecognizerShouldBegin(tap))
    // On a text that isn't turned, the text interaction drags the handles from the lines.
    let flat = self.view(##"<text id="f" x="60" y="60">abcdefgh</text>"##)
    let flatSession = try #require(
      await flat.beginTextEditing(of: try element("f", in: flat), selecting: 0..<8) ? flat.textEditing : nil)
    let start = flat.caret(at: 0, in: flatSession).rect
    #expect(flatSession.handleDragged(from: CGPoint(x: start.midX, y: start.midY)) == nil)
    #expect(flatSession.handleDragged(from: CGPoint(x: start.midX, y: start.minY - 10)) == .start)
  }

  /// A pan gesture in a state, at a point.
  private final class PanAt: UIPanGestureRecognizer {
    let fixedState: UIGestureRecognizer.State
    let point: CGPoint

    init(_ state: UIGestureRecognizer.State, at point: CGPoint) {
      fixedState = state
      self.point = point
      super.init(target: nil, action: nil)
    }

    override var state: UIGestureRecognizer.State {
      get { fixedState }
      set {}
    }

    override func location(in _: UIView?) -> CGPoint { point }
  }

  @Test("letting go of a handle that the view drags shows the edit menu around the selection, as the text interaction does")
  func editMenuAfterHandleDrag() async throws {
    let view = view(##"<text id="t" x="60" y="60" transform="rotate(45 60 60)">abcdefgh</text>"##)
    let session = try #require(
      await view.beginTextEditing(of: try element("t", in: view), selecting: 0..<8) ? view.textEditing : nil)
    #expect(view.interactions.contains { $0 === session.editMenu })
    let end = view.caret(at: 8, in: session).rect
    let point = CGPoint(x: end.midX, y: end.midY)
    func drag(_ state: UIGestureRecognizer.State) {
      session.draggedEnd = .end
      session.handleTouchDown = point
      session.dragHandle(PanAt(state, at: point))
    }

    // A drag that is cancelled doesn't show it.
    drag(.cancelled)
    #expect(session.editMenuSelection == nil)
    drag(.ended)
    #expect(session.editMenuSelection == 0..<8)
    // The menu points at the turned selection.
    let target = try #require(
      session.editMenuInteraction(
        session.editMenu, targetRectFor: UIEditMenuConfiguration(identifier: nil, sourcePoint: .zero)) as CGRect?)
    let start = view.caret(at: 0, in: session).rect
    #expect(target.insetBy(dx: -1, dy: -1).contains(CGPoint(x: start.midX, y: start.midY)))
    #expect(target.insetBy(dx: -1, dy: -1).contains(point))
    // Dragging a handle again hides it.
    drag(.began)
    #expect(session.editMenuSelection == nil)
    drag(.ended)
    #expect(session.editMenuSelection == 0..<8)
    // A change of the selection hides it.
    view.selectedTextRange = TextEditingRange(2..<5)
    #expect(session.editMenuSelection == nil)
    drag(.ended)
    #expect(session.editMenuSelection == 2..<5)
    // The end of the editing hides it, and removes the interaction.
    view.endTextEditing()
    #expect(session.editMenuSelection == nil)
    #expect(!view.interactions.contains { $0 === session.editMenu })
  }

  @Test("letting go of the caret without moving it shows the edit menu at the caret, as a text view does")
  func editMenuAfterPressingCaret() async throws {
    let view = view(##"<text id="t" x="60" y="60">abcdefgh</text>"##)
    let session = try #require(
      await view.beginTextEditing(of: try element("t", in: view), selecting: 3..<3) ? view.textEditing : nil)
    func press(_ state: UIGestureRecognizer.State) {
      session.pressCaret(PanAt(state, at: .zero))
    }

    press(.began)
    press(.ended)
    #expect(session.editMenuSelection == 3..<3)
    let target = try #require(
      session.editMenuInteraction(
        session.editMenu, targetRectFor: UIEditMenuConfiguration(identifier: nil, sourcePoint: .zero)) as CGRect?)
    let caret = view.caret(at: 3, in: session).rect
    #expect(target.insetBy(dx: -1, dy: -1).contains(caret))
    // Moving the caret with the loupe hides the menu, and letting go doesn't show it again.
    press(.began)
    view.selectedTextRange = TextEditingRange(5..<5)
    #expect(session.editMenuSelection == nil)
    press(.ended)
    #expect(session.editMenuSelection == nil)
    // A press that is cancelled doesn't show it.
    press(.began)
    press(.cancelled)
    press(.ended)
    #expect(session.editMenuSelection == nil)
  }

  @Test("the edit menu offers Cut and Copy with a selection, and Select with a caret, as a text view does")
  func editMenu() async throws {
    let view = view(##"<text id="t" x="10" y="50">ab cd</text>"##)
    #expect(await view.beginTextEditing(of: try element("t", in: view), selecting: 4..<4))
    let cut = #selector(UIResponderStandardEditActions.cut(_:))
    let copy = #selector(UIResponderStandardEditActions.copy(_:))
    let select = #selector(UIResponderStandardEditActions.select(_:))
    let selectAll = #selector(UIResponderStandardEditActions.selectAll(_:))
    #expect(!view.canPerformAction(cut, withSender: nil))
    #expect(!view.canPerformAction(copy, withSender: nil))
    #expect(view.canPerformAction(select, withSender: nil))
    #expect(view.canPerformAction(selectAll, withSender: nil))
    // Select selects the word at the caret.
    view.select(nil)
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 3..<5)
    #expect(view.canPerformAction(cut, withSender: nil))
    #expect(view.canPerformAction(copy, withSender: nil))
    #expect(!view.canPerformAction(select, withSender: nil))
    // Select All is for a caret, and not for a selection, as in a text view.
    #expect(!view.canPerformAction(selectAll, withSender: nil))
    view.selectAll(nil)
    #expect(!view.canPerformAction(selectAll, withSender: nil))
    // A caret after a word, before a space, selects that word.
    view.selectedTextRange = TextEditingRange(2..<2)
    view.select(nil)
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 0..<2)
  }

  @Test("the edit menu offers Replace… with the words that can replace a selected word, as a text view does")
  func replaceMenu() async throws {
    let view = view(##"<text id="t" x="10" y="50">Red helo, 雨</text>"##)
    // The words are the ones of the English keyboard.
    view.spellingLanguages = { ["en-US"] }
    #expect(await view.beginTextEditing(of: try element("t", in: view), selecting: 4..<8))
    // UIKit suggests a Replace… command in the menu of Replace, whose action isn't API.
    let suggested: [UIMenuElement] = [
      UIMenu(options: .displayInline, children: [UICommand(title: "Copy", action: #selector(UIResponderStandardEditActions.copy(_:)))]),
      UIMenu(identifier: .replace, options: .displayInline, children: [UICommand(title: "Replace…", action: #selector(UIResponderStandardEditActions.select(_:)))]),
    ]
    func replaceMenu(for range: Range<Int>) -> UIMenu? {
      let menu = view.editMenu(for: TextEditingRange(range), suggestedActions: suggested)
      let replace = menu?.children.compactMap { $0 as? UIMenu }.first { $0.identifier == .replace }
      return replace?.children.first as? UIMenu
    }

    let replace = try #require(replaceMenu(for: 4..<8))
    #expect(replace.title == "Replace…")
    let words = replace.children.map(\.title)
    #expect(words.contains("help"))
    #expect(words.count <= 3)
    // The menu offers no replacement for characters that aren't a word, or for a word that no word can replace.
    #expect(replaceMenu(for: 4..<6) == nil)
    #expect(replaceMenu(for: 0..<8) == nil)
    #expect(replaceMenu(for: 10..<11) == nil)

    // Choosing a word replaces the selected word, and puts the caret after it.
    let help = try #require(replace.children.first { $0.title == "help" } as? UIAction)
    help.performWithSender(nil, target: nil)
    #expect(view.text(in: TextEditingRange(0..<11)) == "Red help, 雨")
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 8..<8)
    // A word that the menu offered before the text changed doesn't replace other characters.
    help.performWithSender(nil, target: nil)
    #expect(view.text(in: TextEditingRange(0..<11)) == "Red help, 雨")
  }

  @Test("the caret and the selection of characters of a font with a large leading don't go down by the leading")
  func leading() async throws {
    // Japanese characters are in Hiragino, whose leading is half of its size, in place of Helvetica.
    let view = view(##"<text id="t" x="10" y="100"></text>"##)
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    view.insertText("こんにちは")
    let caret = view.caretRect(for: view.endOfDocument)
    #expect(caret.height < 1.2 * 40)
    let outlines = try #require(await text.path()).boundingBoxOfPath
    #expect(abs(caret.maxY - outlines.maxY) < 0.2 * 40)
    let all = try #require(view.textRange(from: view.beginningOfDocument, to: view.endOfDocument))
    let rects = view.selectionRects(for: all)
    #expect(rects.count == 1)
    #expect(abs(rects[0].rect.height - caret.height) < 1)
    // The cells of the characters, which the bounding box of the text has, still go down by the leading.
    let layout = try #require(await text.textLayout())
    #expect(layout.characters[0].extent.height > 1.3 * 40)
    let line = try #require(layout.caretPath(at: 5)).boundingBoxOfPath
    #expect(abs(line.height - caret.height) < 1)
  }

  @Test("the typed text renders as the same text written in the document")
  func rendering() async throws {
    let typed = view(##"<text id="t" x="10" y="50"></text>"##)
    #expect(await typed.beginTextEditing(of: try element("t", in: typed)))
    for character in "Hi  there\nyou" {
      typed.insertText(String(character))
    }
    typed.endTextEditing()
    let written = view(
      ##"<text x="10" y="50" xml:space="preserve"><tspan x="10" dy="0">Hi  there</tspan><tspan x="10" dy="1.2em">you</tspan></text>"##
    )
    let expected = try #require(try await written.takeSnapshot(scale: 1).cgImage)
    let found = try #require(try await typed.takeSnapshot(scale: 1).cgImage)
    #expect(try pixels(of: found) == pixels(of: expected))
  }
}
#endif
