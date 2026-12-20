import Foundation
import Testing

@testable import SVGCore

/// The resolver of an element whose `color` is red.
private let resolver: StyleResolver = {
  var style = ComputedStyle.initial
  style.color = SVGAttributeScanner.parseColor(description: "red")!
  return StyleResolver(style: style, parent: .initial, root: .initial)
}()

/// The computed value of `filter`.
private func filter(_ text: String) -> SVGFilter {
  resolver.computed(FilterProperty.declared(attribute: text), of: FilterProperty.self)
}

/// The filter halfway, or at another progress, between two filters.
private func interpolated(_ from: String, _ to: String, progress: Double = 0.5) -> SVGFilter {
  FilterProperty.interpolated(filter(from), filter(to), progress: progress, in: resolver)
}

/// Whether two filters are the same, with lengths of numbers and pixels compared, and colors by their components,
/// apart from rounding.
private func matches(_ a: SVGFilter, _ b: SVGFilter) -> Bool {
  // The lengths of the tests are numbers and pixels, which are the same.
  func same(_ a: SVGLength, _ b: SVGLength) -> Bool {
    func pixels(_ length: SVGLength) -> CGFloat? {
      switch length {
      case .number(let value), .pixel(let value): value
      default: nil
      }
    }
    guard let a = pixels(a), let b = pixels(b) else { return false }
    return abs(a - b) < 1e-9
  }
  func same(_ a: ColorValue, _ b: ColorValue) -> Bool {
    guard case .color(let a) = a, case .color(let b) = b, let a = a.components, let b = b.components else { return false }
    return abs(a.red - b.red) < 1e-6 && abs(a.green - b.green) < 1e-6 && abs(a.blue - b.blue) < 1e-6
      && abs(a.alpha - b.alpha) < 1e-6
  }
  switch (a, b) {
  case (.none, .none): return true
  case (.list(let a), .list(let b)):
    guard a.count == b.count else { return false }
    return zip(a, b).allSatisfy { a, b in
      switch (a, b) {
      case (.blur(let a), .blur(let b)): same(a, b)
      case (.dropShadow(let color, let dx, let dy, let deviation), .dropShadow(let toColor, let toDX, let toDY, let toDeviation)):
        same(color, toColor) && same(dx, toDX) && same(dy, toDY) && same(deviation, toDeviation)
      case (.colorAdjust(let adjust, let amount), .colorAdjust(let toAdjust, let toAmount)):
        adjust == toAdjust && abs(amount - toAmount) < 1e-9
      case (.hueRotate(let angle), .hueRotate(let toAngle)): abs(angle - toAngle) < 1e-9
      default: a == b
      }
    }
  default: return false
  }
}

/// The color of the only drop shadow of a filter in Oklab.
private func oklabOfShadow(_ filter: SVGFilter) -> (Double, Double, Double, alpha: Double)? {
  guard case .list(let functions) = filter, functions.count == 1,
    case .dropShadow(.color(let color), _, _, _) = functions[0], let c = color.components
  else { return nil }
  let lab = ColorConversion.oklab(ofSRGB: (c.red, c.green, c.blue))
  return (lab.0, lab.1, lab.2, c.alpha)
}

/// A document with the content.
private func parse(_ content: String) -> SVGBaseContext {
  let svg = #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">"# + content + "</svg>"
  return SVGParser.parse(data: Data(svg.utf8))
}

/// The filter of the element with an ID in a document at a time.
private func filter(of id: String, in base: SVGBaseContext, at time: Double) -> SVGFilter? {
  base.at(time: time).root?.elements.first { $0.base.id == id }?.style.filter
}

/// The values that Chrome, Firefox and Safari 27 give halfway, as Filter Effects 1 specifies (2026-12-20).
@Suite("Interpolation of filters")
struct FilterInterpolationTests {
  @Test(
    "filter functions are interpolated one by one, and the missing ones start at their initial values",
    arguments: [
      ("blur(2px)", "blur(10px)", "blur(6px)"),
      ("none", "blur(10px) grayscale(1)", "blur(5px) grayscale(0.5)"),
      ("blur(10px) grayscale(1)", "none", "blur(5px) grayscale(0.5)"),
      ("blur(2px)", "blur(10px) sepia(1)", "blur(6px) sepia(0.5)"),
      ("blur(2px) sepia(1)", "blur(10px)", "blur(6px) sepia(0.5)"),
      ("none", "brightness(3) contrast(2) opacity(0) saturate(0)", "brightness(2) contrast(1.5) opacity(0.5) saturate(0.5)"),
      ("hue-rotate(0)", "hue-rotate(1turn)", "hue-rotate(180deg)"),
      ("drop-shadow(0 0 0 red)", "drop-shadow(4px 8px 2px red)", "drop-shadow(2px 4px 1px red)"),
    ])
  func interpolatesFunctions(from: String, to: String, expected: String) {
    #expect(FilterProperty.interpolates(filter(from), filter(to), in: resolver))
    #expect(matches(interpolated(from, to), filter(expected)), "\(interpolated(from, to))")
  }

