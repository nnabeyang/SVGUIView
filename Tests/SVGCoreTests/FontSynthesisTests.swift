import CoreGraphics
import CoreText
import Foundation
import Testing

@testable import SVGCore

@Suite("Synthesized faces of fonts")
struct FontSynthesisTests {
  /// The outline of the text `t` of a document, in the user space.
  private func outline(_ content: String, scale: CGFloat = 1) async throws -> CGPath {
    let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="400" height="400">\#(content)</svg>"#
    let base = await SVGParser.parse(data: Data(svg.utf8)).resolvingExternalStyleSheets(loader: .none)
    let text = try #require(base["t"] as? SVGTextElement)
    let bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
    let context = ResolveContext(base: base, viewPort: bounds, scale: scale, viewBox: bounds)
    return try #require(text.path(in: context))
  }

  /// The outline of text in a style at the origin, whose baseline is the x-axis.
  private func outline(_ text: String, style: String, scale: CGFloat = 1) async throws -> CGPath {
    try await outline(#"<text id="t" font-size="100" style="\#(style)">\#(text)</text>"#, scale: scale)
  }

  private func expectSame(
    _ path: CGPath, _ expected: CGPath, within accuracy: CGFloat = 0.01, sourceLocation: SourceLocation = #_sourceLocation
  ) {
    let (a, b) = (path.boundingBoxOfPath, expected.boundingBoxOfPath)
    #expect(
      abs(a.minX - b.minX) < accuracy && abs(a.maxX - b.maxX) < accuracy && abs(a.minY - b.minY) < accuracy
        && abs(a.maxY - b.maxY) < accuracy, "\(a) isn't \(b)", sourceLocation: sourceLocation)
  }

  /// An outline slanted about its baseline, which is the x-axis.
  private func slanted(_ path: CGPath, by degrees: Double) -> CGPath {
    // The y-axis points down.
    var transform = CGAffineTransform(a: 1, b: 0, c: -tan(degrees * .pi / 180), d: 1, tx: 0, ty: 0)
    return path.copy(using: &transform)!
  }

  @Test(
    "a font without an oblique face is slanted at the angle of font-style",
    arguments: [
      ("italic", 14.0), ("oblique", 14), ("oblique 14deg", 14), ("oblique 5deg", 5), ("oblique 30deg", 30),
      ("oblique -14deg", -14), ("oblique 0deg", 0), ("oblique 90deg", 89), ("normal", 0),
    ])
  func oblique(style: String, angle: Double) async throws {
    let upright = try await outline("H", style: "font-family: Papyrus")
    let path = try await outline("H", style: "font-family: Papyrus; font-style: \(style)")
    expectSame(path, slanted(upright, by: angle))
  }

  @Test("a font with an italic face isn't slanted, at any angle to the right")
  func realItalic() async throws {
    let italic = try await outline("H", style: "font-family: TimesNewRomanPS-ItalicMT")
    for style in ["italic", "oblique", "oblique 5deg", "oblique 40deg"] {
      expectSame(try await outline("H", style: "font-family: Times New Roman; font-style: \(style)"), italic)
    }
    // There's no face to the left, so the upright one is slanted.
    let upright = try await outline("H", style: "font-family: Times New Roman")
    expectSame(
      try await outline("H", style: "font-family: Times New Roman; font-style: oblique -10deg"),
      slanted(upright, by: -10))
  }

  @Test("the characters that another font draws are slanted where that font has no oblique face")
  func fallbackFont() async throws {
    let upright = try await outline("あ", style: "font-family: Helvetica")
    expectSame(
      try await outline("あ", style: "font-family: Helvetica; font-style: italic"), slanted(upright, by: 14))
    // Next to letters of the italic face, too.
    let letter = try await outline("H", style: "font-family: Helvetica; font-style: italic").boundingBoxOfPath
    let line = try await outline("Hあ", style: "font-family: Helvetica; font-style: italic").boundingBoxOfPath
    let advance = try await outline("Hあ", style: "font-family: Helvetica").boundingBoxOfPath.maxX - upright.boundingBoxOfPath.maxX
    #expect(abs(line.minX - letter.minX) < 0.01)
    #expect(abs(line.maxX - advance - slanted(upright, by: 14).boundingBoxOfPath.maxX) < 0.01)
  }

