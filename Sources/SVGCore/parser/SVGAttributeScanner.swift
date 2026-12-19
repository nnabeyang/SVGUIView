import Foundation
import _CShims

struct SVGAttributeScanner {
  var reader: BufferReader

  init(bytes: BufferView<UInt8>) {
    reader = BufferReader(bytes: bytes)
  }

  mutating func consume(ascii: UInt8) -> Bool {
    guard let ch = reader.consumeWhitespace(),
      ch == ascii
    else { return false }
    reader.advance()
    return true
  }

  /// The name at the reader, or `nil` if the next character can't be in a name.
  mutating func scanIdentity() -> String? {
    guard reader.peek().isName else { return nil }
    return consumeName()
  }

  mutating func consumeName() -> String {
    let ch = reader.peek()
    precondition(ch.isName)
    let start = reader.readIndex
    var size = 0
    while true {
      let c = reader.peek(offset: size)
      guard c > 0 else {
        reader.moveReaderIndex(forwardBy: size)
        let end = reader.readIndex
        return String(decoding: reader.bytes[start..<end], as: UTF8.self)
      }
      if c.isName {
        size += 1
        continue
      }
      reader.moveReaderIndex(forwardBy: size)
      let end = reader.readIndex
      return String(decoding: reader.bytes[start..<end], as: UTF8.self)
    }
  }

  /// The string in quotes at the reader. A string without the closing quote ends at the end of the value, as in
  /// CSS.
  mutating func consumeString() -> String {
    let endingCodePoint = reader.peek()
    precondition(endingCodePoint == UInt8(ascii: "'") || endingCodePoint == UInt8(ascii: "\""))
    _ = reader.read()
    let start = reader.readIndex
    var size = 0
    while case let c = reader.peek(offset: size), c > 0, c != endingCodePoint {
      size += 1
    }
    reader.moveReaderIndex(forwardBy: size)
    let end = reader.readIndex
    if !reader.isEOF {
      reader.advance()
    }
    return String(decoding: reader.bytes[start..<end], as: UTF8.self)
  }

  mutating func scanNumber() -> Double? {
    let ch = reader.peek()
    guard ch > 0 else { return nil }
    switch ch {
    case asciiNumbers, UInt8(ascii: "+"), UInt8(ascii: "-"), UInt8(ascii: "."):
      break
    default:
      return nil
    }
    let start = reader.readIndex
    reader.skipNumber()
    let end = reader.readIndex
    return Double(prevalidatedBuffer: reader.bytes[start..<end])
  }

  mutating func scanBool() -> Bool? {
    guard let ascii = reader.read() else { return nil }
    switch ascii {
    case UInt8(ascii: "0"): return false
    case UInt8(ascii: "1"): return true
    default:
      return nil
    }
  }

  @discardableResult
  mutating func consumeWhitespaceIfNext(_ ch: UInt8) -> UInt8? {
    let cc = reader.consumeWhitespace()
    if let cc = cc, cc == ch {
      reader.advance()
      return reader.consumeWhitespace()
    }
    return cc
  }
}

extension SVGAttributeScanner {
  /// The arguments of a `url()` whose name is read, from its opening parenthesis to its closing one, which can be
  /// in quotes, or `nil` if the function isn't closed.
  mutating func scanURLArguments() -> String? {
    guard consume(ascii: UInt8(ascii: "(")) else { return nil }
    let start = reader.readIndex
    var quote: UInt8?
    while let byte = reader.read() {
      if let open = quote {
        if byte == open { quote = nil }
      } else if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") {
        quote = byte
      } else if byte == UInt8(ascii: ")") {
        let end = reader.bytes.index(before: reader.readIndex)
        return String(decoding: reader.bytes[start..<end], as: UTF8.self)
      }
    }
    return nil
  }
}