  @Test(
    "lists of functions of other kinds, and lists with url(), change discretely",
    arguments: [
      ("blur(2px)", "sepia(1)"), ("blur(2px) sepia(1)", "sepia(1) blur(2px)"), ("url(#f) blur(2px)", "url(#f) blur(10px)"),
      ("none", "url(#f)"),
    ])
  func changesDiscretely(from: String, to: String) {
    #expect(!FilterProperty.interpolates(filter(from), filter(to), in: resolver))
    #expect(interpolated(from, to, progress: 0.4) == filter(from))
    #expect(interpolated(from, to, progress: 0.5) == filter(to))
  }

  @Test("lengths in units that aren't absolute are interpolated too, as calc() is")
  func interpolatesRelativeLengths() {
    #expect(FilterProperty.interpolates(filter("blur(2px)"), filter("blur(1em)"), in: resolver))
  }

  @Test("blurs and amounts past their ranges are clamped, except for amounts without an upper limit")
  func clampsToRanges() {
    #expect(matches(interpolated("blur(2px) grayscale(0)", "blur(10px) grayscale(1)", progress: -1), filter("blur(0) grayscale(0)")))
    #expect(matches(interpolated("grayscale(0) brightness(1)", "grayscale(1) brightness(2)", progress: 2), filter("grayscale(1) brightness(3)")))
    #expect(matches(interpolated("drop-shadow(0 0 2px red)", "drop-shadow(0 0 4px red)", progress: -2), filter("drop-shadow(0 0 0 red)")))
  }

  @Test("the colors of drop shadows of oklch() are interpolated in Oklab")
  func interpolatesShadowColorsInOklab() throws {
    let lab = try #require(
      oklabOfShadow(interpolated("drop-shadow(0 0 0 oklch(60% 0.2 30))", "drop-shadow(0 0 0 oklch(60% 0.2 250))")))
    // Chrome and Safari give oklab(0.6 0.0524 -0.04397).
    #expect(abs(lab.0 - 0.6) < 1e-4 && abs(lab.1 - 0.0524005) < 1e-4 && abs(lab.2 + 0.0439693) < 1e-4, "\(lab)")
  }

  @Test("a drop shadow from none starts transparent, which takes the color of the other in premultiplied Oklab")
  func interpolatesShadowFromNone() throws {
    let lab = try #require(oklabOfShadow(interpolated("none", "drop-shadow(4px 4px 2px oklch(60% 0.2 250))")))
    // Firefox and Safari give oklab(0.6 -0.068404 -0.187939 / 0.5).
    #expect(abs(lab.0 - 0.6) < 1e-4 && abs(lab.1 + 0.068404) < 1e-4 && abs(lab.2 + 0.187939) < 1e-4, "\(lab)")
    #expect(abs(lab.alpha - 0.5) < 1e-6)
  }

  @Test("currentColor of a drop shadow is the color of the element")
  func interpolatesCurrentColor() {
    #expect(
      matches(
        interpolated("drop-shadow(0 0 0 currentColor)", "drop-shadow(0 0 0 rgb(0 0 255))"),
        filter("drop-shadow(0 0 0 rgb(127.5 0 127.5))")))
  }

  @Test("a change of the filter starts a transition that interpolates it")
  func transition() throws {
    let base = parse(
      "<style>rect { filter: blur(2px); transition: filter 1s linear } .on { filter: blur(10px) }</style>"
        + #"<rect id="a" width="10" height="10"/>"#)
    let element = try #require(base.document.element(id: "a"))
    let changed = base.changingAttributes([element: ["class": "on"]], at: 0, startsTransitions: true)
    #expect(filter(of: "a", in: changed, at: 0.5).map { matches($0, filter("blur(6px)")) } == true)
    #expect(filter(of: "a", in: changed, at: 2).map { matches($0, filter("blur(10px)")) } == true)
  }

  @Test("an animation from or to none keeps the initial values of the functions at its ends, as Chrome and Safari do")
  func animationEnds() {
    let base = parse(
      "<style>@keyframes down { from { filter: blur(10px) grayscale(1) } to { filter: none } }</style>"
        + #"<rect id="a" width="10" height="10" style="animation: down 2s linear forwards"/>"#)
    #expect(filter(of: "a", in: base, at: 3).map { matches($0, filter("blur(0) grayscale(0)")) } == true)
  }

  @Test("a CSS animation interpolates the filter, and SMIL animations change it discretely, as Chrome and Safari do")
  func animations() {
    let base = parse(
      "<style>@keyframes k { from { filter: blur(2px) } to { filter: blur(10px) } }</style>"
        + #"<rect id="css" width="10" height="10" style="animation: k 2s linear"/>"#
        + #"<rect id="smil" width="10" height="10" filter="blur(1px)">"#
        + #"<animate attributeName="filter" from="blur(2px)" to="blur(10px)" dur="2s"/></rect>"#
        + #"<rect id="add" width="10" height="10" filter="blur(1px)">"#
        + #"<animate attributeName="filter" from="sepia(0)" to="sepia(0.4)" dur="2s" additive="sum"/></rect>"#)
    #expect(filter(of: "css", in: base, at: 1).map { matches($0, filter("blur(6px)")) } == true)
    #expect(filter(of: "smil", in: base, at: 0.8).map { matches($0, filter("blur(2px)")) } == true)
    #expect(filter(of: "smil", in: base, at: 1.5).map { matches($0, filter("blur(10px)")) } == true)
    #expect(filter(of: "add", in: base, at: 1.5).map { matches($0, filter("sepia(0.4)")) } == true)
  }
}
