// CoreText doesn't mark its immutable types, such as CTFontDescriptor, Sendable, though they can be used across
// threads.
@preconcurrency import CoreText
import Foundation
import _CSSParser

/// An `@font-face` rule: a font in another file or of the system, which `font-family` names.
struct FontFaceRule: Sendable, Equatable {
  /// Where a font can be read.
  enum Source: Sendable, Equatable {
    /// A file or a data URL, with the format that the rule gives it, in lowercase, or `nil`.
    case url(String, format: String?)
    /// A font of the system by its name.
    case local(String)
  }

  enum Style: Sendable, Equatable {
    case normal
    case italic
    /// The angles in degrees that the font has.
    case oblique(ClosedRange<Double>)
  }

  /// The family, as `font-family` names it.
  let family: String
  /// The sources in their order of preference.
  let sources: [Source]
  /// The weights that the font has.
  let weight: ClosedRange<Double>
  /// The widths that the font has, as percentages of the normal one.
  let width: ClosedRange<Double>
  let style: Style
  /// Whether the rule has a valid weight, width or style, instead of leaving it to the font.
  let declaresWeight: Bool
  let declaresWidth: Bool
  let declaresStyle: Bool
  /// The values that the rule gives the axes of the font, which the text can set again.
  let variationSettings: [FontVariationSetting]
  /// How many times as large the glyphs and the metrics of the font are as in a size.
  let sizeAdjust: Double

  /// The formats of fonts that Core Text reads.
  static let supportedFormats: Set<String> = ["woff", "woff2", "truetype", "opentype", "collection"]

  /// The rule of the descriptors of an `@font-face` block, by their names in lowercase, or `nil` if it has no family
  /// or no sources, which make it invalid.
  init?(descriptors: [String: String]) {
    guard let family = descriptors["font-family"].flatMap(Self.family), let src = descriptors["src"] else {
      return nil
    }
    let sources = Self.sources(src)
    guard !sources.isEmpty else { return nil }
    self.family = family
    self.sources = sources
    let weight = descriptors["font-weight"].flatMap(Self.weight)
    self.weight = weight ?? 400...400
    declaresWeight = weight != nil
    let width = descriptors["font-stretch"].flatMap(Self.width)
    self.width = width ?? FontStretchProperty.initial...FontStretchProperty.initial
    declaresWidth = width != nil
    let style = descriptors["font-style"].flatMap(Self.style)
    self.style = style ?? .normal
    declaresStyle = style != nil
    variationSettings = descriptors["font-variation-settings"].flatMap(FontVariationSetting.parse) ?? []
    sizeAdjust = descriptors["size-adjust"].flatMap(Self.sizeAdjust) ?? 1
  }

  /// The factor of `size-adjust`: a percentage that isn't negative.
  private static func sizeAdjust(_ text: String) -> Double? {
    var input = _CSSParser.Parser(input: ParserInput(input: text))
    let value: Double?
    switch input.next() {
    case .success(.percentage(let percentage)):
      value = Double(percentage.unitValue)
    case .success(.function(let name)):
      let node = CalcParser(percentages: .alone).parseFunction(named: name, &input, types: [.percentage])
      // A percentage that's out of range is clamped in a math function, and invalid without one.
      value = node.map { max($0.constant(), 0) / 100 }
    default:
      value = nil
    }
    guard let value, value.isFinite, value >= 0, input.isExhausted() else { return nil }
    return value
  }

  /// A family name: a string, or identifiers separated by spaces.
  private static func family(_ text: String) -> String? {
    var input = _CSSParser.Parser(input: ParserInput(input: text))
    if case .success(let name) = input.tryParse({ input in input.expectString() }), input.isExhausted() {
      return name
    }
    var names = [String]()
    while !input.isExhausted() {
      guard case .success(let name) = input.expectIdent() else { return nil }
      names.append(name)
    }
    return names.isEmpty ? nil : names.joined(separator: " ")
  }

