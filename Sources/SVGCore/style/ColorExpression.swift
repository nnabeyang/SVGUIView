import Foundation

/// A color that `currentcolor` is part of, such as a `color-mix()` of it, which stays an expression in computed values
/// and is resolved where it's used, with the color of the element, as `currentcolor` is.
///
/// A color without `currentcolor` is mixed when it's read, and is a color, not an expression.
indirect enum ColorExpression: Sendable, Equatable {
  case color(SVGColor)
  case currentColor
  /// `color-mix()` in a space, with the percentages of its colors, `nil` where they're omitted.
  case mix(ColorMixSpace, HueInterpolationMethod, ColorExpression, Double?, ColorExpression, Double?)
  /// A relative color, such as `rgb(from currentcolor r g 0)`.
  case relative(RelativeColor)
  /// A color with missing components, which are `none` in its function, and which interpolation takes from the other
  /// color, as CSS Color 4 specifies. Elsewhere they're 0.
  case missing(MissingColor)

  /// Whether `currentcolor` is part of the expression.
  var containsCurrentColor: Bool {
    switch self {
    case .color, .missing: false
    case .currentColor: true
    case .mix(_, _, let color1, _, let color2, _): color1.containsCurrentColor || color2.containsCurrentColor
    case .relative(let relative): relative.origin.containsCurrentColor
    }
  }

  /// The color, where `currentcolor` is the given color.
  ///
  /// - Parameter currentMissing: The missing components and the hue of the color that `currentcolor` is, as its
  ///   function has them, which a mix takes, or `nil` for a color without them.
  func resolved(currentColor: SVGColor, currentMissing: MissingColor? = nil) -> SVGColor {
    switch self {
    case .color(let color):
      return color
    case .currentColor:
      return currentColor
    case .missing(let color):
      return color.color
    case .mix(let space, let method, let color1, let percentage1, let color2, let percentage2):
      // The percentages are checked when the expression is read, so the mix is a color.
      return mixed(
        space, method, color1, percentage1, color2, percentage2, currentColor: currentColor,
        currentMissing: currentMissing)?.color ?? .named(SVGColorName(name: "black"))
    case .relative(let relative):
      let origin = relative.origin
      return relative.color(
        origin: origin.resolved(currentColor: currentColor, currentMissing: currentMissing),
        originHue: origin.missingColor(currentColor: currentColor, currentMissing: currentMissing)?.hue(
          in: relative.function)) ?? .named(SVGColorName(name: "black"))
    }
  }

  /// The color with its missing components or with a hue that its channels don't keep, or `nil` for a color
  /// without them.
  ///
  /// - Parameter currentMissing: The missing components and the hue of the color that `currentcolor` is, or `nil`
  ///   for a color without them.
  func missingColor(currentColor: SVGColor, currentMissing: MissingColor? = nil) -> MissingColor? {
    switch self {
    case .color: return nil
    case .currentColor: return currentMissing
    case .missing(let color): return color
    case .mix(let space, let method, let color1, let percentage1, let color2, let percentage2):
      return mixed(
        space, method, color1, percentage1, color2, percentage2, currentColor: currentColor,
        currentMissing: currentMissing)?.missing
    case .relative(let relative):
      let origin = relative.origin
      return relative.missingColor(
        origin: origin.resolved(currentColor: currentColor, currentMissing: currentMissing),
        originHue: origin.missingColor(currentColor: currentColor, currentMissing: currentMissing)?.hue(
          in: relative.function))
    }
  }

  /// A mix and its missing components and hue, as `missing`, or `nil` for percentages that don't make a mix.
  ///
  /// A component is missing where it's missing in both colors, and the hue is kept for a gray, as CSS Color 4
  /// interpolates them. A mix in HSL or HWB is written as `color(srgb …)`, which keeps neither.
  private func mixed(
    _ space: ColorMixSpace, _ method: HueInterpolationMethod, _ color1: ColorExpression, _ percentage1: Double?,
    _ color2: ColorExpression, _ percentage2: Double?, currentColor: SVGColor, currentMissing: MissingColor?
  ) -> (color: SVGColor, missing: MissingColor?)? {
    let components1 = color1.components(in: space, currentColor: currentColor, currentMissing: currentMissing)
    let components2 = color2.components(in: space, currentColor: currentColor, currentMissing: currentMissing)
    guard
      let mixed = ColorConversion.mix(components1, percentage1, components2, percentage2, in: space, hue: method)
    else { return nil }
    // A mix is interpolated in Oklab, as a color of `color()` is, and is written in the form of its space, where
    // HSL and HWB are in sRGB.
    let isLegacy = space == .hsl || space == .hwb
    let color = SVGAttributeScanner.color(
      red: mixed.rgb.0, green: mixed.rgb.1, blue: mixed.rgb.2, alpha: mixed.alpha, space: isLegacy ? .sRGB : space)
    guard !isLegacy else { return (color, nil) }
    let isMissing = (0..<3).map { components1.components[$0] == nil && components2.components[$0] == nil }
    let missing = MissingColor.of(
      function: space.function, isMissing: isMissing,
      isAlphaMissing: components1.alpha == nil && components2.alpha == nil,
      hue: space.hueIndex.map { mixed.components[$0] }, color: color)
    return (color, missing)
  }

  /// The components of the color in a space that `color-mix()` interpolates in, with `nil` for the components that
  /// are missing, and for the hue of a color without one, and its alpha, `nil` if it's missing.
  func components(
    in space: ColorMixSpace, currentColor: SVGColor, currentMissing: MissingColor? = nil
  ) -> (components: [Double?], alpha: Double?) {
    if let missing = missingColor(currentColor: currentColor, currentMissing: currentMissing) {
      return missing.components(in: space)
    }
    let black = SVGColor.named(SVGColorName(name: "black"))
    let c = resolved(currentColor: currentColor, currentMissing: currentMissing).components ?? black.components!
    return (space.components(ofSRGB: (c.red, c.green, c.blue)), c.alpha)
  }

  /// The expression, or the color that it is when `currentcolor` isn't part of it. A color with missing components
  /// keeps them.
  var simplified: ColorExpression {
    if containsCurrentColor { return self }
    let black = SVGColor.named(SVGColorName(name: "black"))
    if let missing = missingColor(currentColor: black) { return .missing(missing) }
    return .color(resolved(currentColor: black))
  }
}

