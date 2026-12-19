import CoreGraphics
import Foundation

enum SVGFillType: String {
  case rgb
  case rgba
  case hsl
  case hsla
  case hwb
  case lab
  case lch
  case oklab
  case oklch
  case color
  case colorMix = "color-mix"
  case url
  case inherit
  case current = "currentcolor"
}

enum SVGColorType: String {
  case named
  case hex
  case rgb
  case rgba
  case url
  case inherit
  case current = "currentcolor"
}

protocol SVGUIColor: CustomStringConvertible {
  func toCGColor(opacity: Double) -> CGColor?
  var rgba: (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { get }
}

enum SVGColor: SVGUIColor, Equatable, Sendable {
  case named(SVGColorName)
  case hex(SVGHexColor)
  case rgb(SVGRGBColor)
  case rgba(SVGRGBAColor)
  case url(String)

  func toCGColor(opacity: Double) -> CGColor? {
    switch self {
    case .named(let value):
      value.toCGColor(opacity: opacity)
    case .hex(let value):
      value.toCGColor(opacity: opacity)
    case .rgb(let value):
      value.toCGColor(opacity: opacity)
    case .rgba(let value):
      value.toCGColor(opacity: opacity)
    case .url:
      nil
    }
  }

  var rgba: (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
    switch self {
    case .named(let value):
      value.rgba
    case .hex(let value):
      value.rgba
    case .rgb(let value):
      value.rgba
    case .rgba(let value):
      value.rgba
    case .url:
      fatalError("should not happen")
    }
  }

  var description: String {
    switch self {
    case .named(let value):
      value.description
    case .hex(let value):
      value.description
    case .rgb(let value):
      value.description
    case .rgba(let value):
      value.description
    case .url(let value):
      "url(\(value))"
    }
  }
}

extension SVGColor {
  /// How far outside 0 to 1 a component can be and still be in sRGB, which is half a step of 8 bits, so that errors
  /// of conversions, such as of white of Display P3, don't make colors outside sRGB.
  static let sRGBTolerance = 0.5 / 255

  /// Whether the color is interpolated in sRGB, as CSS Color 4 interpolates a hex color, a named color, and a color
  /// of `rgb()`, `hsl()` or `hwb()` without missing components. Other colors are interpolated in Oklab.
  var interpolatesInSRGB: Bool {
    switch self {
    case .named, .hex, .rgb: true
    case .rgba(let value): value.interpolatesInSRGB
    case .url: false
    }
  }

  /// The same color, interpolated in sRGB, as `currentcolor` is, and as SMIL animations interpolate every color.
  var interpolatingInSRGB: SVGColor {
    guard case .rgba(var value) = self, !value.interpolatesInSRGB else { return self }
    value.interpolatesInSRGB = true
    return .rgba(value)
  }

  /// The same color, interpolated in Oklab, as a color with missing components is, even of `rgb()`.
  var interpolatingInOklab: SVGColor {
    guard interpolatesInSRGB, let c = components else { return self }
    return SVGAttributeScanner.color(red: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
  }

  /// Whether the color is outside sRGB, with a red, green or blue outside 0 to 1, such as `color(display-p3 1 0 0)`.
  var isOutsideSRGB: Bool {
    guard let c = components else { return false }
    return [c.red, c.green, c.blue].contains { $0 < -Self.sRGBTolerance || $0 > 1 + Self.sRGBTolerance }
  }

  /// The red, green, blue and alpha from 0 to 255, where a color outside sRGB is clamped to it, for the filters,
  /// which compute in sRGB.
  var sRGBClampedRGBA: (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
    let (red, green, blue, alpha) = rgba
    func clamped(_ value: CGFloat) -> CGFloat { min(max(value, 0), 255) }
    return (clamped(red), clamped(green), clamped(blue), alpha)
  }

  /// Whether two colors are the same color however they're written, such as `red` and `#f00`, or the same paint
  /// server.
  static func == (lhs: SVGColor, rhs: SVGColor) -> Bool {
    if case .url(let lhs) = lhs, case .url(let rhs) = rhs { return lhs == rhs }
    guard let lhs = lhs.components, let rhs = rhs.components else { return false }
    return lhs == rhs
  }
}

struct SVGColorName: SVGUIColor {
  let name: String
  /// The value of the name, as `0xRRGGBBTT` with the transparency in the last byte, from the named colors, or from
  /// the system colors.
  private var value: UInt64? {
    let name = name.lowercased()
    return Self.colors[name] ?? Self.systemColors[name]
  }

