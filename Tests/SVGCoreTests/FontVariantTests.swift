import CoreGraphics
import CoreText
import Foundation
import Testing

@testable import SVGCore

@Suite("Kerning, font-variant and font-feature-settings")
struct FontVariantTests {
  private func geometry(_ content: String) async throws -> [CharacterGeometry?] {
    let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="400" height="400">\#(content)</svg>"#
    let base = await SVGParser.parse(data: Data(svg.utf8)).resolvingExternalStyleSheets(loader: .none)
    let text = try #require(base["t"] as? SVGTextElement)
    let bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
    let context = ResolveContext(base: base, viewPort: bounds, scale: 1, viewBox: bounds)
    return try #require(text.characterGeometry(of: nil, in: context)).characters
  }

  private func geometry(_ text: String, _ style: String, attributes: String = "") async throws -> [CharacterGeometry?] {
    try await geometry(#"<text id="t" font-size="100" \#(attributes) style="\#(style)">\#(text)</text>"#)
  }

  /// The advance of a whole text, in a font of 100 pixels.
  private func width(_ text: String, _ style: String, attributes: String = "") async throws -> CGFloat {
    let characters = try await geometry(text, style, attributes: attributes).compactMap(\.self)
    return try #require(characters.last).end.x - #require(characters.first).start.x
  }

  private func outline(_ text: String, _ style: String, attributes: String = "") async throws -> CGRect {
    let svg =
      #"<svg xmlns="http://www.w3.org/2000/svg" width="400" height="400"><text id="t" font-size="100" \#(attributes) style="\#(style)">\#(text)</text></svg>"#
    let base = await SVGParser.parse(data: Data(svg.utf8)).resolvingExternalStyleSheets(loader: .none)
    let element = try #require(base["t"] as? SVGTextElement)
    let bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
    let context = ResolveContext(base: base, viewPort: bounds, scale: 1, viewBox: bounds)
    return try #require(element.path(in: context)).boundingBoxOfPath
  }

  @Test(
    "text is as wide as browsers have it",
    arguments: [
      ("AVA", "", 185.35), ("AVA", "font-kerning: none", 200.1), ("AVA", "font-kerning: normal", 185.35),
      ("AVA", "letter-spacing: 10px", 215.35), ("AVA", "font-kerning: none; letter-spacing: 10px", 230.1),
      ("AVA", "font-feature-settings: 'kern' 0", 200.1),
      ("AVA", "font-kerning: none; font-feature-settings: 'kern'", 185.35),
      ("AVA", "font-kerning: none; font: 100px Helvetica", 185.35),
      ("AVA", "font-feature-settings: 'kern' 0; font: 100px Helvetica", 185.35),
      ("office", "", 239.01), ("office", "letter-spacing: 10px", 297.26),
      ("office", "letter-spacing: 10px; font-feature-settings: 'liga'", 289.01),
      ("office", "letter-spacing: 10px; font-variant-ligatures: common-ligatures", 297.26),
      ("office", "font-variant-ligatures: none", 237.26),
      ("office", "font-variant-ligatures: no-common-ligatures", 237.26),
      ("office", "font-variant: none", 237.26), ("office", "word-spacing: 10px", 239.01),
      ("office", "font-variant-ligatures: none; font-feature-settings: 'liga'", 239.01),
      ("text", "font-variant: small-caps", 178.9), ("text", "font-variant-caps: small-caps", 178.9),
      ("text", "font: small-caps 100px Helvetica", 178.9),
      ("text", "font-variant: small-caps; letter-spacing: 10%", 218.9), ("a1.", "font-variant: small-caps", 130.09),
      ("ß", "font-variant: small-caps", 93.38), ("ß", "font-variant: small-caps; letter-spacing: 10px", 103.38),
      ("1.", "font-variant: all-small-caps", 83.4), ("TEXT", "font-variant: all-small-caps", 178.9),
      ("TEXT", "font-variant: unicase", 178.9),
    ])
  func widths(text: String, style: String, expected: Double) async throws {
    let width = try await width(text, "font-family: Helvetica; \(style)")
    #expect(abs(width - expected) < 0.1, "\(width)")
  }

  @Test("the capitals of the font are used where it has them, and none are synthesized where font-synthesis forbids it")
  func capitals() async throws {
    #expect(abs(try await width("text", "font-family: Avenir Next; font-variant: small-caps") - 185.9) < 0.2)
    let plain = try await width("text", "font-family: Helvetica")
    for style in ["font-synthesis: none", "font-synthesis-small-caps: none", "font-feature-settings: 'smcp' 0"] {
      let width = try await width("text", "font-family: Helvetica; font-variant: small-caps; \(style)")
      #expect(abs(width - plain) < 0.01, "\(style)")
    }
    let titling = try await width("text", "font-family: Helvetica; font-variant: titling-caps")
    #expect(abs(titling - plain) < 0.01)
  }

  @Test("the small capitals of a font change its digits, also where no letters are next to them")
  func digitsOfSmallCapitals() async throws {
    let style = "font-family: Avenir Next; font-variant: small-caps"
    let alone = try await width("1.", style)
    let plain = try await width("1.", "font-family: Avenir Next")
    #expect(alone < plain - 1)
    #expect(abs(try await width("a1.", style) - width("a", style) - alone) < 0.1)
    #expect(abs(try await width("a 1.", "\(style); word-spacing: 10px") - width("a 1.", style) - 10) < 0.1)
  }

  @Test("the capital letters follow the language of the text")
  func language() async throws {
    let style = "font-family: Helvetica; font-variant: small-caps"
    let turkish = try await outline("i", style, attributes: #"lang="tr""#)
    let english = try await outline("i", style, attributes: #"lang="en""#)
    #expect(turkish.height > english.height + 5)
  }

  @Test("small capitals keep the height of the line of their font")
  func smallCapitalHeight() async throws {
    let plain = try #require(try await geometry("text", "font-family: Helvetica").first ?? nil)
    let small = try #require(try await geometry("text", "font-family: Helvetica; font-variant: small-caps").first ?? nil)
    #expect(abs(plain.ascent.y - small.ascent.y) < 0.01 && abs(plain.corners[0].y - small.corners[0].y) < 0.01)
  }

  @Test("the features of numbers and positions change the glyphs of the fonts that have them")
  func numbers() async throws {
    #expect(abs(try await width("1111", "font-family: Avenir Next; font-variant-numeric: oldstyle-nums") - 154) < 0.6)
    #expect(abs(try await width("1111", "font-family: system-ui", attributes: #"font-variant="tabular-nums""#) - 241.8) < 1)
    #expect(abs(try await width("12", "font-family: Avenir Next; font-variant-position: super") - 74) < 0.6)
    let plain = try await width("12", "font-family: Helvetica")
    #expect(abs(try await width("12", "font-family: Helvetica; font-variant-position: super") - plain) < 0.01)
  }

  @Test(
    "the features reach the fonts that draw the characters that the font of the element doesn't have",
    // The text is Japanese, as other fonts draw the brackets in other languages.
    arguments: [("Helvetica", 190.1), ("Hiragino Sans", 190.7)])
  func proportional(family: String, expected: Double) async throws {
    let style = "font-family: \(family)"
    #expect(abs(try await width("「ア」", style, attributes: #"lang="ja""#) - 300) < 0.1)
    for setting in ["font-feature-settings: 'palt'", "font-kerning: normal", "font-kerning: none; font-feature-settings: 'palt'"] {
      let tight = try await width("「ア」", "\(style); \(setting)", attributes: #"lang="ja""#)
      #expect(abs(tight - expected) < 0.2, "\(setting) \(tight)")
      let spaced = try await width("「ア」", "\(style); \(setting); letter-spacing: 10px", attributes: #"lang="ja""#)
      #expect(abs(spaced - expected - 30) < 0.2, "\(setting) \(spaced)")
    }
    // The opening bracket starts at the start of the text, without the space at its left.
    let characters = try await geometry("「ア」", "\(style); font-feature-settings: 'palt'", attributes: #"lang="ja""#).compactMap(\.self)
    #expect(characters.count == 3)
    #expect(abs(characters[0].start.x) < 0.01)
    #expect(abs(characters[0].end.x - 50) < 0.1)
    #expect(abs(characters[1].start.x - characters[0].end.x) < 0.01)
    #expect(abs(characters[2].start.x - characters[1].end.x) < 0.01)
    let plain = try await outline("「", style, attributes: #"lang="ja""#)
    let moved = try await outline("「", "\(style); font-feature-settings: 'palt'", attributes: #"lang="ja""#)
    #expect(abs(plain.minX - 50 - moved.minX) < 0.1)
    // Each character that has a position starts there.
    let placed = try await outline("「「", "\(style); font-feature-settings: 'palt'", attributes: #"lang="ja" x="0 200""#)
    #expect(abs(placed.maxX - 200 - moved.maxX) < 0.1)
  }

  @Test("only font-variant is a presentation attribute")
  func attributes() async throws {
    let style = "font-family: Helvetica"
    #expect(abs(try await width("AVA", style, attributes: #"font-kerning="none" kerning="0""#) - 185.35) < 0.1)
    #expect(abs(try await width("text", style, attributes: #"font-variant="small-caps""#) - 178.9) < 0.1)
    let plain = try await width("text", style)
    for attribute in [
      #"font-variant-caps="small-caps""#, #"font-feature-settings="'liga' 0""#, #"font-variant="small-caps normal""#,
      #"font-variant="small-caps unicase""#, #"font-variant="none small-caps""#,
    ] {
      #expect(abs(try await width("text", style, attributes: attribute) - plain) < 0.01, "\(attribute)")
    }
  }

  @Test("the values are inherited, and those of each element shape its characters")
  func inheritance() async throws {
    let style = "font-family: Helvetica; font-variant: small-caps"
    func width(_ content: String) async throws -> CGFloat {
      try #require(try await geometry(#"<text id="t" font-size="100" style="\#(style)">\#(content)</text>"#).last ?? nil).end.x
    }
    #expect(abs(try await width("<tspan>text</tspan>") - 178.9) < 0.1)
    let plain = try await self.width("text", "font-family: Helvetica")
    #expect(abs(try await width(#"<tspan font-variant="normal">text</tspan>"#) - plain) < 0.1)
  }

  @Test("font-feature-settings keeps the last value of each tag, in the order of the tags")
  func settings() {
    func parse(_ text: String) -> [FontFeatureSetting]? { FontFeatureSettingsProperty.parse(text, origin: .css) }
    #expect(parse("normal") == [])
    #expect(
      parse("'smcp' on, \"liga\" 0, 'smcp' 2, 'aalt'")
        == [.init(tag: "aalt", value: 1), .init(tag: "liga", value: 0), .init(tag: "smcp", value: 2)])
    for text in ["", "liga", "'lig'", "'liga' -1", "'liga' 1.5", "'liga',", "'liga' 1 2", "normal, 'liga'", "'ligaé'"] {
      #expect(parse(text) == nil, "\(text)")
    }
  }

  @Test("the proportional forms of vertical text move the glyphs up, and the next glyphs follow them")
  func verticalProportional() async throws {
    let style = "font-family: Helvetica; writing-mode: vertical-rl"
    for setting in ["font-feature-settings: 'vpal'", "font-kerning: normal"] {
      let characters = try await geometry("「ア」", "\(style); \(setting)", attributes: #"lang="ja""#).compactMap(\.self)
      #expect(characters.count == 3)
      #expect(abs(characters[0].end.y - 50) < 0.1, "\(characters[0].end)")
      #expect(abs(characters[1].end.y - 142.1) < 0.1, "\(characters[1].end)")
      #expect(abs(characters[2].end.y - 192.1) < 0.1, "\(characters[2].end)")
      let plain = try await outline("「", style, attributes: #"lang="ja""#)
      let moved = try await outline("「", "\(style); \(setting)", attributes: #"lang="ja""#)
      #expect(abs(plain.minY - 50 - moved.minY) < 0.1 && abs(plain.minX - moved.minX) < 0.1)
    }
  }

  @Test("the East Asian values choose the glyphs and the widths of a font")
  func eastAsian() async throws {
    let style = "font-family: Hiragino Sans"
    let plain = try await width("ア", style)
    #expect(plain - (try await width("ア", "\(style); font-variant-east-asian: proportional-width")) > 3)
    let standard = try await outline("辻", style)
    let jis90 = try await outline("辻", "\(style); font-variant: jis90")
    #expect(standard != jis90)
  }
}
