#if canImport(UIKit)
import CoreGraphics
import Foundation
import Testing
import UIKit

@testable import SVGUIView

/// Tests that a person types into a text on a path, whose caret and selection follow the path.
@MainActor
@Suite("Editing text on a path", .serialized, .endsAfterPatience)
struct TextOnPathEditingTests {
  private let window = TestWindow(width: 400, height: 300)

  /// A view of a line, a circle around the center, and a text on a path.
  private func view(_ text: String) -> SVGUIView {
    let view = SVGUIView(
      frame: CGRect(x: 0, y: 0, width: 400, height: 300),
      data: Data(
        (##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 300" font-family="Helvetica" font-size="20">"##
          + ##"<path id="line" d="M50 150 H350" fill="none"/><path id="short" d="M50 150 H100" fill="none"/>"##
          + ##"<circle id="circle" cx="200" cy="150" r="80" fill="none"/>"## + text + "</svg>").utf8))
    view.configuration = SVGUIViewConfiguration(timeoutDuration: patience, animation: .none)
    window.addSubview(view)
    return view
  }

  private func text(in view: SVGUIView) throws -> SVGDocument.Element {
    try #require(view.document.element(id: "t"))
  }

  private func session(of view: SVGUIView, selecting range: Range<Int>? = nil) async throws -> TextEditingSession {
    let text = try text(in: view)
    return try #require(await view.beginTextEditing(of: text, selecting: range) ? view.textEditing : nil)
  }

  /// The point of the view where a caret stands on the path, which is the middle of the line across it.
  private func center(_ offset: Int, in session: TextEditingSession) -> CGPoint {
    let caret = session.view?.caret(at: offset, in: session).rect ?? .null
    return CGPoint(x: caret.midX, y: caret.midY)
  }

  @Test("the text is read from the textPath and written into it, with its attributes and its runs")
  func readingAndWriting() async throws {
    let view = view(
      ##"<text id="t"><textPath href="#line" startOffset="10">ab<tspan fill="red">cd</tspan></textPath></text>"##)
    let text = try text(in: view)
    #expect(
      text.styledText == SVGStyledText(runs: [.init("ab"), .init("cd", attributes: ["fill": "red"])]))
    _ = try await session(of: view)
    view.insertText("e")
    let textPath = try #require(text.children.first)
    #expect(text.children.count == 1)
    #expect(textPath.attribute("startOffset") == "10")
    #expect(textPath.children.map(\.textContent) == ["cde"])
    #expect(text.attribute("xml:space") == "preserve")
    // An app that puts the text back writes it into the path too.
    text.setStyledText(SVGStyledText("x"), selecting: 0..<1)
    #expect(text.children.first == textPath)
    #expect(textPath.textContent == "x")
    #expect(view.editedText == "x")
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 0..<1)
  }

  @Test("the white space that the rendering collapses isn't in the text, and the characters stay where they are")
  func whiteSpace() async throws {
    let view = view(
      """
      <text id="t">
        <textPath href="#line">
          ab  c
          <tspan fill="red"> d</tspan>
        </textPath>
      </text>
      """)
    let text = try text(in: view)
    let before = try #require(await text.textLayout())
    #expect(text.styledText?.string == "ab c d")
    _ = try await session(of: view)
    #expect(view.editedText == "ab c d")
    #expect(text.textContent == "ab c d")
    let after = try #require(await text.textLayout())
    #expect(after.text == before.text)
    #expect(after.characters == before.characters)
  }

  @Test("kept spaces are all in the text, with a space for a line break")
  func keptSpaces() throws {
    let view = view("<text id=\"t\" xml:space=\"preserve\"><textPath href=\"#line\"> a\n b </textPath></text>")
    #expect(try text(in: view).styledText?.string == " a  b ")
  }

  @Test("text on a path is one line: Return types nothing, and the line breaks of other text become spaces")
  func lineBreaks() async throws {
    let view = view(##"<text id="t"><textPath href="#line">ab</textPath></text>"##)
    let text = try text(in: view)
    _ = try await session(of: view, selecting: 1..<1)
    view.insertText("\n")
    #expect(view.editedText == "ab")
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 1..<1)
    view.insertText("c\nd")
    #expect(view.editedText == "ac db")
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 4..<4)
    view.replace(TextEditingRange(0..<5), withText: "e\r\nf")
    #expect(view.editedText == "e f")
    text.setStyledText(SVGStyledText("g\nh"))
    #expect(view.editedText == "g h")
    #expect(text.children.first?.textContent == "g h")
    // Return commits the characters that the keyboard composes, and types nothing.
    view.selectedTextRange = TextEditingRange(3..<3)
    view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
    view.insertText("\n")
    #expect(view.markedTextRange == nil)
    #expect(view.editedText == "g hか")
  }

  @Test("the editing doesn't begin on a textPath without a path or beside other text, and changes nothing")
  func notEditable() async throws {
    for content in [
      ##"<textPath href="#none">ab</textPath>"##, "<textPath>ab</textPath>",
      ##"a<textPath href="#line">b</textPath>"##,
      ##"<textPath href="#line">a</textPath><textPath href="#circle">b</textPath>"##,
      ##"<textPath href="#line">a<tspan dy="2">b</tspan></textPath>"##,
    ] {
      let view = view(#"<text id="t">\#(content)</text>"#)
      let text = try text(in: view)
      let began = await view.beginTextEditing(of: text)
      #expect(!began, "\(content)")
      #expect(text.attribute("xml:space") == nil, "\(content)")
    }
  }

  @Test("the caret and the selection turn with the path at each character")
  func geometry() async throws {
    let view = view(##"<text id="t"><textPath href="#circle">abcdefghijklmnop</textPath></text>"##)
    let session = try await session(of: view, selecting: 0..<0)
    let layout = try #require(await text(in: view).textLayout())
    for offset in 0..<16 {
      #expect(abs(view.angle(at: offset, in: session) - layout.characters[offset].angle) < 1e-6)
      // The caret is as tall as the line, across the path, and starts within the circle around the path.
      let corners = view.caret(at: offset, in: session).corners
      #expect(corners.allSatisfy { (70...105).contains(hypot($0.x - 200, $0.y - 150)) })
    }
    // The circle starts at its right, where the text goes down, and turns clockwise.
    #expect(abs(view.angle(at: 0, in: session) - .pi / 2) < 0.1)
    let rects = view.selectionRects(for: TextEditingRange(2..<6))
    #expect(rects.count == 4)
    #expect(rects.map(\.containsStart) == [true, false, false, false])
    #expect(rects.map(\.containsEnd) == [false, false, false, true])
    for (rect, character) in zip(rects, layout.characters[2..<6]) {
      #expect(abs(atan2(rect.transform.b, rect.transform.a) - character.angle) < 1e-6)
    }
    // A point finds the caret that it's on.
    for offset in 0...16 {
      let found = view.closestPosition(to: center(offset, in: session)) as? TextEditingPosition
      #expect(found?.offset == offset)
    }
  }

  @Test(
    "all the characters around the start offset on a closed path are rendered, and carets stand at them",
    arguments: [
      // How many of the characters are before the start offset, where the circle goes up to its right.
      ("", 0), (##"text-anchor="middle""##, 2), (##"text-anchor="end""##, 4),
      (##"direction="rtl""##, 4), (##"direction="rtl" text-anchor="end""##, 0),
      (##"text-anchor="middle" writing-mode="vertical-rl""##, 2),
    ])
  func anchorsOnClosedPath(attributes: String, before: Int) async throws {
    let view = view(##"<text id="t" \##(attributes)><textPath href="#circle">nnnn</textPath></text>"##)
    let session = try await session(of: view)
    let layout = try #require(await text(in: view).textLayout())
    #expect(layout.characters.map(\.isRendered) == [true, true, true, true])
    #expect(layout.characters.filter { ($0.start.y + $0.end.y) / 2 < 150 }.count == before)
    for offset in 0...4 {
      let found = view.closestPosition(to: center(offset, in: session)) as? TextEditingPosition
      #expect(found?.offset == offset)
    }
  }

  @Test(
    "text that's longer than a closed path goes around it once, around its start offset",
    arguments: [("start", 0.0...1.0), ("middle", -0.5...0.5), ("end", -1.0...0.0)])
  func longTextOnClosedPath(anchor: String, turn: ClosedRange<Double>) async throws {
    let count = 60
    let view = view(
      ##"<text id="t" text-anchor="\##(anchor)"><textPath href="#circle" startOffset="25%">"##
        + String(repeating: "n", count: count) + "</textPath></text>")
    let characters = try #require(await text(in: view).textLayout()).characters
    let length = 2 * Double.pi * 80
    let advance = 20 * 0.556
    // Where the middle of each character is from the start offset.
    let first = anchor == "start" ? 0 : -Double(count) * advance * (anchor == "middle" ? 0.5 : 1)
    for (index, character) in characters.enumerated() {
      let middle = (first + (Double(index) + 0.5) * advance) / length
      // The edges of the turn are left out, where rounding decides.
      guard abs(middle - turn.lowerBound) > 0.002, abs(middle - turn.upperBound) > 0.002 else { continue }
      #expect(character.isRendered == turn.contains(middle), "\(index)")
    }
  }

  @Test("the selection of characters where the path is straight is one rectangle, also on a turned text")
  func straightPath() async throws {
    let view = view(
      ##"<text id="t" transform="rotate(30 50 150)"><textPath href="#line">abcd</textPath></text>"##)
    let session = try await session(of: view)
    let rect = try #require(view.selectionRects(for: TextEditingRange(0..<4)).first)
    #expect(view.selectionRects(for: TextEditingRange(0..<4)).count == 1)
    #expect(abs(atan2(rect.transform.b, rect.transform.a) - .pi / 6) < 1e-6)
    #expect(abs(session.caretAngle - .pi / 6) < 1e-6)
  }

  @Test("the text on the right side of the path goes the other way, with its caret upside down")
  func rightSide() async throws {
    let view = view(##"<text id="t"><textPath href="#line" side="right">abc</textPath></text>"##)
    let session = try await session(of: view, selecting: 0..<0)
    #expect(abs(abs(session.caretAngle) - .pi) < 1e-6)
    #expect(abs(center(0, in: session).x - 350) < 1)
    #expect(center(3, in: session).x < center(0, in: session).x)
  }

  @Test("the view that draws the caret turns its bar where the caret moves along the path")
  func cursorView() async throws {
    let view = view(##"<text id="t"><textPath href="#circle">abcdefghijkl</textPath></text>"##)
    let session = try await session(of: view, selecting: 0..<0)
    let cursor = TextCursorView(frame: CGRect(x: 0, y: 0, width: 2, height: 20))
    view.addSubview(cursor)
    for offset in [0, 6, 12] {
      view.selectedTextRange = TextEditingRange(offset..<offset)
      cursor.layoutIfNeeded()
      let transform = cursor.layer.sublayerTransform
      #expect(abs(atan2(transform.m12, transform.m11) - view.angle(at: offset, in: session)) < 1e-6)
    }
  }

  @Test("the characters past the end of the path stay in the text, and the caret stands after the last one on it")
  func overflow() async throws {
    let view = view(##"<text id="t"><textPath href="#short">abcdefghijkl</textPath></text>"##)
    let session = try await session(of: view)
    #expect(view.editedText == "abcdefghijkl")
    let characters = try #require(session.layout?.characters)
    let rendered = characters.prefix { $0 != nil }.count
    #expect((1..<12).contains(rendered))
    let end = try #require(characters[rendered - 1]?.end)
    #expect(abs(center(12, in: session).x - end.x) < 1e-6)
    #expect(center(12, in: session) == center(rendered, in: session))
    view.insertText("m")
    #expect(try text(in: view).children.first?.textContent == "abcdefghijklm")
  }

  @Test("the caret before characters that are before the start of the path stands at the first one on it")
  func charactersBeforeStart() async throws {
    let view = view(##"<text id="t"><textPath href="#line" startOffset="-30">abcdefgh</textPath></text>"##)
    let session = try await session(of: view, selecting: 0..<0)
    let characters = try #require(session.layout?.characters)
    #expect(characters[0] == nil)
    let first = try #require(characters.lazy.compactMap(\.self).first)
    #expect(abs(center(0, in: session).x - first.start.x) < 1e-6)
  }

  @Test(
    "the caret of an empty text stands where a character that is typed goes",
    arguments: [
      ("", 50.0), (##"startOffset="25%""##, 125), (##"startOffset="50%" text-anchor="middle""##, 200),
      (##"startOffset="100%" text-anchor="end""##, 350), (##"side="right""##, 350),
      // Off the path, the caret stands at its start.
      (##"startOffset="200%""##, 50),
    ])
  func emptyText(attributes: String, x: Double) async throws {
    let view = view(##"<text id="t"><textPath href="#line" \##(attributes)></textPath></text>"##)
    let session = try await session(of: view)
    #expect(abs(center(0, in: session).x - x) < 0.5)
    // The document doesn't have the character that found the place.
    #expect(try text(in: view).textContent.isEmpty)
    #expect(view.selectionRects(for: TextEditingRange(0..<0)).isEmpty)
    // The place follows the path that the app changes.
    view.insertText("a")
    view.deleteBackward()
    #expect(view.editedText == "")
    #expect(abs(center(0, in: session).x - x) < 0.5)
  }

  @Test("a tap in the middle of the circle that the text goes around ends the editing, and one on the text doesn't")
  func ending() async throws {
    let view = view(
      ##"<text id="t"><textPath href="#circle">abcdefghijklmnopqrstuvwxyzabcdefghijklmn</textPath></text>"##)
    let session = try await session(of: view, selecting: 0..<0)
    #expect(session.interactionShouldBegin(session.interaction, at: center(20, in: session)))
    #expect(view.editedTextElement != nil)
    #expect(!session.interactionShouldBegin(session.interaction, at: CGPoint(x: 200, y: 150)))
    #expect(view.editedTextElement == nil)
  }

  @Test("a tap in the gap between characters that the path turns apart goes on editing")
  func tapBetweenCharacters() async throws {
    let view = view(
      ##"<path id="corner" d="M150 250 V150 H300" fill="none"/>"##
        + ##"<text id="t" font-size="40"><textPath href="#corner">HHHHHH</textPath></text>"##)
    let session = try await session(of: view, selecting: 0..<0)
    let characters = try #require(session.layout?.characters).compactMap(\.self)
    let turn = try #require(characters.indices.dropFirst().first { characters[$0].ascent != characters[$0 - 1].ascent })
    let (before, after) = (characters[turn - 1].textCorners[2], characters[turn].textCorners[3])
    let gap = CGPoint(x: (before.x + after.x) / 2, y: (before.y + after.y) / 2)
    let corner = characters[turn].start
    let point = CGPoint(x: corner.x + 0.8 * (gap.x - corner.x), y: corner.y + 0.8 * (gap.y - corner.y))
    #expect(
      !view.selectionRects(for: TextEditingRange(0..<6)).contains {
        TurnedRect(rect: $0.rect, transform: $0.transform).contains(point)
      })
    #expect(!view.isOutsideEditedText(point, of: session))
  }

  @Test("the view drags the handles of a text on a path, also where the text isn't turned")
  func handles() async throws {
    let view = view(##"<text id="t"><textPath href="#circle">abcdefghijkl</textPath></text>"##)
    let session = try await session(of: view, selecting: 2..<5)
    #expect(session.angle == 0)
    #expect(session.handleDragged(from: center(2, in: session)) == .start)
    #expect(session.handleDragged(from: center(5, in: session)) == .end)
    #expect(view.moveSelection(from: 2, to: center(9, in: session)) == .end)
    #expect(session.selection == 2..<9)
  }

  @Test("the underline of marked text follows the path")
  func markedText() async throws {
    let view = view(##"<text id="t"><textPath href="#circle">ab</textPath></text>"##)
    let session = try await session(of: view)
    view.setMarkedText("かんじ", selectedRange: NSRange(location: 3, length: 0))
    let bounds = try #require(session.markLayer.path?.boundingBoxOfPath)
    let cells = view.selectionRects(for: TextEditingRange(2..<5)).reduce(CGRect.null) { bounds, rect in
      TurnedRect(rect: rect.rect, transform: rect.transform).corners.reduce(bounds) {
        $0.union(CGRect(origin: $1, size: .zero))
      }
    }
    #expect(cells.insetBy(dx: -0.1, dy: -0.1).contains(bounds))
    #expect(session.markLayer.path?.contains(CGPoint(x: 200, y: 150)) == false)
    view.unmarkText()
    #expect(session.markLayer.path == nil)
    #expect(try text(in: view).children.first?.textContent == "abかんじ")
  }

  @Test("text on a path doesn't wrap in a width")
  func inlineSize() async throws {
    let view = view(
      ##"<text id="t" style="inline-size: 50px"><textPath href="#line">ab cd ef gh</textPath></text>"##)
    let text = try text(in: view)
    #expect(text.inlineSize == nil)
    text.inlineSize = 40
    #expect(text.children.map(\.localName) == ["textPath"])
    #expect(text.attribute("style")?.contains("50px") == true)
    _ = try await session(of: view)
    view.insertText(" ij")
    #expect(text.children.first?.textContent == "ab cd ef gh ij")
  }

  @Test("the editing goes on where an app takes the text off its path or puts it on one")
  func changingPath() async throws {
    let view = view(##"<text id="t" x="20" y="40"><textPath href="#circle">ab</textPath></text>"##)
    let text = try text(in: view)
    let session = try await session(of: view, selecting: 0..<0)
    #expect(session.isOnPath)
    text.textContent = "ab"
    text.setStyledText(SVGStyledText("ab"))
    #expect(!session.isOnPath)
    #expect(session.caretAngle == 0)
    #expect(abs(center(0, in: session).x - 20) < 1)
    view.insertText("c\n")
    #expect(view.editedText == "c\nab")
  }
}
#endif
