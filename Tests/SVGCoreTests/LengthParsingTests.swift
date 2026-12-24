import CoreGraphics
import Foundation
import Testing

@testable import SVGCore

/// The document of the content.
private func document(_ content: String) -> SVGBaseContext {
  let svg = #"<svg xmlns="http://www.w3.org/2000/svg">"# + content + "</svg>"
  return SVGParser.parse(data: Data(svg.utf8))
}

/// The computed values of the element with the ID `r` in the content.
private func computedStyle(_ content: String) throws -> ComputedStyle {
  try #require(document(content)["r"]).style
}

@Suite("Reading lengths")
struct LengthParsingTests {
  @Test(
    "a length with white space between its number and its unit, or with characters after its unit, is invalid",
    arguments: ["1 px", "1\tpx", "1px x", "1pxx", "1px)", "1 %", "1 e2px", "calc(1px) x", "px", ""])
  func invalidLengths(text: String) {
    #expect(SVGLength(text) == nil)
    #expect(SVGLength(property: text) == nil)
  }

  @Test(
    "a length with white space around it is valid",
    arguments: [
      (" 1px ", SVGLength.pixel(1)), ("1", .number(1)), ("1e2px", .pixel(100)), ("\t2%\t", .percent(2)),
    ])
  func validLengths(text: String, expected: SVGLength) {
    #expect(SVGLength(text) == expected)
    #expect(SVGLength(property: text) == expected)
  }

  @Test(
    "the unit of a length is ASCII case-insensitive",
    arguments: [
      ("20PX", "20px"), ("2Em", "2em"), ("1eX", "1ex"), ("1Q", "1q"), ("1q", "1Q"), ("3REM", "3rem"), ("1VMax", "1vmax"),
      ("2CM", "2cm"),
    ])
  func caseInsensitiveUnits(text: String, lowercased: String) throws {
    let expected = try #require(SVGLength(lowercased))
    #expect(SVGLength(text) == expected)
    #expect(SVGLength(property: text) == expected)
  }

  @Test(
    "a length with an uppercase unit is a length in a style sheet, in the style attribute, and in a presentation attribute",
    arguments: [
      #"<style>rect { stroke-width: 20PX }</style><rect id="r"/>"#,
      #"<rect id="r" style="stroke-width: 20Px"/>"#,
      #"<g stroke-width="3"><rect id="r" stroke-width="20PX"/></g>"#,
    ])
  func uppercaseStrokeWidths(content: String) throws {
    #expect(try computedStyle(content).strokeWidth == .pixel(20))
  }

