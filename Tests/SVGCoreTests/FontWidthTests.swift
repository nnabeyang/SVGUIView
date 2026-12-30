import CoreGraphics
import CoreText
import Foundation
import Testing

@testable import SVGCore

@Suite("Widths of fonts and the axes of variable fonts")
struct FontWidthTests {
  /// A document with a text `t` in a group, after its layout can find the fonts of its rules.
  private func document(_ content: String, css: String = "") async -> SVGBaseContext {
    let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="400" height="400"><style>\#(css)</style>\#(content)</svg>"#
    return await SVGParser.parse(data: Data(svg.utf8)).resolvingExternalStyleSheets(loader: .none)
  }

  private func width(_ content: String, css: String = "") async throws -> Double {
    try #require(await document(content, css: css)["t"]).style.fontStretch
  }

  private func fontName(_ style: String) async throws -> String {
    let base = await document(#"<text id="t" style="\#(style)">H</text>"#)
    let context = ResolveContext(
      base: base, viewPort: CGRect(x: 0, y: 0, width: 400, height: 400), scale: 1,
      viewBox: CGRect(x: 0, y: 0, width: 400, height: 400))
    let element = try #require(base["t"])
    return CTFontCopyPostScriptName(try #require(element.style.font.ctFont(context: context))) as String
  }

  // MARK: Values

  @Test(
    "an attribute and a declaration take the keywords and percentages that aren't negative",
    arguments: [
      ("ultra-condensed", 50.0), ("extra-condensed", 62.5), ("condensed", 75), ("semi-condensed", 87.5), ("normal", 100),
      ("semi-expanded", 112.5), ("expanded", 125), ("extra-expanded", 150), ("ultra-expanded", 200), ("CONDENSED", 75),
      ("50.5%", 50.5), ("0%", 0), (" 90% ", 90), ("99999%", 99999), ("calc(50% + 10%)", 60), ("calc(10% - 20%)", 0),
    ])
  func values(text: String, expected: Double) async throws {
    #expect(try await width(#"<text id="t" font-stretch="\#(text)">a</text>"#) == expected)
    #expect(try await width(#"<text id="t" style="font-stretch: \#(text)">a</text>"#) == expected)
    #expect(try await width(#"<text id="t" style="font-width: \#(text)">a</text>"#) == expected)
  }

  @Test(
    "a value that isn't valid leaves the inherited one",
    arguments: ["narrower", "wider", "75", "-1%", "calc(75)", "0x10%", "condensed 75%", "auto", ""])
  func invalidValues(text: String) async throws {
    #expect(try await width(#"<g font-stretch="150%"><text id="t" font-stretch="\#(text)">a</text></g>"#) == 150)
    #expect(try await width(#"<g font-stretch="150%"><text id="t" style="font-stretch: \#(text)">a</text></g>"#) == 150)
  }

  @Test("font-width isn't an attribute")
  func widthAttribute() async throws {
    #expect(try await width(#"<text id="t" font-width="75%">a</text>"#) == 100)
  }

  @Test("the later of the two names wins")
  func names() async throws {
    #expect(try await width(#"<text id="t" style="font-width: 75%; font-stretch: 50%">a</text>"#) == 50)
    #expect(try await width(#"<text id="t" style="font-stretch: 50%; font-width: 75%">a</text>"#) == 75)
  }

  @Test(
    "the shorthand font takes the keywords, and sets the normal width without one",
    arguments: [
      ("20px a", 100.0), ("condensed 20px a", 75), ("italic EXPANDED bold 20px a", 125), ("75% 20px a", 150),
      ("condensed expanded 20px a", 150), ("caption", 100),
    ])
  func shorthand(text: String, expected: Double) async throws {
    #expect(try await width(#"<text id="t" style="font-stretch: 150%; font: \#(text)">a</text>"#) == expected)
  }

  @Test("animations interpolate the percentages")
  func animation() async throws {
    let css = "@keyframes k { from { font-width: 50% } to { font-stretch: 100% } } #t { animation: k 2s linear }"
    let base = await document(#"<text id="t">a</text>"#, css: css)
    let style = try #require(base.at(time: 1).root?.elements.first { $0.base.id == "t" }?.style)
    #expect(style.fontStretch == 75)
    #expect(style.serializedValue(of: "font-stretch") == "75%")
    #expect(style.serializedValue(of: "font-width") == "75%")
  }

  // MARK: Faces of families

  @Test("the face of the nearest width is chosen, narrower ones first up to the normal width, and wider ones after it")
  func faceOfWidth() throws {
    func face(_ name: String, _ width: Double) -> DocumentFonts.Face {
      DocumentFonts.Face(
        family: "test", weight: 400...400, width: width...width, style: .normal,
        descriptor: CTFontDescriptorCreateWithNameAndSize(name as CFString, 0))
    }
    let fonts = DocumentFonts(faces: [face("Helvetica-Light", 75), face("Helvetica", 100), face("Helvetica-Bold", 125)])
    for (width, expected) in [
      (50.0, "Helvetica-Light"), (75, "Helvetica-Light"), (80, "Helvetica-Light"), (99, "Helvetica-Light"),
      (100, "Helvetica"), (101, "Helvetica-Bold"), (99999, "Helvetica-Bold"), (0, "Helvetica-Light"),
    ] {
      let request = FontSelectionRequest(weight: .normalWeightValue, width: FontSelectionValue(width))
      let font = try #require(fonts.font(family: "test", request: request, size: 10))
      #expect(CTFontCopyPostScriptName(font.font) as String == expected, "\(width)")
    }
  }

  @Test(
    "a family of the system gives its condensed face",
    arguments: [
      ("20px American Typewriter", "AmericanTypewriter"), ("condensed 20px American Typewriter", "AmericanTypewriter-Condensed"),
      ("bold condensed 20px American Typewriter", "AmericanTypewriter-CondensedBold"),
      ("expanded 20px American Typewriter", "AmericanTypewriter"), ("ultra-condensed 20px Papyrus", "Papyrus-Condensed"),
      // The width comes before the weight.
      ("condensed 20px Helvetica Neue", "HelveticaNeue-CondensedBold"),
    ])
  func systemFamily(font: String, expected: String) async throws {
    #expect(try await fontName("font: \(font)") == expected)
  }

  @Test("the font of the system has the width on its axis")
  func systemFont() async throws {
    func advance(_ style: String) async throws -> CGFloat {
      let base = await document(#"<text id="t" style="font: 100px system-ui; \#(style)">HHHH</text>"#)
      let bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
      let context = ResolveContext(base: base, viewPort: bounds, scale: 1, viewBox: bounds)
      return try #require((base["t"] as? SVGTextElement)?.path(in: context)).boundingBoxOfPath.width
    }
    let normal = try await advance("")
    #expect(try await advance("font-stretch: 75%") < normal * 0.9)
    #expect(try await advance("font-stretch: 125%") > normal * 1.1)
  }

  @Test("a value of a font out of range is the nearest one")
  func selectionValues() {
    #expect(FontSelectionValue(62.5).double == 62.5)
    #expect(FontSelectionValue(1e9) == .maximumValue)
    #expect(FontSelectionValue(-1e9) == .minimumValue)
    #expect(SVGUIFont.Weight(rawValue: "-99999") == nil)
    #expect(SVGUIFont.Weight(rawValue: "0") == nil)
  }

  // MARK: Rules

  @Test(
    "a rule reads the widths and the angles of its font",
    arguments: [
      ("font-stretch: 75% 125%", 75.0...125.0), ("font-stretch: 125% 75%", 75...125), ("font-width: condensed", 75...75),
      ("font-stretch: condensed expanded", 75...125), ("font-stretch: 50%; font-width: 60%", 60...60),
      ("font-width: 60%; font-stretch: 50%", 50...50), ("font-stretch: auto", nil), ("font-stretch: -1%", nil),
      ("font-stretch: 50% 60% 70%", nil),
    ] as [(String, ClosedRange<Double>?)])
  func widthDescriptor(text: String, expected: ClosedRange<Double>?) throws {
    let rule = try #require(StyleSheetSources.Sheet(css: "@font-face { font-family: a; src: local(b); \(text) }").fontFaces.first)
    #expect(rule.width == expected ?? 100...100)
    #expect(rule.declaresWidth == (expected != nil))
  }

  @Test(
    "a rule reads the angles of its font",
    arguments: [
      ("normal", .normal), ("italic", .italic), ("oblique", .oblique(14...14)), ("oblique 5deg", .oblique(5...5)),
      ("oblique 20deg -10deg", .oblique(-10...20)), ("auto", nil), ("oblique 91deg", nil), ("italic 5deg", nil),
    ] as [(String, FontFaceRule.Style?)])
  func styleDescriptor(text: String, expected: FontFaceRule.Style?) throws {
    let rule = try #require(
      StyleSheetSources.Sheet(css: "@font-face { font-family: a; src: local(b); font-style: \(text) }").fontFaces.first)
    #expect(rule.style == expected ?? .normal)
    #expect(rule.declaresStyle == (expected != nil))
  }

  // MARK: Axes

  /// What a bar of ``AxisBarFont`` looks like.
  struct Bar: Equatable, CustomStringConvertible {
    var weight = 400
    var advance = 300
    /// The angle of the bar in degrees, to the right.
    var angle = 0
    var isItalic = false
    var isEmboldened = false

    var description: String { "\(weight) \(advance) \(angle)°\(isItalic ? " italic" : "")\(isEmboldened ? " bold" : "")" }
  }

  /// The bar that a text is drawn as, in a font whose rule has descriptors.
  private func bar(_ font: AxisBarFont, _ descriptors: String, _ style: String) async throws -> Bar {
    let css = "@font-face { font-family: bar; src: url(\(font.url)); \(descriptors) }"
    let base = await document(#"<text id="t" style="font: 1000px bar; \#(style)">II</text>"#, css: css)
    let bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
    let context = ResolveContext(base: base, viewPort: bounds, scale: 1, viewBox: bounds)
    let text = try #require(base["t"] as? SVGTextElement)
    let path = try #require(text.path(in: context))
    // The bars can overlap, so each is a subpath of its own.
    var bars = [[CGPoint]]()
    path.applyWithBlock { element in
      switch element.pointee.type {
      case .moveToPoint: bars.append([element.pointee.points[0]])
      case .addLineToPoint: bars[bars.count - 1].append(element.pointee.points[0])
      default: break
      }
    }
    let bar = try #require(bars.first)
    // The y-axis points down.
    let (bottom, top) = (bar.map(\.y).max()!, bar.map(\.y).min()!)
    let feet = bar.filter { abs($0.y - bottom) < 1 }.map(\.x)
    let heads = bar.filter { abs($0.y - top) < 1 }.map(\.x)
    let synthesis = try #require(text.glyphSyntheses(in: context)).first ?? nil
    let emboldening = (synthesis?.emboldening ?? 0) * 1000
    let width = feet.max()! - feet.min()! - emboldening
    return Bar(
      weight: Int((width < 99.5 ? 400 - (100 - width) * 5 : 400 + (width - 100) * 2.5).rounded()),
      advance: Int((bars[1].map(\.x).min()! - bar.map(\.x).min()!).rounded()),
      angle: Int((atan2(heads.min()! - feet.min()!, bottom - top) * 180 / .pi).rounded()),
      isItalic: bottom - top - emboldening > 800, isEmboldened: emboldening > 0)
  }

  @Test(
    "a rule without descriptors leaves the axes to the font",
    arguments: [
      ("", Bar()), ("font-weight: 700", Bar(weight: 700)), ("font-weight: 100", Bar(weight: 100)),
      ("font-weight: 1000", Bar(weight: 900)), ("font-stretch: 75%", Bar(advance: 250)),
      ("font-stretch: 150%", Bar(advance: 450)), ("font-stretch: 0%", Bar(advance: 200)),
      ("font-stretch: 99999%", Bar(advance: 600)), ("font-style: italic", Bar(isItalic: true)),
      ("font-style: oblique", Bar(angle: 14)), ("font-style: oblique 10deg", Bar(angle: 10)),
      ("font-style: oblique 40deg", Bar(angle: 20)), ("font-style: oblique -10deg", Bar()),
      ("font-weight: 700; font-stretch: 150%; font-style: oblique 10deg", Bar(weight: 700, advance: 450, angle: 10)),
    ])
  func axes(style: String, expected: Bar) async throws {
    #expect(try await bar(.all, "", style) == expected)
    // The ranges of the font as descriptors, and `auto`, are the same, except that an oblique font isn't italic.
    #expect(try await bar(.all, "font-weight: auto; font-stretch: auto; font-style: auto", style) == expected)
    let isItalic = expected.isItalic
    #expect(
      try await bar(
        .all, "font-weight: 100 900; font-stretch: 200% 50%; font-style: oblique 0deg 20deg", style)
        == (isItalic ? Bar(angle: 14) : expected))
  }

  @Test(
    "the axes have the values that the rule has nearest to the ones of the text",
    arguments: [
      ("", Bar(angle: 5)), ("font-weight: 700", Bar(weight: 500, angle: 5, isEmboldened: true)),
      ("font-weight: 100", Bar(weight: 300, angle: 5)), ("font-stretch: 75%", Bar(advance: 280, angle: 5)),
      ("font-stretch: 150%", Bar(advance: 330, angle: 5)), ("font-style: italic", Bar(angle: 5)),
      ("font-style: oblique 40deg", Bar(angle: 5)), ("font-style: oblique -10deg", Bar(angle: 5)),
    ])
  func clampedAxes(style: String, expected: Bar) async throws {
    let descriptors = "font-weight: 300 500; font-stretch: 90% 110%; font-style: oblique 5deg"
    #expect(try await bar(.all, descriptors, style) == expected)
  }

  @Test(
    "italic text is italic on the axis for it, or slanted on the other one or by synthesis",
    arguments: [
      (.slnt, "", "italic", Bar(angle: 14)), (.slnt, "", "oblique 10deg", Bar(angle: 10)),
      (.slnt, "italic", "italic", Bar()), (.slnt, "italic", "normal", Bar(angle: 14)),
      (.slnt, "normal", "italic", Bar(angle: 14)), (.slnt, "oblique 0deg 20deg", "italic", Bar(angle: 14)),
      (.ital, "", "italic", Bar(isItalic: true)), (.ital, "", "oblique", Bar(angle: 14)),
      (.ital, "italic", "italic", Bar(isItalic: true)), (.ital, "italic", "normal", Bar()),
      (.ital, "normal", "italic", Bar(angle: 14)), (.ital, "oblique 0deg 20deg", "oblique", Bar()),
      (.all, "italic", "italic", Bar(isItalic: true)), (.all, "italic", "oblique 5deg", Bar(angle: 14)),
      (.all, "normal", "italic", Bar(angle: 14)), (.all, "normal", "oblique 40deg", Bar(angle: 40)),
    ] as [(AxisBarFont, String, String, Bar)])
  func italics(font: AxisBarFont, descriptor: String, style: String, expected: Bar) async throws {
    let descriptor = descriptor.isEmpty ? "" : "font-style: \(descriptor)"
    #expect(try await bar(font, descriptor, "font-style: \(style)") == expected)
  }

  @Test("a font is made bold only if the rule keeps it from the weight")
  func weights() async throws {
    #expect(try await bar(.wght, "", "font-weight: 700") == Bar(weight: 700))
    #expect(try await bar(.wght, "font-weight: 400", "font-weight: 700") == Bar(isEmboldened: true))
    #expect(try await bar(.ital, "", "font-weight: 700") == Bar(isEmboldened: true))
  }

  @Test(
    "local() with the name of an instance of a variable font is the instance, and with the name of the regular one varies",
    arguments: [
      ("STIXTwoText_Bold", "", "STIXTwoText_Bold", false), ("STIXTwoText_Bold", "font-weight: 700", "STIXTwoText_Bold", false),
      ("STIXTwoText_Medium", "font-weight: 700", "STIXTwoText_Medium", true), ("STIXTwoText", "", "STIXTwoText", false),
      ("STIXTwoText", "font-weight: 700", "STIXTwoText_Bold", false), ("PingFangSC-Light", "", "PingFangSC-Light", false),
      ("PingFangSC-Semibold", "font-stretch: 75%", "PingFangSC-Semibold", false),
    ])
  func localInstances(name: String, style: String, expected: String, isEmboldened: Bool) async throws {
    let base = await document(
      #"<text id="t" style="font: 100px x; \#(style)">H</text>"#,
      css: #"@font-face { font-family: x; src: local("\#(name)") }"#)
    let bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
    let context = ResolveContext(base: base, viewPort: bounds, scale: 1, viewBox: bounds)
    let element = try #require(base["t"])
    let font = try #require(element.style.font.ctFont(context: context))
    let named = CTFontCreateWithName(expected as CFString, 100, nil)
    func outline(_ font: CTFont) -> CGPath? {
      // The glyphs of PingFang have no names on a Mac.
      var character = UniChar(UInt8(ascii: "H"))
      var glyph = CGGlyph()
      CTFontGetGlyphsForCharacters(font, &character, &glyph, 1)
      return CTFontCreatePathForGlyph(font, glyph, nil)
    }
    #expect(CTFontCopyPostScriptName(named) as String == expected, "the system has the font")
    #expect(try #require(outline(font)).boundingBoxOfPath == outline(named)?.boundingBoxOfPath)
    let synthesis = try #require((base["t"] as? SVGTextElement)?.glyphSyntheses(in: context)).first ?? nil
    #expect((synthesis != nil) == isEmboldened)
  }

  @Test("the axes keep their values in the fonts of font features")
  func features() async throws {
    #expect(
      try await bar(.all, "", "font-weight: 700; font-stretch: 150%; font-kerning: none")
        == Bar(weight: 700, advance: 450))
  }
}
