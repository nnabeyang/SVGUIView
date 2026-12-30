import CoreGraphics
import Foundation
import Testing

@testable import SVGUIView

/// Tests that an app puts a text on a shape, moves it along the shape, and takes it off.
@MainActor
@Suite("Text on a shape", .serialized, .endsAfterPatience)
struct TextPathTests {
  private let window = TestWindow(width: 400, height: 300)

  /// A view of a line, a circle around the center, and other elements.
  private func view(_ content: String) -> SVGUIView {
    let view = SVGUIView(
      frame: CGRect(x: 0, y: 0, width: 400, height: 300),
      data: Data(
        (##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 300" font-family="Helvetica" font-size="20">"##
          + ##"<path id="line" d="M50 150 H350" fill="none"/><circle id="circle" cx="200" cy="150" r="80"/>"##
          + content + "</svg>").utf8))
    view.configuration = SVGUIViewConfiguration(timeoutDuration: patience, animation: .none)
    window.addSubview(view)
    return view
  }

  private func element(_ id: String, in view: SVGUIView) throws -> SVGDocument.Element {
    try #require(view.document.element(id: id))
  }

  private func isClose(_ a: CGPoint, _ b: CGPoint, _ tolerance: CGFloat = 0.5) -> Bool {
    hypot(a.x - b.x, a.y - b.y) <= tolerance
  }

  // MARK: - Reading