/// The text that the arguments of a `url()` reference: the URL in quotes or not, with the whitespace around it
/// removed, as SVG 2 processes URLs, or `nil` if the quotes aren't closed.
func urlReference(arguments: some StringProtocol) -> String? {
  var reference = arguments.trimmingCharacters(in: .whitespacesAndNewlines)[...]
  if let quote = reference.first, quote == "\"" || quote == "'" {
    guard reference.count >= 2, reference.last == quote else { return nil }
    reference = reference.dropFirst().dropLast()
  }
  return reference.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// The ID of the element of the document that the arguments of a `url()` reference, or `nil` if they don't reference
/// one, such as a URL of another document. An ID can start with whitespace, which no element has.
func localReferenceID(arguments: some StringProtocol) -> String? {
  guard let reference = urlReference(arguments: arguments), reference.first == "#", reference.count > 1 else {
    return nil
  }
  return String(reference.dropFirst())
}

// for points attribute of polyline and polygon tags
extension SVGAttributeScanner {
  mutating func scanPoints() -> [CGPoint] {
    var points = [CGPoint]()
    while !reader.isEOF {
      consumeWhitespaceIfNext(UInt8(ascii: ","))
      guard let x = scanNumber() else { break }
      consumeWhitespaceIfNext(UInt8(ascii: ","))
      guard let y = scanNumber() else { break }
      points.append(CGPoint(x: x, y: y))
    }
    return points
  }
}

// for font attributes
extension SVGAttributeScanner {
  private static let familyNames = [
    "cursive",
    "fantasy",
    "monospace",
    "sans-serif",
    "serif",
    "standard",
  ]

  /// The families of a `font-family` value, separated by commas, or none if the value isn't a list of families.
  ///
  /// A family is a string, or a sequence of identifiers separated by whitespace, whose name is the identifiers joined
  /// by single spaces, as CSS Fonts 4 reads a family name without quotes: `Times New Roman` is one family. A single
  /// identifier that names a generic family, such as `serif`, is the generic family, and a string never is.
  mutating func scanFontFamilies() -> [String] {
    var families = [String]()
    guard reader.consumeWhitespace() != nil else { return families }
    while !reader.isEOF {
      let ch = reader.peek()
      if ch == UInt8(ascii: "\"") || ch == UInt8(ascii: "'") {
        families.append(consumeString())
      } else if let first = scanIdentity() {
        var names = [first]
        while reader.consumeWhitespace() != nil, reader.peek().isName {
          names.append(consumeName())
        }
        let family = names.joined(separator: " ")
        families.append(names.count == 1 && Self.familyNames.contains(family) ? "-webkit-\(family)" : family)
      } else {
        return []
      }
      // A family ends at a comma or at the end of the value.
      guard let next = reader.consumeWhitespace() else { break }
      guard next == UInt8(ascii: ",") else { return [] }
      reader.advance()
      _ = reader.consumeWhitespace()
    }
    return families
  }
}

// for stroke attribute
extension SVGAttributeScanner {
  mutating func scanHex() -> String? {
    guard consume(ascii: UInt8(ascii: "#")) else { return nil }
    let start = reader.readIndex
    reader.skipHex()
    let end = reader.readIndex
    guard start != end else { return nil }
    return String(decoding: reader.bytes[start..<end], as: UTF8.self)
  }
}

// for fill/color attribute
extension SVGAttributeScanner {
  mutating func scanColorDimension() -> ColorDimension? {
    guard let value = scanNumber() else { return nil }
    if let ch = reader.consumeWhitespace(), ch == UInt8(ascii: "%") {
      reader.advance()
      return .percent(value)
    } else {
      return .absolute(value)
    }
  }

  /// A value of `fill` or `stroke`. A name that isn't a color paints black if anything follows it.
  mutating func scanPaint() -> Paint? {
    guard let ascii = reader.consumeWhitespace() else { return nil }
    if ascii == UInt8(ascii: "#") {
      // Nothing but hexadecimal digits makes the color.
      guard let hex = scanHex(), let color = SVGHexColor(hex: hex), reader.consumeWhitespace() == nil else {
        return nil
      }
      return .color(.hex(color))
    }

    guard let name = scanIdentity() else {
      return nil
    }
    guard let type = SVGFillType(rawValue: name.lowercased()) else {
      _ = reader.consumeWhitespace()
      guard reader.isEOF else { return .color(.named(SVGColorName(name: "black"))) }
      switch name.lowercased() {
      case "none": return Paint.none
      case "context-fill": return .contextFill
      case "context-stroke": return .contextStroke
      default: return .color(.named(SVGColorName(name: name)))
      }
    }
    switch type {
    case .current:
      return .currentColor
    case .inherit:
      return nil
    case .rgb, .rgba, .hsl, .hsla, .hwb, .lab, .lch, .oklab, .oklch, .color, .colorMix:
      return scanColorExpression(type: type).map { expression in
        if case .color(let color) = expression { .color(color) } else { .expression(expression) }
      }
    case .url:
      guard let id = scanURLArguments().flatMap({ localReferenceID(arguments: $0) }) else { return nil }
      // The fallback is the rest of the value: a paint other than a paint server, with nothing after it.
      guard reader.consumeWhitespace() != nil else { return .url(id, fallback: nil) }
      guard let fallback = scanPaint(), reader.isEOF else { return nil }
      // The fallback is `none` or a color.
      switch fallback {
      case .url, .contextFill, .contextStroke: return nil
      default: break
      }
      return .url(id, fallback: fallback)
    }
  }

  /// A color, or `nil` for a value that isn't one or that `currentcolor` is part of.
  mutating func scanColor() -> SVGColor? {
    switch scanColorExpression() {
    case .color(let color)?: return color
    case .missing(let color)?: return color.color
    default: return nil
    }
  }

  /// A color, or an expression that `currentcolor` is part of, such as `currentcolor` itself or a `color-mix()` of
  /// it, or `nil` for a value that isn't one.
  mutating func scanColorExpression() -> ColorExpression? {
    guard let ascii = reader.consumeWhitespace() else { return nil }
    if ascii == UInt8(ascii: "#") {
      guard let hex = scanHex() else { return nil }
      return SVGHexColor(hex: hex).map { .color(.hex($0)) }
    }

    guard let name = scanIdentity() else {
      return nil
    }
    guard let type = SVGFillType(rawValue: name.lowercased()) else {
      return .color(.named(SVGColorName(name: name)))
    }
    if type == .current { return .currentColor }
    return scanColorExpression(type: type)
  }

  /// A color function after its name, as a color or an expression that `currentcolor` is part of.
  private mutating func scanColorExpression(type: SVGFillType) -> ColorExpression? {
    if type == .colorMix { return scanColorMix() }
    guard var function = ColorFunction(type), consume(ascii: UInt8(ascii: "(")) else { return nil }
    let origin: ColorExpression?
    if consumeFromKeyword() {
      // A relative color, whose components can be the names of the components of its origin.
      guard let color = scanColorExpression() else { return nil }
      if case .color(let value) = color, value.toCGColor(opacity: 1) == nil { return nil }
      origin = color
    } else {
      origin = nil
    }
    if case .color = function {
      guard reader.consumeWhitespace() != nil, let name = scanIdentity(),
        let space = CSSColorSpace(rawValue: name.lowercased())
      else { return nil }
      function = .color(space)
    }
    guard
      let (components, alpha, isLegacy) = scanColorComponents(
        hueAt: function.hueIndex, allowsChannels: origin != nil)
    else { return nil }
    guard let origin else {
      guard let color = Self.color(of: function, components: components, alpha: alpha, isLegacy: isLegacy) else {
        return nil
      }
      // `none` is a missing component, which interpolation takes from the other color. The hue of a gray is kept
      // too, as browsers keep it, which the channels of the color don't.
      let missing = MissingColor.of(
        function: function, isMissing: components.map { $0 == .none }, isAlphaMissing: alpha == ColorComponent.none,
        hue: function.hueIndex.map { components[$0].value }, color: color)
      return missing.map { .missing($0) } ?? .color(color)
    }
    // A relative color has only the modern syntax, and the names of the components of its function.
    let names = function.channelNames.union(["alpha"])
    guard !isLegacy,
      (components + [alpha].compactMap { $0 }).allSatisfy({
        switch $0 {
        case .channel(let name): names.contains(name)
        case .calc(let expression, _): expression.node.channelNames.isSubset(of: names)
        default: true
        }
      })
    else { return nil }
    return ColorExpression.relative(
      RelativeColor(function: function, origin: origin, components: components, alpha: alpha)
    ).simplified
  }

  /// Whether the next name is `from` and a space follows it, which starts a relative color, and reads it if it is.
  private mutating func consumeFromKeyword() -> Bool {
    guard reader.consumeWhitespace() != nil else { return false }
    let letters = "from".utf8.map { $0 }
    for (offset, letter) in letters.enumerated() {
      let ascii = reader.peek(offset: offset)
      guard ascii == letter || ascii == letter - 32 else { return false }
    }
    let next = reader.peek(offset: letters.count)
    guard
      next == UInt8(ascii: " ") || next == UInt8(ascii: "\t") || next == UInt8(ascii: "\n")
        || next == UInt8(ascii: "\r") || next == 0x0C
    else { return false }
    reader.moveReaderIndex(forwardBy: letters.count)
    return true
  }

  /// `color-mix()` after its name: `in` a color space, and a method of interpolating hues for a space with them,
  /// and two colors, each with a percentage that can be omitted, before or after it.
  private mutating func scanColorMix() -> ColorExpression? {
    guard consume(ascii: UInt8(ascii: "(")), reader.consumeWhitespace() != nil, scanIdentity()?.lowercased() == "in",
      reader.consumeWhitespace() != nil, let spaceName = scanIdentity(),
      let space = ColorMixSpace(rawValue: spaceName.lowercased())
    else { return nil }
    var method = HueInterpolationMethod.shorter
    if reader.consumeWhitespace() != UInt8(ascii: ",") {
      guard space.isPolar, let name = scanIdentity(), let hueMethod = HueInterpolationMethod(rawValue: name.lowercased()),
        reader.consumeWhitespace() != nil, scanIdentity()?.lowercased() == "hue"
      else { return nil }
      method = hueMethod
    }
    guard consume(ascii: UInt8(ascii: ",")), let (color1, percentage1) = scanColorMixOperand(),
      consume(ascii: UInt8(ascii: ",")), let (color2, percentage2) = scanColorMixOperand(),
      consume(ascii: UInt8(ascii: ")")), ColorConversion.mixWeights(percentage1, percentage2) != nil
    else { return nil }
    return ColorExpression.mix(space, method, color1, percentage1, color2, percentage2).simplified
  }

  /// A color of `color-mix()` and its percentage, which comes before or after it and can be omitted.
  private mutating func scanColorMixOperand() -> (ColorExpression, Double?)? {
    var percentage = scanPercentageIfNext()
    // A name that isn't a color makes the mix invalid.
    guard let color = scanColorExpression() else { return nil }
    if case .color(let value) = color, value.toCGColor(opacity: 1) == nil { return nil }
    if percentage == nil {
      percentage = scanPercentageIfNext()
    }
    return (color, percentage)
  }

  /// A percentage if the next characters are a number, which needs a percent sign, or `nil` if they aren't a
  /// number or the number isn't a percentage, which makes `color-mix()` invalid where it's checked.
  private mutating func scanPercentageIfNext() -> Double? {
    guard let next = reader.consumeWhitespace(),
      next == UInt8(ascii: "+") || next == UInt8(ascii: "-") || next == UInt8(ascii: ".")
        || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(next),
      let value = scanNumber()
    else { return nil }
    guard reader.peek() == UInt8(ascii: "%") else { return .nan }
    reader.advance()
    return value
  }

  /// The color of a function and its components, or `nil` for components that the function doesn't take.
  ///
  /// - Parameters:
  ///   - isLegacy: Whether the components are separated by commas, in the legacy syntax.
  ///   - isRelative: Whether the color is a relative color, whose components aren't clamped to sRGB in the functions
  ///     of sRGB, as CSS Color 5 specifies, so that it keeps an origin outside sRGB.
  static func color(
    of function: ColorFunction, components: [ColorComponent], alpha: ColorComponent?, isLegacy: Bool,
    isRelative: Bool = false
  ) -> SVGColor? {
    switch function {
    case .rgb:
      // The legacy syntax with commas takes numbers or percentages, but not both.
      guard !isLegacy || components.allSatisfy(\.isPercentage) || components.allSatisfy(\.isNumber) else {
        return nil
      }
      if isRelative {
        let (red, green, blue) = (components[0], components[1], components[2])
        return Self.color(
          red: red.value(percentOf: 255) / 255, green: green.value(percentOf: 255) / 255,
          blue: blue.value(percentOf: 255) / 255, alpha: alpha?.alpha ?? 1, space: .sRGB)
      }
      // Each channel is a number from 0 to 255 or a percentage, which the color keeps.
      let dimensions = components.map { channel -> ColorDimension in
        switch channel {
        case .number(let value): .absolute(min(max(value, 0), 255))
        case .percentage(let value): .percent(min(max(value, 0), 100))
        case .none, .channel, .calc: .absolute(0)
        }
      }
      guard let alpha else { return .rgb(SVGRGBColor(r: dimensions[0], g: dimensions[1], b: dimensions[2])) }
      return .rgba(SVGRGBAColor(r: dimensions[0], g: dimensions[1], b: dimensions[2], a: alpha.alpha))
    case .hsl:
      guard !isLegacy || components.dropFirst().allSatisfy(\.isPercentage) else { return nil }
      // A negative saturation is 0%, and the other values outside their ranges make colors outside sRGB, whose
      // channels are clamped, since `hsl()` is a function of sRGB.
      let (red, green, blue) = ColorConversion.sRGB(
        hue: components[0].value, saturation: max(components[1].value, 0), lightness: components[2].value)
      return Self.color(
        red: red, green: green, blue: blue, alpha: alpha?.alpha ?? 1, clampsToSRGB: !isRelative,
        interpolatesInSRGB: !isRelative, space: isRelative ? .sRGB : nil)
    case .hwb:
      guard !isLegacy else { return nil }
      let (red, green, blue) = ColorConversion.sRGB(
        hue: components[0].value, whiteness: components[1].value, blackness: components[2].value)
      return Self.color(
        red: red, green: green, blue: blue, alpha: alpha?.alpha ?? 1, clampsToSRGB: !isRelative,
        interpolatesInSRGB: !isRelative, space: isRelative ? .sRGB : nil)
    case .lab, .lch, .oklab, .oklch:
      // These functions have only the modern syntax. The lightness and the chroma have the ranges of CSS Color 4,
      // which their percentages are of, and the other values can make colors outside sRGB.
      guard !isLegacy else { return nil }
      let isPolar = function == .lch || function == .oklch
      let isOK = function == .oklab || function == .oklch
      let lightnessRange: Double = isOK ? 1 : 100
      let lightness = min(max(components[0].value(percentOf: lightnessRange), 0), lightnessRange)
      let a: Double
      let b: Double
      if isPolar {
        let chroma = max(components[1].value(percentOf: isOK ? 0.4 : 150), 0)
        (a, b) = ColorConversion.ab(chroma: chroma, hue: components[2].value)
      } else {
        a = components[1].value(percentOf: isOK ? 0.4 : 125)
        b = components[2].value(percentOf: isOK ? 0.4 : 125)
      }
      let (red, green, blue) =
        isOK
        ? ColorConversion.sRGB(oklabLightness: lightness, a: a, b: b)
        : ColorConversion.sRGB(lightness: lightness, a: a, b: b)
      let space: ColorMixSpace = isPolar ? (isOK ? .oklch : .lch) : (isOK ? .oklab : .lab)
      return Self.color(red: red, green: green, blue: blue, alpha: alpha?.alpha ?? 1, space: space)
    case .color(let space):
      // The three components of the color space, where 100% is 1.
      guard !isLegacy else { return nil }
      let (red, green, blue) = ColorConversion.sRGB(
        (components[0].value(percentOf: 1), components[1].value(percentOf: 1), components[2].value(percentOf: 1)),
        in: space)
      // `xyz` is written as `xyz-d65`, which it's another name of.
      return Self.color(
        red: red, green: green, blue: blue, alpha: alpha?.alpha ?? 1,
        space: space == .xyz ? .xyzD65 : ColorMixSpace(rawValue: space.rawValue))
    }
  }

  /// A number, a percentage, or `none`, which is 0, in a color function, or the name of a component of the origin of
  /// a relative color, which is replaced by its value.
  enum ColorComponent: Sendable, Equatable {
    case number(Double)
    case percentage(Double)
    case none
    case channel(String)
    /// A math function with the names of the components of the origin of a relative color in it, which is a
    /// percentage or a number, and is replaced by its value.
    case calc(CalcExpression, isPercentage: Bool)

    /// The component that a math function is: its value, if it doesn't use the components of an origin.
    init(calc node: CalcNode, type: CalcType) {
      guard node.hasChannels else {
        self = type == .percentage ? .percentage(node.constant()) : .number(node.constant())
        return
      }
      self = .calc(CalcExpression(node), isPercentage: type == .percentage)
    }

    var value: Double {
      switch self {
      case .number(let value), .percentage(let value): value
      case .none, .channel, .calc: 0
      }
    }

    /// The value, where a percentage is of `range`.
    func value(percentOf range: Double) -> Double {
      switch self {
      case .number(let value): value
      case .percentage(let value): value / 100 * range
      case .none, .channel, .calc: 0
      }
    }

    var isPercentage: Bool {
      switch self {
      case .percentage: true
      case .calc(_, let isPercentage): isPercentage
      default: false
      }
    }

    var isNumber: Bool {
      switch self {
      case .number: true
      case .calc(_, let isPercentage): !isPercentage
      default: false
      }
    }

    /// The value as an alpha from 0 to 1.
    var alpha: Double {
      switch self {
      case .number(let value): min(max(value, 0), 1)
      case .percentage(let value): min(max(value / 100, 0), 1)
      case .none, .channel, .calc: 0
      }
    }
  }

  /// The arguments of a color function after its opening parenthesis, or after the color space of `color()` or the
  /// origin of a relative color, to its closing parenthesis: three components and an alpha, which is optional,
  /// separated by commas in the legacy syntax, or by spaces with a slash before the alpha in the modern one, which
  /// also takes `none`.
  ///
  /// - Parameters:
  ///   - hueIndex: The index of the component that is a hue, such as 0 for `hsl()`, or `nil` for none.
  ///   - allowsChannels: Whether the components can be the names of the components of the origin of a relative
  ///     color.
  private mutating func scanColorComponents(
    hueAt hueIndex: Int?, allowsChannels: Bool = false
  ) -> (components: [ColorComponent], alpha: ColorComponent?, isLegacy: Bool)? {
    var components = [ColorComponent]()
    var isLegacy = false
    for index in 0..<3 {
      if index == 1 {
        isLegacy = reader.consumeWhitespace() == UInt8(ascii: ",")
      }
      if index > 0, isLegacy, !consume(ascii: UInt8(ascii: ",")) { return nil }
      guard
        let component = index == hueIndex
          ? scanHue(allowsChannels: allowsChannels) : scanColorComponent(allowsChannels: allowsChannels)
      else { return nil }
      components.append(component)
    }
    var alpha: ColorComponent?
    if consume(ascii: UInt8(ascii: isLegacy ? "," : "/")) {
      guard let component = scanColorComponent(allowsChannels: allowsChannels) else { return nil }
      alpha = component
    }
    guard consume(ascii: UInt8(ascii: ")")) else { return nil }
    // `none` is a component only in the modern syntax.
    if isLegacy, (components + [alpha].compactMap { $0 }).contains(where: { if case .none = $0 { true } else { false } }) {
      return nil
    }
    return (components, alpha, isLegacy)
  }

  /// A component of a color function: a number, a percentage, or `none`, or the name of a component of the origin
  /// of a relative color where it's allowed.
  private mutating func scanColorComponent(allowsChannels: Bool = false) -> ColorComponent? {
    // A name starts with a letter, unlike a number.
    if reader.consumeWhitespace()?.isNameStart == true {
      let name = consumeName()
      if reader.peek() == UInt8(ascii: "(") {
        return scanMathFunction(named: name, types: [.number, .percentage], allowsChannels: allowsChannels)
      }
      return Self.component(named: name, allowsChannels: allowsChannels)
    }
    guard let value = scanNumber() else { return nil }
    if reader.peek() == UInt8(ascii: "%") {
      reader.advance()
      return .percentage(value)
    }
    return .number(value)
  }

  /// A hue in degrees: a number, an angle, or `none`, or the name of a component of the origin of a relative color
  /// where it's allowed.
  private mutating func scanHue(allowsChannels: Bool = false) -> ColorComponent? {
    // A name starts with a letter, unlike a number.
    if reader.consumeWhitespace()?.isNameStart == true {
      let name = consumeName()
      if reader.peek() == UInt8(ascii: "(") {
        return scanMathFunction(named: name, types: [.number, .angle], allowsChannels: allowsChannels)
      }
      return Self.component(named: name, allowsChannels: allowsChannels)
    }
    guard let value = scanNumber() else { return nil }
    guard reader.peek().isNameStart else { return .number(value) }
    switch consumeName().lowercased() {
    case "deg": return .number(value)
    case "grad": return .number(value * 0.9)
    case "rad": return .number(value * 180 / .pi)
    case "turn": return .number(value * 360)
    default: return nil
    }
  }

  /// A color of red, green and blue of sRGB, where 0 to 1 is sRGB and the values outside are colors outside it.
  ///
  /// A value that is outside 0 to 1 by less than half a step of 8 bits, such as from the errors of the conversions
  /// of white of Display P3, is in sRGB.
  ///
  /// - Parameters:
  ///   - clampsToSRGB: Whether values outside 0 to 1 are clamped to it, for a function of sRGB.
  ///   - interpolatesInSRGB: Whether the color is interpolated in sRGB, for a color of `hsl()` or `hwb()`. Other
  ///     colors are interpolated in Oklab.
  static func color(
    red: Double, green: Double, blue: Double, alpha: Double, clampsToSRGB: Bool = false,
    interpolatesInSRGB: Bool = false, space: ColorMixSpace? = nil
  ) -> SVGColor {
    func channel(_ value: Double) -> ColorDimension {
      let limit = SVGColor.sRGBTolerance
      let isNearSRGB = -limit < value && value < 1 + limit
      return .absolute((clampsToSRGB || isNearSRGB ? min(max(value, 0), 1) : value) * 255)
    }
    return .rgba(
      SVGRGBAColor(
        r: channel(red), g: channel(green), b: channel(blue), a: alpha, interpolatesInSRGB: interpolatesInSRGB,
        space: space))
  }

  /// The names of the components of the functions, which a math function in a relative color can use. The function
  /// of the color checks that it has them.
  private static let channelNames: Set<String> = ["r", "g", "b", "h", "s", "l", "w", "a", "c", "x", "y", "z", "alpha"]

  /// A math function in a color function, after its name, of one of the given types, or `nil` if it's invalid. An
  /// angle is in degrees.
  private mutating func scanMathFunction(
    named name: String, types: Set<CalcType>, allowsChannels: Bool
  ) -> ColorComponent? {
    guard CalcNode.functionNames.contains(name.lowercased()) else { return nil }
    // The function runs to its matching parenthesis.
    let start = reader.readIndex
    var depth = 0
    var size = 0
    while true {
      let byte = reader.peek(offset: size)
      guard byte > 0 else { return nil }
      size += 1
      if byte == UInt8(ascii: "(") {
        depth += 1
      } else if byte == UInt8(ascii: ")") {
        depth -= 1
        if depth == 0 { break }
      }
    }
    reader.moveReaderIndex(forwardBy: size)
    let text = name + String(decoding: reader.bytes[start..<reader.readIndex], as: UTF8.self)
    let parser = CalcParser(percentages: .alone, channels: allowsChannels ? Self.channelNames : [])
    guard let node = parser.parse(text, types: types), let type = node.type(percentages: .alone) else { return nil }
    return ColorComponent(calc: node, type: type)
  }

  /// `none`, or the name of a component of the origin of a relative color where it's allowed, or `nil`.
  private static func component(named name: String, allowsChannels: Bool) -> ColorComponent? {
    let name = name.lowercased()
    if name == "none" { return ColorComponent.none }
    return allowsChannels ? .channel(name) : nil
  }

  /// A color, or an expression that `currentcolor` is part of, with nothing after it.
  static func parseColorExpression(description: String) -> ColorExpression? {
    var data = description
    return data.withUTF8 {
      let bytes = BufferView(unsafeBufferPointer: $0)!
      var scanner = SVGAttributeScanner(bytes: bytes)
      guard let expression = scanner.scanColorExpression(), scanner.reader.consumeWhitespace() == nil else {
        return nil
      }
      return expression
    }
  }

  static func parseColor(description: String) -> SVGColor? {
    var data = description
    return data.withUTF8 {
      let bytes = BufferView(unsafeBufferPointer: $0)!
      var scanner = SVGAttributeScanner(bytes: bytes)
      return scanner.scanColor()
    }
  }
}

extension SVGAttributeScanner {
  mutating func scanStdDeviation() -> StdDeviation? {
    _ = reader.consumeWhitespace()
    guard let x = scanNumber() else { return nil }
    _ = reader.consumeWhitespace()
    guard let y = scanNumber() else { return .iso(SVGLength(value: x, unit: .number)) }
    _ = reader.consumeWhitespace()
    if reader.isEOF {
      return .hetero(
        x: SVGLength(value: x, unit: .number),
        y: SVGLength(value: y, unit: .number))
    }
    return nil
  }
}

// for preserveAspectRatio attribute
extension SVGAttributeScanner {
  mutating func scanPreserveAspectRatio() -> PreserveAspectRatio? {
    _ = reader.consumeWhitespace()
    if reader.isEOF { return nil }
    guard let alignValue = scanIdentity(),
      let type = PreserveAspectRatio.AlignType(rawValue: alignValue)
    else {
      return nil
    }
    _ = reader.consumeWhitespace()
    let option: PreserveAspectRatio.Option = {
      guard !reader.isEOF,
        let optionValue = scanIdentity()
      else {
        return .meet
      }
      return PreserveAspectRatio.Option(rawValue: optionValue) ?? .meet
    }()
    switch type {
    case .xMinYMin:
      return .normal(x: .min, y: .min, option: option)
    case .xMidYMin:
      return .normal(x: .mid, y: .min, option: option)
    case .xMaxYMin:
      return .normal(x: .max, y: .min, option: option)
    case .xMinYMid:
      return .normal(x: .min, y: .mid, option: option)
    case .xMidYMid:
      return .normal(x: .mid, y: .mid, option: option)
    case .xMaxYMid:
      return .normal(x: .max, y: .mid, option: option)
    case .xMinYMax:
      return .normal(x: .min, y: .max, option: option)
    case .xMidYMax:
      return .normal(x: .mid, y: .max, option: option)
    case .xMaxYMax:
      return .normal(x: .max, y: .max, option: option)
    case .none:
      return PreserveAspectRatio.none
    }
  }
}

extension SVGAttributeScanner {
  mutating func scanClipPath() -> SVGClipPath? {
    guard let name = scanIdentity() else {
      return nil
    }
    guard let type = SVGClipPathType(rawValue: name.lowercased()) else {
      return nil
    }
    switch type {
    case .none:
      return SVGClipPath.none
    case .url:
      guard let id = scanURLArguments().flatMap({ localReferenceID(arguments: $0) }) else { return nil }
      return .url(url: id)
    }
  }
}

extension SVGAttributeScanner {
  mutating func scanMask() -> SVGMask? {
    guard let name = scanIdentity() else {
      return nil
    }
    guard let type = SVGClipPathType(rawValue: name.lowercased()) else {
      return nil
    }
    switch type {
    case .none:
      return SVGMask.none
    case .url:
      guard let id = scanURLArguments().flatMap({ localReferenceID(arguments: $0) }) else { return nil }
      return .url(url: id)
    }
  }
}

// for svg length
extension SVGAttributeScanner {
  /// Reads the unit of a length, which is ASCII case-insensitive (CSS Values 4), in CSS and in attributes alike,
  /// since SVG 2 parses the values of attributes as CSS values.
  mutating func scanLengthType() -> SVGLengthType {
    if reader.isEOF {
      return .number
    }
    // Lowers an ASCII uppercase letter.
    func read() -> UInt8? {
      guard let byte = reader.read() else { return nil }
      return (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte) ? byte | 0x20 : byte
    }
    guard let first = read() else { return .unknown }
    if reader.isEOF {
      switch first {
      case UInt8(ascii: "%"):
        return .percentage
      case UInt8(ascii: "q"):
        return .q
      default:
        return .unknown
      }
    }
    guard let second = read() else { return .unknown }
    if reader.isEOF {
      switch (first, second) {
      case (UInt8(ascii: "e"), UInt8(ascii: "m")):
        return .ems
      case (UInt8(ascii: "e"), UInt8(ascii: "x")):
        return .exs
      case (UInt8(ascii: "p"), UInt8(ascii: "x")):
        return .pixels
      case (UInt8(ascii: "c"), UInt8(ascii: "m")):
        return .centimeters
      case (UInt8(ascii: "m"), UInt8(ascii: "m")):
        return .millimeters
      case (UInt8(ascii: "i"), UInt8(ascii: "n")):
        return .inches
      case (UInt8(ascii: "p"), UInt8(ascii: "t")):
        return .points
      case (UInt8(ascii: "p"), UInt8(ascii: "c")):
        return .picas
      case (UInt8(ascii: "c"), UInt8(ascii: "h")):
        return .chs
      case (UInt8(ascii: "i"), UInt8(ascii: "c")):
        return .ic
      case (UInt8(ascii: "l"), UInt8(ascii: "h")):
        return .lhs
      case (UInt8(ascii: "v"), UInt8(ascii: "w")):
        return .vw
      case (UInt8(ascii: "v"), UInt8(ascii: "h")):
        return .vh
      case (UInt8(ascii: "v"), UInt8(ascii: "i")):
        return .vi
      case (UInt8(ascii: "v"), UInt8(ascii: "b")):
        return .vb
      default:
        return .unknown
      }
    }
    guard let third = read() else { return .unknown }
    if reader.isEOF {
      switch (first, second, third) {
      case (UInt8(ascii: "r"), UInt8(ascii: "e"), UInt8(ascii: "m")):
        return .rems
      case (UInt8(ascii: "r"), UInt8(ascii: "l"), UInt8(ascii: "h")):
        return .rlhs
      default:
        return .unknown
      }
    }
    guard let fourth = read() else { return .unknown }
    guard reader.isEOF else { return .unknown }
    switch (first, second, third, fourth) {
    case (UInt8(ascii: "v"), UInt8(ascii: "m"), UInt8(ascii: "a"), UInt8(ascii: "x")):
      return .vmax
    case (UInt8(ascii: "v"), UInt8(ascii: "m"), UInt8(ascii: "i"), UInt8(ascii: "n")):
      return .vmin
    default:
      return .unknown
    }
  }
}

extension Double {
  init?(prevalidatedBuffer buffer: BufferView<UInt8>) {
    let value = buffer.withUnsafePointer { nptr, count -> Double? in
      var endPtr: UnsafeMutablePointer<CChar>?
      let decodedValue = strtod_l(nptr, &endPtr, nil)
      if let endPtr, nptr.advanced(by: count) == endPtr {
        return decodedValue
      } else {
        return nil
      }
    }
    guard let value = value else {
      return nil
    }
    self = value
  }
}

extension UInt64 {
  init?(prevalidatedBuffer buffer: BufferView<UInt8>) {
    let value = buffer.withUnsafePointer { nptr, count -> UInt64? in
      var endPtr: UnsafeMutablePointer<CChar>?

      let decodedValue = strtoull_l(nptr, &endPtr, 16, nil)
      if let endPtr, nptr.advanced(by: count) == endPtr {
        return decodedValue
      } else {
        return nil
      }
    }
    guard let value = value else {
      return nil
    }
    self = value
  }
}

private var asciiNumbers: ClosedRange<UInt8> { UInt8(ascii: "0")...UInt8(ascii: "9") }
