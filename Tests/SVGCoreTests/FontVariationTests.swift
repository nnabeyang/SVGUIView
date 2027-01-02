import CoreGraphics
import CoreText
import Foundation
import Testing

@testable import SVGCore

@Suite("font-variation-settings and the descriptors that change a font")
struct FontVariationTests {
  /// A document with a text `t`, after its layout can find the fonts of its rules.
  private func document(_ content: String, css: String = "") async -> SVGBaseContext {
    let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="400" height="400"><style>\#(css)</style>\#(content)</svg>"#
    return await SVGParser.parse(data: Data(svg.utf8)).resolvingExternalStyleSheets(loader: .none)
  }

  private func context(_ base: SVGBaseContext, scale: CGFloat = 1) -> ResolveContext {
    let bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
    return ResolveContext(base: base, viewPort: bounds, scale: scale, viewBox: bounds)
  }

  /// The computed value of a property of an element as text.
  private func value(_ property: String, of id: String = "t", in base: SVGBaseContext) throws -> String {
    let element = try #require(base[id])
    return try #require(base.computedValue(of: property, for: element.base.elementID))
  }

  private func rule(_ descriptors: String) throws -> FontFaceRule {
    try #require(StyleSheetSources.Sheet(css: "@font-face { font-family: a; src: local(b); \(descriptors) }").fontFaces.first)
  }

  // MARK: Values

