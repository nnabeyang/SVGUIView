import CoreGraphics
import CoreText
import Foundation
import Testing

@testable import SVGCore

@Suite("font-size-adjust")
struct FontSizeAdjustTests {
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
  private func text(_ property: String, of id: String, in base: SVGBaseContext) throws -> String {
    let element = try #require(base[id])
    return try #require(base.computedValue(of: property, for: element.base.elementID))
  }

  /// The font of the text.
  private func font(in base: SVGBaseContext) throws -> CTFont {
    let element = try #require(base["t"])
    return try #require(element.style.font.ctFont(context: context(base)))
  }

  /// The computed value of the property of the text as text.
  private func value(_ content: String, css: String = "") async throws -> String {
    let base = await document(content, css: css)
    return try text("font-size-adjust", of: "t", in: base)
  }

  /// The advances of the characters of a text in Helvetica, 100 pixels large. It's Japanese, so that the font of Han
  /// characters is the same in every language of the device.
  private func advances(_ text: String, _ style: String, css: String = "", scale: CGFloat = 1) async throws -> [CGFloat] {
    let base = await document(
      #"<text id="t" xml:lang="ja" style="font-family: Helvetica; font-size: 100px; \#(style)">\#(text)</text>"#, css: css)
    let element = try #require(base["t"] as? SVGTextElement)
    let geometry = try #require(element.characterGeometry(of: nil, in: context(base, scale: scale)))
    return try geometry.characters.map {
      let character = try #require($0)
      return character.end.x - character.start.x
    }
  }

  private func aspect(_ metric: FontSizeAdjust.Metric, _ name: String) -> Double {
    metric.aspect(of: CTFontCreateWithName(name as CFString, 100, nil))
  }

  private func isClose(_ a: [CGFloat], _ b: [CGFloat], tolerance: CGFloat = 0.01) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < tolerance }
  }

  // MARK: Values

  @Test(
    "an attribute and a declaration take a metric with a number or from-font",
    arguments: [
      ("none", "none"), ("0.5", "0.5"), ("ex-height 0.5", "0.5"), ("cap-height 0.8", "cap-height 0.8"),
      ("ch-width .4", "ch-width 0.4"), ("ic-width 9e-1", "ic-width 0.9"), ("ic-height +1.1", "ic-height 1.1"), ("0", "0"),
      ("EX-Height  0.5", "0.5"), ("calc(0.1 + 0.4)", "0.5"), ("cap-height calc(-0.5)", "cap-height 0"),
      ("from-font", "0.522949"), ("ic-width from-font", "ic-width 1"),
    ])
  func values(text: String, expected: String) async throws {
    #expect(try await value(#"<text id="t" font-family="Helvetica" font-size-adjust="\#(text)">a</text>"#) == expected)
    #expect(
      try await value(#"<text id="t" font-family="Helvetica" style="font-size-adjust: \#(text)">a</text>"#) == expected)
  }

  @Test(
    "a value that isn't valid leaves the inherited one",
    arguments: [
      "-0.5", "50%", "0.5px", "ex-height", "0.5 ex-height", "ex-height none", "ex 0.5", "inf", "nan", "0x1", "1.",
      "calc(1px)", "calc(50%)", "auto", "",
    ])
  func invalidValues(text: String) async throws {
    #expect(try await value(#"<g font-size-adjust="0.7"><text id="t" font-size-adjust="\#(text)">a</text></g>"#) == "0.7")
    #expect(
      try await value(#"<g font-size-adjust="0.7"><text id="t" style="font-size-adjust: \#(text)">a</text></g>"#) == "0.7")
  }

  @Test("font resets the value")
  func shorthand() async throws {
    let parent = #"<g font-size-adjust="0.7">"#
    #expect(try await value(parent + #"<text id="t" style="font: 20px Times">a</text></g>"#) == "none")
    #expect(try await value(parent + #"<text id="t" style="font: 20px Times; font-size-adjust: 0.3">a</text></g>"#) == "0.3")
    #expect(try await value(parent + #"<text id="t" style="font-size-adjust: 0.3; font: 20px Times">a</text></g>"#) == "none")
  }

  @Test("from-font is the number of the element that declares it")
  func inheritedFromFont() async throws {
    let base = await document(
      #"<g style="font-family: Helvetica; font-size-adjust: from-font"><text id="t" font-family="Zapfino">a</text></g>"#)
    #expect(try self.text("font-size-adjust", of: "t", in: base) == "0.522949")
    let font = try font(in: base)
    #expect(CTFontCopyPostScriptName(font) as String == "Zapfino")
    #expect(abs(CTFontGetXHeight(font) - 16 * aspect(.exHeight, "Helvetica")) < 0.001)
  }

  @Test("values of the same metric are interpolated, and others change halfway")
  func interpolation() throws {
    func between(_ from: String, _ to: String, _ progress: Double) throws -> FontSizeAdjust {
      let resolver = StyleResolver(style: .initial, parent: .initial, root: .initial)
      func computed(_ text: String) throws -> FontSizeAdjust {
        let value = try #require(FontSizeAdjustProperty.parse(text, origin: .css))
        return FontSizeAdjustProperty.compute(value, in: resolver)
      }
      return FontSizeAdjustProperty.interpolated(try computed(from), try computed(to), progress: progress, in: resolver)
    }
    #expect(try between("0.2", "0.6", 0.25) == .metric(.exHeight, .number(0.2.animated(to: 0.6, progress: 0.25))))
    #expect(try between("0.2", "0.6", -1) == .metric(.exHeight, .number(0)))
    #expect(try between("0.2", "cap-height 0.6", 0.4) == .metric(.exHeight, .number(0.2)))
    #expect(try between("0.2", "cap-height 0.6", 0.6) == .metric(.capHeight, .number(0.6)))
    #expect(try between("none", "0.6", 0.4) == FontSizeAdjust.none)
    let base = SVGParser.parse(data: Data("<svg/>".utf8))
    let halfway = try between("from-font", "1", 0.5)
    let number = try #require(halfway.resolved(in: context(base))).aspect
    let first = try between("from-font", "1", 0)
    let start = try #require(first.resolved(in: context(base))).aspect
    #expect(start > 0.1 && start < 0.9)
    #expect(abs(number - (start + 1) / 2) < 1e-9)
  }

  // MARK: Sizes

  @Test(
    "a font has the metric in the size that the value gives it", arguments: FontSizeAdjust.Metric.allCases, [0.3, 0.8, 1.5])
  func metrics(metric: FontSizeAdjust.Metric, number: Double) async throws {
    let plain = try await advances("Hxg", "")
    let factor = number / aspect(metric, "Helvetica")
    let adjusted = try await advances("Hxg", "font-size-adjust: \(metric.rawValue) \(number)")
    #expect(isClose(adjusted, plain.map { $0 * factor }))
    #expect(isClose(try await advances("Hxg", "font-size-adjust: \(metric.rawValue) \(number)", scale: 3), adjusted))
    #expect(isClose(try await advances("Hxg", "font-size-adjust: \(metric.rawValue) from-font"), plain))
  }

  /// The numbers are the ones of Chrome and Firefox, which differ from each other by less than the tolerance.
  @Test(
    "from-font and the sizes of fonts of other scripts are the ones of browsers",
    arguments: [("ex-height", 0.5229), ("cap-height", 0.7172), ("ch-width", 0.5562), ("ic-width", 1), ("ic-height", 1)])
  func browserNumbers(metric: String, expected: Double) async throws {
    let computed = try await value(#"<text id="t" font-family="Helvetica" font-size-adjust="\#(metric) from-font">a</text>"#)
    let number = try #require(computed.split(separator: " ").last.flatMap { Double($0) })
    #expect(abs(number - expected) < 0.0002)
    let japanese = try await advances("Hxg水あ", "font-size: 40px; font-size-adjust: 0.3").reduce(0, +)
    #expect(abs(japanese - 84.86) < 0.1)
  }

  @Test("each font that Core Text finds has the metric in the same size")
  func fallbackFonts() async throws {
    let plain = try await advances("x水あ", "")
    let adjusted = try await advances("x水あ", "font-size-adjust: 0.3")
    let base = await document(#"<text id="t" font-family="Helvetica" font-size="100">あ</text>"#)
    let helvetica = try font(in: base)
    let japanese = CTFontCreateForString(helvetica, "あ" as CFString, CFRange(location: 0, length: 1))
    let factors = [aspect(.exHeight, "Helvetica"), FontSizeAdjust.Metric.exHeight.aspect(of: japanese)].map { 0.3 / $0 }
    #expect(abs(factors[0] - factors[1]) > 0.005, "the fonts have different aspects")
    #expect(isClose(adjusted, [plain[0] * factors[0], plain[1] * factors[1], plain[2] * factors[1]]))
    // The features of fonts are set in the adjusted fonts.
    let features = try await advances("x水あ", "font-size-adjust: 0.3; font-feature-settings: 'liga' 0")
    #expect(isClose(features, adjusted))
  }

  @Test("a synthesized small capital is smaller than the adjusted font")
  func smallCapitals() async throws {
    let capitals = try await advances("HX", "font-size-adjust: 0.3")
    let small = try await advances("Hx", "font-size-adjust: 0.3; font-variant-caps: small-caps")
    #expect(isClose(small, [capitals[0], capitals[1] * FontVariants.smallCapitalScale]))
  }

  @Test("the font of a rule is adjusted, and from-font measures it")
  func documentFont() async throws {
    let css = "@font-face { font-family: bar; src: url(\(AxisBarFont.all.url)) }"
    let base = await document(#"<text id="t" style="font: 100px bar; font-size-adjust: cap-height from-font">I</text>"#, css: css)
    let font = try font(in: base)
    #expect(abs(CTFontGetSize(font) - 100) < 0.001)
    let measured = FontSizeAdjust.Metric.capHeight.aspect(of: font)
    let computed = try text("font-size-adjust", of: "t", in: base)
    #expect(computed == "cap-height \(CSSText.number(measured))")
    let adjusted = try await advances("I", "font-family: bar; font-size-adjust: cap-height \(measured * 2)", css: css)
    let plain = try await advances("I", "font-family: bar", css: css)
    #expect(isClose(adjusted, plain.map { $0 * 2 }))
  }

  @Test("text of the size 0 isn't drawn, and its lengths are 0")
  func zero() async throws {
    let base = await document(
      #"<g font-family="Helvetica" font-size-adjust="0"><text id="t">a</text><rect id="r" width="2ex" height="2em"/></g>"#)
    let element = try #require(base["t"])
    #expect(element.style.font.ctFont(context: context(base)) == nil)
    #expect((base["t"] as? SVGTextElement)?.path(in: context(base))?.isEmpty ?? true)
    #expect(try self.text("width", of: "r", in: base) == "0px")
    #expect(try self.text("height", of: "r", in: base) == "32px")
  }

  @Test("huge and tiny values don't crash", arguments: ["1e300", "1e30", "1e-300", "calc(infinity)", "1e999"])
  func extremes(value: String) async throws {
    let base = await document(
      #"""
      <g font-family="Helvetica" font-size="100" font-size-adjust="\#(value)">
      <text id="t" letter-spacing="1ex">x水<tspan font-size="1ex" font-variant="small-caps">a</tspan></text></g>
      """#)
    let element = try #require(base["t"] as? SVGTextElement)
    _ = element.characterGeometry(of: nil, in: context(base))
    _ = element.path(in: context(base))
  }

  @Test("em and percentages are of the computed size, and ex is of the adjusted font")
  func lengths() async throws {
    let base = await document(
      #"""
      <g font-family="Helvetica" font-size="100" font-size-adjust="0.3">
      <rect id="r" width="2ex" height="2em"/><g id="g" font-size="1ex"/><g id="p" font-size="50%"/></g>
      """#)
    #expect(try self.text("width", of: "r", in: base) == "60px")
    #expect(try self.text("height", of: "r", in: base) == "200px")
    #expect(try self.text("font-size", of: "g", in: base) == "30px")
    #expect(try self.text("font-size", of: "p", in: base) == "50px")
    let plain = try await advances("HH", "font-size-adjust: 0.3")
    for spacing in ["0.5em", "50%", "calc(25% + 0.25em)"] {
      let spaced = try await advances("HH", "font-size-adjust: 0.3; letter-spacing: \(spacing)")
      #expect(isClose([spaced[0]], [plain[0] + 50]), "\(spacing)")
    }
  }
}
