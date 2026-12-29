import Foundation
import Testing
import _CSSParser
import _SelectorParser

@testable import SVGCore

/// A declaration for the tests of the order of the cascade, whose property doesn't matter.
private func declaration(_ importance: Importance, _ specificity: Specificity, _ sourceOrder: Int) -> CSSDeclaration {
  CSSDeclaration(
    declaration: PropertyDeclaration(FillOpacityProperty.self, .value(Double(sourceOrder))), importance: importance,
    specificity: specificity, sourceOrder: sourceOrder)
}

private func stylesheet(_ css: String) -> Stylesheet {
  let input = _SelectorParser.CSSParser(input: ParserInput(input: css))
  var parser = CSSParser(input: input)
  return parser.parse()
}

/// The name of the color that the cascade gives `fill`.
private func fill(_ cascaded: CascadedValues) -> String? {
  guard case .color(let color) = cascaded.declared(FillProperty.self) else { return nil }
  return color.description
}

@Suite("Cascade")
struct CascadeTests {
  @Test("compare declarations - same origin, different specificity")
  func compareDeclSpecificity() {
    let element = declaration(.normal, .init(idSelectors: 0, classLikeSelectors: 0, elementSelectors: 1), 0)
    let classLike = declaration(.normal, .init(idSelectors: 0, classLikeSelectors: 1, elementSelectors: 0), 0)
    #expect(classLike > element)
  }

  @Test("compare declarations - same specificity, different source order")
  func compareDeclSourceOrder() {
    let first = declaration(.normal, .init(idSelectors: 0, classLikeSelectors: 0, elementSelectors: 1), 1)
    let second = declaration(.normal, .init(idSelectors: 0, classLikeSelectors: 0, elementSelectors: 1), 2)
    #expect(second > first)
  }

  @Test("compare declarations - important beats normal")
  func compareDeclImportance() {
    let normal = declaration(.normal, .init(idSelectors: 1, classLikeSelectors: 0, elementSelectors: 0), 1)
    let important = declaration(.important, .init(idSelectors: 0, classLikeSelectors: 0, elementSelectors: 1), 2)
    #expect(important > normal)
  }