/// A color function that a relative color can be written in.
enum ColorFunction: Sendable, Equatable {
  case rgb
  case hsl
  case hwb
  case lab
  case lch
  case oklab
  case oklch
  /// `color()` in a color space.
  case color(CSSColorSpace)

  /// The function of a name, or `nil` for one that isn't a color function. `color()` is in sRGB until its space is
  /// read.
  init?(_ type: SVGFillType) {
    switch type {
    case .rgb, .rgba: self = .rgb
    case .hsl, .hsla: self = .hsl
    case .hwb: self = .hwb
    case .lab: self = .lab
    case .lch: self = .lch
    case .oklab: self = .oklab
    case .oklch: self = .oklch
    case .color: self = .color(.sRGB)
    case .colorMix, .url, .inherit, .current: return nil
    }
  }

  /// The index of the hue among the components, or `nil` for a function without one.
  var hueIndex: Int? {
    switch self {
    case .hsl, .hwb: 0
    case .lch, .oklch: 2
    default: nil
    }
  }

  /// The space whose hue is the hue of the function, or `nil` for a function without one.
  var hueSpace: ColorMixSpace? {
    switch self {
    case .hsl: .hsl
    case .hwb: .hwb
    case .lch: .lch
    case .oklch: .oklch
    default: nil
    }
  }

  /// The names of the components of the function, which a relative color in it takes from its origin, in order.
  var channelNames: Set<String> {
    Set(orderedChannelNames)
  }