  /// The sources of `src`: `url(…)` with an optional `format(…)`, and `local(…)`, separated by commas. A source
  /// that isn't valid, or of a format that Core Text doesn't read, is left out.
  private static func sources(_ text: String) -> [Source] {
    var input = _CSSParser.Parser(input: ParserInput(input: text))
    let parsed = input.parseCommaSeparated { input -> Result<Source?, CSSParseError> in
      if case .success(let url) = input.tryParse({ input in input.expectUrl() }) {
        var format: String?
        if case .success = input.tryParse({ input in input.expectFunctionMatching(expectedName: "format") }) {
          let result: Result<String, CSSParseError> = input.parseNestedBlock { input in
            input.expectIdentOrString().mapError { $0.into() }
          }
          guard case .success(let name) = result else { return .success(nil) }
          format = name.lowercased()
        }
        // Technologies such as `tech(variations)` aren't read, and make the source not supported.
        guard input.isExhausted() else { return .success(nil) }
        if let format, !supportedFormats.contains(format) { return .success(nil) }
        return .success(.url(url, format: format))
      }
      if case .success = input.tryParse({ input in input.expectFunctionMatching(expectedName: "local") }) {
        let result: Result<String, CSSParseError> = input.parseNestedBlock { input in
          if case .success(let name) = input.tryParse({ input in input.expectString() }) { return .success(name) }
          var names = [String]()
          while !input.isExhausted() {
            guard case .success(let name) = input.expectIdent() else {
              return .failure(input.newCustomError(error: StyleParseErrorKind.invalid))
            }
            names.append(name)
          }
          return .success(names.joined(separator: " "))
        }
        guard case .success(let name) = result, !name.isEmpty, input.isExhausted() else { return .success(nil) }
        return .success(.local(name))
      }
      while case .success = input.next() {}
      return .success(nil)
    }
    guard case .success(let sources) = parsed else { return [] }
    return sources.compactMap { $0 }
  }

  /// The weights of `font-weight`: `normal`, `bold`, a number from 1 to 1000, or a range of two of them.
  private static func weight(_ text: String) -> ClosedRange<Double>? {
    let values = text.split(whereSeparator: \.isWhitespace).map { word -> Double? in
      switch word.lowercased() {
      case "normal": 400
      case "bold": 700
      default: Double(word).flatMap { (1...1000).contains($0) ? $0 : nil }
      }
    }
    return range(values)
  }

  /// The widths of `font-stretch`: a keyword or a percentage, or a range of two of them.
  private static func width(_ text: String) -> ClosedRange<Double>? {
    range(listItems(text).map { FontStretchProperty.parse($0, origin: .css) })
  }

  /// The style of `font-style`: `normal`, `italic`, or `oblique` with an angle or a range of two of them.
  private static func style(_ text: String) -> Style? {
    let words = listItems(text)
    if words.count == 3, words[0].lowercased() == "oblique" {
      let angles = words.dropFirst().map { word -> Double? in
        guard case .oblique(let angle?) = FontStyleProperty.parse("oblique \(word)", origin: .css) else { return nil }
        return angle
      }
      return range(angles).map(Style.oblique)
    }
    return switch FontStyleProperty.parse(text, origin: .css) {
    case .normal: .normal
    case .italic: .italic
    case .oblique(let angle): .oblique((angle ?? FontSynthesis.defaultAngle)...(angle ?? FontSynthesis.defaultAngle))
    case nil: nil
    }
  }

  /// The range of one or two values in any order, or `nil` if one of them isn't valid.
  private static func range(_ values: [Double?]) -> ClosedRange<Double>? {
    let valid = values.compactMap { $0 }
    guard (1...2).contains(valid.count), valid.count == values.count else { return nil }
    return valid.min()!...valid.max()!
  }
}

/// Reads the descriptors in the block of an `@font-face` rule, each as its text.
struct FontFaceDescriptorParser: RuleBodyItemParser {
  typealias Declaration = (name: String, value: String)
  typealias Prelude = Void
  typealias QualifiedRule = (name: String, value: String)
  typealias AtRule = (name: String, value: String)
  typealias Error = StyleParseErrorKind

  func parseDeclarations() -> Bool {
    true
  }

