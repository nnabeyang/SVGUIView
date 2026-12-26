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

  /// How each glyph of the text `t` of a document is synthesized.
  private func synthesis(_ content: String, scale: CGFloat = 1) async throws -> [GlyphSynthesis?] {
    let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="400" height="400">\#(content)</svg>"#
    let base = await SVGParser.parse(data: Data(svg.utf8)).resolvingExternalStyleSheets(loader: .none)
    let text = try #require(base["t"] as? SVGTextElement)
    let bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
    let context = ResolveContext(base: base, viewPort: bounds, scale: scale, viewBox: bounds)
    return try #require(text.glyphSyntheses(in: context))
  }

  private func synthesis(of text: String, style: String, scale: CGFloat = 1) async throws -> [GlyphSynthesis?] {
    try await synthesis(#"<text id="t" style="\#(style)">\#(text)</text>"#, scale: scale)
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
    #expect(try await geometry("font-weight: bold") == plain)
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

  @Test("the glyphs of text on a path are synthesized before they are placed or bent", arguments: ["font-style: italic", "font-weight: bold"])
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

  @Test(
    "a font without a bold face is made bold all around for the weights from 600",
    arguments: [("500", false), ("599", false), ("600", true), ("bold", true), ("900", true)])
  func bold(weight: String, isBold: Bool) async throws {
    let regular = try await outline("H", style: "font-family: Papyrus").boundingBoxOfPath
    let path = try await outline("H", style: "font-family: Papyrus; font-weight: \(weight)")
    // A 32nd of the size of 100, half of it on each side.
    let edge: CGFloat = isBold ? 100 / 32 / 2 : 0
    expectSame(path, CGPath(rect: regular.insetBy(dx: -edge, dy: -edge), transform: nil), within: 0.7)
    #expect(path.boundingBoxOfPath.width >= regular.width + 2 * edge - 0.7)
  }

  @Test("a font with a bold face isn't made bolder, also for the characters that another font draws")
  func realBold() async throws {
    expectSame(
      try await outline("H", style: "font-family: Helvetica; font-weight: bold"),
      try await outline("H", style: "font-family: Helvetica-Bold"))
    // Core Text finds a bold face of the other font.
    #expect(try await synthesis(of: "Hあ漢", style: "font-family: Helvetica; font-weight: bold").allSatisfy { $0 == nil })
    #expect(try await synthesis(of: "あ", style: "font-family: Papyrus; font-weight: bold").allSatisfy { $0 != nil })
    for family in ["system-ui", "ui-monospace", "ui-serif", "ui-rounded", "Impact", "Hiragino Sans"] {
      for weight in [600, 700, 900] {
        #expect(
          try await synthesis(of: "Ha", style: "font-family: \(family); font-weight: \(weight)").allSatisfy { $0 == nil },
          "\(family) \(weight)")
      }
    }
  }

  @Test("the descriptors of @font-face say whether its font is bold, and not the font")
  func boldFontFaces() async throws {
    func isSynthesized(_ source: String, _ descriptors: String, weight: Int) async throws -> Bool {
      try await synthesis(
        #"<style>@font-face { font-family: F; src: local("\#(source)"); \#(descriptors) }</style>"#
          + #"<text id="t" font-size="100" font-family="F" font-weight="\#(weight)">H</text>"#
      ).allSatisfy { $0 != nil }
    }
    #expect(try await isSynthesized("Papyrus", "", weight: 700))
    #expect(try await !isSynthesized("Papyrus", "", weight: 500))
    #expect(try await isSynthesized("Papyrus", "font-weight: 500", weight: 700))
    #expect(try await !isSynthesized("Papyrus", "font-weight: 600", weight: 900))
    #expect(try await !isSynthesized("Papyrus", "font-weight: 100 900", weight: 700))
    #expect(try await isSynthesized("Helvetica-Bold", "", weight: 700))
  }

  @Test("a synthesized bold glyph is one outline, which has no lines inside it")
  func boldOutline() async throws {
    // The outline of a glyph of one stroke stays one contour.
    let path = try await outline("l", style: "font-family: Hiragino Maru Gothic ProN; font-weight: bold")
    var contours = 0
    path.applyWithBlock { if $0.pointee.type == .moveToPoint { contours += 1 } }
    #expect(contours == 1)
  }

  @Test("The stroke of a glyph made bold has no gaps", arguments: [("Papyrus", "Hag"), ("Chalkduster", "ABab")])
  func boldOutlineWithoutGaps(name: String, characters: String) throws {
    let font = CTFontCreateWithName(name as CFString, BoldOutlines.size, nil)
    // Without the font, Core Text gives another one.
    try #require(CTFontCopyFamilyName(font) as String == name)
    for character in characters {
      var unit = try #require(character.utf16.first)
      var glyph = CGGlyph()
      try #require(CTFontGetGlyphsForCharacters(font, &unit, &glyph, 1))
      let letter = try #require(CTFontCreatePathForGlyph(font, glyph, nil))
      // As thick as at a size of 32.
      let outline = BoldOutlines().outline(of: letter, emboldening: BoldOutlines.size * 0.03279)
      #expect(try unstrokedEdgePixels(of: outline) == 0, "\(character)")
    }
  }

  /// The number of pixels at the edge of the area of a path that a line along the path doesn't cover.
  private func unstrokedEdgePixels(of path: CGPath) throws -> Int {
    let (side, scale) = (1400, CGFloat(8))
    func covered(by draw: (CGContext) -> Void) throws -> [Bool] {
      let context = try #require(
        CGContext(
          data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
      context.setShouldAntialias(false)
      context.setFillColor(gray: 1, alpha: 1)
      context.setStrokeColor(gray: 1, alpha: 1)
      context.translateBy(x: 300, y: 400)
      context.scaleBy(x: scale, y: scale)
      context.addPath(path)
      draw(context)
      let data = try #require(context.data).assumingMemoryBound(to: UInt8.self)
      return UnsafeBufferPointer(start: data, count: side * side).map { $0 > 0 }
    }
    let area = try covered { $0.fillPath() }
    let line = try covered {
      $0.setLineWidth(16 / scale)
      $0.strokePath()
    }
    return (side..<side * (side - 1)).count { pixel in
      area[pixel] && !line[pixel]
        && !(area[pixel - 1] && area[pixel + 1] && area[pixel - side] && area[pixel + side])
    }
  }

  @Test("the outlines of bold glyphs are kept, and no more than the capacity")
  func boldOutlineCache() {
    let cache = BoldOutlines()
    func square(_ size: Int) -> CGPath { CGPath(rect: CGRect(x: 0, y: 0, width: size, height: 10), transform: nil) }
    let outline = cache.outline(of: square(10), emboldening: 2)
    #expect(outline.boundingBoxOfPath == CGRect(x: -1, y: -1, width: 12, height: 12))
    #expect(cache.outline(of: square(10), emboldening: 2) === outline)
    #expect(cache.count == 1)
    #expect(cache.outline(of: square(10), emboldening: 4).boundingBoxOfPath.width == 14)
    #expect(cache.count == 2)
    for size in 0..<BoldOutlines.capacity { _ = cache.outline(of: square(100 + size), emboldening: 2) }
    #expect(cache.count <= BoldOutlines.capacity)
  }

  @Test("synthesized glyphs are the same at any scale", arguments: ["font-weight: bold", "font-style: italic"])
  func scale(style: String) async throws {
    let style = "font-size: 12px; font-family: Papyrus; " + style
    let path = try await outline("H", style: style)
    let synthesis = try #require(try await synthesis(of: "H", style: style).first ?? nil)
    for scale in [2.0, 3, 10] {
      expectSame(try await outline("H", style: style, scale: scale), path, within: 0.05)
      // The outlines that are kept are for every scale.
      let scaled = try #require(try await self.synthesis(of: "H", style: style, scale: scale).first ?? nil)
      #expect(scaled.emboldening == synthesis.emboldening)
    }
  }

  @Test(
    "font-synthesis chooses what is synthesized, and is inherited",
    arguments: [
      ("", true, true), ("font-synthesis: none", false, false), ("font-synthesis: weight", false, true),
      ("font-synthesis: style", true, false), ("font-synthesis: STYLE Weight", true, true),
      ("font-synthesis: oblique-only weight", false, true), ("font-synthesis: small-caps position", false, false),
      ("font-synthesis-weight: none", true, false), ("font-synthesis-style: none", false, true),
      ("font-synthesis-style: oblique-only", false, true),
      // Values that aren't valid.
      ("font-synthesis: weight weight", true, true), ("font-synthesis: none weight", true, true),
      ("font-synthesis: style oblique-only", true, true), ("font-synthesis: auto", true, true),
      // The shorthand `font` doesn't reset it.
      ("font-synthesis: none; font: italic bold 20px Papyrus", false, false),
    ])
  func fontSynthesis(style: String, isSlanted: Bool, isBold: Bool) async throws {
    let glyphs = try await synthesis(
      #"<g style="\#(style)"><text id="t" font-family="Papyrus" font-style="italic" font-weight="bold">H</text></g>"#)
    #expect(glyphs.map { ($0?.slant ?? 0) != 0 } == [isSlanted])
    #expect(glyphs.map { ($0?.emboldening ?? 0) != 0 } == [isBold])
  }

  @Test("oblique-only slants oblique text, and gives italic text no oblique face of @font-face")
  func obliqueOnly() async throws {
    #expect(
      try await synthesis(of: "H", style: "font: oblique 20px Papyrus; font-synthesis-style: oblique-only")
        .allSatisfy { $0 != nil })
    func outline(_ style: String) async throws -> CGPath {
      try await self.outline(
        #"<style>@font-face { font-family: F; src: local("Papyrus") }"#
          + #"@font-face { font-family: F; src: local("Helvetica"); font-style: oblique }</style>"#
          + #"<text id="t" font-size="100" font-family="F" style="\#(style)">H</text>"#)
    }
    let upright = try await outline("")
    let oblique = try await outline("font-style: oblique")
    #expect(upright != oblique)
    #expect(try await outline("font-style: italic") == oblique)
    #expect(try await outline("font-style: italic; font-synthesis-style: oblique-only") == upright)
    #expect(try await outline("font-style: oblique; font-synthesis-style: oblique-only") == oblique)
  }
}
