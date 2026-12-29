import Foundation
import Testing

@testable import SVGCore

@Suite("::first-letter")
struct FirstLetterTests {
  private func document(_ content: String, css: String) -> SVGBaseContext {
    let svg = #"<svg xmlns="http://www.w3.org/2000/svg" font-size="10"><style>\#(css)</style>\#(content)</svg>"#
    return SVGParser.parse(data: Data(svg.utf8))
  }

  /// The computed values of the parts of the pseudo-element of the text `t`.
  private func styles(_ css: String, _ content: String = #"<text id="t" class="c">Hello</text>"#) throws
    -> [ComputedStyle]
  {
    try #require(document(content, css: css)["t"] as? SVGTextElement).firstLetterStyles
  }

  private func fillOpacities(_ css: String, _ content: String = #"<text id="t" class="c">Hello</text>"#) throws
    -> [Double]
  {
    try styles(css, content).map { Double($0.fillOpacity) }
  }

  // MARK: The characters

  @Test(
    "the first letter, digit or symbol goes with the punctuation around it",
    arguments: [
      ("Hello", "H"), ("67 mil", "6"), ("$5", "$"), ("😀 ab", "😀"), ("e\u{301}cole", "e\u{301}"), ("水あ", "水"),
      ("“Hello”", "“H"), ("¿¡Hola", "¿¡H"), ("(—Hi", "(—H"), ("... Hello", "... H"), ("“ Hello", "“ H"),
      ("«\u{A0}Oui\u{A0}»", "«\u{A0}O"), ("「水」あ", "「水」"), ("H.) a", "H.)"), ("H’’) x", "H’’)"),
      // An opening bracket and a dash after the letter aren't part of it, nor what comes after a space between words.
      ("H.)( a", "H.)"), ("H- a", "H"), ("H—.x", "H"), ("A .B", "A"), ("A\u{A0}.B", "A"),
      // A space that doesn't separate words is part of it only before punctuation.
      ("A\u{2009}!B", "A\u{2009}!"), ("A\u{2009}B", "A"),
      // An ideographic space isn't part of it.
      ("「\u{3000}水", "水"), ("水\u{3000}」", "水"), (" Hello", "H"),
    ])
  func range(text: String, letter: String) throws {
    let characters = Array(text)
    let range = try #require(FirstLetter.range(in: characters))
    #expect(String(characters[range]) == letter)
  }

  @Test("text without a letter, a digit or a symbol has no first letter", arguments: ["", "...", "“”", " ", "—"])
  func noLetter(text: String) {
    #expect(FirstLetter.range(in: Array(text)) == nil)
  }

  @Test("the first letter is found after the white space of the text is processed, in the characters that it renders")
  func renderedCharacters() throws {
    let css = "text::first-letter { fill-opacity: 0.5 }"
    #expect(try fillOpacities(css, #"<text id="t">  <tspan>  <tspan>Hello</tspan></tspan></text>"#) == [0.5])
    #expect(try fillOpacities(css, #"<text id="t"><tspan display="none">Hi</tspan>...</text>"#) == [])
    #expect(try fillOpacities(css, #"<text id="t"/>"#) == [])
  }

  // MARK: The cascade

  @Test(
    "the rules whose selectors select the pseudo-element of the text apply to it",
    arguments: [
      ("text::first-letter { fill-opacity: 0.5 }", [0.5]),
      ("text:first-letter { fill-opacity: 0.5 }", [0.5]),
      ("text::FIRST-LETTER { fill-opacity: 0.5 }", [0.5]),
      ("::first-letter { fill-opacity: 0.5 }", [0.5]),
      ("svg > .c::first-letter { fill-opacity: 0.5 }", [0.5]),
      ("text, text::first-letter { fill-opacity: 0.5 }", [0.5]),
      ("g .c::first-letter { fill-opacity: 0.5 }", []),
      (".d::first-letter { fill-opacity: 0.5 }", []),
      ("text::before { fill-opacity: 0.5 }", []),
      ("text::first-line { fill-opacity: 0.5 }", []),
      ("text { fill-opacity: 0.5 }", []),
    ])
  func selectors(css: String, opacities: [Double]) throws {
    #expect(try fillOpacities(css) == opacities)
  }

  @Test("a rule for the pseudo-element doesn't apply to the text")
  func textKeepsItsValues() throws {
    let base = document(#"<text id="t">Hello</text>"#, css: "text::first-letter { fill-opacity: 0.5 }")
    #expect(try #require(base["t"]).style.fillOpacity == 1)
  }

  @Test("the pseudo-element is only of the text, and not of its spans")
  func onlyText() throws {
    #expect(
      try fillOpacities("tspan::first-letter { fill-opacity: 0.5 }", #"<text id="t"><tspan>Hello</tspan></text>"#) == [])
  }

  @Test(
    "the declarations of the pseudo-element cascade by their importance, their specificity and their order",
    arguments: [
      ("text::first-letter { fill-opacity: 0.5 } text::first-letter { fill-opacity: 0.25 }", 0.25),
      (".c::first-letter { fill-opacity: 0.5 } text::first-letter { fill-opacity: 0.25 }", 0.5),
      ("text::first-letter { fill-opacity: 0.5 !important } .c::first-letter { fill-opacity: 0.25 }", 0.5),
      // The most specific selector of a list that matches counts.
      ("text::first-letter, #t::first-letter { fill-opacity: 0.5 } .c::first-letter { fill-opacity: 0.25 }", 0.5),
    ])
  func cascade(css: String, opacity: Double) throws {
    #expect(try fillOpacities(css) == [opacity])
  }

  @Test("the style attribute of the text and its own rules give values that the pseudo-element inherits")
  func inheritsFromText() throws {
    let content = #"<text id="t" style="fill-opacity: 0.25; font-size: 20px">Hello</text>"#
    let style = try #require(try styles("text::first-letter { stroke-width: 2em }", content).first)
    #expect(style.fillOpacity == 0.25)
    #expect(style.strokeWidth == .pixel(40))
  }

  @Test("the pseudo-element inherits from the innermost element of its characters, with one part in each element")
  func inheritsFromSpans() throws {
    let css = "text::first-letter { stroke-width: 1em }"
    let content = #"<text id="t">“<tspan font-size="20"><tspan font-size="30">H</tspan>.</tspan>) ello</text>"#
    #expect(try styles(css, content).map(\.strokeWidth) == [.pixel(10), .pixel(20), .pixel(30)])
  }

  @Test("rem lengths are of the root element, and custom properties are substituted")
  func relativeValues() throws {
    let css = "svg { --a: 0.5 } text::first-letter { font-size: 3rem; fill-opacity: var(--a); stroke-opacity: var(--b); --b: 0.25 }"
    let style = try #require(try styles(css, #"<text id="t" font-size="50">Hello</text>"#).first)
    #expect(style.font.size == .length(.pixel(30)))
    #expect(style.fillOpacity == 0.5)
    #expect(style.strokeOpacity == 0.25)
  }

  @Test(
    "properties that don't apply to the pseudo-element are ignored",
    arguments: [
      "display: none", "visibility: hidden", "clip-path: url(#c)", "mask: url(#m)", "filter: blur(1px)",
      "transform: scale(2)", "writing-mode: vertical-rl", "text-anchor: end", "direction: rtl", "white-space: pre",
      "animation: a 1s",
    ])
  func ignoredProperties(declaration: String) throws {
    #expect(try styles("text::first-letter { \(declaration) }") == [])
  }

  @Test("the paint servers of the pseudo-element are references of the text")
  func references() throws {
    let css = "text::first-letter { fill: url(#f); stroke: url(#s) }"
    let text = try #require(document(#"<text id="t">Hello</text>"#, css: css)["t"])
    #expect(RestyleScope.references(of: text) == ["f", "s"])
  }
}
