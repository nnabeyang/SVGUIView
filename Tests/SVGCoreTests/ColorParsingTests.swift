import Foundation
import Testing

@testable import SVGCore

/// The red, green and blue from 0 to 255 and the alpha from 0 to 1 of a paint, or `nil` if it isn't a color. A
/// color with missing components has them as 0, as where it isn't interpolated.
private func rgba(of paint: Paint?) -> [Double]? {
  let color: SVGColor
  switch paint {
  case .color(let value)?: color = value
  case .expression(let expression)?: color = expression.resolved(currentColor: .named(SVGColorName(name: "black")))
  default: return nil
  }
  guard let components = color.components else { return nil }
  return [components.red * 255, components.green * 255, components.blue * 255, components.alpha]
}

/// Whether two colors are the same, apart from rounding.
private func isClose(_ a: [Double]?, _ b: [Double]) -> Bool {
  guard let a, a.count == b.count else { return false }
  return zip(a, b).allSatisfy { abs($0 - $1) < 0.01 }
}

/// A document with the content.
private func parse(_ content: String) -> SVGBaseContext {
  let svg = #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">"# + content + "</svg>"
  return SVGParser.parse(data: Data(svg.utf8))
}

@Suite("Parsing colors")
struct ColorParsingTests {
  /// Colors, and their red, green and blue from 0 to 255 and their alpha.
  private static let colorValues: [(String, [Double])] = [
    ("rgb(0 128 0)", [0.0, 128, 0, 1]),
    ("rgb(0 128 0 / 50%)", [0, 128, 0, 0.5]),
    ("rgb(0, 128, 0, 0.5)", [0, 128, 0, 0.5]),
    ("rgba(0, 128, 0, 0.5)", [0, 128, 0, 0.5]),
    ("rgba(0 128 0)", [0, 128, 0, 1]),
    ("RGB(0, 128, 0)", [0, 128, 0, 1]),
    ("rgb(0%, 50%, 100%)", [0, 127.5, 255, 1]),
    ("rgb(300, -5, 0, 2)", [255, 0, 0, 1]),
    ("rgb(none 128 0 / none)", [0, 128, 0, 0]),
    ("hsl(0, 70%, 50%)", [216.75, 38.25, 38.25, 1]),
    ("hsl(120, 100%, 25%)", [0, 127.5, 0, 1]),
    ("hsl(999, 100%, 25%)", [82.875, 0, 127.5, 1]),
    ("hsl(-240, 100%, 25%)", [0, 127.5, 0, 1]),
    ("hsl(120, 200%, 25%)", [0, 191.25, 0, 1]),
    ("hsl(120, -50%, 25%)", [63.75, 63.75, 63.75, 1]),
    ("hsla(120, 100%, 25%, 0.5)", [0, 127.5, 0, 0.5]),
    ("hsl(120, 100%, 25%, 0.5)", [0, 127.5, 0, 0.5]),
    ("hsl(120 100% 25% / 50%)", [0, 127.5, 0, 0.5]),
    ("hsl(120deg 100 25)", [0, 127.5, 0, 1]),
    ("HSL(0.5turn 100% 50%)", [0, 255, 255, 1]),
    ("hsl(200grad 100% 50%)", [0, 255, 255, 1]),
    ("hsl(3.14159265rad 100% 50%)", [0, 255, 255, 1]),
    ("hsl(none 0% 50%)", [127.5, 127.5, 127.5, 1]),
    ("hwb(120 0% 50%)", [0, 127.5, 0, 1]),
    ("hwb(0 60% 60% / 0.5)", [127.5, 127.5, 127.5, 0.5]),
  ]

  @Test("colors in the legacy and the modern syntax of CSS Color, with their values clamped", arguments: colorValues)
  func colors(text: String, expected: [Double]) {
    #expect(isClose(rgba(of: Paint(text)), expected), "\(text): \(String(describing: rgba(of: Paint(text))))")
  }