  private var orderedChannelNames: [String] {
    switch self {
    case .rgb: ["r", "g", "b"]
    case .hsl: ["h", "s", "l"]
    case .hwb: ["h", "w", "b"]
    case .lab, .oklab: ["l", "a", "b"]
    case .lch, .oklch: ["l", "c", "h"]
    case .color(let space):
      switch space {
      case .xyz, .xyzD50, .xyzD65: ["x", "y", "z"]
      default: ["r", "g", "b"]
      }
    }
  }

  /// The values of the components of a color of sRGB in the function, by their names, as numbers that the function
  /// takes: 0 to 255 for `rgb()`, 0 to 100 for the saturation, the lightness, the whiteness and the blackness of
  /// `hsl()` and `hwb()`, and the hue in degrees, which is 0 for a color without one.
  func channels(ofSRGB rgb: ColorConversion.Vector) -> [String: Double] {
    let values: [Double]
    switch self {
    case .rgb: values = [rgb.0 * 255, rgb.1 * 255, rgb.2 * 255]
    case .hsl: values = ColorMixSpace.hsl.components(ofSRGB: rgb).map { $0 ?? 0 }
    case .hwb: values = ColorMixSpace.hwb.components(ofSRGB: rgb).map { $0 ?? 0 }
    case .lab: values = ColorMixSpace.lab.components(ofSRGB: rgb).map { $0 ?? 0 }
    case .lch: values = ColorMixSpace.lch.components(ofSRGB: rgb).map { $0 ?? 0 }
    case .oklab: values = ColorMixSpace.oklab.components(ofSRGB: rgb).map { $0 ?? 0 }
    case .oklch: values = ColorMixSpace.oklch.components(ofSRGB: rgb).map { $0 ?? 0 }
    case .color(let space):
      let c = ColorConversion.components(ofSRGB: rgb, in: space)
      values = [c.0, c.1, c.2]
    }
    return Dictionary(uniqueKeysWithValues: zip(orderedChannelNames, values))
  }
}

/// A relative color: a color function whose components can be the components of its origin, by their names.
struct RelativeColor: Sendable, Equatable {
  let function: ColorFunction
  let origin: ColorExpression
  let components: [SVGAttributeScanner.ColorComponent]
  /// The alpha, which is the alpha of the origin where it's omitted.
  let alpha: SVGAttributeScanner.ColorComponent?

  /// The color with the components of an origin and the components that are `none` missing, or with a hue that its
  /// channels don't keep, or `nil` for a color without them or with components that the function doesn't take.
  ///
  /// - Parameter originHue: The hue of the origin in the function, which its channels don't keep, such as the hue of
  ///   a gray, or `nil` for the hue of its channels.
  func missingColor(origin: SVGColor, originHue: Double? = nil) -> MissingColor? {
    guard let (components, alpha) = resolvedComponents(origin: origin, originHue: originHue),
      let color = color(components: components, alpha: alpha)
    else { return nil }
    return MissingColor.of(
      function: function, isMissing: self.components.map { $0 == .none },
      isAlphaMissing: self.alpha == SVGAttributeScanner.ColorComponent.none,
      hue: function.hueIndex.map { components[$0].value }, color: color)
  }

  /// The color with the components of an origin, or `nil` for components that the function doesn't take.
  ///
  /// - Parameter originHue: The hue of the origin in the function, which its channels don't keep, such as the hue of
  ///   a gray, or `nil` for the hue of its channels.
  func color(origin: SVGColor, originHue: Double? = nil) -> SVGColor? {
    guard let (components, alpha) = resolvedComponents(origin: origin, originHue: originHue) else { return nil }
    return color(components: components, alpha: alpha)
  }

  private func color(
    components: [SVGAttributeScanner.ColorComponent], alpha: SVGAttributeScanner.ColorComponent
  ) -> SVGColor? {
    SVGAttributeScanner.color(of: function, components: components, alpha: alpha, isLegacy: false, isRelative: true)
  }