  @Test("the cascade keeps which properties important declarations win, and the document keeps its keyframes")
  func importantProperties() throws {
    let svg = #"""
      <svg xmlns="http://www.w3.org/2000/svg">
        <style>
          rect { fill: red !important; opacity: 0.5 }
          @keyframes spin { to { opacity: 1 } }
        </style>
        <rect id="r" style="fill: blue; opacity: 1; stroke: red !important" fill-opacity="0.5"/>
      </svg>
      """#
    let base = SVGParser.parse(data: Data(svg.utf8))
    let rect = try #require(base["r"])
    #expect(rect.base.cascaded.important == [PropertyID.fill, .stroke])
    #expect(base.animations.keyframes["spin"]?.keyframes.count == 1)
  }

  /// The values of the `type` of a `<style>` element, and whether the style sheet in it applies.
  private static let styleTypes: [(String?, Bool)] = [
    (nil, true), ("", true), ("text/css", true), (" TEXT/CSS ", true), ("no-a-css", false), ("text/plain", false),
  ]

  @Test("a style element applies only if its type is CSS", arguments: styleTypes)
  func styleType(type: String?, applies: Bool) throws {
    let attribute = type.map { #" type="\#($0)""# } ?? ""
    let svg =
      #"<svg xmlns="http://www.w3.org/2000/svg"><style"# + attribute
      + #">rect { fill: blue; }</style><rect id="r" fill="red"/></svg>"#
    let base = SVGParser.parse(data: Data(svg.utf8))
    let rect = try #require(base["r"])
    #expect(fill(rect.base.cascaded) == (applies ? "blue" : "red"))
  }

  @Test("type selectors of names with uppercase letters apply to the elements in style sheets")
  func typeSelectorsWithUppercaseLetters() throws {
    let svg = #"""
      <svg xmlns="http://www.w3.org/2000/svg">
        <style>
          clipPath rect { fill: blue }
          linearGradient > rect { fill: green }
          clippath circle, CLIPPATH circle { fill: blue }
        </style>
        <clipPath><rect id="r"/><circle id="c" fill="red"/></clipPath>
        <linearGradient><rect id="g"/></linearGradient>
      </svg>
      """#
    let base = SVGParser.parse(data: Data(svg.utf8))
    #expect(fill(try #require(base["r"]).base.cascaded) == "blue")
    #expect(fill(try #require(base["g"]).base.cascaded) == "green")
    #expect(fill(try #require(base["c"]).base.cascaded) == "red")
  }

  @Test("of equal declarations, the later one comes later")
  func sortKeepsOrderOfEqualDeclarations() {
    let specificity = Specificity(idSelectors: 0, classLikeSelectors: 0, elementSelectors: 1)
    let first = CSSDeclaration(
      declaration: PropertyDeclaration(FillOpacityProperty.self, .value(0.1)), importance: .normal,
      specificity: specificity, sourceOrder: 0)
    let second = CSSDeclaration(
      declaration: PropertyDeclaration(FillOpacityProperty.self, .value(0.2)), importance: .normal,
      specificity: specificity, sourceOrder: 0)
    let cascaded = CascadedValues(sortedByPrecedence([first, second]).map(\.declaration))
    #expect(cascaded.declared(FillOpacityProperty.self) == 0.2)
  }

  @Test("style sheets override presentation attributes, even with the universal selector")
  func stylesheetBeatsAttributes() {
    let element = ElementCursor(root: documentElement(0, "rect", ["fill": "red"]))
    #expect(fill(cascade(element: element, stylesheet: stylesheet("* { fill: blue; }"))) == "blue")
    #expect(fill(cascade(element: element, stylesheet: stylesheet("circle { fill: blue; }"))) == "red")
  }

  @Test("a rule whose selector has a part that matching doesn't support applies to no element")
  func unsupportedSelector() {
    let element = ElementCursor(root: documentElement(0, "rect", ["x": "1", "fill": "red"]))
    #expect(fill(cascade(element: element, stylesheet: stylesheet("rect:focus { fill: blue; }"))) == "red")
    #expect(fill(cascade(element: element, stylesheet: stylesheet("rect:hover, rect.b { fill: blue; }"))) == "red")
    #expect(fill(cascade(element: element, stylesheet: stylesheet("rect:focus, rect { fill: blue; }"))) == "blue")
  }

  @Test("the style attribute overrides style sheets, and important declarations override it")
  func inlineStyle() {
    let element = ElementCursor(root: documentElement(0, "rect", ["id": "a", "style": "fill: green"]))
    #expect(fill(cascade(element: element, stylesheet: stylesheet("#a { fill: blue; }"))) == "green")
    #expect(fill(cascade(element: element, stylesheet: stylesheet("rect { fill: blue !important; }"))) == "blue")
    let important = ElementCursor(root: documentElement(0, "rect", ["style": "fill: green !important"]))
    #expect(fill(cascade(element: important, stylesheet: stylesheet("rect { fill: blue !important; }"))) == "green")
  }

  @Test("an invalid declaration doesn't override a valid one")
  func invalidDeclaration() {
    let element = ElementCursor(root: documentElement(0, "rect", ["opacity": "0.5"]))
    let cascaded = cascade(element: element, stylesheet: stylesheet("rect { opacity: foo; }"))
    #expect(cascaded.declared(OpacityProperty.self) == 0.5)
  }

  @Test("stylesheet match and cascade")
  func stylesheetMatchAndCascade() {
    let element = ElementCursor(root: documentElement(0, "rect", ["class": "foo"]))
    let cascaded = cascade(element: element, stylesheet: stylesheet("rect.foo { width: 100px;}"))
    #expect(cascaded.declared(WidthProperty.self) == .pixel(100))
  }

  @Test("stylesheet - non-matching element")
  func stylesheetNonMatchingElement() {
    let element = ElementCursor(root: documentElement(0, "rect", ["class": "foo"]))
    let cascaded = cascade(element: element, stylesheet: stylesheet("rect.bar { width: 100px;}"))
    #expect(cascaded.declared(WidthProperty.self) == nil)
  }

  @Test("specificity - ID beats class")
  func stylesheetIdBeatsClass() {
    let css = #"""
      #main { width: 200px;}
      .container { width: 100px;}
      """#
    let element = ElementCursor(root: documentElement(0, "rect", ["class": "container", "id": "main"]))
    #expect(cascade(element: element, stylesheet: stylesheet(css)).declared(WidthProperty.self) == .pixel(200))
  }

  @Test(
    "the specificity of a rule with a selector list is the one of the most specific selector that matches the element",
    arguments: [
      // The rule with the list wins in any order of its selectors.
      ("rect, #main { fill: blue } .container { fill: red }", "blue"),
      ("#main, rect { fill: blue } .container { fill: red }", "blue"),
      (".container { fill: red } rect, g, .container.wide { fill: blue } .wide { fill: red }", "blue"),
      // A selector that doesn't match doesn't count.
      ("rect, #other { fill: red } .container { fill: blue }", "blue"),
      ("#other, rect { fill: red } .container { fill: blue }", "blue"),
      // Of rules with the same specificity, the later one wins, and important declarations win first.
      ("rect, .wide { fill: red } .container { fill: blue }", "blue"),
      ("rect, #main { fill: red } .container { fill: blue !important }", "blue"),
      ("rect, #main { fill: blue !important } .container { fill: red !important }", "blue"),
    ])
  func selectorListSpecificity(css: String, color: String) {
    let element = ElementCursor(root: documentElement(0, "rect", ["class": "container wide", "id": "main"]))
    #expect(fill(cascade(element: element, stylesheet: stylesheet(css))) == color)
  }

  @Test("the specificity of :nth-child() with selectors after of is a pseudo-class and the most specific selector")
  func nthChildOfSpecificity() {
    let css = #"""
      :nth-child(1 of #main, rect) { width: 200px;}
      .container.wide { width: 100px;}
      """#
    let element = ElementCursor(root: documentElement(0, "rect", ["class": "container wide", "id": "main"]))
    #expect(cascade(element: element, stylesheet: stylesheet(css)).declared(WidthProperty.self) == .pixel(200))
  }

  @Test("rules of a later style element win over equal rules of an earlier one")
  func laterStyleElementWins() throws {
    let svg = #"""
      <svg xmlns="http://www.w3.org/2000/svg">
        <style>rect { fill: red; }</style>
        <style>rect { fill: blue; }</style>
        <rect width="10" height="10"/>
      </svg>
      """#
    let context = SVGParser.parse(data: Data(svg.utf8))
    let rect = try #require(context.root?.children.first as? SVGRectElement)
    let color = try #require(rect.style.fill.color, "fill isn't a color")
    #expect(color.description == "blue")
  }

  @Test("specificity - combined selectors")
  func stylesheetCombinedSelectors() {
    let css = #"""
      rect.highlight { fill: blue;}
      rect { fill: red;}
      """#
    let element = ElementCursor(root: documentElement(0, "rect", ["class": "highlight"]))
    #expect(fill(cascade(element: element, stylesheet: stylesheet(css))) == "blue")
  }
}
