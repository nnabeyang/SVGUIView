import CoreGraphics
import Foundation
import Testing

@testable import SVGUIView

/// Tests that the first letter of text is drawn as a `<tspan>` around it would be.
@MainActor
@Suite("Rendering of ::first-letter", .endsAfterPatience)
struct FirstLetterRenderingTests {
  private static let definitions =
    #"<linearGradient id="g"><stop id="s" stop-color="red"/><stop offset="1" stop-color="blue"/></linearGradient>"#
    + #"<path id="p" d="M 10 60 Q 60 10 180 60" fill="none"/><clipPath id="clip"><rect width="60" height="100"/></clipPath>"#

  /// A view of 200 by 100 that shows a document with text of the class `t`, 30 pixels large.
  private func view(_ content: String, css: String = "") -> SVGUIView {
    let svg =
      #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100"><style>text { font: 30px Helvetica }"#
      + "\(css)</style><defs>\(Self.definitions)</defs>\(content)</svg>"
    let view = SVGUIView(frame: CGRect(x: 0, y: 0, width: 200, height: 100), data: Data(svg.utf8))
    view.configuration = SVGUIViewConfiguration(timeoutDuration: patience, animation: .none)
    return view
  }

  private func snapshotPixels(of view: SVGUIView) async throws -> [UInt8] {
    try pixels(of: try #require(try await view.takeSnapshot(scale: 2).cgImage))
  }

  /// Checks that a text with a style of its first letter looks like a text with spans of the style.
  private func expectSame(_ text: String, _ written: String, style: String) async throws {
    let found = try await snapshotPixels(of: view(text, css: "text.t::first-letter { \(style) }"))
    let span = written.replacingOccurrences(of: "[", with: #"<tspan style="\#(style)">"#)
      .replacingOccurrences(of: "]", with: "</tspan>")
    let expected = try await snapshotPixels(of: view(span))
    // The parts of the letter around a span are one shape, and two spans are two, which round apart.
    #expect(difference(found, expected) <= 1, "\(style)")
    #expect(found != (try await snapshotPixels(of: view(text))), "The style changes nothing: \(style)")
  }

  /// The largest difference between the components of pixels.
  private func difference(_ a: [UInt8], _ b: [UInt8]) -> Int {
    zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 0
  }

  @Test(
    "each property looks as it does on a span",
    arguments: [
      "fill: green", "fill: url(#g)", "fill-opacity: 0.3", "color: red; fill: currentColor", "stroke: red",
      "stroke: red; stroke-width: 4px; paint-order: stroke; stroke-linejoin: round", "opacity: 0.4",
      "font-size: 200%", "font-weight: bold", "font-style: italic", "font: bold 40px Times",
      "font-family: Courier; font-size-adjust: 0.8", "font-variant: small-caps; font-size: 1.5em",
      "text-decoration: underline", "text-decoration: line-through red wavy", "letter-spacing: 10px",
      "baseline-shift: super", "baseline-shift: 10px", "alignment-baseline: hanging", "dominant-baseline: central",
    ])
  func properties(style: String) async throws {
    try await expectSame(
      #"<text class="t" x="10" y="60">hello</text>"#, #"<text class="t" x="10" y="60">[h]ello</text>"#, style: style)
  }

  @Test(
    "the first letter keeps its place in the text",
    arguments: [
      (#"x="10" y="60">“Hello”"#, #"x="10" y="60">[“H]ello”"#),
      (#"x="10 60 90" y="60 50 40" rotate="20 0">Hello"#, #"x="10 60 90" y="60 50 40" rotate="20 0">[H]ello"#),
      (
        #"x="100" y="60" text-anchor="middle" letter-spacing="4">Hello"#,
        #"x="100" y="60" text-anchor="middle" letter-spacing="4">[H]ello"#
      ),
      (#"x="10" y="60" textLength="170">Hello"#, #"x="10" y="60" textLength="170">[H]ello"#),
      (#"x="180" y="60" direction="rtl">שלום"#, #"x="180" y="60" direction="rtl">[ש]לום"#),
      (#"x="100" y="10" writing-mode="vertical-rl">「水」a"#, #"x="100" y="10" writing-mode="vertical-rl">[「水」]a"#),
      (##"><textPath href="#p">Hello</textPath>"##, ##"><textPath href="#p">[H]ello</textPath>"##),
      (##"y="60"><textPath href="#none">No</textPath>Hello"##, ##"y="60"><textPath href="#none">No</textPath>[H]ello"##),
      (#"x="10" y="60"><tspan fill="blue" dx="9">Hello</tspan>"#, #"x="10" y="60"><tspan fill="blue" dx="9">[H]ello</tspan>"#),
      (#"x="10" y="60">“<tspan fill="blue">H.</tspan>) ello"#, #"x="10" y="60">[“]<tspan fill="blue">[H.]</tspan>[)] ello"#),
      (#"x="10" y="60">H"#, #"x="10" y="60">[H]"#),
      (#"x="10" y="60" text-decoration="underline">Hello"#, #"x="10" y="60" text-decoration="underline">[H]ello"#),
    ])
  func places(text: String, written: String) async throws {
    for style in ["fill: green", "font-size: 1.5em; stroke: red"] {
      try await expectSame("<text class=\"t\" \(text)</text>", "<text class=\"t\" \(written)</text>", style: style)
    }
  }

  @Test(
    "the effects of the span that the first letter is in apply to its characters together",
    arguments: [
      #"opacity="0.5""#, #"filter="blur(2px)""#, ##"clip-path="url(#clip)""##, #"style="mix-blend-mode: multiply""#,
    ])
  func effects(attribute: String) async throws {
    let start = #"<rect width="200" height="50" fill="yellow"/><text class="t" x="10" y="60"><tspan \#(attribute)>"#
    let end = #"ello</tspan><tspan dx="-20" fill="red">there</tspan></text>"#
    for style in ["fill: green; stroke: blue", "opacity: 0.5"] {
      try await expectSame(start + "H" + end, start + "[H]" + end, style: style)
    }
  }

  @Test("a clip path of text has the outlines of the first letter")
  func clipPath() async throws {
    let end = ##"</text></clipPath><rect width="200" height="100" clip-path="url(#c)"/>"##
    let start = #"<clipPath id="c"><text class="t" x="10" y="60">"#
    try await expectSame(start + "Hello" + end, start + "[H]ello" + end, style: "font-size: 60px")
  }

  @Test("the copy of text that a use element shows has its first letter, which inherits from the use element")
  func use() async throws {
    let start = #"<defs><text class="t" id="u" x="10" y="60">"#
    let end = ##"</text></defs><use href="#u" fill="blue" font-size="30"/>"##
    try await expectSame(start + "Hello" + end, start + "[H]ello" + end, style: "stroke: red; font-size: 1.5em")
  }

  @Test("the first letter follows an animation of the text that it inherits from")
  func animation() async throws {
    let animated = #"<set attributeName="fill" to="blue"/></text>"#
    let found = view(
      #"<text class="t" x="10" y="60">Hello"# + animated, css: "text::first-letter { font-size: 40px }")
    let expected = view(
      #"<text x="10" y="60"><tspan font-size="40">H</tspan>ello"# + animated)
    let time = Duration.seconds(1)
    let a = try pixels(of: try #require(try await found.takeSnapshot(at: time, scale: 2).cgImage))
    let b = try pixels(of: try #require(try await expected.takeSnapshot(at: time, scale: 2).cgImage))
    #expect(a == b)
  }

  @Test("the first letter is hit as the element that it's in, and the text has the same characters")
  func document() async throws {
    let content = #"<text id="a" x="10" y="40">Hello</text><text id="b" x="10" y="90">“<tspan id="c">Hello</tspan></text>"#
    let plain = view(content)
    let styled = view(content, css: "text::first-letter { fill: green; stroke: red }")
    for (id, point) in [("a", CGPoint(x: 15, y: 30)), ("b", CGPoint(x: 13, y: 75)), ("c", CGPoint(x: 26, y: 80))] {
      #expect(await plain.document.element(at: point)?.attribute("id") == id)
      #expect(await styled.document.element(at: point)?.attribute("id") == id)
    }
    for id in ["a", "b", "c"] {
      let expected = try #require(await plain.document.element(id: id)?.textLayout())
      let found = try #require(await styled.document.element(id: id)?.textLayout())
      #expect(found.text == expected.text)
      #expect(found.characters.map(\.start) == expected.characters.map(\.start))
      #expect(found.characters.map(\.end) == expected.characters.map(\.end))
      let bounds = await plain.document.element(id: id)?.boundingBox()
      #expect(await styled.document.element(id: id)?.boundingBox() == bounds)
    }
  }

  @Test(
    "a view that shows its document in layers shows the first letter as a span, after each change of the document",
    arguments: ["fill: url(#g); font-size: 1.5em", "fill: url(#g); font-size: 1.5em; opacity: 0.8"])
  func layers(style: String) async throws {
    let shape = #"<rect id="r" width="5" height="5"/>"#
    let styled = view(
      shape + #"<text id="t" class="t" x="10" y="60">Hello</text>"#, css: "text.t::first-letter { \(style) }")
    let written = view(shape + #"<text id="t" x="10" y="60"><tspan style="\#(style)">H</tspan>ello</text>"#)
    try await showInLayers(styled)
    try await showInLayers(written)
    #expect(difference(try shownPixels(of: styled), try shownPixels(of: written)) <= 1)
    var last = try shownPixels(of: styled)
    let steps: [(id: String, name: String, value: String)] = [
      ("s", "stop-color", "lime"), ("t", "fill", "teal"), ("t", "x", "30"), ("t", "transform", "translate(20 0)"),
    ]
    for step in steps {
      for view in [styled, written] {
        try #require(view.document.element(id: step.id)).setAttribute(step.name, to: step.value)
        view.viewLayer.displayIfNeeded()
        try await waitForRendering(of: view)
      }
      let shown = try shownPixels(of: styled)
      #expect(shown != last, "\(step.name) changes nothing")
      last = shown
      #expect(difference(shown, try shownPixels(of: written)) <= 1, "\(step.name)")
    }
  }

  @Test("changes of the document change the first letter as rendering the changed document does")
  func changes() async throws {
    let css = "text.t::first-letter { fill: url(#g); font-size: 1.5em }"
    let content = #"<rect id="r" width="5" height="5"/><text id="t" x="10" y="60">Hello</text>"#
    let changed = view(content, css: css)
    try await showInLayers(changed)
    let steps: [(String, @MainActor (SVGDocument) throws -> Void)] = [
      ("the class", { try #require($0.element(id: "t")).setAttribute("class", to: "t") }),
      ("a stop of its gradient", { try #require($0.element(id: "s")).setAttribute("stop-color", to: "lime") }),
      ("the text", { try #require($0.element(id: "t")).textContent = "“World" }),
      ("the font size", { try #require($0.element(id: "t")).setAttribute("style", to: "font-size: 20px") }),
    ]
    var last = try shownPixels(of: changed)
    for (name, step) in steps {
      try step(changed.document)
      changed.viewLayer.displayIfNeeded()
      try await waitForRendering(of: changed)
      let shown = try shownPixels(of: changed)
      #expect(shown != last, "\(name) changes nothing")
      last = shown
      let whole = SVGUIView(frame: changed.bounds, data: changed.document.svgData())
      whole.configuration = changed.configuration
      try await showInLayers(whole)
      #expect(difference(shown, try shownPixels(of: whole)) <= 2, "\(name)")
    }
  }

  /// Shows a view in layers, as changes one after another do, by moving the shape `r`.
  private func showInLayers(_ view: SVGUIView) async throws {
    view.continuousChangeInterval = .seconds(600)
    for x in [0, 2, 1] {
      try #require(view.document.element(id: "r")).setAttribute("x", to: "\(x)")
      view.viewLayer.displayIfNeeded()
      try await waitForRendering(of: view)
    }
  }

  /// The pixels that a view shows, in its image or in its layers.
  private func shownPixels(of view: SVGUIView) throws -> [UInt8] {
    var components = [UInt8](repeating: 0, count: 200 * 100 * 4)
    let context = try #require(
      CGContext(
        data: &components, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 800,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    view.viewLayer.render(in: context)
    return components
  }
}