  /// The components and the alpha with the names of the components of an origin replaced by their values, or `nil`
  /// for an origin without them.
  private func resolvedComponents(
    origin: SVGColor, originHue: Double?
  ) -> (components: [SVGAttributeScanner.ColorComponent], alpha: SVGAttributeScanner.ColorComponent)? {
    guard let c = origin.components else { return nil }
    var channels = function.channels(ofSRGB: (c.red, c.green, c.blue))
    channels["alpha"] = c.alpha
    if let originHue { channels["h"] = originHue }
    func value(_ component: SVGAttributeScanner.ColorComponent) -> SVGAttributeScanner.ColorComponent {
      switch component {
      case .channel(let name):
        return .number(channels[name] ?? 0)
      case .calc(let expression, let isPercentage):
        let value = expression.node.value(length: { _ in 0 }, percentage: { $0 }, channel: { channels[$0] ?? 0 })
        return isPercentage ? .percentage(value) : .number(value)
      default:
        return component
      }
    }
    return (components.map(value), value(alpha ?? .channel("alpha")))
  }
}

/// A color whose function has missing components, which are `none`, with the color that it is where they're 0, or
/// a hue that the channels of the color don't keep, such as the hue of a gray.
///
/// CSS Color 4 keeps both in computed values, and interpolates with them. A color keeps only its channels of sRGB,
/// so that it doesn't grow, and the colors with them are expressions, which are rare.
struct MissingColor: Sendable, Equatable {
  let function: ColorFunction
  /// Whether each of the three components of the function is missing.
  let isMissing: [Bool]
  let isAlphaMissing: Bool
  /// The color with the missing components as 0.
  let color: SVGColor
  /// The hue of the function, from 0 to 360, for a color whose channels have no hue in it, such as a gray, or `nil`
  /// for the hue of the channels.
  let hue: Double?

  init(function: ColorFunction, isMissing: [Bool], isAlphaMissing: Bool, color: SVGColor, hue: Double? = nil) {
    self.function = function
    self.isMissing = isMissing
    self.isAlphaMissing = isAlphaMissing
    self.color = color
    self.hue = hue
  }

  /// A color of a function with its missing components and its hue, or `nil` for a color without missing
  /// components whose channels keep its hue.
  ///
  /// - Parameter hue: The hue of the function, which the color keeps where its channels have no hue in the function
  ///   and it isn't 0, or `nil` for a function without one.
  static func of(
    function: ColorFunction, isMissing: [Bool], isAlphaMissing: Bool, hue: Double?, color: SVGColor
  ) -> MissingColor? {
    var keptHue: Double?
    if let index = function.hueIndex, let hue, !isMissing[index], let space = function.hueSpace,
      let c = color.components, space.components(ofSRGB: (c.red, c.green, c.blue))[index] == nil
    {
      let degrees = hue.truncatingRemainder(dividingBy: 360)
      let normalized = degrees < 0 ? degrees + 360 : degrees
      keptHue = normalized == 0 || !normalized.isFinite ? nil : normalized
    }
    let hasMissing = isMissing.contains(true) || isAlphaMissing
    guard hasMissing || keptHue != nil else { return nil }
    return MissingColor(
      function: function, isMissing: isMissing, isAlphaMissing: isAlphaMissing,
      color: hasMissing ? color.interpolatingInOklab : color, hue: keptHue)
  }

  /// Whether a component or the alpha is missing.
  var hasMissingComponents: Bool {
    isMissing.contains(true) || isAlphaMissing
  }

  /// The hue that the color keeps, which a relative color of the same function takes, or `nil` for another function,
  /// whose hue of a gray is 0, as browsers take it even from `hsl()` to `hwb()`.
  func hue(in other: ColorFunction) -> Double? {
    guard let hue, let index = function.hueIndex, !isMissing[index], function.hueSpace == other.hueSpace
    else { return nil }
    return hue
  }