  func parseQualified() -> Bool {
    false
  }

  mutating func parseValue(
    name: String, input: inout _CSSParser.Parser, declarationStart _: inout ParserState
  ) -> Result<(name: String, value: String), CSSParseError> {
    let start = input.position
    while case .success = input.next() {}
    return .success((name.lowercased(), input.slice(from: start).trimmingCharacters(in: .whitespacesAndNewlines)))
  }

  /// The descriptors of a block, by their names in lowercase, where `font-width` is `font-stretch`. Of the descriptors
  /// with the same name, the last one wins.
  static func descriptors(in input: inout _CSSParser.Parser) -> [String: String] {
    var bodyParser: RuleBodyParser<FontFaceDescriptorParser, (name: String, value: String), StyleParseErrorKind> =
      RuleBodyParser(input: input, parser: FontFaceDescriptorParser())
    var descriptors = [String: String]()
    while let item = bodyParser.next() {
      if case .success(let descriptor) = item {
        descriptors[descriptor.name == "font-width" ? "font-stretch" : descriptor.name] = descriptor.value
      }
    }
    input = bodyParser.input
    return descriptors
  }
}

/// The fonts that the `@font-face` rules of a document read, which `font-family` finds before the fonts of the
/// system. They aren't registered with the system, so another document doesn't find them.
final class DocumentFonts: Sendable {
  /// A font that a rule read, with the weights, the widths and the style that the rule gives it.
  struct Face: Sendable {
    /// The family in lowercase, as families are found regardless of their case.
    let family: String
    let weight: ClosedRange<Double>
    var width = FontStretchProperty.initial...FontStretchProperty.initial
    let style: FontFaceRule.Style
    let descriptor: CTFontDescriptor
    /// Whether the rule gives the font the weight, the width or the style. A font that it doesn't give one is chosen as
    /// a normal one, but is drawn at any value that its axis has.
    var declaresWeight = true
    var declaresWidth = true
    var declaresStyle = true
    /// The values that a variable font has on each of its axes, by the tags of the axes.
    var axes: [String: ClosedRange<Double>] = [:]
    /// Whether the font is a bold instance of a variable font, which `local()` names, such as "PingFang SC Semibold".
    var isBoldInstance = false
    /// The values that the rule sets the axes of the font to, after the ones that the text asks for.
    var variationSettings: [FontVariationSetting] = []
    /// How many times as large the glyphs and the metrics of the font are as in a size.
    var sizeAdjust = 1.0

    /// Whether the font isn't slanted by synthesis for a style: the rule says that it's italic or oblique, or leaves
    /// that to a font that has an axis for the style.
    func isSlanted(for style: FontStyle) -> Bool {
      if declaresStyle { return self.style != .normal && self.style != .oblique(0...0) }
      return axes["slnt"] != nil || style == .italic && axes["ital"] != nil
    }

    /// Whether the font isn't made bold by synthesis: the rule says that it has a bold weight, or leaves the weight to
    /// a font that has an axis for it.
    var isBold: Bool {
      weight.upperBound >= FontSelectionValue.boldThreshold.double || isBoldInstance || !declaresWeight && axes["wght"] != nil
    }

    /// The slopes that the face is chosen for, where an italic face and one at any angle to the right are the same.
    fileprivate func slopes(skipsOblique: Bool) -> ClosedRange<FontSelectionValue> {
      switch style {
      case .italic: .italicValue ... .italicValue
      case .oblique(let angles) where !skipsOblique:
        (angles.lowerBound <= 0 ? .normalItalicValue : .italicValue)...(angles.upperBound <= 0 ? .normalItalicValue : .italicValue)
      case .normal, .oblique: .normalItalicValue ... .normalItalicValue
      }
    }