  /// Colors in the color spaces of CSS Color 4, and their red, green and blue from 0 to 255, rounded, and their
  /// alpha.
  private static let colorSpaceValues: [(String, [Double])] = [
    // The examples of CSS Color 4 of the same color, #7d2329.
    ("lab(29.2345% 39.3825 20.0664)", [125, 35, 41, 1]),
    ("lch(29.2345% 44.2 27)", [125, 35, 41, 1]),
    ("oklab(40.101% 0.1147 0.0453)", [125, 35, 41, 1]),
    ("oklch(40.101% 0.12332 21.555)", [125, 35, 41, 1]),
    ("LCH(29.2345% 44.2 0.075turn)", [125, 35, 41, 1]),
    ("lab(50% 0 0)", [119, 119, 119, 1]),
    ("lab(50 0 0 / 0.5)", [119, 119, 119, 0.5]),
    ("lab(100% 0 0)", [255, 255, 255, 1]),
    ("lab(150 0 0)", [255, 255, 255, 1]),
    ("lab(none 0 0)", [0, 0, 0, 1]),
    ("lch(50% -10 30)", [119, 119, 119, 1]),
    ("oklab(1 0 0)", [255, 255, 255, 1]),
    ("oklab(100% 0% 0% / 50%)", [255, 255, 255, 0.5]),
    ("oklch(0 0 none)", [0, 0, 0, 1]),
    ("color(srgb 0.5 0 1)", [128, 0, 255, 1]),
    ("color(srgb 50% 0% 100% / 0.25)", [128, 0, 255, 0.25]),
    ("color(srgb-linear 0.2 0 1)", [124, 0, 255, 1]),
    ("color(xyz-d65 0.95047 1 1.08883)", [255, 255, 255, 1]),
    ("color(xyz 0.95047 1 1.08883)", [255, 255, 255, 1]),
    ("color(xyz-d50 0.96422 1 0.82521)", [255, 255, 255, 1]),
    ("color(display-p3 1 1 1)", [255, 255, 255, 1]),
    ("color(a98-rgb 1 1 1)", [255, 255, 255, 1]),
    ("color(prophoto-rgb 1 1 1)", [255, 255, 255, 1]),
    ("color(rec2020 1 1 1)", [255, 255, 255, 1]),
    ("color(rec2020 0 0 0)", [0, 0, 0, 1]),
  ]

  @Test("colors in the color spaces of CSS Color 4 are converted to sRGB", arguments: colorSpaceValues)
  func colorSpaces(text: String, expected: [Double]) {
    let rgba = rgba(of: Paint(text)).map { [$0[0].rounded(), $0[1].rounded(), $0[2].rounded(), $0[3]] }
    #expect(isClose(rgba, expected), "\(text): \(String(describing: rgba))")
  }

  /// Colors outside sRGB, and their red, green and blue of extended sRGB, from 0 to 255 in sRGB, and their alpha.
  private static let wideValues: [(String, [Double])] = [
    ("color(display-p3 1 0 0)", [278.732, -57.819, -38.284, 1]),
    ("color(display-p3 100% 0% 0% / 0.5)", [278.732, -57.819, -38.284, 0.5]),
    ("color(rec2020 0 1 0)", [-201.546, 269.357, -89.292, 1]),
    ("color-mix(in srgb, color(display-p3 1 0 0), white)", [266.866, 98.591, 108.358, 1]),
    ("rgb(from color(display-p3 1 0 0) r g b)", [278.732, -57.819, -38.284, 1]),
  ]

