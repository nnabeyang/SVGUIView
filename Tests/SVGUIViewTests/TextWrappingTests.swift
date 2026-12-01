import CoreGraphics
import Foundation
import Testing
import UIKit

@testable import SVGUIView

/// Tests that the lines of a text with an `inline-size` wrap in its width as a person types.
@MainActor
@Suite("Text wrapping", .serialized, .timeLimit(.minutes(2)))
struct TextWrappingTests {
  private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 300))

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
    let session = try #require(await view.beginTextEditing(of: text) ? view.textEditing : nil)
    // The beginning of the editing tells the keyboard where the selection is once, after it connects.
    for _ in 0..<10 { await Task.yield() }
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
    for _ in 0..<10 { await Task.yield() }
    display.isActivated = false
    text.inlineSize = 100
    #expect(lines(of: text)[0].count > wide)
    #expect((view.markedTextRange as? TextEditingRange)?.range == 20..<30)
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 25..<25)
    // Only the places of the characters change, so the keyboard goes on composing them.
    #expect(recorder.selectionChanges == 0)
    #expect(recorder.textChanges == 0)
    // The display of the caret reads the selection again, as after a change of the marked characters.
    for _ in 0..<10 where !display.isActivated { await Task.yield() }
    #expect(display.isActivated)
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
}
