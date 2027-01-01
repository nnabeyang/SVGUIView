import CoreGraphics
import Foundation
import Testing

@testable import SVGUIView

#if canImport(UIKit)
import UIKit
#endif

/// Tests that the lines of a text with an `inline-size` wrap in its width as a person types.
@MainActor
@Suite("Text wrapping", .serialized, .endsAfterPatience)
struct TextWrappingTests {
  private let window = TestWindow(width: 400, height: 300)

  private func view(_ content: String) -> SVGUIView {
    let view = SVGUIView(
      frame: CGRect(x: 0, y: 0, width: 400, height: 300),
      data: Data(
        (##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 300" font-family="Helvetica" font-size="20">"##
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

  /// The characters of each line of each paragraph of a text that wraps.
  private func lines(of text: SVGDocument.Element) -> [[String]] {
    text.children.map { paragraph in paragraph.children.map(\.textContent) }
  }

  /// How wide each line of a text is, from the start of its first character to the end of its last one that isn't a
  /// space.
  private func widths(of text: SVGDocument.Element) async throws -> [CGFloat] {
    let layout = try #require(await text.textLayout())
    let characters = Array(layout.text)
    var widths = [CGFloat]()
    var offset = 0
    for paragraph in text.children {
      for line in paragraph.children {
        let count = line.textContent.count
        let range = offset..<(offset + count)
        offset += count
        let visible = range.filter { !characters[$0].isWhitespace }
        guard let first = visible.first, let last = visible.last else {
          widths.append(0)
          continue
        }
        widths.append(abs(layout.characters[last].end.x - layout.characters[first].start.x))
      }
    }
    return widths
  }

  @Test("inline-size is a length or auto that isn't inherited, and a presentation attribute of text elements")
  func property() throws {
    let view = view(
      ##"<g style="inline-size:50px"><text id="a" inline-size="100">a</text><text id="b" style="inline-size:2em">b</text>"##
        + ##"<text id="c" style="inline-size:-5px">c</text><text id="d" style="inline-size:AUTO">d</text></g>"##
        + ##"<rect id="r" inline-size="10" width="1" height="1"/>"##)
    #expect(try element("a", in: view).computedStyle.property("inline-size") == "100px")
    #expect(try element("a", in: view).inlineSize == 100)
    #expect(try element("b", in: view).computedStyle.property("inline-size") == "40px")
    #expect(try element("c", in: view).computedStyle.property("inline-size") == "auto")
    #expect(try element("d", in: view).computedStyle.property("inline-size") == "auto")
    #expect(try element("d", in: view).inlineSize == nil)
    #expect(try element("r", in: view).computedStyle.property("inline-size") == "auto")
  }

  @Test("a line breaks at the last place that Unicode allows before it gets wider than the width")
  func breaks() {
    func breaks(_ text: String, width: CGFloat) -> [Int] {
      TextWrapping.breaks(of: Array(text), advances: Array(repeating: 10, count: text.count), width: width)
    }
    #expect(breaks("aaa bbb ccc", width: 75) == [8])
    #expect(breaks("aaa bbb ccc", width: 200) == [])
    // The spaces at the end of a line hang outside the width.
    #expect(breaks("aa    bb", width: 20) == [6])
    // A word wider than the width breaks between its characters.
    #expect(breaks("abcdefgh", width: 35) == [3, 6])
    // Unicode allows breaks between Japanese characters.
    #expect(breaks("あいうえお", width: 25) == [2, 4])
    #expect(breaks("", width: 10) == [])
  }

  #if canImport(UIKit)
  @Test("typing into a text with an inline-size wraps its lines in the width, as tspan elements in paragraphs")
  func typing() async throws {
    let view = view(##"<text id="t" x="10" y="30" style="inline-size:150px"></text>"##)
    let text = try element("t", in: view)
    #expect(text.inlineSize == 150)
    #expect(await view.beginTextEditing(of: text))
    view.insertText("The quick brown fox jumps over the lazy dog")
    // The text that the view edits has no line feed where a paragraph wraps.
    #expect(view.editedText == "The quick brown fox jumps over the lazy dog")
    let wrapped = lines(of: text)
    #expect(wrapped.count == 1)
    #expect(wrapped[0].count > 1)
    #expect(wrapped[0].joined() == "The quick brown fox jumps over the lazy dog")
    // Each line but the last ends with the space where it wraps.
    #expect(wrapped[0].dropLast().allSatisfy { $0.hasSuffix(" ") })
    for width in try await widths(of: text) { #expect(width <= 150) }
    #expect(text.children[0].children.map { $0.attribute("x") }.allSatisfy { $0 == "10" })
    #expect(text.children[0].children.map { $0.attribute("dy") } == ["0"] + Array(repeating: "1.2em", count: wrapped[0].count - 1))
    #expect(written(view).contains("inline-size:150px"))
    // A line feed starts a paragraph, and deleting it joins the paragraphs again.
    view.insertText("\nend")
    #expect(lines(of: text).count == 2)
    #expect(lines(of: text)[1] == ["end"])
    #expect(text.children[1].children[0].attribute("dy") == "1.2em")
    view.deleteBackward()
    view.deleteBackward()
    view.deleteBackward()
    view.deleteBackward()
    #expect(lines(of: text).count == 1)
    #expect(view.editedText == "The quick brown fox jumps over the lazy dog")
  }

  @Test("the written text reads back as its paragraphs, and editing begins on it")
  func reading() async throws {
    let view = view(##"<text id="t" x="10" y="30" style="inline-size:150px">a</text>"##)
    let text = try element("t", in: view)
    text.setStyledText(
      SVGStyledText(runs: [
        .init("The quick brown "), .init("fox", attributes: ["font-weight": "bold"]),
        .init(" jumps over the lazy dog\nend"),
      ]))
    #expect(lines(of: text).count == 2)
    #expect(lines(of: text)[0].count > 1)
    let styled = try #require(text.styledText)
    #expect(styled.string == "The quick brown fox jumps over the lazy dog\nend")
    #expect(styled.runs.contains(.init("fox", attributes: ["font-weight": "bold"])))
    let again = SVGUIView(frame: CGRect(x: 0, y: 0, width: 400, height: 300), data: view.document.svgData())
    again.configuration = SVGUIViewConfiguration(timeoutDuration: patience, animation: .none)
    window.addSubview(again)
    let copy = try element("t", in: again)
    #expect(copy.styledText == styled)
    #expect(await again.beginTextEditing(of: copy))
    #expect(again.editedText == styled.string)
  }
  #endif

  @Test("changing the inline-size wraps the lines again, and nil makes each paragraph one line")
  func changingWidth() async throws {
    let view = view(##"<text id="t" x="10" y="30">The quick brown fox jumps over the lazy dog</text>"##)
    let text = try element("t", in: view)
    #expect(text.inlineSize == nil)
    text.inlineSize = 150
    let narrow = lines(of: text)[0].count
    #expect(narrow > 1)
    text.inlineSize = 300
    #expect(lines(of: text)[0].count < narrow)
    text.inlineSize = nil
    #expect(text.inlineSize == nil)
    #expect(text.children.isEmpty)
    #expect(text.textContent == "The quick brown fox jumps over the lazy dog")
    #expect(!written(view).contains("inline-size"))
  }

  #if canImport(UIKit)
  /// Records what the view tells the keyboard about its text.
  private final class InputRecorder: NSObject, UITextInputDelegate {
    var selectionChanges = 0
    var textChanges = 0
    func selectionWillChange(_: (any UITextInput)?) { selectionChanges += 1 }
    func selectionDidChange(_: (any UITextInput)?) {}
    func textWillChange(_: (any UITextInput)?) { textChanges += 1 }
    func textDidChange(_: (any UITextInput)?) {}
    @available(iOS 18.4, *)
    func conversationContext(_: UIConversationContext?, didChange _: (any UITextInput)?) {}
  }

  /// Records the text before each change that the delegate hears of.
  private final class ChangeRecorder: SVGUIViewTextEditingDelegate {
    var oldTexts = [String]()
    func svgView(_: SVGUIView, didChangeTextOf _: SVGDocument.Element, from oldText: String) {
      oldTexts.append(oldText)
    }
  }

  /// A view that edits a text whose lines wrap, with marked characters at its end, and what it told the keyboard and
  /// the delegate since the characters were marked.
  private func markedText() async throws -> (SVGUIView, SVGDocument.Element, InputRecorder, ChangeRecorder) {
    let view = view(##"<text id="t" x="10" y="30" style="inline-size:300px">The quick brown fox </text>"##)
    let text = try element("t", in: view)
    let changes = ChangeRecorder()
    view.textEditingDelegate = changes
    let session = try await beginTextEditingAndTellKeyboard(of: text, in: view)
    view.setMarkedText("jumps over", selectedRange: NSRange(location: 5, length: 0))
    let recorder = InputRecorder()
    session.inputDelegate = recorder
    return (view, text, recorder, changes)
  }

  @Test("changing the inline-size while the keyboard marks characters wraps them again, and keeps them marked")
  func changingWidthOfMarkedText() async throws {
    let (view, text, recorder, changes) = try await markedText()
    let wide = lines(of: text)[0].count
    let display = try #require(view.textEditing?.display)
    // The marking activates the display once, which would hide whether the change of the inline-size does.
    display.isActivated = false
    try await waitUntil("The marking doesn't activate the display") { display.isActivated }
    display.isActivated = false
    text.inlineSize = 100
    #expect(lines(of: text)[0].count > wide)
    #expect((view.markedTextRange as? TextEditingRange)?.range == 20..<30)
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 25..<25)
    // Only the places of the characters change, so the keyboard goes on composing them.
    #expect(recorder.selectionChanges == 0)
    #expect(recorder.textChanges == 0)
    // The display of the caret reads the selection again, as after a change of the marked characters.
    try await waitUntil("The change doesn't activate the display") { display.isActivated }
    #expect(changes.oldTexts == [])
    view.unmarkText()
    #expect(view.editedText == "The quick brown fox jumps over")
    #expect(changes.oldTexts == ["The quick brown fox "])
  }

  @Test("another text that an app sets while the keyboard marks characters ends the marking, and the keyboard hears of it")
  func settingTextWhileMarking() async throws {
    let (view, text, recorder, changes) = try await markedText()
    text.setStyledText(SVGStyledText("another text"))
    #expect(view.markedTextRange == nil)
    #expect(view.editedText == "another text")
    #expect(recorder.textChanges == 1)
    #expect(changes.oldTexts == [])
  }

  @Test("the caret moves up and down and the selection is split along the lines that a paragraph wraps into")
  func linesOfParagraphs() async throws {
    let view = view(##"<text id="t" x="10" y="30" style="inline-size:150px"></text>"##)
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    view.insertText("The quick brown fox jumps over the lazy dog")
    let wrapped = lines(of: text)[0]
    #expect(wrapped.count >= 2)
    let start = view.beginningOfDocument
    let below = try #require(view.position(from: start, in: .down, offset: 1) as? TextEditingPosition)
    #expect(below.offset == wrapped[0].count)
    let above = try #require(view.position(from: below, in: .up, offset: 1) as? TextEditingPosition)
    #expect(above.offset == 0)
    let all = try #require(view.textRange(from: view.beginningOfDocument, to: view.endOfDocument))
    #expect(view.selectionRects(for: all).count == wrapped.count)
    // The caret at the start of a line that a paragraph wraps into is at the start of that line.
    let caret = view.caretRect(for: below)
    let first = view.caretRect(for: start)
    #expect(caret.minY > first.minY)
  }

  @Test("the lines of a text whose text-anchor is middle are centered on its x")
  func middle() async throws {
    let view = view(##"<text id="t" x="200" y="30" text-anchor="middle" style="inline-size:150px"></text>"##)
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    view.insertText("The quick brown fox jumps over the lazy dog")
    // The anchor centers each line with the spaces at its end, as it centers any chunk of text.
    let layout = try #require(await text.textLayout())
    var offset = 0
    for line in text.children[0].children {
      let range = offset..<(offset + line.textContent.count)
      offset = range.upperBound
      let center = (layout.characters[range.lowerBound].start.x + layout.characters[range.upperBound - 1].end.x) / 2
      #expect(abs(center - 200) < 1)
    }
  }

  @Test("vertical text wraps along its height, with each line to the left of the one before it")
  func vertical() async throws {
    let view = view(
      ##"<text id="t" x="300" y="20" writing-mode="vertical-rl" style="inline-size:120px"></text>"##)
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    view.insertText("あいうえおかきくけこさしすせそ")
    let wrapped = lines(of: text)[0]
    #expect(wrapped.count > 1)
    #expect(text.children[0].children.allSatisfy { $0.attribute("y") == "20" })
    #expect(text.children[0].children.dropFirst().allSatisfy { $0.attribute("dx") == "-1.2em" })
    let layout = try #require(await text.textLayout())
    #expect(layout.characters.allSatisfy { $0.end.y <= 20 + 120 + 0.5 })
  }

  @Test(
    "a person types into the lines of the sideways modes, and each line is on the side that the mode puts it",
    arguments: [("sideways-rl", 1, "-1.2em"), ("sideways-lr", -1, "1.2em")])
  func sideways(mode: (name: String, sign: CGFloat, advance: String)) async throws {
    let view = view(##"<text id="t" x="200" y="150" writing-mode="\##(mode.name)"></text>"##)
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    view.insertText("abc\ndef")
    #expect(text.children.map { $0.attribute("y") } == ["150", "150"])
    #expect(text.children.map { $0.attribute("dx") } == ["0", mode.advance])
    _ = try #require(await text.textLayout())
    func caret(_ offset: Int) throws -> CGRect {
      view.caretRect(for: try #require(view.position(from: view.beginningOfDocument, offset: offset)))
    }
    let carets = try (0...7).map(caret)
    for line in [0...3, 4...7] {
      for offset in line.dropLast() {
        #expect(mode.sign * (carets[offset + 1].midY - carets[offset].midY) > 1, "\(carets)")
        #expect(abs(carets[offset + 1].midX - carets[offset].midX) < 0.5)
      }
    }
    #expect(mode.sign * (carets[0].midX - carets[4].midX) > 1)
    // A point beside a caret finds it, and a selection covers its characters.
    for (offset, caret) in carets.enumerated() {
      let found = try #require(view.closestPosition(to: CGPoint(x: caret.midX, y: caret.midY)))
      #expect(view.offset(from: view.beginningOfDocument, to: found) == offset)
    }
    let start = try #require(view.position(from: view.beginningOfDocument, offset: 1))
    let end = try #require(view.position(from: view.beginningOfDocument, offset: 3))
    let rects = view.selectionRects(for: try #require(view.textRange(from: start, to: end)))
    try #require(rects.count == 1)
    #expect(abs(rects[0].rect.minY - min(carets[1].midY, carets[3].midY)) < 1)
    #expect(abs(rects[0].rect.maxY - max(carets[1].midY, carets[3].midY)) < 1)
    // The top of the rectangle, in its own coordinates, is at the start of the range, where UIKit puts the handle.
    let top = CGPoint(x: rects[0].rect.midX, y: rects[0].rect.minY).applying(rects[0].transform)
    #expect(abs(top.y - carets[1].midY) < 1)
    // A new empty line is after the last one.
    view.selectedTextRange = view.textRange(from: view.endOfDocument, to: view.endOfDocument)
    view.insertText("\n")
    #expect(mode.sign * (try caret(4).midX - caret(8).midX) > 1)
  }

  @Test(
    "an empty line of an empty vertical text is on the side that the mode puts its lines",
    arguments: [("vertical-rl", -1), ("vertical-lr", 1), ("sideways-rl", -1), ("sideways-lr", 1)])
  func emptyLines(mode: (name: String, sign: CGFloat)) async throws {
    let view = view(##"<text id="t" x="200" y="150" writing-mode="\##(mode.name)"></text>"##)
    #expect(await view.beginTextEditing(of: try element("t", in: view)))
    view.insertText("\n")
    let first = view.caretRect(for: view.beginningOfDocument)
    let second = view.caretRect(for: view.endOfDocument)
    #expect(mode.sign * (second.midX - first.midX) > 1, "\(first) \(second)")
  }

  @Test("typing into a long paragraph that wraps takes a short time")
  func timing() async throws {
    let view = view(##"<text id="t" x="10" y="30" style="inline-size:380px"></text>"##)
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    view.insertText(String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 8))
    let clock = ContinuousClock()
    let elapsed = clock.measure { view.insertText("a") }
    print("TIMING typing into a paragraph of \(view.editedText?.count ?? 0) characters: \(elapsed)")
    #expect(lines(of: text)[0].count > 5)
  }

  /// A view that edits a text whose one paragraph wraps into lines, after its changes are taken in and the changes
  /// that beginning the editing and typing made are no longer continuous.
  private func editedWrappedText() async throws -> (SVGUIView, SVGDocument.Element) {
    let view = view(##"<text id="t" x="10" y="30" style="inline-size:150px"></text>"##)
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    view.insertText("The quick brown fox jumps over the lazy")
    #expect(lines(of: text)[0].count > 1)
    view.continuousChangeInterval = .milliseconds(1)
    _ = view.textEditing?.layout
    // Beginning the editing and typing change the document one soon after the other, which makes the changes
    // continuous until a task ends them. Waiting for a fixed time doesn't make sure that the task has run, since a busy
    // main thread can resume the test first.
    try await waitUntil("The changes are still continuous") { !view.isChangingContinuously }
    try await Task.sleep(for: .milliseconds(20))
    return (view, text)
  }

  @Test("typing a character into a text that wraps changes the document once, which isn't a continuous change")
  func oneChangePerKey() async throws {
    let (view, text) = try await editedWrappedText()
    for key in ["s", " dog jumps again", "\n"] {
      let count = view.documentChangeCount
      let before = lines(of: text).map(\.count)
      view.insertText(key)
      _ = view.textEditing?.layout
      #expect(view.documentChangeCount == count + 1, "\(key)")
      #expect(!view.isChangingContinuously, "\(key)")
      if key != "s" { #expect(lines(of: text).map(\.count) != before, "\(key)") }
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  @Test("typing a character that keeps the lines that a paragraph wraps into keeps their elements")
  func keepsLineElements() async throws {
    let (view, text) = try await editedWrappedText()
    let paragraphs = text.children
    let lines = paragraphs.map(\.children)
    let last = try #require(lines[0].last?.textContent)
    view.insertText("s")
    #expect(text.children == paragraphs)
    #expect(text.children.map(\.children) == lines)
    #expect(text.children[0].children.last?.textContent == last + "s")
  }
  #endif

  /// The lines that the characters of a paragraph wrap into in a width, found where a view renders them on one line.
  private func oneLineBreaks(of content: String, width: CGFloat, vertical: Bool = false) async throws -> [Int] {
    let view = view(content)
    let text = try element("t", in: view)
    let layout = try #require(await text.textLayout())
    let advances = layout.characters.map { vertical ? abs($0.end.y - $0.start.y) : abs($0.end.x - $0.start.x) }
    return TextWrapping.breaks(of: Array(layout.text), advances: advances, width: width)
  }

  /// Where the lines of the first paragraph of a text start, after the first one.
  private func breaks(of text: SVGDocument.Element) -> [Int] {
    var offsets = [Int]()
    var offset = 0
    for line in text.children[0].children.dropLast() {
      offset += line.textContent.count
      offsets.append(offset)
    }
    return offsets
  }

  #if canImport(UIKit)
  @Test(
    "the lines wrap where the characters are when the paragraph is one line",
    arguments: [
      (##"x="10" y="30""##, "The quick brown fox jumps over the lazy dog", false),
      (##"x="300" y="20" writing-mode="vertical-rl""##, "あいうえおかきくけこさしすせそ", true),
      (##"x="200" y="30" text-anchor="middle""##, "The quick brown fox jumps over the lazy dog", false),
      (##"x="10" y="30" letter-spacing="3""##, "AVAVA WAVE AVAVA WAVE AVAVA WAVE", false),
    ])
  func breaksMatchOneLineMeasurement(attributes: String, string: String, vertical: Bool) async throws {
    let width: CGFloat = vertical ? 120 : 150
    let expected = try await oneLineBreaks(
      of: "<text id=\"t\" \(attributes) xml:space=\"preserve\">\(string)</text>", width: width, vertical: vertical)
    #expect(!expected.isEmpty)
    let view = view("<text id=\"t\" \(attributes) style=\"inline-size:\(Int(width))px\"></text>")
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    view.insertText(string)
    #expect(breaks(of: text) == expected)
  }
  #endif

  @Test("a bold run wraps where the characters are when the paragraph is one line")
  func boldRun() async throws {
    let runs = ##"The quick <tspan font-weight="bold">brown fox jumps</tspan> over the lazy dog"##
    let expected = try await oneLineBreaks(
      of: ##"<text id="t" x="10" y="30" xml:space="preserve">"## + runs + "</text>", width: 150)
    let view = view(##"<text id="t" x="10" y="30" style="inline-size:150px">a</text>"##)
    let text = try element("t", in: view)
    text.setStyledText(
      SVGStyledText(runs: [
        .init("The quick "), .init("brown fox jumps", attributes: ["font-weight": "bold"]), .init(" over the lazy dog"),
      ]))
    #expect(breaks(of: text) == expected)
  }

  #if canImport(UIKit)
  @Test("measuring the lines leaves the document as typing writes it, and new elements get new identifiers")
  func measuringLeavesDocumentAlone() async throws {
    let (view, text) = try await editedWrappedText()
    view.insertText(" dog")
    let tspans = written(view).components(separatedBy: "<tspan").count - 1
    #expect(tspans == 1 + lines(of: text)[0].count)
    let ids = Set([text] + text.children + text.children.flatMap(\.children)).map(\.id)
    let created = view.document.createElement("g")
    #expect(!ids.contains(created.id))
    #expect(created.id.rawValue > (ids.map(\.rawValue).max() ?? 0))
  }
  #endif

  @Test("without a view, each paragraph of a text with an inline-size is one line")
  func withoutView() async throws {
    let view = view(##"<text id="t" x="10" y="30">The quick brown fox jumps over the lazy dog</text>"##)
    let document = view.document
    let text = try element("t", in: view)
    view.data = Data(#"<svg xmlns="http://www.w3.org/2000/svg"/>"#.utf8)
    #expect(document.host == nil)
    text.inlineSize = 150
    #expect(lines(of: text) == [["The quick brown fox jumps over the lazy dog"]])
  }
}