  func toCGColor(opacity: Double) -> CGColor? {
    guard let value else { return nil }
    let t = value & 0xFF
    let b = (value >> 8) & 0xFF
    let g = (value >> 16) & 0xFF
    let r = (value >> 24) & 0xFF

    return CGColor.extendedSRGB(
      red: CGFloat(r) / 255.0,
      green: CGFloat(g) / 255.0,
      blue: CGFloat(b) / 255.0,
      alpha: (1.0 - CGFloat(t) / 255.0) * opacity
    )
  }

  var rgba: (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
    let value = value ?? 0
    let t = UInt8(value & 0xFF)
    let blue = CGFloat((value >> 8) & 0xFF)
    let green = CGFloat((value >> 16) & 0xFF)
    let red = CGFloat((value >> 24) & 0xFF)
    let alpha = CGFloat(0xFF - t)
    return (red: red, green: green, blue: blue, alpha: alpha)
  }

  /// The names of the colors, which are the named colors of CSS Color and `transparent`.
  static var names: Set<String> { Set(colors.keys) }

  /// The system colors of CSS Color 4 and the deprecated system colors, which it maps to them, in the light color
  /// scheme. The user agent chooses the values, which are those that Chrome uses, other than `AccentColor`, which is
  /// the one that Firefox and Safari use. SVGUIView has no color scheme, so they don't follow the dark mode
  /// (svg_ui_view-400).
  private static let systemColors: [String: UInt64] = {
    let canvas: UInt64 = 0xFFFF_FF00
    let canvasText: UInt64 = 0x0000_0000
    let buttonFace: UInt64 = 0xEFEF_EF00
    let buttonBorder: UInt64 = 0x0000_0000
    let grayText: UInt64 = 0x8080_8000
    return [
      "canvas": canvas,
      "canvastext": canvasText,
      "linktext": 0x0000_EE00,
      "visitedtext": 0x551A_8B00,
      "activetext": 0xFF00_0000,
      "buttonface": buttonFace,
      "buttontext": 0x0000_0000,
      "buttonborder": buttonBorder,
      "field": 0xFFFF_FF00,
      "fieldtext": 0x0000_0000,
      // 60% opaque.
      "highlight": 0x80BC_FE66,
      "highlighttext": 0x0000_0000,
      "selecteditem": 0xB3D7_FF00,
      "selecteditemtext": 0x0000_0000,
      "mark": 0xFFFF_0000,
      "marktext": 0x0000_0000,
      "graytext": grayText,
      "accentcolor": 0x007A_FF00,
      "accentcolortext": 0xFFFF_FF00,
      // The deprecated system colors.
      "activeborder": buttonBorder,
      "activecaption": canvas,
      "appworkspace": canvas,
      "background": canvas,
      "buttonhighlight": buttonFace,
      "buttonshadow": buttonFace,
      "captiontext": canvasText,
      "inactiveborder": buttonBorder,
      "inactivecaption": canvas,
      "inactivecaptiontext": grayText,
      "infobackground": canvas,
      "infotext": canvasText,
      "menu": canvas,
      "menutext": canvasText,
      "scrollbar": canvas,
      "threeddarkshadow": buttonBorder,
      "threedface": buttonFace,
      "threedhighlight": buttonBorder,
      "threedlightshadow": buttonBorder,
      "threedshadow": buttonBorder,
      "window": canvas,
      "windowframe": buttonBorder,
      "windowtext": canvasText,
    ]
  }()