  /// Values that are valid, as browsers write them.
  static let valid = [
    ("normal", "normal"), ("NORMAL", "normal"), ("'wght' 900", #""wght" 900"#),
    ("'wght' 900.50, 'ital' 1, 'wght' 1", #""ital" 1, "wght" 1"#), ("'WGHT' -1e2", #""WGHT" -100"#),
    ("'wght' calc(450 * 2)", #""wght" 900"#), (#"'a"b\\' 1"#, #""a\"b\\" 1"#),
  ]
  static let invalid = [
    "'wght'", "'wgh' 1", "'wghtt' 1", "'wgh\u{E9}' 1", "wght 1", "'wght' 1 'wdth' 2", "'wght' 1,", "'wght' 1px", "'wght' 1%",
    "'wght' calc(1px)", "'wght' on", "normal, 'wght' 1", "auto", "",
  ]

  @Test("a declaration takes tags with numbers", arguments: valid)
  func values(text: String, expected: String) async throws {
    let base = await document("<text id=\"t\">a</text>", css: "#t { font-variation-settings: \(text) }")
    #expect(try value("font-variation-settings", in: base) == expected)
    #expect(try CSSText.fontVariationSettings(rule("font-variation-settings: \(text)").variationSettings) == expected)
  }

  @Test("a value that isn't valid leaves the inherited one", arguments: invalid)
  func invalidValues(text: String) async throws {
    let css = "g { font-variation-settings: 'wdth' 5 } #t { font-variation-settings: \(text) }"
    let base = await document("<g><text id=\"t\">a</text></g>", css: css)
    #expect(try value("font-variation-settings", in: base) == #""wdth" 5"#)
    #expect(try rule("font-variation-settings: \(text)").variationSettings.isEmpty)
  }

  @Test("the property isn't an attribute, and font resets it")
  func attributeAndShorthand() async throws {
    let base = await document(
      #"""
      <text id="a" font-variation-settings="'wght' 900">a</text>
      <g style="font-variation-settings: 'wght' 900"><text id="t" style="font: 10px serif">a</text></g>
      """#)
    #expect(try value("font-variation-settings", of: "a", in: base) == "normal")
    #expect(try value("font-variation-settings", in: base) == "normal")
  }

  @Test("settings are interpolated between lists of the same axes")
  func interpolation() async throws {
    let resolver = StyleResolver(style: .initial, parent: .initial, root: .initial)
    func between(_ from: String, _ to: String) throws -> String {
      let from = try #require(FontVariationSetting.parse(from))
      let to = try #require(FontVariationSetting.parse(to))
      return CSSText.fontVariationSettings(
        FontVariationSettingsProperty.interpolated(from, to, progress: 0.25, in: resolver))
    }
    #expect(try between("'wght' 100, 'wdth' 50", "'wdth' 100, 'wght' 300") == #""wdth" 62.5, "wght" 150"#)
    #expect(try between("'wght' 100", "'wdth' 100") == #""wght" 100"#)
    #expect(try between("normal", "'wght' 300") == "normal")
  }

  @Test(
    "size-adjust takes percentages that aren't negative",
    arguments: [
      ("100%", 1.0), ("0%", 0), ("150%", 1.5), ("calc(100% + 50%)", 1.5), ("calc(10% - 20%)", 0), ("-50%", nil), ("200", nil),
      ("calc(2)", nil), ("50% 50%", nil), ("normal", nil), ("calc(infinity * 1%)", nil),
    ] as [(String, Double?)])
  func sizeAdjustDescriptor(text: String, expected: Double?) throws {
    #expect(abs(try rule("size-adjust: \(text)").sizeAdjust - (expected ?? 1)) < 1e-6)
  }

  // MARK: Drawing

  /// The bounds of the bars of a text in ``AxisBarFont``, 1000 pixels large, whose bars are 100 wide and 700 high.
  private func bars(_ descriptors: String, _ style: String, font: AxisBarFont = .all, text: String = "II") async throws -> [CGRect] {
    let css = "@font-face { font-family: bar; src: url(\(font.url)); \(descriptors) }"
    let base = await document(#"<text id="t" style="font: 1000px bar; \#(style)">\#(text)</text>"#, css: css)
    let element = try #require(base["t"] as? SVGTextElement)
    guard let path = element.path(in: context(base)) else { return [] }
    // The bars can overlap, so each is a subpath of its own.
    var bars = [CGMutablePath]()
    path.applyWithBlock { element in
      let point = element.pointee.points[0]
      switch element.pointee.type {
      case .moveToPoint:
        bars.append(CGMutablePath())
        bars[bars.count - 1].move(to: point)
      case .addLineToPoint:
        bars[bars.count - 1].addLine(to: point)
      default:
        break
      }
    }
    return bars.map(\.boundingBoxOfPath).sorted { $0.minX < $1.minX }
  }

  /// How wide the first bar is, and how far the second one is from it.
  private func shape(_ descriptors: String, _ style: String, font: AxisBarFont = .wght) async throws -> [Int] {
    let bars = try await bars(descriptors, style, font: font)
    try #require(bars.count == 2)
    return [bars[0].width, bars[1].minX - bars[0].minX].map { Int($0.rounded()) }
  }

  @Test("the settings of the text come after the ones of the rule and the weight")
  func precedence() async throws {
    let light = try await shape("", "font-weight: 100")
    let heavy = try await shape("", "font-weight: 800")
    #expect(light != heavy)
    #expect(try await shape("", "font-variation-settings: 'wght' 800") == heavy)
    #expect(try await shape("font-weight: 400", "font-variation-settings: 'wght' 800") == heavy)
    #expect(try await shape("", "font-weight: 800; font-variation-settings: 'wght' 100") == light)
    #expect(try await shape("font-variation-settings: 'wght' 800", "") == heavy)
    #expect(try await shape("font-weight: 100 900; font-variation-settings: 'wght' 800", "font-weight: 100") == heavy)
    #expect(try await shape("font-variation-settings: 'wght' 800", "font-variation-settings: 'wght' 100") == light)
  }

  @Test("a value is clamped to the axis, and the other axes and unknown ones don't change")
  func axes() async throws {
    let heaviest = try await shape("", "font-weight: 900")
    #expect(try await shape("", "font-variation-settings: 'wght' 5000") == heaviest)
    #expect(try await shape("", "font-weight: 900; font-variation-settings: 'wdth' 75, 'WGHT' 100") == heaviest)
    let wide = try await shape("font-weight: 400", "font-stretch: 150%", font: .all)
    #expect(try await shape("font-weight: 400", "font-stretch: 150%; font-variation-settings: 'XXXX' 1", font: .all) == wide)
    // The rule keeps the width, and the settings of the text change only the weight.
    let both = try await shape("", "font-stretch: 150%; font-weight: 200", font: .all)
    #expect(try await shape("", "font-stretch: 150%; font-variation-settings: 'wght' 200", font: .all) == both)
  }

  @Test("the settings don't change which faces are synthesized")
  func synthesis() async throws {
    func emboldening(_ family: String, _ style: String, css: String = "") async throws -> CGFloat {
      let base = await document(#"<text id="t" style="font: bold 100px \#(family); \#(style)">I</text>"#, css: css)
      let text = try #require(base["t"] as? SVGTextElement)
      return (try #require(text.glyphSyntheses(in: context(base))).first ?? nil)?.emboldening ?? 0
    }
    let css = "@font-face { font-family: bar; src: url(\(AxisBarFont.wght.url)); font-weight: 400 }"
    #expect(try await emboldening("bar", "", css: css) > 0)
    #expect(try await emboldening("bar", "font-variation-settings: 'wght' 900", css: css) > 0)
    for settings in ["'wght' 1", "'wght' 1.95"] {
      #expect(
        try await emboldening("Skia", "font-variation-settings: \(settings)") == emboldening("Skia", ""), "\(settings)")
    }
  }

  // MARK: size-adjust

  @Test("size-adjust scales the glyphs and their advances, and not em or percentages")
  func sizeAdjust() async throws {
    let plain = try await bars("", "")
    let half = try await bars("size-adjust: 50%", "")
    for (a, b) in zip(plain, half) {
      #expect(abs(b.minX - a.minX / 2) < 0.1 && abs(b.width - a.width / 2) < 0.1 && abs(b.height - a.height / 2) < 0.1)
      #expect(abs(a.maxY - b.maxY) < 0.1, "they stand on the same baseline")
    }
    for spacing in ["0.2em", "20%"] {
      let spaced = try await bars("size-adjust: 50%", "letter-spacing: \(spacing)")
      #expect(abs(spaced[1].minX - half[1].minX - 200) < 0.1, "\(spacing)")
    }
    // `ex` is a metric of the font, so it's scaled too.
    func x(_ descriptors: String) async throws -> CGFloat {
      let css = "@font-face { font-family: bar; src: url(\(AxisBarFont.all.url)); \(descriptors) }"
      let base = await document(#"<text id="t" x="1ex" style="font: 100px bar">I</text>"#, css: css)
      let text = try #require(base["t"] as? SVGTextElement)
      return try #require(text.characterGeometry(of: nil, in: context(base).styled(by: text))?.characters.first??.start.x)
    }
    let (plainEx, halfEx) = (try await x(""), try await x("size-adjust: 50%"))
    #expect(plainEx > 0 && abs(halfEx * 2 - plainEx) < 0.01)
  }

  @Test("font-size-adjust measures the scaled font")
  func sizeAdjusts() async throws {
    let plain = try await bars("", "")
    let double = try await bars("size-adjust: 200%", "")
    let number = "font-size-adjust: cap-height 0.35"
    #expect(try await bars("size-adjust: 200%", number).map(\.height) == bars("", number).map(\.height))
    let fromFont = try await bars("size-adjust: 200%", "font-size-adjust: from-font")
    #expect(abs(fromFont[0].height - double[0].height) < 0.1)
    #expect(abs(fromFont[0].height - plain[0].height * 2) < 0.1)
  }

  @Test("the fonts that Core Text finds for other characters keep the size", arguments: [1.0, 2])
  func fallbackFonts(scale: CGFloat) async throws {
    func advances(_ descriptors: String, _ style: String = "") async throws -> [CGFloat] {
      let css = #"@font-face { font-family: x; src: local("Helvetica"); \#(descriptors) }"#
      let base = await document(
        #"<text id="t" xml:lang="ja" style="font: 100px x; \#(style)">x水</text>"#, css: css)
      let element = try #require(base["t"] as? SVGTextElement)
      let geometry = try #require(element.characterGeometry(of: nil, in: context(base, scale: scale)))
      return try geometry.characters.map {
        let character = try #require($0)
        return character.end.x - character.start.x
      }
    }
    let plain = try await advances("")
    for style in ["", "font-feature-settings: 'liga' 0"] {
      let half = try await advances("size-adjust: 50%", style)
      #expect(abs(half[0] - plain[0] / 2) < 0.01)
      #expect(abs(half[1] - plain[1]) < 0.01)
    }
  }

  @Test("a font of the size 0 isn't drawn")
  func zero() async throws {
    #expect(try await bars("size-adjust: 0%", "").isEmpty)
  }

  @Test("huge and tiny values don't crash", arguments: ["1e30", "1e-30", "-1e38"])
  func extremes(value: String) async throws {
    _ = try await bars("size-adjust: \(value)%", "font-variation-settings: 'wght' \(value)")
  }
}