  @Test(
    "the shape, the start and the side are read",
    arguments: [
      (##"href="#line""##, "line", 0, .left),
      (##"href="#line" startOffset="25%""##, "line", 0.25, .left),
      (##"xlink:href="#circle" startOffset=" -10% " side=" right ""##, "circle", -0.1, .right),
      // A length is a part of the length of the shape, or of its `pathLength`.
      (##"href="#line" startOffset="75""##, "line", 0.25, .left),
      (##"href="#line" startOffset="3em""##, "line", 0.2, .left),
      (##"href="#ten" startOffset="4""##, "ten", 0.4, .left),
      (##"href="#zero" startOffset="4""##, "zero", 0, .left),
    ] as [(String, String, CGFloat, SVGTextPath.Side)])
  func reading(attributes: String, shape: String, startOffset: CGFloat, side: SVGTextPath.Side) throws {
    let view = view(
      ##"<path id="ten" d="M0 0 H40" pathLength="10"/><path id="zero" d="M0 0 H40" pathLength="0"/>"##
        + ##"<text id="t" xmlns:xlink="http://www.w3.org/1999/xlink"><textPath \##(attributes)>ab</textPath></text>"##)
    let path = try #require(try element("t", in: view).textPath)
    #expect(try path.shape == element(shape, in: view))
    #expect(abs(path.startOffset - startOffset) < 1e-6)
    #expect(path.side == side)
  }

  @Test(
    "a text that isn't on a shape of the document has no shape",
    arguments: [
      "ab", ##"<textPath path="M0 0 H9">ab</textPath>"##, ##"<textPath href="#none">ab</textPath>"##,
      ##"<textPath href="#g">ab</textPath>"##, ##"x<textPath href="#line">ab</textPath>"##,
      ##"<textPath href="#line">a</textPath><textPath href="#circle">b</textPath>"##,
    ])
  func notOnShape(content: String) throws {
    let view = view(##"<g id="g"/><text id="t">\##(content)</text>"##)
    let text = try element("t", in: view)
    #expect(text.textPath == nil)
    #expect(text.textPathPoint(at: 0) == nil)
    #expect(text.textPathPosition(closestTo: .zero) == nil)
    #expect(try element("line", in: view).textPath == nil)
  }

  @Test("a length without a view is a part of the pathLength of the shape, or 0")
  func readingWithoutView() throws {
    // The view that parsed the document is gone.
    let document = autoreleasepool {
      SVGUIView(
        data: Data(
          ##"<svg xmlns="http://www.w3.org/2000/svg"><path id="p" d="M0 0 H40" pathLength="10"/><path id="q" d="M0 0 H40"/><text id="a"><textPath href="#p" startOffset="4">a</textPath></text><text id="b"><textPath href="#q" startOffset="4">b</textPath></text></svg>"##
            .utf8)
      ).document
    }
    let first = try #require(document.element(id: "a"))
    let second = try #require(document.element(id: "b"))
    #expect(first.textPath?.startOffset == 0.4)
    #expect(second.textPath?.startOffset == 0)
    // Its length stays where only the side changes.
    second.textPath?.side = .right
    #expect(second.children.first?.attribute("startOffset") == "4")
    #expect(second.textPathPoint(at: 0) == nil)
    second.textPath = nil
    #expect(second.children.isEmpty)
    #expect(second.textContent == "b")
    #expect(second.attribute("x") == nil)
  }

  // MARK: - Writing

  @Test("putting a text on a shape writes its runs into a textPath, on one line and without its place")
  func attaching() throws {
    let view = view(
      ##"<text id="t" x="10" y="20" fill="red"><tspan x="10" dy="0">ab</tspan><tspan x="10" dy="1.2em">c<tspan fill="blue">d</tspan></tspan></text>"##)
    let text = try element("t", in: view)
    text.textPath = SVGTextPath(shape: try element("circle", in: view), startOffset: 0.25, side: .right)
    #expect(text.attributes == ["id": "t", "fill": "red"])
    let textPath = try #require(text.children.first)
    #expect(text.children.count == 1)
    #expect(textPath.attributes == ["href": "#circle", "startOffset": "25%", "side": "right"])
    #expect(text.styledText == SVGStyledText(runs: [.init("ab c"), .init("d", attributes: ["fill": "blue"])]))
    #expect(try text.textPath == SVGTextPath(shape: element("circle", in: view), startOffset: 0.25, side: .right))
  }

  @Test("a text whose lines wrap loses its width on a shape")
  func attachingWrappedText() throws {
    let view = view(##"<text id="t" x="10" y="20">aaaa bbbb cccc</text>"##)
    let text = try element("t", in: view)
    text.inlineSize = 60
    #expect(text.children.first?.children.count ?? 0 > 1)
    text.textPath = SVGTextPath(shape: try element("line", in: view))
    #expect(text.inlineSize == nil)
    #expect(text.style.property("inline-size") == nil)
    #expect(text.styledText?.string == "aaaa bbbb cccc")
    #expect(text.children.first?.attributes == ["href": "#line"])
  }

  @Test("a shape without an id gets one that no element has")
  func shapeWithoutID() throws {
    let view = view(##"<g id="path1"/><g id="g"><rect width="9" height="9"/></g><text id="t">a</text>"##)
    let text = try element("t", in: view)
    let shape = try #require(try element("g", in: view).children.first)
    text.textPath = SVGTextPath(shape: shape)
    #expect(shape.attribute("id") == "path2")
    #expect(text.textPath?.shape == shape)
  }

  @Test("a shape whose id has a percent sign is found")
  func shapeWithPercentID() throws {
    let view = view(##"<path id="a%20b" d="M0 0 H9"/><text id="t">a</text>"##)
    let text = try element("t", in: view)
    let shape = try element("a%20b", in: view)
    text.textPath = SVGTextPath(shape: shape, startOffset: 0.5)
    #expect(text.textPath?.shape == shape)
    #expect(text.textPathPoint(at: 1)?.location == CGPoint(x: 9, y: 0))
  }

  @Test("an element that a text can't follow changes nothing")
  func notAttaching() throws {
    let view = view(
      ##"<g id="g"/><g id="twins"><path id="line" d="M0 0 H9"/></g><text id="t" x="1">a</text>"##
        + ##"<text id="u" x="1">a<a href="b">b</a></text>"##)
    let text = try element("t", in: view)
    let line = try element("line", in: view)
    let other = SVGUIView(data: Data(##"<svg xmlns="http://www.w3.org/2000/svg"><path id="line"/></svg>"##.utf8)).document
    let twin = try #require(try element("twins", in: view).children.first)
    let shapes = [
      try element("g", in: view), text, twin, view.document.createElement("path"),
      try #require(other.element(id: "line")),
    ]
    let before = view.document.svgData()
    for shape in shapes {
      text.textPath = SVGTextPath(shape: shape)
      #expect(view.document.svgData() == before)
    }
    // A text that isn't styled text, and an element that isn't a text.
    try element("u", in: view).textPath = SVGTextPath(shape: line)
    line.textPath = SVGTextPath(shape: try element("circle", in: view))
    text.textPath = nil
    #expect(view.document.svgData() == before)
  }

  @Test("only the attributes of the values that change are written")
  func changing() throws {
    let view = view(##"<text id="t"><textPath id="p" href="#line" startOffset="75">ab</textPath></text>"##)
    let text = try element("t", in: view)
    let textPath = try element("p", in: view)
    text.textPath?.side = .right
    #expect(textPath.attributes == ["id": "p", "href": "#line", "startOffset": "75", "side": "right"])
    text.textPath?.side = .left
    #expect(textPath.attributes == ["id": "p", "href": "#line", "startOffset": "75"])
    // The length is the same part of the other shape.
    text.textPath?.shape = try element("circle", in: view)
    #expect(textPath.attributes == ["id": "p", "href": "#circle", "startOffset": "25%"])
    text.textPath?.startOffset = 1.0 / 3
    #expect(textPath.attribute("startOffset") == "33.3333%")
    text.textPath?.startOffset = -1.5
    #expect(textPath.attribute("startOffset") == "-150%")
    text.textPath?.startOffset = .nan
    #expect(textPath.attribute("startOffset") == "0%")
    #expect(text.children == [textPath])
  }

  @Test(
    "a textPath that isn't on a shape follows one with the values that are set",
    arguments: [
      ##"path="M0 0 H9" side="right" startOffset="5""##, ##"path="M0 0 H9" side="right" startOffset="50%""##,
      ##"href="#none" side="right" startOffset="50%""##,
    ], [0, 0.25])
  func replacingPath(attributes: String, startOffset: CGFloat) throws {
    let view = view(##"<text id="t"><textPath \##(attributes)>ab</textPath></text>"##)
    let text = try element("t", in: view)
    #expect(text.textPath == nil)
    let path = SVGTextPath(shape: try element("line", in: view), startOffset: startOffset)
    text.textPath = path
    #expect(text.textPath == path)
    #expect(text.children.first?.attribute("path") == nil)
  }

  @Test(
    "taking a text off its shape puts its anchor where it started, and keeps its runs",
    arguments: [("start", "left"), ("middle", "left"), ("end", "right")])
  func detaching(anchor: String, side: String) async throws {
    let view = view(
      ##"<text id="t" text-anchor="\##(anchor)"><textPath href="#line" startOffset="40%" side="\##(side)">a<tspan fill="red">b</tspan></textPath></text>"##
    )
    let text = try element("t", in: view)
    text.textPath = nil
    #expect(text.textPath == nil)
    #expect(text.attribute("x") == (side == "left" ? "170" : "230"))
    #expect(text.attribute("y") == "150")
    #expect(text.styledText == SVGStyledText(runs: [.init("a"), .init("b", attributes: ["fill": "red"])]))
    #expect(text.children.map(\.localName) == ["tspan"])
  }

  // MARK: - Geometry

  @Test(
    "the point of the start is where the first character is, on both sides, with a transform and a pathLength",
    arguments: [
      ##"<path id="p" d="M50 150 Q200 20 350 150"/>"##,
      ##"<path id="p" d="M50 150 Q200 20 350 150" pathLength="7"/>"##,
      ##"<path id="p" d="M50 150 Q200 20 350 150" transform="translate(20 9) scale(0.5 1.2)"/>"##,
      ##"<circle id="p" cx="50%" cy="50%" r="20%"/>"##,
    ], [SVGTextPath.Side.left, .right])
  func startPoint(shape: String, side: SVGTextPath.Side) async throws {
    let view = view(shape + ##"<text id="t">abc</text>"##)
    let text = try element("t", in: view)
    text.textPath = SVGTextPath(shape: try element("p", in: view), startOffset: 0.3, side: side)
    let point = try #require(text.textPathPoint(at: 0.3))
    let character = try #require(await text.textLayout()?.characters.first)
    #expect(isClose(point.location, character.start))
    // The direction is the one that the text goes in.
    let along = CGPoint(x: character.end.x - character.start.x, y: character.end.y - character.start.y)
    #expect(cos(point.angle) * along.x + sin(point.angle) * along.y > 0.95 * hypot(along.x, along.y))
  }

  @Test("a part past the shape is its end")
  func pointPastEnds() throws {
    let view = view(##"<text id="t"><textPath href="#line" side="right">a</textPath></text>"##)
    let text = try element("t", in: view)
    #expect(text.textPathPoint(at: -1)?.location == CGPoint(x: 350, y: 150))
    #expect(text.textPathPoint(at: 2)?.location == CGPoint(x: 50, y: 150))
  }

  @Test(
    "a text goes to the place that is closest to a finger, on its side of the shape",
    arguments: [SVGTextPath.Side.left, .right],
    [CGPoint(x: 200, y: 50), CGPoint(x: 260, y: 150), CGPoint(x: 100, y: 250), CGPoint(x: 210, y: 200)])
  func following(side: SVGTextPath.Side, finger: CGPoint) async throws {
    let view = view(##"<text id="t">abc</text>"##)
    let text = try element("t", in: view)
    var path = SVGTextPath(shape: try element("circle", in: view), startOffset: 0.1, side: side)
    text.textPath = path
    let position = try #require(text.textPathPosition(closestTo: finger))
    let radius = hypot(finger.x - 200, finger.y - 150)
    #expect(abs(position.distance - abs(radius - 80)) < 0.1)
    // The circle goes clockwise, so its left side is the outside.
    #expect(position.side == (radius > 80 ? .left : .right))
    path.startOffset = position.startOffset
    path.side = position.side
    text.textPath = path
    let start = try #require(await text.textLayout()?.characters.first?.start)
    let closest = CGPoint(x: 200 + (finger.x - 200) * 80 / radius, y: 150 + (finger.y - 150) * 80 / radius)
    #expect(isClose(start, closest))
  }

  @Test("a text stays on its side while the finger is close to the shape", arguments: [SVGTextPath.Side.left, .right])
  func sideTolerance(side: SVGTextPath.Side) throws {
    let view = view(##"<text id="t">abc</text>"##)
    let text = try element("t", in: view)
    text.textPath = SVGTextPath(shape: try element("line", in: view), side: side)
    let sign: CGFloat = side == .left ? 1 : -1
    let part: CGFloat = side == .left ? 0.25 : 0.75
    func position(_ gap: CGFloat) -> SVGTextPathPosition? {
      text.textPathPosition(closestTo: CGPoint(x: 125, y: 150 + sign * gap), sideTolerance: 10)
    }
    for gap: CGFloat in [-30, 0, 9, 10] {
      #expect(position(gap)?.side == side)
      #expect(abs((position(gap)?.startOffset ?? 0) - part) < 1e-6)
    }
    #expect(position(11)?.side == (side == .left ? .right : .left))
    #expect(abs((position(11)?.startOffset ?? 0) - (1 - part)) < 1e-6)
  }

  @Test("a shape without a length has no closest place")
  func shapeWithoutLength() throws {
    let view = view(##"<path id="p" d="M9 9"/><text id="t"><textPath href="#p">a</textPath></text>"##)
    #expect(try element("t", in: view).textPathPosition(closestTo: .zero) == nil)
  }

  // MARK: - Editing

  #if canImport(UIKit)
  /// The middle of the caret in the view.
  private func caret(of view: SVGUIView) -> CGPoint {
    guard let session = view.textEditing else { return .zero }
    let rect = view.caret(at: session.selection.lowerBound, in: session).rect
    return CGPoint(x: rect.midX, y: rect.midY)
  }

  @Test("the caret follows the text where an app moves it, and the marked characters stay marked")
  func movingWhileEditing() async throws {
    let view = view(##"<text id="t"><textPath href="#line">ab</textPath></text>"##)
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    view.setMarkedText("c", selectedRange: NSRange(location: 1, length: 0))
    let session = try #require(view.textEditing)
    var last = caret(of: view)
    let line = try element("line", in: view)
    let changes: [(String, () -> Void)] = [
      ("the start", { text.textPath?.startOffset = 0.5 }),
      ("the side", { text.textPath?.side = .right }),
      ("the attribute", { text.children.first?.setAttribute("startOffset", to: "10%") }),
      ("the shape", { line.setAttribute("d", to: "M50 250 H350") }),
      ("the font size", { text.setAttribute("font-size", to: "40") }),
    ]
    for (name, change) in changes {
      let mark = session.markLayer.path?.boundingBoxOfPath
      change()
      let next = caret(of: view)
      #expect(!isClose(next, last, 3), "\(name)")
      last = next
      #expect(view.textEditing === session, "\(name)")
      #expect(session.marked == 2..<3, "\(name)")
      #expect(session.selection == 3..<3, "\(name)")
      // The line under the marked characters is placed once the changes of the turn are made.
      while session.needsPlacing { await Task.yield() }
      #expect(session.markLayer.path?.boundingBoxOfPath != mark, "\(name)")
    }
  }

  @Test("the text that is edited is put on a shape and taken off, and keeps its selection")
  func attachingWhileEditing() async throws {
    let view = view(##"<text id="t" x="10" y="20">abc</text>"##)
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text, selecting: 1..<2))
    let session = try #require(view.textEditing)
    text.textPath = SVGTextPath(shape: try element("circle", in: view))
    #expect(session.isOnPath)
    #expect(view.textEditing === session)
    #expect(session.selection == 1..<2)
    #expect(abs(session.caretAngle) > 1)
    text.textPath = nil
    #expect(!session.isOnPath)
    #expect(session.selection == 1..<2)
    #expect(session.caretAngle == 0)
    #expect(caret(of: view).x > 280)
    view.insertText("x")
    #expect(text.textContent == "axc")
  }

  @Test("the characters that the keyboard composes stay marked when the text is put on a shape and taken off")
  func attachingMarkedText() async throws {
    let view = view(##"<text id="t" x="10" y="20">ab</text>"##)
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    view.setMarkedText("c", selectedRange: NSRange(location: 1, length: 0))
    let session = try #require(view.textEditing)
    for shape in [try element("circle", in: view), nil] {
      text.textPath = shape.map { SVGTextPath(shape: $0) }
      #expect(session.isOnPath == (shape != nil))
      #expect(session.marked == 2..<3)
      #expect(session.selection == 3..<3)
    }
    view.setMarkedText("de", selectedRange: NSRange(location: 2, length: 0))
    view.unmarkText()
    #expect(text.textContent == "abde")
  }
  #endif

  /// A change of the text by an app, which places the caret at once.
  enum Change: CaseIterable {
    case path, styledText, width, attribute
  }

  #if canImport(UIKit)
  @Test("the caret follows a transform that an app sets before another change of the text", arguments: Change.allCases)
  func changingTransformFirst(change: Change) async throws {
    let view = view(##"<text id="t" x="10" y="100">abc</text>"##)
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text, selecting: 0..<2))
    let session = try #require(view.textEditing)
    text.setAttribute("transform", to: "translate(50 0)")
    switch change {
    case .path: text.textPath = SVGTextPath(shape: try element("line", in: view))
    case .styledText: text.setStyledText(SVGStyledText("abcd"))
    case .width: text.inlineSize = 200
    case .attribute: view.setTextAttribute("fill", to: "red")
    }
    for _ in 0..<200 where session.transform.tx != 50 { try await Task.sleep(for: .milliseconds(5)) }
    #expect(session.transform.tx == 50)
  }

  @Test("lines become spaces in the text that is edited")
  func attachingLinesWhileEditing() async throws {
    let view = view(##"<text id="t" x="10" y="20"><tspan x="10" dy="0">a</tspan><tspan x="10" dy="1.2em">b</tspan></text>"##)
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    #expect(view.editedText == "a\nb")
    text.textPath = SVGTextPath(shape: try element("line", in: view))
    #expect(view.editedText == "a b")
    #expect((view.selectedTextRange as? TextEditingRange)?.range == 3..<3)
  }

  @Test("the caret of a text without a shape follows the font size and the transform that an app sets")
  func changingStraightTextWhileEditing() async throws {
    let view = view(##"<text id="t" x="10" y="100">abc</text>"##)
    let text = try element("t", in: view)
    #expect(await view.beginTextEditing(of: text))
    let start = caret(of: view)
    text.setAttribute("font-size", to: "40")
    #expect(caret(of: view).x > start.x + 20)
    let before = caret(of: view)
    text.setAttribute("transform", to: "translate(50 0)")
    while abs(caret(of: view).x - before.x - 50) > 0.5 { await Task.yield() }
  }
  #endif
}