  private static let colors: [String: UInt64] = [
    "aliceblue": 0xF0F8_FF00,
    "antiquewhite": 0xFAEB_D700,
    "aqua": 0x00FF_FF00,
    "aquamarine": 0x7FFF_D400,
    "azure": 0xF0FF_FF00,
    "beige": 0xF5F5_DC00,
    "bisque": 0xFFE4_C400,
    "black": 0x0000_0000,
    "blanchedalmond": 0xFFEB_CD00,
    "blue": 0x0000_FF00,
    "blueviolet": 0x8A2B_E200,
    "brown": 0xA52A_2A00,
    "burlywood": 0xDEB8_8700,
    "cadetblue": 0x5F9E_A000,
    "chartreuse": 0x7FFF_0000,
    "chocolate": 0xD269_1E00,
    "coral": 0xFF7F_5000,
    "cornflowerblue": 0x6495_ED00,
    "cornsilk": 0xFFF8_DC00,
    "crimson": 0xDC14_3C00,
    "cyan": 0x00FF_FF00,
    "darkblue": 0x0000_8B00,
    "darkcyan": 0x008B_8B00,
    "darkgoldenrod": 0xB886_0B00,
    "darkgray": 0xA9A9_A900,
    "darkgrey": 0xA9A9_A900,
    "darkgreen": 0x0064_0000,
    "darkkhaki": 0xBDB7_6B00,
    "darkmagenta": 0x8B00_8B00,
    "darkolivegreen": 0x556B_2F00,
    "darkorange": 0xFF8C_0000,
    "darkorchid": 0x9932_CC00,
    "darkred": 0x8B00_0000,
    "darksalmon": 0xE996_7A00,
    "darkseagreen": 0x8FBC_8F00,
    "darkslateblue": 0x483D_8B00,
    "darkslategray": 0x2F4F_4F00,
    "darkslategrey": 0x2F4F_4F00,
    "darkturquoise": 0x00CE_D100,
    "darkviolet": 0x9400_D300,
    "deeppink": 0xFF14_9300,
    "deepskyblue": 0x00BF_FF00,
    "dimgray": 0x6969_6900,
    "dimgrey": 0x6969_6900,
    "dodgerblue": 0x1E90_FF00,
    "firebrick": 0xB222_2200,
    "floralwhite": 0xFFFA_F000,
    "forestgreen": 0x228B_2200,
    "fuchsia": 0xFF00_FF00,
    "gainsboro": 0xDCDC_DC00,
    "ghostwhite": 0xF8F8_FF00,
    "gold": 0xFFD7_0000,
    "goldenrod": 0xDAA5_2000,
    "gray": 0x8080_8000,
    "grey": 0x8080_8000,
    "green": 0x0080_0000,
    "greenyellow": 0xADFF_2F00,
    "honeydew": 0xF0FF_F000,
    "hotpink": 0xFF69_B400,
    "indianred": 0xCD5C_5C00,
    "indigo": 0x4B00_8200,
    "ivory": 0xFFFF_F000,
    "khaki": 0xF0E6_8C00,
    "lavender": 0xE6E6_FA00,
    "lavenderblush": 0xFFF0_F500,
    "lawngreen": 0x7CFC_0000,
    "lemonchiffon": 0xFFFA_CD00,
    "lightblue": 0xADD8_E600,
    "lightcoral": 0xF080_8000,
    "lightcyan": 0xE0FF_FF00,
    "lightgoldenrodyellow": 0xFAFA_D200,
    "lightgray": 0xD3D3_D300,
    "lightgrey": 0xD3D3_D300,
    "lightgreen": 0x90EE_9000,
    "lightpink": 0xFFB6_C100,
    "lightsalmon": 0xFFA0_7A00,
    "lightseagreen": 0x20B2_AA00,
    "lightskyblue": 0x87CE_FA00,
    "lightslategray": 0x7788_9900,
    "lightslategrey": 0x7788_9900,
    "lightsteelblue": 0xB0C4_DE00,
    "lightyellow": 0xFFFF_E000,
    "lime": 0x00FF_0000,
    "limegreen": 0x32CD_3200,
    "linen": 0xFAF0_E600,
    "magenta": 0xFF00_FF00,
    "maroon": 0x8000_0000,
    "mediumaquamarine": 0x66CD_AA00,
    "mediumblue": 0x0000_CD00,
    "mediumorchid": 0xBA55_D300,
    "mediumpurple": 0x9370_DB00,
    "mediumseagreen": 0x3CB3_7100,
    "mediumslateblue": 0x7B68_EE00,
    "mediumspringgreen": 0x00FA_9A00,
    "mediumturquoise": 0x48D1_CC00,
    "mediumvioletred": 0xC715_8500,
    "midnightblue": 0x1919_7000,
    "mintcream": 0xF5FF_FA00,
    "mistyrose": 0xFFE4_E100,
    "moccasin": 0xFFE4_B500,
    "navajowhite": 0xFFDE_AD00,
    "navy": 0x0000_8000,
    "oldlace": 0xFDF5_E600,
    "olive": 0x8080_0000,
    "olivedrab": 0x6B8E_2300,
    "orange": 0xFFA5_0000,
    "orangered": 0xFF45_0000,
    "orchid": 0xDA70_D600,
    "palegoldenrod": 0xEEE8_AA00,
    "palegreen": 0x98FB_9800,
    "paleturquoise": 0xAFEE_EE00,
    "palevioletred": 0xDB70_9300,
    "papayawhip": 0xFFEF_D500,
    "peachpuff": 0xFFDA_B900,
    "peru": 0xCD85_3F00,
    "pink": 0xFFC0_CB00,
    "plum": 0xDDA0_DD00,
    "powderblue": 0xB0E0_E600,
    "purple": 0x8000_8000,
    "rebeccapurple": 0x6633_9900,
    "red": 0xFF00_0000,
    "rosybrown": 0xBC8F_8F00,
    "royalblue": 0x4169_E100,
    "saddlebrown": 0x8B45_1300,
    "salmon": 0xFA80_7200,
    "sandybrown": 0xF4A4_6000,
    "seagreen": 0x2E8B_5700,
    "seashell": 0xFFF5_EE00,
    "sienna": 0xA052_2D00,
    "silver": 0xC0C0_C000,
    "skyblue": 0x87CE_EB00,
    "slateblue": 0x6A5A_CD00,
    "slategray": 0x7080_9000,
    "slategrey": 0x7080_9000,
    "snow": 0xFFFA_FA00,
    "springgreen": 0x00FF_7F00,
    "steelblue": 0x4682_B400,
    "tan": 0xD2B4_8C00,
    "teal": 0x0080_8000,
    "thistle": 0xD8BF_D800,
    "tomato": 0xFF63_4700,
    "transparent": 0x0000_00FF,
    "turquoise": 0x40E0_D000,
    "violet": 0xEE82_EE00,
    "wheat": 0xF5DE_B300,
    "white": 0xFFFF_FF00,
    "whitesmoke": 0xF5F5_F500,
    "yellow": 0xFFFF_0000,
    "yellowgreen": 0x9ACD_3200,
  ]
}

extension SVGColorName: CustomStringConvertible {
  var description: String {
    name
  }
}

struct SVGHexColor: SVGUIColor {
  let hex: String
  let value: UInt64
  let isShort: Bool
  let hasAlpha: Bool
  /// A color of 3, 4, 6 or 8 hexadecimal digits, or `nil` for other digits.
  init?(hex: String) {
    guard [3, 4, 6, 8].contains(hex.count), let value = UInt64(hex, radix: 16) else { return nil }
    self.hex = hex
    self.value = value
    let count = hex.count
    isShort = count <= 4
    hasAlpha = count == 4 || count == 8
  }