  @Test("colors outside sRGB keep their components outside 0 to 1", arguments: wideValues)
  func wideColors(text: String, expected: [Double]) throws {
    let rgba = try #require(rgba(of: Paint(text)))
    #expect(zip(rgba, expected).allSatisfy { abs($0 - $1) < 0.05 }, "\(text): \(rgba)")
    if case .color(let color) = Paint(text) { #expect(color.isOutsideSRGB) }
  }

  @Test(
    "colors in sRGB, and colors of sRGB functions, which are clamped to it, aren't outside sRGB",
    arguments: [
      "red", "#fff", "rgb(300 -5 0)", "hsl(120 200% 25%)", "hwb(0 -10% 0%)", "lab(100 0 0)", "oklch(1 0 0)",
      "color(display-p3 1 1 1)", "color(rec2020 1 1 1)", "color(xyz 0.95047 1 1.08883)",
    ])
  func colorsInSRGB(text: String) throws {
    let color = try #require(Paint(text)?.color, "\(text) isn't a color")
    #expect(!color.isOutsideSRGB)
    let c = try #require(color.components)
    #expect([c.red, c.green, c.blue].allSatisfy { (0...1).contains($0) }, "\(text): \(c)")
  }

  /// Mixes of `color-mix()`, and their red, green and blue from 0 to 255, rounded, and their alpha.
  private static let mixValues: [(String, [Double])] = [
    ("color-mix(in srgb, red, blue)", [128, 0, 128, 1]),
    ("color-mix(in srgb, red 25%, blue)", [64, 0, 191, 1]),
    ("color-mix(in srgb, 25% red, blue)", [64, 0, 191, 1]),
    ("color-mix(in srgb, red, blue 75%)", [64, 0, 191, 1]),
    ("color-mix(in srgb, red 60%, blue 60%)", [128, 0, 128, 1]),
    // Percentages that add up to less than 100% lower the alpha.
    ("color-mix(in srgb, red 30%, blue 30%)", [128, 0, 128, 0.6]),
    ("color-mix(in srgb-linear, red, blue)", [188, 0, 188, 1]),
    ("color-mix(in oklab, white, black)", [99, 99, 99, 1]),
    // White and black have no hue in oklch.
    ("color-mix(in oklch, white, black)", [99, 99, 99, 1]),
    ("color-mix(in hsl, red, blue)", [255, 0, 255, 1]),
    ("color-mix(in hsl shorter hue, red, blue)", [255, 0, 255, 1]),
    ("color-mix(in hsl longer hue, red, blue)", [0, 255, 0, 1]),
    ("color-mix(in hsl increasing hue, red, blue)", [0, 255, 0, 1]),
    ("color-mix(in hsl decreasing hue, red, blue)", [255, 0, 255, 1]),
    // White takes the hue of red.
    ("color-mix(in hsl, red, white)", [223, 159, 159, 1]),
    ("color-mix(in srgb, color-mix(in srgb, red, blue), white)", [191, 128, 191, 1]),
    // The components are mixed with the alpha premultiplied.
    ("color-mix(in srgb, rgb(255 0 0 / 0), blue)", [0, 0, 255, 0.5]),
    ("COLOR-MIX(IN SRGB, red, blue)", [128, 0, 128, 1]),
  ]

  @Test("color-mix() mixes colors in a color space, as CSS Color 5 computes it", arguments: mixValues)
  func colorMix(text: String, expected: [Double]) {
    let rgba = rgba(of: Paint(text)).map { [$0[0].rounded(), $0[1].rounded(), $0[2].rounded(), $0[3]] }
    #expect(isClose(rgba, expected), "\(text): \(String(describing: rgba))")
  }

  @Test(
    "invalid mixes",
    arguments: [
      "color-mix(in srgb, red 0%, blue 0%)", "color-mix(in srgb, red -10%, blue)", "color-mix(in srgb, red 150%, blue)",
      "color-mix(srgb, red, blue)", "color-mix(in foo, red, blue)", "color-mix(in srgb longer hue, red, blue)",
      "color-mix(in srgb, red, foo)", "color-mix(in srgb, red 50, blue)", "color-mix(in srgb, red)",
      "color-mix(in hsl longer, red, blue)",
    ])
  func invalidMixes(text: String) {
    #expect(ColorValue(text) == nil)
    #expect(Paint(text) == nil)
  }

  /// Relative colors, and their red, green and blue from 0 to 255, rounded, and their alpha.
  private static let relativeValues: [(String, [Double])] = [
    ("rgb(from red r g 255)", [255, 0, 255, 1]),
    ("rgb(from #0000ff b g r)", [255, 0, 0, 1]),
    ("RGB(FROM red R G B / 50%)", [255, 0, 0, 0.5]),
    // The alpha is the alpha of the origin where it's omitted.
    ("rgb(from rgb(255 0 0 / 0.5) r g b)", [255, 0, 0, 0.5]),
    ("rgba(from red r g b / alpha)", [255, 0, 0, 1]),
    ("rgb(from red none g b)", [0, 0, 0, 1]),
    ("hsl(from red h s 25%)", [128, 0, 0, 1]),
    ("hsl(from red 120deg s l)", [0, 255, 0, 1]),
    ("hwb(from red h 50 b)", [255, 128, 128, 1]),
    ("lab(from white l 0 0)", [255, 255, 255, 1]),
    ("oklab(from black l a b / 0.25)", [0, 0, 0, 0.25]),
    ("lch(from blue l c h)", [0, 0, 255, 1]),
    ("oklch(from red l c h / 50%)", [255, 0, 0, 0.5]),
    ("color(from red srgb r g b)", [255, 0, 0, 1]),
    ("color(from red srgb-linear r g b)", [255, 0, 0, 1]),
    ("color(from red xyz x y z)", [255, 0, 0, 1]),
    ("color(from blue display-p3 r g b)", [0, 0, 255, 1]),
    ("rgb(from color-mix(in srgb, red, blue) r 0 b)", [128, 0, 128, 1]),
  ]

  @Test("relative colors take the components of their origins by their names", arguments: relativeValues)
  func relativeColors(text: String, expected: [Double]) {
    let rgba = rgba(of: Paint(text)).map { [$0[0].rounded(), $0[1].rounded(), $0[2].rounded(), $0[3]] }
    #expect(isClose(rgba, expected), "\(text): \(String(describing: rgba))")
  }

  @Test(
    "invalid relative colors",
    arguments: [
      "rgb(from red r g)", "rgb(from red r g c)", "rgb(from red, r, g, b)", "rgb(from foo r g b)",
      "color(from red foo r g b)", "color(from red xyz r g b)",
      "hsl(from red h s)", "rgb(from red r g b /)",
    ])
  func invalidRelativeColors(text: String) {
    #expect(ColorValue(text) == nil)
    #expect(Paint(text) == nil)
  }

  @Test("a relative color of currentcolor is resolved where it's used, with the color of the element that uses it")
  func relativeCurrentColor() throws {
    let base = parse(
      #"<g color="red" fill="rgb(from currentcolor r g 255)"><rect id="a" width="10" height="10"/>"#
        + #"<rect id="b" color="lime" width="10" height="10"/></g>"#)
    let elements = base.root?.elements ?? []
    func fill(_ id: String) throws -> [Double]? {
      let element = try #require(elements.first { $0.base.id == id })
      return rgba(of: element.style.resolved(element.style.fill)).map { $0.map { $0.rounded() } }
    }
    #expect(try fill("a") == [255, 0, 255, 1])
    #expect(try fill("b") == [0, 255, 255, 1])
  }

  @Test("a mix of currentcolor is resolved where it's used, with the color of the element that uses it")
  func mixOfCurrentColor() throws {
    #expect(ColorValue("color-mix(in srgb, currentcolor, white)") != nil)
    let base = parse(
      #"<g id="g" color="blue" fill="color-mix(in srgb, currentcolor, white)"><rect id="a" width="10" height="10"/>"#
        + #"<rect id="b" color="red" width="10" height="10"/>"#
        + #"<rect id="c" color="color-mix(in srgb, currentcolor, white)" width="10" height="10"/></g>"#)
    let elements = base.root?.elements ?? []
    func fill(_ id: String) throws -> [Double]? {
      let element = try #require(elements.first { $0.base.id == id })
      return rgba(of: element.style.resolved(element.style.fill)).map { $0.map { $0.rounded() } }
    }
    // The child that inherits the mix mixes its own color.
    #expect(try fill("a") == [128, 128, 255, 1])
    #expect(try fill("b") == [255, 128, 128, 1])
    // currentcolor in color is the color of the parent.
    let c = try #require(elements.first { $0.base.id == "c" })
    #expect(rgba(of: .color(c.style.color)).map { $0.map { $0.rounded() } } == [128, 128, 255, 1])
  }

  @Test("hsl() is the color of the same hex in 8 bits")
  func hslAsHex() {
    #expect(rgba(of: Paint("hsl(0, 70%, 50%)"))?.map { $0.rounded() } == rgba(of: Paint("#d92626")))
  }

  @Test(
    "invalid colors",
    arguments: [
      "hsl(120, 100, 25%)", "hsl(120 100% 25%, 0.5)", "rgb(0 128 0, 0.5)", "rgb(0, 128 0)", "rgb(0, 128, none)",
      "hwb(120, 0%, 50%)", "hsl(120, 100%, 25%", "hsl(120px 100% 50%)", "hsl(120 100% 50% / 0.5 0.5)",
      "#aaz", "#aa", "#12345", "rgba(0, 50%, 0, 0.5)", "rgb(0, 50%, 0)",
      "lab(50, 0, 0)", "lab(50% 0)", "lab(50% 0 0deg)", "lch(50% 0 0 0)", "oklch(50% 0.1)", "color(foo 1 0 0)",
      "color(srgb 1, 0, 0)", "color(display-p3)", "color(1 0 0)", "color(srgb 1 0 0",
    ])
  func invalidColors(text: String) {
    #expect(Paint(text) == nil)
    #expect(ColorValue(text) == nil)
  }

  @Test(
    "hex colors have 3, 4, 6 or 8 digits, and the modern rgb() mixes numbers and percentages",
    arguments: ["#abc", "#abcd", "#aabbcc", "#aabbccdd", "rgb(0 50% 0)"])
  func hexColorsAndMixedValues(text: String) {
    #expect(Paint(text) != nil)
  }

  @Test("a hex color has nothing after its digits")
  func hexColorWithLetterAfterIt() {
    #expect(Paint("#aaaaz") == nil)
  }

  @Test("a function that isn't supported isn't a color, and paints black as a name that isn't a color does")
  func unsupportedFunctions() {
    #expect(ColorValue("light-dark(red, blue)") == nil)
    #expect(Paint("light-dark(red, blue)") == Paint("black"))
  }

  /// The named colors of CSS Color 4.
  private static let cssColorNames: Set<String> = [
    "aliceblue", "antiquewhite", "aqua", "aquamarine", "azure", "beige", "bisque", "black",
    "blanchedalmond", "blue", "blueviolet", "brown", "burlywood", "cadetblue", "chartreuse", "chocolate",
    "coral", "cornflowerblue", "cornsilk", "crimson", "cyan", "darkblue", "darkcyan", "darkgoldenrod",
    "darkgray", "darkgreen", "darkgrey", "darkkhaki", "darkmagenta", "darkolivegreen", "darkorange", "darkorchid",
    "darkred", "darksalmon", "darkseagreen", "darkslateblue", "darkslategray", "darkslategrey", "darkturquoise", "darkviolet",
    "deeppink", "deepskyblue", "dimgray", "dimgrey", "dodgerblue", "firebrick", "floralwhite", "forestgreen",
    "fuchsia", "gainsboro", "ghostwhite", "gold", "goldenrod", "gray", "green", "greenyellow",
    "grey", "honeydew", "hotpink", "indianred", "indigo", "ivory", "khaki", "lavender",
    "lavenderblush", "lawngreen", "lemonchiffon", "lightblue", "lightcoral", "lightcyan", "lightgoldenrodyellow", "lightgray",
    "lightgreen", "lightgrey", "lightpink", "lightsalmon", "lightseagreen", "lightskyblue", "lightslategray", "lightslategrey",
    "lightsteelblue", "lightyellow", "lime", "limegreen", "linen", "magenta", "maroon", "mediumaquamarine",
    "mediumblue", "mediumorchid", "mediumpurple", "mediumseagreen", "mediumslateblue", "mediumspringgreen", "mediumturquoise", "mediumvioletred",
    "midnightblue", "mintcream", "mistyrose", "moccasin", "navajowhite", "navy", "oldlace", "olive",
    "olivedrab", "orange", "orangered", "orchid", "palegoldenrod", "palegreen", "paleturquoise", "palevioletred",
    "papayawhip", "peachpuff", "peru", "pink", "plum", "powderblue", "purple", "rebeccapurple",
    "red", "rosybrown", "royalblue", "saddlebrown", "salmon", "sandybrown", "seagreen", "seashell",
    "sienna", "silver", "skyblue", "slateblue", "slategray", "slategrey", "snow", "springgreen",
    "steelblue", "tan", "teal", "thistle", "tomato", "turquoise", "violet", "wheat",
    "white", "whitesmoke", "yellow", "yellowgreen",
  ]

  @Test("the named colors are the ones of CSS Color and transparent, and other names aren't colors")
  func namedColors() {
    #expect(SVGColorName.names == Self.cssColorNames.union(["transparent"]))
    #expect(isClose(rgba(of: Paint("MediumVioletRed")), [199, 21, 133, 1]))
    #expect(rgba(of: Paint("violetred")) == nil)
    #expect(rgba(of: Paint("transparent")) == [0, 0, 0, 0])
  }

  @Test(
    "a system color is a color of the light color scheme, whatever case it's in",
    arguments: [
      ("Canvas", [255.0, 255, 255, 1]), ("canvastext", [0, 0, 0, 1]), ("BUTTONFACE", [239, 239, 239, 1]),
      ("ButtonBorder", [0, 0, 0, 1]), ("Highlight", [128, 188, 254, 0.6]), ("AccentColor", [0, 122, 255, 1]),
      ("GrayText", [128, 128, 128, 1]),
    ])
  func systemColors(name: String, expected: [Double]) {
    #expect(isClose(rgba(of: Paint(name)), expected))
    #expect(ColorValue(name) != nil)
  }

  @Test(
    "a deprecated system color is the system color that CSS Color 4 maps it to",
    arguments: [
      ("ActiveBorder", "ButtonBorder"), ("Window", "Canvas"), ("ThreeDFace", "ButtonFace"),
      ("WindowText", "CanvasText"), ("ButtonShadow", "ButtonFace"), ("InactiveCaptionText", "GrayText"),
      ("Background", "Canvas"), ("MenuText", "CanvasText"),
    ])
  func deprecatedSystemColors(name: String, systemColor: String) {
    let expected = rgba(of: Paint(systemColor))
    #expect(expected != nil)
    #expect(rgba(of: Paint(name)) == expected)
  }

  @Test("fill, stroke, color and stop-color read the system colors")
  func systemColorProperties() throws {
    let base = parse(
      #"<rect id="a" fill="Window" stroke="ActiveBorder" color="ButtonFace"/><stop id="s" stop-color="CanvasText"/>"#)
    let elements = base.root?.elements ?? []
    let rect = try #require(elements.first { $0.base.id == "a" })
    #expect(isClose(rgba(of: rect.style.fill), [255, 255, 255, 1]))
    #expect(isClose(rgba(of: rect.style.stroke), [0, 0, 0, 1]))
    #expect(rect.style.color == SVGAttributeScanner.parseColor(description: "#efefef"))
    let stop = try #require(elements.first { $0.base.id == "s" })
    #expect(stop.style.stopColor == .color(SVGAttributeScanner.parseColor(description: "black")!))
  }

  @Test("a paint server reference takes a fallback of none, a color or currentColor, and nothing else after it")
  func paintServerFallbacks() {
    #expect(Paint("url(#a)") == .url("a", fallback: nil))
    #expect(Paint("url(#a) green") == .url("a", fallback: Paint("green")))
    #expect(Paint("url(#a) #0f0") == .url("a", fallback: Paint("#0f0")))
    #expect(Paint("url(#a)  none ") == .url("a", fallback: Paint.none))
    #expect(Paint("url(#a) currentColor") == .url("a", fallback: .currentColor))
    #expect(
      ComputedStyle.initial.resolved(.url("a", fallback: .currentColor))
        == .url("a", fallback: .color(ComputedStyle.initial.color)))
  }

  // SVG 2 has no ICC colors, so a value with one is invalid.
  @Test(
    "a paint server reference with something other than a fallback after it isn't a paint",
    arguments: [
      "url(#a) url(#b)", "url(#a) foo", "url(#a) green blue", "url(#a) green icc-color(acmecmyk, 0.11, 0.48)",
    ])
  func invalidPaintServerFallbacks(text: String) {
    #expect(Paint(text) == nil)
  }

  @Test("stop-color, flood-color and style sheets read the same colors")
  func otherProperties() throws {
    let green = try #require(SVGAttributeScanner.parseColor(description: "rgb(0 127.5 0 / 0.5)"))
    #expect(ColorValue("HSLA(120, 100%, 25%, 0.5)") == .color(green))
    let base = parse(
      "<style>rect { fill: hwb(120 0% 50%) }</style>"
        + #"<rect id="a" width="10" height="10"/><stop id="s" stop-color="hsl(120 100% 25%)"/>"#)
    let elements = base.root?.elements ?? []
    let rect = try #require(elements.first { $0.base.id == "a" })
    #expect(isClose(rgba(of: rect.style.fill), [0, 127.5, 0, 1]))
    let stop = try #require(elements.first { $0.base.id == "s" })
    #expect(stop.style.stopColor == .color(SVGAttributeScanner.parseColor(description: "rgb(0, 127.5, 0)")!))
  }

  @Test("stop-color, flood-color and style sheets read the colors of the color spaces of CSS Color 4")
  func otherPropertiesInColorSpaces() throws {
    let white = try #require(ColorValue("oklab(1 0 0)")?.color?.components, "oklab() isn't a color value")
    #expect(isClose([white.red, white.green, white.blue].map { ($0 * 255).rounded() }, [255, 255, 255]))
    let base = parse(
      "<style>rect { fill: color(srgb 0 0.5 0) }</style>"
        + #"<rect id="a" width="10" height="10"/><stop id="s" stop-color="lab(100 0 0)"/>"#)
    let elements = base.root?.elements ?? []
    let rect = try #require(elements.first { $0.base.id == "a" })
    #expect(isClose(rgba(of: rect.style.fill), [0, 127.5, 0, 1]))
    let stop = try #require(elements.first { $0.base.id == "s" })
    let components = try #require(stop.style.stopColor.color?.components, "The stop color isn't a color")
    #expect(isClose([components.red * 255, components.green * 255, components.blue * 255].map { $0.rounded() }, [255, 255, 255]))
  }

  /// Mixes of colors with missing components, which take the components of the other color, and their red, green
  /// and blue from 0 to 255, rounded, and their alpha.
  private static let missingMixValues: [(String, [Double])] = [
    ("color-mix(in srgb, rgb(none 0 0), red)", [255, 0, 0, 1]),
    ("color-mix(in srgb, red, rgb(none 0 0))", [255, 0, 0, 1]),
    // Both colors miss the red, which is 0.
    ("color-mix(in srgb, rgb(none 0 0), rgb(none 255 0))", [0, 128, 0, 1]),
    // A missing alpha takes the alpha of the other color.
    ("color-mix(in srgb, rgb(0 0 255 / none), rgb(255 0 0 / 0.5))", [128, 0, 128, 0.5]),
    // The x of XYZ is analogous to the red of sRGB, and is carried forward to it.
    ("color-mix(in srgb, color(xyz none 0 0), red)", [255, 0, 0, 1]),
    // The hue of HSL isn't analogous to any component of sRGB, and is 0, which is red.
    ("color-mix(in srgb, hsl(none 100% 50%), blue)", [128, 0, 128, 1]),
    // A relative color with `none` misses that component too.
    ("color-mix(in srgb, rgb(from blue none g b), red)", [255, 0, 128, 1]),
  ]

  @Test("color-mix() takes a missing component from the other color", arguments: missingMixValues)
  func missingMix(text: String, expected: [Double]) {
    let rgba = rgba(of: Paint(text)).map { [$0[0].rounded(), $0[1].rounded(), $0[2].rounded(), $0[3]] }
    #expect(isClose(rgba, expected), "\(text): \(String(describing: rgba))")
  }

  @Test("a missing hue is carried forward to the hue of another polar space, and takes the hue of the other color")
  func missingHue() throws {
    func hue(_ text: String) throws -> Double {
      let rgba = try #require(rgba(of: Paint(text)))
      return try #require(ColorMixSpace.oklch.components(ofSRGB: (rgba[0] / 255, rgba[1] / 255, rgba[2] / 255))[2])
    }
    #expect(abs(try hue("color-mix(in oklch, oklch(50% 0.1 none), oklch(50% 0.1 120))") - 120) < 0.5)
    #expect(abs(try hue("color-mix(in oklch, lch(50 30 none), oklch(60% 0.1 120))") - 120) < 0.5)
  }

  /// The fill of the element `a` of a document halfway through its animation of a second.
  private func fillHalfway(_ content: String) -> Paint? {
    parse(content).at(time: 0.5).root?.elements.first { $0.base.id == "a" }?.style.fill
  }

  /// The fill of a CSS animation of a second between two colors, halfway.
  private func cssFillHalfway(_ from: String, _ to: String) -> Paint? {
    fillHalfway(
      "<style>@keyframes k { from { fill: \(from) } to { fill: \(to) } } rect { animation: k 1s linear }</style>"
        + #"<rect id="a" width="10" height="10"/>"#)
  }

  /// The fill of a SMIL animation of a second between two colors, halfway.
  private func smilFillHalfway(_ from: String, _ to: String) -> Paint? {
    fillHalfway(
      #"<rect id="a" width="10" height="10"><animate attributeName="fill" from=""# + from + #"" to=""# + to
        + #"" dur="1s"/></rect>"#)
  }

  /// The lightness, a, b and alpha of Oklab of a paint that is a color.
  private func oklab(of paint: Paint?) -> [Double]? {
    guard let rgba = rgba(of: paint) else { return nil }
    let lab = ColorConversion.oklab(ofSRGB: (rgba[0] / 255, rgba[1] / 255, rgba[2] / 255))
    return [lab.0, lab.1, lab.2, rgba[3]]
  }

  /// Colors with missing components, and the lightness, a, b and alpha of Oklab of CSS animations between them
  /// halfway, which Safari gives, and Chrome for `rgb()`, apart from the constants of the conversions of browsers.
  private static let missingInterpolations: [(String, String, [Double])] = [
    // The lightness of Oklch is carried forward to the lightness of Oklab, and takes the one of the other color.
    ("oklch(none 0.2 30)", "red", [0.627955, 0.199034, 0.112923, 1]),
    // So is the lightness of Lab.
    ("lab(none 20 30)", "oklch(70% 0.1 200)", [0.7, 0.199842, 0.040844, 1]),
    // A missing alpha takes the alpha of the other color.
    ("rgb(255 0 0 / none)", "oklch(60% 0.2 250 / 0.5)", [0.613978, 0.078229, -0.031046, 0.5]),
    // A color of `rgb()` with a missing component is interpolated in Oklab, where the red isn't analogous to any
    // component, and is 0, which is black.
    ("rgb(none 0 0)", "blue", [0.225991, -0.0162312, -0.155761, 1]),
  ]

  @Test("CSS animations take a missing component from the other color in Oklab", arguments: missingInterpolations)
  func missingInterpolation(from: String, to: String, expected: [Double]) throws {
    let lab = try #require(oklab(of: cssFillHalfway(from, to)))
    #expect(zip(lab, expected).allSatisfy { abs($0 - $1) < 1e-4 }, "\(from) to \(to): \(lab)")
  }

  @Test("currentcolor is interpolated in sRGB, whatever its color is, unless the other color isn't")
  func currentColorInterpolation() throws {
    let fill = fillHalfway(
      "<style>@keyframes k { from { fill: currentcolor } to { fill: rgb(0 0 255) } } "
        + "rect { color: oklch(60% 0.2 30); animation: k 1s linear }</style>" + #"<rect id="a" width="10" height="10"/>"#)
    let from = try #require(SVGAttributeScanner.parseColor(description: "oklch(60% 0.2 30)")?.components)
    #expect(isClose(rgba(of: fill), [from.red / 2 * 255, from.green / 2 * 255, (from.blue + 1) / 2 * 255, 1]))
    let oklab = try #require(
      oklab(
        of: fillHalfway(
          "<style>@keyframes k { from { fill: currentcolor } to { fill: oklch(60% 0.2 250) } } "
            + "rect { color: red; animation: k 1s linear }</style>" + #"<rect id="a" width="10" height="10"/>"#)))
    // Chrome and Safari give oklab(0.613983 0.0782379 -0.0310396).
    #expect(zip(oklab, [0.613983, 0.0782379, -0.0310396, 1]).allSatisfy { abs($0 - $1) < 1e-4 }, "\(oklab)")
  }

  @Test("a color of rgb() with a missing component is interpolated in Oklab as the value of color too")
  func missingColorProperty() {
    #expect(SVGAttributeScanner.parseColor(description: "rgb(255 0 0)")?.interpolatesInSRGB == true)
    #expect(SVGAttributeScanner.parseColor(description: "rgb(none 0 0)")?.interpolatesInSRGB == false)
    #expect(SVGAttributeScanner.parseColor(description: "hsl(none 100% 50%)")?.interpolatesInSRGB == false)
  }

  @Test("SMIL animations take a missing component from the other color in sRGB")
  func smilMissingInterpolation() {
    #expect(isClose(rgba(of: smilFillHalfway("rgb(none 0 0)", "red")), [255, 0, 0, 1]))
  }

  @Test("CSS animations interpolate a color of oklch() in Oklab, and SMIL animations in sRGB, as browsers do")
  func animationSpaces() throws {
    let css = try #require(oklab(of: cssFillHalfway("oklch(60% 0.2 30)", "oklch(60% 0.2 250)")))
    #expect(zip(css, [0.6, 0.0524005, -0.0439693, 1]).allSatisfy { abs($0 - $1) < 1e-4 }, "\(css)")
    let from = try #require(SVGAttributeScanner.parseColor(description: "oklch(60% 0.2 30)")?.components)
    let to = try #require(SVGAttributeScanner.parseColor(description: "oklch(60% 0.2 250)")?.components)
    let halfway = [(from.red + to.red) / 2 * 255, (from.green + to.green) / 2 * 255, (from.blue + to.blue) / 2 * 255, 1]
    #expect(isClose(rgba(of: smilFillHalfway("oklch(60% 0.2 30)", "oklch(60% 0.2 250)")), halfway))
  }

  @Test(
    "SMIL animations interpolate the colors of every property in sRGB",
    arguments: ["color", "fill", "stroke", "stop-color", "flood-color", "lighting-color"])
  func smilSpace(property: String) throws {
    let from = try #require(SVGAttributeScanner.parseColor(description: "oklch(60% 0.2 30)")?.components)
    let to = try #require(SVGAttributeScanner.parseColor(description: "oklch(60% 0.2 250)")?.components)
    let halfway = [(from.red + to.red) / 2 * 255, (from.green + to.green) / 2 * 255, (from.blue + to.blue) / 2 * 255, 1]
    let base = parse(
      #"<rect id="a" width="10" height="10"><animate attributeName="\#(property)" from="oklch(60% 0.2 30)" "#
        + #"to="oklch(60% 0.2 250)" dur="1s"/></rect>"#)
    let style = try #require(base.at(time: 0.5).root?.elements.first { $0.base.id == "a" }?.style)
    let color: SVGColor? =
      switch property {
      case "color": style.color
      case "stop-color": style.resolved(style.stopColor)
      case "flood-color": style.resolved(style.floodColor)
      case "lighting-color": style.resolved(style.lightingColor)
      default: nil
      }
    let paint = color.map { Paint.color($0) } ?? (property == "stroke" ? style.stroke : style.fill)
    #expect(isClose(rgba(of: paint), halfway))
  }

  @Test("CSS animations interpolate hsl() colors as other colors")
  func interpolation() {
    let base = parse(
      "<style>@keyframes k { from { fill: hsl(0, 100%, 50%) } to { fill: rgb(0, 0, 255) } } "
        + "rect { animation: k 1s linear }</style>" + #"<rect id="a" width="10" height="10"/>"#)
    let fill = base.at(time: 0.5).root?.elements.first { $0.base.id == "a" }?.style.fill
    #expect(isClose(rgba(of: fill), [127.5, 0, 127.5, 1]))
  }

  @Test("the space that a color is written in fits in the space that a color already has, which styles copy many of")
  func sizeOfColors() {
    #expect(MemoryLayout<SVGRGBAColor>.stride == 56)
    #expect(MemoryLayout<SVGColor>.stride == 56)
  }
}