  /// The components of the color in a space that `color-mix()` interpolates in, with `nil` for the components that
  /// are missing, which are the components of the space analogous to the missing ones of the function, as CSS Color
  /// 4 carries them forward, and for the hue of a color without one, and its alpha, `nil` if it's missing.
  func components(in space: ColorMixSpace) -> (components: [Double?], alpha: Double?) {
    let black = SVGColor.named(SVGColorName(name: "black"))
    let c = color.components ?? black.components!
    var components = space.components(ofSRGB: (c.red, c.green, c.blue))
    if let hue, let index = space.hueIndex, function.hueSpace == space {
      components[index] = hue
    }
    let missingKinds = Set(zip(function.componentKinds, isMissing).compactMap { $1 ? $0 : nil })
    for (index, kind) in space.componentKinds.enumerated() where kind.map(missingKinds.contains) == true {
      components[index] = nil
    }
    return (components, isAlphaMissing ? nil : c.alpha)
  }

  /// The color with its missing components as the ones of another color in the space that the colors are
  /// interpolated in, for the missing components of the function that are analogous to the components of the space.
  ///
  /// A color with missing components is interpolated in Oklab, as CSS Color 4 interpolates it even when its function
  /// is `rgb()`, `hsl()` or `hwb()`. SMIL animations interpolate it in sRGB.
  ///
  /// - Parameter inSRGB: Whether the colors are interpolated in sRGB, instead of Oklab.
  func filled(from other: SVGColor, inSRGB: Bool = false) -> SVGColor {
    // A color that keeps only its hue is interpolated as its color, whose hue the interpolation doesn't use.
    guard hasMissingComponents else { return inSRGB ? color.interpolatingInSRGB : color }
    let space: ColorMixSpace = inSRGB ? .sRGB : .oklab
    let (components, alpha) = components(in: space)
    guard let o = other.components else { return color }
    let others = space.components(ofSRGB: (o.red, o.green, o.blue))
    let filled = components.enumerated().map { $1 ?? others[$0] ?? 0 }
    let rgb = space.sRGB(ofComponents: filled)
    return SVGAttributeScanner.color(
      red: rgb.0, green: rgb.1, blue: rgb.2, alpha: alpha ?? o.alpha, interpolatesInSRGB: inSRGB)
  }
}

/// A kind of components of color functions and spaces, which CSS Color 4 calls analogous, and carries a missing
/// component forward in when it converts a color to another space.
enum ColorComponentKind: Sendable {
  /// The reds, `r` and `x`.
  case red
  /// The greens, `g` and `y`.
  case green
  /// The blues, `b` and `z`.
  case blue
  case lightness
  /// The chroma and the saturation.
  case colorfulness
  case hue
  /// The opposing `a` of Lab and Oklab.
  case opponentA
  /// The opposing `b` of Lab and Oklab.
  case opponentB
}

extension ColorFunction {
  /// The kinds of the components of the function, or `nil` for a component of no kind, such as the whiteness of
  /// `hwb()`.
  var componentKinds: [ColorComponentKind?] {
    switch self {
    case .rgb, .color: [.red, .green, .blue]
    case .hsl: [.hue, .colorfulness, .lightness]
    case .hwb: [.hue, nil, nil]
    case .lab, .oklab: [.lightness, .opponentA, .opponentB]
    case .lch, .oklch: [.lightness, .colorfulness, .hue]
    }
  }
}

extension ColorMixSpace {
  /// The kinds of the components of the space, or `nil` for a component of no kind, such as the whiteness of HWB.
  var componentKinds: [ColorComponentKind?] {
    switch self {
    case .hsl: [.hue, .colorfulness, .lightness]
    case .hwb: [.hue, nil, nil]
    case .lab, .oklab: [.lightness, .opponentA, .opponentB]
    case .lch, .oklch: [.lightness, .colorfulness, .hue]
    default: [.red, .green, .blue]
    }
  }
}