  func toCGColor(opacity: Double) -> CGColor? {
    let (r, g, b, a) = rgba
    return CGColor.extendedSRGB(
      red: r / 255,
      green: g / 255,
      blue: b / 255,
      alpha: a / 255 * opacity
    )
  }

  var rgba: (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
    let shift = isShort ? 4 : 8
    let mask: UInt64 = isShort ? 0xF : 0xFF
    // A digit of the short form repeats, so that F is FF.
    let scale: CGFloat = isShort ? 17 : 1
    let alpha = CGFloat(hasAlpha ? ((value >> (shift * 0)) & mask) : mask) * scale
    let blue = CGFloat((value >> (shift * (hasAlpha ? 1 : 0))) & mask) * scale
    let green = CGFloat((value >> (shift * (hasAlpha ? 2 : 1))) & mask) * scale
    let red = CGFloat((value >> (shift * (hasAlpha ? 3 : 2))) & mask) * scale
    return (red: red, green: green, blue: blue, alpha: alpha)
  }
}

extension SVGHexColor: CustomStringConvertible {
  /// The color as it's written, with its hexadecimal digits.
  var description: String {
    "#\(hex)"
  }
}

enum ColorDimentionName: String {
  case absolute
  case percent
}

enum ColorDimension {
  case absolute(Double)
  case percent(Double)