  @Test("the descriptors of @font-face say whether its font is slanted, and not the font")
  func fontFaces() async throws {
    func outline(_ source: String, _ descriptors: String, style: String) async throws -> CGPath {
      try await self.outline(
        #"<style>@font-face { font-family: F; src: local("\#(source)"); \#(descriptors) }</style>"#
          + #"<text id="t" font-size="100" font-family="F" style="\#(style)">H</text>"#)
    }
    let papyrus = try await outline("Papyrus", "", style: "")
    expectSame(try await outline("Papyrus", "", style: "font-style: italic"), slanted(papyrus, by: 14))
    expectSame(try await outline("Papyrus", "font-style: italic", style: "font-style: italic"), papyrus)
    expectSame(try await outline("Papyrus", "font-style: oblique 10deg", style: "font-style: oblique 20deg"), papyrus)
    // An italic font that its rule says is upright is slanted once more.
    let italic = try await outline("Times New Roman Italic", "", style: "")
    expectSame(
      try await outline("Times New Roman Italic", "font-style: normal", style: "font-style: italic"),
      slanted(italic, by: 14))
  }

  @Test("synthesis keeps the advances and the cells of the characters")
  func advances() async throws {
    func geometry(_ style: String) async throws -> [CharacterGeometry?] {
      let base = SVGParser.parse(
        data: Data(
          #"<svg xmlns="http://www.w3.org/2000/svg"><text id="t" font-family="Papyrus" font-size="50" style="\#(style)">Hあi</text></svg>"#
            .utf8))
      let text = try #require(base["t"] as? SVGTextElement)
      let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
      let context = ResolveContext(base: base, viewPort: bounds, scale: 1, viewBox: bounds)
      return try #require(text.characterGeometry(of: nil, in: context)).characters
    }
    let plain = try await geometry("")
    #expect(try await geometry("font-style: italic") == plain)
  }

  @Test("glyphs that stand upright in vertical text are slanted down their right side about their centers")
  func verticalText() async throws {
    let family = "font-family: Hiragino Sans; writing-mode: vertical-rl"
    let upright = try await outline("田", style: family)
    // The text is centered on x = 0.
    var slant = CGAffineTransform(a: 1, b: tan(14 * .pi / 180), c: 0, d: 1, tx: 0, ty: 0)
    expectSame(
      try await outline("田", style: family + "; font-style: italic"), try #require(upright.copy(using: &slant)),
      within: 0.6)
    // Letters that are turned with the line are slanted along it.
    let turned = try await outline("H", style: "font-family: Papyrus; writing-mode: vertical-rl")
    let slantedTurned = try await outline(
      "H", style: "font-family: Papyrus; writing-mode: vertical-rl; font-style: italic")
    #expect(abs(turned.boundingBoxOfPath.minX - slantedTurned.boundingBoxOfPath.minX) < 0.01)
    #expect(slantedTurned.boundingBoxOfPath.maxY > turned.boundingBoxOfPath.maxY + 5)
  }

  @Test("emoji are slanted too, and stay as they are in bold text")
  func emoji() async throws {
    func transform(_ style: String) throws -> CGAffineTransform {
      let base = SVGParser.parse(
        data: Data(
          #"<svg xmlns="http://www.w3.org/2000/svg"><text id="t" font-size="100" style="\#(style)">😀</text></svg>"#.utf8))
      let text = try #require(base["t"] as? SVGTextElement)
      let bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
      let context = ResolveContext(base: base, viewPort: bounds, scale: 1, viewBox: bounds)
      return try #require(text.spans(in: context)?.first?.colorGlyphs.first).transform
    }
    let plain = try transform("")
    #expect(try transform("font-weight: bold") == plain)
    let slanted = try transform("font-style: italic")
    #expect(abs(slanted.c - tan(14 * .pi / 180)) < 0.001)
    #expect(slanted.d == plain.d)
  }

  @Test("the glyphs of text on a path are synthesized before they are placed or bent", arguments: ["font-style: italic"])
  func textPath(style: String) async throws {
    func outline(_ style: String, path: String, method: String) async throws -> CGPath {
      try await self.outline(
        #"<path id="p" d="\#(path)"/><text id="t" font-size="60" font-family="Papyrus" style="\#(style)">"#
          + ##"<textPath href="#p" method="\##(method)">HH</textPath></text>"##)
    }
    let straight = try await self.outline(
      #"<text id="t" y="100" font-size="60" font-family="Papyrus" style="\#(style)">HH</text>"#)
    for method in ["align", "stretch"] {
      expectSame(try await outline(style, path: "M0,100 H300", method: method), straight, within: 0.1)
      let arc = "M0,200 A100,100 0 0 1 200,200"
      let synthesized = try await outline(style, path: arc, method: method)
      #expect(try await synthesized != outline("", path: arc, method: method))
    }
  }

  @Test("the outlines of clip paths are slanted too")
  func clipPaths() async throws {
    let base = SVGParser.parse(
      data: Data(
        #"<svg xmlns="http://www.w3.org/2000/svg"><text id="t" font-size="100" font-family="Papyrus" font-style="italic">H</text></svg>"#
          .utf8))
    let text = try #require(base["t"] as? SVGTextElement)
    let bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
    let context = ResolveContext(base: base, viewPort: bounds, scale: 1, viewBox: bounds)
    let path = try #require(text.clipPaths(in: context).first)
    expectSame(path, try await outline("H", style: "font-family: Papyrus; font-style: italic"))
  }
}