    /// The values of the axes of a variable font for the text of an element, as CSS Fonts 4 gives them: the values that
    /// the text asks for, as near as the rule and then the font have them. It's empty for a font without the axes.
    func variation(weight: Double, width: Double, style: FontStyle) -> [String: Double] {
      var values = [String: Double]()
      if !axes.isEmpty {
        values["wght"] = declaresWeight ? weight.clamped(to: self.weight) : weight
        values["wdth"] = declaresWidth ? width.clamped(to: self.width) : width
        if style == .italic, axes["ital"] != nil, !declaresStyle || self.style == .italic {
          values["ital"] = 1
        } else if style != .italic || self.style != .italic {
          // Angles are clockwise in CSS, and counterclockwise on the axis. A font that the rule calls italic, but that has
          // no axis for it, is italic as it is, so Firefox and Safari don't slant it either.
          values["slnt"] = -angle(of: style)
        }
      }
      return Dictionary(
        uniqueKeysWithValues: values.compactMap { tag, value in axes[tag].map { (tag, value.clamped(to: $0)) } })
    }

    /// The angle in degrees that text of a style is drawn at, as near as the rule has it.
    private func angle(of style: FontStyle) -> Double {
      let angle =
        switch style {
        case .normal: 0.0
        case .italic: FontSynthesis.defaultAngle
        case .oblique(let angle): angle ?? FontSynthesis.defaultAngle
        }
      guard declaresStyle else { return angle }
      return switch self.style {
      case .normal: 0
      case .italic: FontSynthesis.defaultAngle
      case .oblique(let angles): angle.clamped(to: angles)
      }
    }
  }

  let faces: [Face]

  /// The face of a rule in the font that one of its sources gives.
  ///
  /// A name of another instance of a variable font than the regular one, such as "PingFang SC Semibold", is of that
  /// instance, so its axes don't change, as in Safari, and in Firefox for text of the normal weight.
  static func face(of rule: FontFaceRule, descriptor: CTFontDescriptor, isLocal: Bool = false) -> Face {
    let (axes, values) = variationAxes(of: descriptor)
    let isRegular = [("wght", 400.0), ("wdth", 100), ("slnt", 0), ("ital", 0)].allSatisfy { tag, regular in
      values[tag] == nil || values[tag] == regular
    }
    return Face(
      family: rule.family.lowercased(), weight: rule.weight, width: rule.width, style: rule.style,
      descriptor: descriptor, declaresWeight: rule.declaresWeight, declaresWidth: rule.declaresWidth,
      declaresStyle: rule.declaresStyle, axes: isLocal && !isRegular ? [:] : axes,
      isBoldInstance: isLocal && values["wght", default: 0] >= FontSelectionValue.boldThreshold.double,
      variationSettings: rule.variationSettings, sizeAdjust: rule.sizeAdjust)
  }