  /// The value from 0 to 255 in sRGB, which is outside it for a color outside sRGB.
  var value: CGFloat {
    switch self {
    case .absolute(let v):
      return CGFloat(v)
    case .percent(let v):
      return CGFloat(v) / 100.0 * 255.0
    }
  }
}

extension ColorDimension: CustomStringConvertible {
  var description: String {
    switch self {
    case .absolute(let v):
      return v.description
    case .percent(let v):
      return "\(v)%"
    }
  }
}

struct SVGRGBColor: SVGUIColor {
  let r: ColorDimension
  let g: ColorDimension
  let b: ColorDimension
  func toCGColor(opacity: Double) -> CGColor? {
    CGColor.extendedSRGB(
      red: r.value / 255.0,
      green: g.value / 255.0,
      blue: b.value / 255.0,
      alpha: opacity
    )
  }

  var rgba: (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
    (red: r.value, green: g.value, blue: b.value, alpha: 255.0)
  }
}

extension SVGRGBColor: CustomStringConvertible {
  var description: String {
    "rgb(\(r), \(g), \(b))"
  }
}

struct SVGRGBAColor: SVGUIColor {
  // The alpha comes first, so that the flag and the space after the channels fit in the space that an `SVGColor`
  // already has, which styles copy many of.
  let a: Double
  let r: ColorDimension
  let g: ColorDimension
  let b: ColorDimension
  /// Whether the color is interpolated in sRGB, as CSS Color 4 interpolates a color of `rgb()`, `hsl()` or `hwb()`
  /// without missing components. A color of another function, such as `oklch()` or `color()`, a `color-mix()` and a
  /// relative color are interpolated in Oklab.
  var interpolatesInSRGB: Bool
  /// The space whose form the computed value of the color is written in, such as `oklch()` or `color(display-p3 …)`,
  /// as CSS Color 4 writes the color of a function other than `rgb()`, `hsl()` and `hwb()`, or `nil` for a color of
  /// these functions, which is written as `rgb()`. A relative color of these functions and a `color-mix()` in HSL or
  /// HWB are in sRGB.
  ///
  /// The color keeps the channels of sRGB that it's drawn with, and the components of the space are converted back
  /// from them, so that the color doesn't grow.
  let space: ColorMixSpace?

  init(
    r: ColorDimension, g: ColorDimension, b: ColorDimension, a: Double, interpolatesInSRGB: Bool = true,
    space: ColorMixSpace? = nil
  ) {
    self.a = a
    self.r = r
    self.g = g
    self.b = b
    self.interpolatesInSRGB = interpolatesInSRGB
    self.space = space
  }
  func toCGColor(opacity: Double) -> CGColor? {
    CGColor.extendedSRGB(
      red: r.value / 255.0,
      green: g.value / 255.0,
      blue: b.value / 255.0,
      alpha: CGFloat(a) * opacity
    )
  }

  var rgba: (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
    (red: r.value, green: g.value, blue: b.value, alpha: a * 255.0)
  }
}

extension SVGRGBAColor: CustomStringConvertible {
  var description: String {
    "rgba(\(r), \(g), \(b), \(a))"
  }
}