  @Test("a list of lengths and a geometry property take an uppercase unit")
  func uppercaseListsAndGeometry() throws {
    let style = try computedStyle(#"<rect id="r" style="stroke-dasharray: 5PX 10Px; width: 40PX" x="10PX"/>"#)
    #expect(style.strokeDasharray == [.pixel(5), .pixel(10)])
    #expect(style.width == .pixel(40))
    #expect(style.x == .pixel(10))
  }

  @Test(
    "a declaration of a length with white space or a comment between its number and its unit is invalid",
    arguments: [
      #"<rect id="r" style="stroke-width: 1 px"/>"#,
      #"<style>rect { stroke-width: 1/**/px }</style><rect id="r"/>"#,
      #"<rect id="r" style="stroke-width: 1/**/px"/>"#,
      #"<rect id="r" style="--n: 1; stroke-width: var(--n)px"/>"#,
      #"<style>rect { --n: 1 }</style><rect id="r" style="stroke-width: var(--n)px"/>"#,
      #"<rect id="r" style="stroke-width: var(--missing, 1)px"/>"#,
      #"<rect id="r" style="--n: 1; --u: px; stroke-width: var(--n)var(--u)"/>"#,
      #"<rect id="r" style="--n: 1; stroke-width: var(--n)/**/px"/>"#,
      #"<rect id="r" style="--n: 1" stroke-width="var(--n)px"/>"#,
      #"<rect id="r" stroke-width="1 px"/>"#,
      #"<rect id="r" stroke-width="1px x"/>"#,
    ])
  func invalidStrokeWidths(content: String) throws {
    #expect(try computedStyle(#"<g stroke-width="3">"# + content + "</g>").strokeWidth == .number(3))
  }

  @Test(
    "a geometry property with white space between its number and its unit is invalid",
    arguments: [
      #"<rect id="r" width="1 px"/>"#,
      #"<rect id="r" style="width: 1 px"/>"#,
      #"<style>rect { width: 1/**/px }</style><rect id="r"/>"#,
      #"<rect id="r" style="--n: 1; width: var(--n)px"/>"#,
      #"<rect id="r" width="1px x"/>"#,
    ])
  func invalidWidths(content: String) throws {
    #expect(try computedStyle(content).width == WidthProperty.initial)
  }

  @Test("var() next to a unit with white space or a comment between them is a length where the unit is in the value")
  func variablesWithUnits() throws {
    #expect(try computedStyle(#"<rect id="r" style="--n: 1px; stroke-width: var(--n)"/>"#).strokeWidth == .pixel(1))
    #expect(try computedStyle(#"<rect id="r" style="--n: 2; stroke-width: calc(var(--n) * 1px)"/>"#).strokeWidth == .pixel(2))
  }

  @Test(
    "a geometry property with a number without a unit other than 0 is invalid in a style sheet and in the style attribute",
    arguments: [
      #"<style>rect { width: 40 }</style><rect id="r"/>"#,
      #"<rect id="r" style="width: 40"/>"#,
      #"<rect id="r" style="width: 1e1"/>"#,
      #"<rect id="r" style="x: 10"/>"#,
      #"<circle id="r" style="r: 20"/>"#,
      #"<circle id="r" style="cx: 20"/>"#,
    ])
  func unitlessGeometryInCSS(content: String) throws {
    let style = try computedStyle(content)
    #expect(style.width == WidthProperty.initial)
    #expect(style.x == XProperty.initial)
    #expect(style.r == RProperty.initial)
    #expect(style.cx == CXProperty.initial)
  }

  @Test(
    "a geometry property takes a number without a unit in a presentation attribute, and 0 or a length in CSS",
    arguments: [
      (#"<rect id="r" width="40"/>"#, SVGLength.number(40)),
      (#"<rect id="r" style="width: 0"/>"#, .number(0)),
      (#"<rect id="r" style="width: 40px"/>"#, .pixel(40)),
      (#"<rect id="r" style="width: calc(40px)"/>"#, .pixel(40)),
      (#"<rect id="r" width="30" style="width: 40"/>"#, .number(30)),
    ])
  func geometryLengths(content: String, expected: SVGLength) throws {
    #expect(try computedStyle(content).width == expected)
  }

  @Test("a property other than the geometry properties takes a number without a unit in CSS")
  func unitlessStrokeWidth() throws {
    #expect(try computedStyle(#"<rect id="r" style="stroke-width: 6"/>"#).strokeWidth == .number(6))
  }

  @Test("a list with a number and a unit apart is invalid")
  func invalidLists() throws {
    #expect(try computedStyle(#"<rect id="r" stroke-dasharray="1 px"/>"#).strokeDasharray == [])
    let text = try #require(document(#"<text id="r" x="1 px">a</text>"#)["r"] as? SVGTextElement)
    #expect(text.positions.x == [])
  }

  /// Math functions in attributes, and their lengths.
  private static let attributeMathFunctions: [(String, SVGLength?)] = [
    ("calc(10px + 10px)", .pixel(20)), (" CALC( 5% * 2 ) ", .percent(10)),
    // The numbers of attributes don't need a unit, also in a math function.
    ("calc(5 + 5)", .number(10)), ("min(4, 1 / 2)", .number(0.5)), ("calc(-5)", .number(-5)),
    ("calc(10px+5%)", nil), ("calc(10 + 5%)", nil), ("calc(1px) x", nil), ("calc(1deg)", nil), ("10px", .pixel(10)),
  ]

  @Test("an attribute takes a length, a number, or a math function of them", arguments: attributeMathFunctions)
  func attributeLengths(text: String, expected: SVGLength?) {
    #expect(SVGLength(attribute: text) == expected)
  }

  @Test("a math function in an attribute that can't be negative is clamped to 0, and a negative length isn't")
  func nonNegativeAttributes() {
    #expect(SVGLength(attribute: "calc(-5px)", isNonNegative: true) == .pixel(0))
    #expect(SVGLength(attribute: "calc(-5)", isNonNegative: true) == .number(0))
    #expect(SVGLength(attribute: "-5", isNonNegative: true) == .number(-5))
  }

  @Test("attributes that aren't properties take math functions, also in the lists of a text")
  func elementAttributes() throws {
    let sum = try #require(SVGLength(property: "calc(10px + 5%)"))
    let line = try #require(document(#"<line id="r" x1="calc(10px + 5%)" x2="100"/>"#)["r"] as? SVGLineElement)
    #expect(line.x1 == sum)
    let text = try #require(
      document(#"<text id="r" x="1 calc(10px + 5%),min(2px, 3px)" dx="calc(1 + 1)">abc</text>"#)["r"] as? SVGTextElement)
    #expect(text.positions.x == [.number(1), sum, .pixel(2)])
    #expect(text.positions.dx == [.number(2)])
    #expect(try computedStyle(#"<rect id="r" width="calc(5 + 5)"/>"#).width == .number(10))
    #expect(try computedStyle(#"<rect id="r" style="width: calc(5 + 5)"/>"#).width == WidthProperty.initial)
  }

  @Test(
    "the text of a length is read as the same length",
    arguments: [
      "calc(10px + 5%)", "calc(-10px - 5%)", "min(10px, 5%)", "calc((min(10px, 5%) + 5px) * 2)",
      "clamp(1px, 2% + 1em, 30px)", "calc(1px - max(10px, 5%))", "calc((10px + 5%) / 3)",
    ])
  func descriptions(text: String) throws {
    struct Context: SVGLengthContext {
      var font: SVGUIFont? { nil }
      var rootFont: SVGUIFont? { nil }
      var textScale: Double { 1 }
      var viewBoxSize: CGSize { CGSize(width: 400, height: 400) }
      var viewPort: CGRect { .zero }
      var writingMode: WritingMode? { nil }
      var documentFonts: DocumentFonts? { nil }
    }
    let length = try #require(SVGLength(attribute: text))
    let read = try #require(SVGLength(attribute: length.description))
    for total in [20, 400] as [CGFloat] {
      #expect(abs(read.value(total: total, context: Context()) - length.value(total: total, context: Context())) < 0.001)
    }
  }
}