  /// The values that a variable font has on each of its axes, and the ones that it's at, by the tags of the axes.
  private static func variationAxes(
    of descriptor: CTFontDescriptor
  ) -> (ranges: [String: ClosedRange<Double>], values: [String: Double]) {
    let font = FontServer.ask { CTFontCreateWithFontDescriptor(descriptor, 0, nil) }
    let axes = CTFontCopyVariationAxes(font) as? [[CFString: Any]] ?? []
    // The variation has only the axes that aren't at their default values.
    let variation = CTFontCopyVariation(font) as? [NSNumber: NSNumber] ?? [:]
    var ranges = [String: ClosedRange<Double>]()
    var values = [String: Double]()
    for axis in axes {
      guard let tag = (axis[kCTFontVariationAxisIdentifierKey] as? NSNumber)?.uint32Value,
        let minimum = (axis[kCTFontVariationAxisMinimumValueKey] as? NSNumber)?.doubleValue,
        let maximum = (axis[kCTFontVariationAxisMaximumValueKey] as? NSNumber)?.doubleValue, minimum <= maximum
      else { continue }
      let name = String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: tag >> $0) }, as: UTF8.self)
      ranges[name] = minimum...maximum
      values[name] = (variation[tag as NSNumber] ?? axis[kCTFontVariationAxisDefaultValueKey] as? NSNumber)?.doubleValue
    }
    return (ranges, values)
  }

  init(faces: [Face]) {
    self.faces = faces
  }

  /// The font of a family at a size that best matches a request of a weight, a width and a style, as CSS Fonts 4 matches
  /// fonts, and its face, or `nil` if no rule reads a font of the family.
  ///
  /// - Parameters:
  ///   - style: The style that the slope of the request is of.
  ///   - skipsObliqueFaces: Whether an oblique face is chosen like an upright one, and not for an italic one.
  func font(
    family: String, request: FontSelectionRequest, style: FontStyle = .normal, skipsObliqueFaces: Bool = false,
    size: Double
  ) -> (font: CTFont, face: Face)? {
    let family = family.lowercased()
    let candidates = faces.filter { $0.family == family }
    guard !candidates.isEmpty else { return nil }
    let capabilities = candidates.map { face in
      let capabilities = FontSelectionCapabilities()
      capabilities.weight = FontSelectionValue(face.weight.lowerBound)...FontSelectionValue(face.weight.upperBound)
      capabilities.width = FontSelectionValue(face.width.lowerBound)...FontSelectionValue(face.width.upperBound)
      capabilities.slope = face.slopes(skipsOblique: skipsObliqueFaces)
      return capabilities
    }
    let bounds = FontSelectionCapabilities()
    bounds.weight = capabilities[0].weight
    bounds.width = capabilities[0].width
    bounds.slope = capabilities[0].slope
    for capability in capabilities.dropFirst() {
      bounds.expand(other: capability)
    }
    let algorithm = FontSelectionAlgorithm(request: request, capabilities: capabilities, capabilitiesBounds: bounds)
    guard let index = algorithm.indexOfBestCapabilities(), index < candidates.count else { return nil }
    let face = candidates[index]
    let variation = face.variation(weight: request.weight.double, width: request.width.double, style: style)
    guard !variation.isEmpty else { return (FontServer.ask { CTFontCreateWithFontDescriptor(face.descriptor, size, nil) }, face) }
    let values = Dictionary(
      uniqueKeysWithValues: variation.map { tag, value in
        (FontVariation.identifier(of: tag), value as NSNumber)
      })
    let descriptor = CTFontDescriptorCreateCopyWithAttributes(
      face.descriptor, [kCTFontVariationAttribute: values] as CFDictionary)
    return (FontServer.ask { CTFontCreateWithFontDescriptor(descriptor, size, nil) }, face)
  }

  /// The font that a source gives, or `nil` if Core Text doesn't read it.
  static func descriptor(of data: Data) -> CTFontDescriptor? {
    FontServer.ask { CTFontManagerCreateFontDescriptorFromData(data as CFData) }
  }

  /// The font of the system that a name names, by its full name or its PostScript name, or `nil` if there is none.
  static func descriptor(ofLocal name: String) -> CTFontDescriptor? {
    let font = FontServer.ask { CTFontCreateWithName(name as CFString, 0, nil) }
    let names = [CTFontCopyPostScriptName(font), CTFontCopyFullName(font)].map { ($0 as String).lowercased() }
    return names.contains(name.lowercased()) ? CTFontCopyFontDescriptor(font) : nil
  }
}

/// Finds the fonts that the `@font-face` rules of a document read before the fonts of the system.
final class DocumentFontSelector: CSSFontSelector {
  private let fonts: DocumentFonts

  init(fonts: DocumentFonts) {
    self.fonts = fonts
    super.init()
  }

  override func fontRangesForFamily(fontDescription: FontDescription, familyName: String) -> FontRanges {
    if let (font, face) = fonts.font(
      family: familyName, request: fontDescription.fontSelectionRequest, style: fontDescription.style,
      skipsObliqueFaces: fontDescription.skipsObliqueFaces, size: fontDescription.computedSize)
    {
      return FontRanges(
        font: Font(
          platformData: FontPlatformData(font: font, size: fontDescription.computedSize), origin: .remote,
          documentFace: face))
    }
    return super.fontRangesForFamily(fontDescription: fontDescription, familyName: familyName)
  }
}

extension Double {
  /// The nearest value in a range.
  fileprivate func clamped(to range: ClosedRange<Double>) -> Double {
    min(max(self, range.lowerBound), range.upperBound)
  }
}
