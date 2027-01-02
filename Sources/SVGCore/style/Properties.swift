import CoreGraphics
import Foundation
import _CSSParser

// The properties that styles set. Each property is described here, and nowhere else.

private func scanning<T>(_ text: String, _ body: (inout SVGAttributeScanner) -> T) -> T {
  var data = text.trimmingCharacters(in: .whitespacesAndNewlines)
  return data.withUTF8 {
    var scanner = SVGAttributeScanner(bytes: BufferView(unsafeBufferPointer: $0)!)
    return body(&scanner)
  }
}

private func number(_ text: String) -> Double? {
  scanning(text) { $0.scanNumber() } ?? mathFunctionNumber(text)
}

/// An opacity: a number, a percentage, or a math function of them, where 100% is 1.
private func opacity(_ text: String) -> Double? {
  SVGOpacity(text).map { Double($0.value) } ?? mathFunctionNumber(text, percentage: 1)
}

/// The items of a list separated by commas or white space, where a math function is one item with the separators in
/// it.
func listItems(_ text: String) -> [String] {
  var items = [String]()
  var current = ""
  var depth = 0
  for character in text {
    switch character {
    case "(":
      depth += 1
    case ")":
      depth -= 1
    case "," where depth == 0, _ where depth == 0 && character.isWhitespace:
      if !current.isEmpty { items.append(current) }
      current = ""
      continue
    default:
      break
    }
    current.append(character)
  }
  if !current.isEmpty { items.append(current) }
  return items
}

/// A keyword of the given type. Keywords in CSS are case-insensitive, and presentation attributes take them as
/// they're written.
private func keyword<T: RawRepresentable & CaseIterable>(_ text: String, origin: DeclarationOrigin) -> T?
where T.RawValue == String {
  let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
  switch origin {
  case .attribute:
    return T(rawValue: text)
  case .css:
    return T.allCases.first { $0.rawValue.lowercased() == text.lowercased() }
  }
}

/// A length relative to a font, such as `2em`, in pixels, and any other length as it is. A length relative to a
/// font whose size is in viewport units stays as it is too, since the viewport is known only when drawing.
private func resolvingFontRelative(_ length: SVGLength, in resolver: StyleResolver) -> SVGLength {
  let isRoot = if case .rems = length { true } else if case .rlhs = length { true } else { false }
  switch (isRoot ? resolver.root : resolver.style).fontSize {
  case .length(.vw), .length(.vh), .length(.vi), .length(.vb), .length(.vmin), .length(.vmax):
    return length
  default:
    break
  }
  if case .sum = length {
    // The terms are as many as the terms of the sum, which fit in a sum.
    return .sum(of: length.terms.map { resolvingFontRelative($0, in: resolver) }) ?? length
  }
  if case .calc(let expression) = length {
    return .calc(SVGLengthExpression(expression.node.mappingLengths { resolvingFontRelative($0, in: resolver) }))
  }
  switch length {
  case .ems, .rems, .exs, .chs, .ic, .lhs, .rlhs:
    let context = FontLengthContext(font: resolver.style.font, rootFont: resolver.root.font)
    return .pixel(length.value(total: 0, context: context))
  default:
    return length
  }
}

/// What a length relative to a font needs: the font and the font of the root element. Fonts in viewport units
/// are measured with an empty viewport.
private struct FontLengthContext: SVGLengthContext {
  let font: SVGUIFont?
  let rootFont: SVGUIFont?
  var viewBoxSize: CGSize { .zero }
  var textScale: Double { 1 }
  var viewPort: CGRect { .zero }
  var writingMode: WritingMode? { nil }
}

/// An opacity of an animation, which an easing function can take outside 0 to 1, clamped to that range.
private func clampedOpacity(_ opacity: Double) -> Double {
  min(max(opacity, 0), 1)
}

enum FontFamilyProperty: StyleProperty {
  static let id = PropertyID.fontFamily
  static let isInherited = true
  static var initial: String { FontCacheCoreText.familyNamesData[.standard] }
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.fontFamily }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> String? {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
  }
}

enum FontSizeProperty: StyleProperty {
  static let id = PropertyID.fontSize
  static let isInherited = true
  static let initial = SVGUIFont.Size.medium
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.fontSize }

  static func parse(_ text: String, origin: DeclarationOrigin) -> SVGUIFont.Size? {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return SVGUIFont.Size(rawValue: origin == .css ? text.lowercased() : text)
  }

  /// The size in pixels, or in viewport units, which can only be resolved when drawing. A keyword, such as
  /// `medium`, stays a keyword, which is resolved with the element's own font family, since `monospace` has
  /// smaller sizes.
  static func compute(_ size: SVGUIFont.Size, in resolver: StyleResolver) -> SVGUIFont.Size {
    let parent = resolver.parent.fontSize
    switch size {
    case .xxSmall, .xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge:
      return size
    case .smaller:
      return scaled(parent, by: 1 / 1.2, family: resolver.parent.fontFamily)
    case .larger:
      return scaled(parent, by: 1.2, family: resolver.parent.fontFamily)
    case .length(let length):
      switch length {
      case .number(let value), .pixel(let value):
        return .length(.pixel(value))
      case .percent(let value):
        return scaled(parent, by: value / 100, family: resolver.parent.fontFamily)
      case .ems(let value):
        return scaled(parent, by: value, family: resolver.parent.fontFamily)
      case .rems(let value):
        return scaled(resolver.root.fontSize, by: value, family: resolver.root.fontFamily)
      case .vw, .vh, .vi, .vb, .vmin, .vmax:
        return size
      case .sum, .calc:
        // A sum that an interpolation of computed sizes makes has terms in pixels and in viewport units, which stay
        // as they are. A math function is resolved with the font of the parent, as `em` and percentages are of its
        // size, unless it's in viewport units, which are known only when drawing.
        guard !length.hasViewportUnits else { return size }
        let context = FontLengthContext(font: resolver.parent.font, rootFont: resolver.root.font)
        let parentSize = resolver.parent.font.sizeValue(context: context)
        return .length(.pixel(Swift.max(0, length.value(total: parentSize, context: context))))
      case .exs, .chs, .ic, .lhs, .rlhs:
        // Measure the font of the parent, or of the root for `rlh`. A font in viewport units is measured at
        // 100 pixels, and the size stays in its unit.
        let isRoot = if case .rlhs = length { true } else { false }
        let base = isRoot ? resolver.root : resolver.parent
        switch base.fontSize {
        case .length(.vw), .length(.vh), .length(.vi), .length(.vb), .length(.vmin), .length(.vmax):
          var reference = base
          reference.fontSize = .length(.pixel(100))
          let context = FontLengthContext(font: reference.font, rootFont: reference.font)
          return scaled(base.fontSize, by: length.value(total: 0, context: context) / 100, family: base.fontFamily)
        default:
          let context = FontLengthContext(font: base.font, rootFont: base.font)
          return .length(.pixel(length.value(total: 0, context: context)))
        }
      case .centimeters, .millimeters, .inches, .points, .picas, .q:
        return .length(.pixel(length.value(total: 0, context: FontLengthContext(font: nil, rootFont: nil))))
      }
    }
  }

  /// The size multiplied by the factor, in the same unit, or in pixels for a keyword.
  private static func scaled(_ size: SVGUIFont.Size, by factor: CGFloat, family: String) -> SVGUIFont.Size {
    switch size {
    case .length(.vw(let value)): .length(.vw(value * factor))
    case .length(.vh(let value)): .length(.vh(value * factor))
    case .length(.vi(let value)): .length(.vi(value * factor))
    case .length(.vb(let value)): .length(.vb(value * factor))
    case .length(.vmin(let value)): .length(.vmin(value * factor))
    case .length(.vmax(let value)): .length(.vmax(value * factor))
    default:
      .length(.pixel(SVGUIFont(name: family, size: size, weight: .normal).sizeValue(context: FontLengthContext(font: nil, rootFont: nil)) * factor))
    }
  }

  /// The size between two sizes, which isn't negative.
  static func interpolated(
    _ from: SVGUIFont.Size, _ to: SVGUIFont.Size, progress: Double, in _: StyleResolver
  ) -> SVGUIFont.Size {
    let size = from.animated(to: to, progress: progress)
    if case .length(let length) = size { return .length(length.nonNegative) }
    return size
  }

  /// The sum of two sizes, which isn't negative.
  static func added(_ value: SVGUIFont.Size, to underlying: SVGUIFont.Size, in _: StyleResolver) -> SVGUIFont.Size? {
    guard let size = underlying.adding(value) else { return nil }
    if case .length(let length) = size { return .length(length.nonNegative) }
    return size
  }
}

enum FontWeightProperty: StyleProperty {
  static let id = PropertyID.fontWeight
  static let isInherited = true
  static let initial = SVGUIFont.Weight.normal
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.fontWeight }

  static func parse(_ text: String, origin: DeclarationOrigin) -> SVGUIFont.Weight? {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return SVGUIFont.Weight(rawValue: origin == .css ? text.lowercased() : text)
  }

  static func compute(_ weight: SVGUIFont.Weight, in resolver: StyleResolver) -> SVGUIFont.Weight {
    SVGUIFont.Weight(child: weight, parent: resolver.parent.fontWeight) ?? weight
  }
}

/// `font-style`, whether the glyphs are italic or oblique, which chooses the face of the font.
enum FontStyleProperty: StyleProperty {
  static let id = PropertyID.fontStyle
  static let isInherited = true
  static let initial = FontStyle.normal
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.fontStyle }

  static func parse(_ text: String, origin: DeclarationOrigin) -> FontStyle? {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let words = (origin == .css ? text.lowercased() : text).split(whereSeparator: \.isWhitespace)
    switch (words.first, words.count) {
    case ("normal", 1): return .normal
    case ("italic", 1): return .italic
    case ("oblique", 1): return .oblique(nil)
    case ("oblique", 2):
      // An angle of CSS Fonts 4, from -90deg to 90deg.
      let angle = words[1]
      let units: [(String, Double)] = [("deg", 1), ("grad", 0.9), ("rad", 180 / .pi), ("turn", 360)]
      guard let (unit, factor) = units.first(where: { angle.hasSuffix($0.0) }),
        let value = Double(angle.dropLast(unit.count)), abs(value * factor) <= 90
      else { return nil }
      return .oblique(value * factor)
    default:
      return nil
    }
  }
}

/// `font-stretch`, the width of the face of the font, as a percentage of the normal one. CSS Fonts 4 names it `font-width`
/// too.
///
/// SVG 1.1 also has `narrower` and `wider`, which CSS doesn't have and no browser reads.
enum FontStretchProperty: StyleProperty {
  static let id = PropertyID.fontStretch
  static let isInherited = true
  static let initial = 100.0
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.fontStretch }

  /// The percentages of the keywords, except `normal`, which are the only widths that the shorthand `font` takes.
  static let keywords: [String: Double] = [
    "ultra-condensed": 50, "extra-condensed": 62.5, "condensed": 75, "semi-condensed": 87.5, "semi-expanded": 112.5,
    "expanded": 125, "extra-expanded": 150, "ultra-expanded": 200,
  ]

  /// Attributes take the keywords regardless of their case too, as they do in browsers.
  static func parse(_ text: String, origin _: DeclarationOrigin) -> Double? {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if text == "normal" { return initial }
    if let width = keywords[text] { return width }
    if CalcNode.startsWithFunction(text) {
      let node = CalcParser(percentages: .alone).parse(text, types: [.percentage])
      // A percentage that's out of range is clamped in a math function, and invalid without one.
      return node.map { $0.constant(percentage: 100) }.flatMap { $0.isFinite ? max($0, 0) : nil }
    }
    guard text.hasSuffix("%"), !text.contains("x"), let width = Double(text.dropLast()), width.isFinite, width >= 0
    else { return nil }
    return width
  }

  /// Most elements and their parents have the normal width.
  static func inherit(in resolver: inout StyleResolver) {
    guard resolver.style.hasRareValues || resolver.parent.hasRareValues else { return }
    resolver.style.fontStretch = resolver.parent.fontStretch
  }

  static func interpolated(_ from: Double, _ to: Double, progress: Double, in _: StyleResolver) -> Double {
    max(from.animated(to: to, progress: progress), 0)
  }

  static func added(_ value: Double, to underlying: Double, in _: StyleResolver) -> Double? {
    max(underlying + value, 0)
  }
}

/// `font-size-adjust` of CSS Fonts 5, how large a metric of every font of the text is as a part of `font-size`.
enum FontSizeAdjustProperty: StyleProperty {
  static let id = PropertyID.fontSizeAdjust
  static let isInherited = true
  static let initial = FontSizeAdjust.none
  static var computed: WritableKeyPath<ComputedStyle, FontSizeAdjust> & Sendable { \ComputedStyle.fontSizeAdjust }

  enum Specified: Sendable, Equatable {
    case none
    case number(FontSizeAdjust.Metric, Double)
    case fromFont(FontSizeAdjust.Metric)
  }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> Specified? {
    var text = keyword(text)[...]
    if text == "none" { return Specified.none }
    var metric = FontSizeAdjust.Metric.exHeight
    if let end = text.firstIndex(where: \.isWhitespace), let named = FontSizeAdjust.Metric(rawValue: String(text[..<end])) {
      metric = named
      text = text[end...].drop(while: \.isWhitespace)
    }
    if text == "from-font" { return .fromFont(metric) }
    if CalcNode.startsWithFunction(String(text)) {
      let node = CalcParser(percentages: .none).parse(String(text), types: [.number])
      // A number that's out of range is clamped in a math function, and invalid without one.
      return node.map { $0.constant() }.flatMap { $0.isFinite ? .number(metric, max($0, 0)) : nil }
    }
    // `Double` reads more than the numbers of CSS, such as `inf`, `0x1` and `1.`.
    guard text.allSatisfy({ $0.isASCII && ($0.isNumber || "+-.e".contains($0)) }), text.last?.isNumber == true,
      let value = Double(text), value.isFinite, value >= 0
    else { return nil }
    return .number(metric, value)
  }

  static func compute(_ value: Specified, in resolver: StyleResolver) -> FontSizeAdjust {
    switch value {
    case .none: return .none
    case .number(let metric, let value): return .metric(metric, .number(value))
    case .fromFont(let metric):
      var style = resolver.style
      style.fontSizeAdjust = .none
      return .metric(metric, .font(style.font))
    }
  }

  /// Most elements and their parents have no value.
  static func inherit(in resolver: inout StyleResolver) {
    guard resolver.style.hasRareValues || resolver.parent.hasRareValues else { return }
    resolver.style.fontSizeAdjust = resolver.parent.fontSizeAdjust
  }

  static var isInterpolable: Bool { true }

  static func interpolates(_ from: FontSizeAdjust, _ to: FontSizeAdjust, in _: StyleResolver) -> Bool {
    if case (.metric(let from, _), .metric(let to, _)) = (from, to) { from == to } else { false }
  }

  static func interpolated(
    _ from: FontSizeAdjust, _ to: FontSizeAdjust, progress: Double, in _: StyleResolver
  ) -> FontSizeAdjust {
    guard case (.metric(let metric, let start), .metric(let other, let end)) = (from, to), metric == other else {
      return discrete(from, to, progress: progress)
    }
    guard case (.number(let start), .number(let end)) = (start, end) else {
      return .metric(metric, .between(start, end, progress: progress))
    }
    return .metric(metric, .number(max(start.animated(to: end, progress: progress), 0)))
  }

  static func added(_ value: FontSizeAdjust, to underlying: FontSizeAdjust, in _: StyleResolver) -> FontSizeAdjust? {
    guard case (.metric(let metric, .number(let value)), .metric(let other, .number(let underlying))) = (value, underlying),
      metric == other
    else { return nil }
    return .metric(metric, .number(max(underlying + value, 0)))
  }
}

/// `font-synthesis-weight`, whether bold glyphs are synthesized for a font without a bold face. It isn't a presentation
/// attribute, as SVG 2 doesn't list it.
enum FontSynthesisWeightProperty: StyleProperty {
  static let id = PropertyID.fontSynthesisWeight
  static let isInherited = true
  static let initial = FontSynthesisWeight.auto
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.fontSynthesisWeight }

  static func accepts(attributeOn _: SVGElementName) -> Bool {
    false
  }

  static func parse(_ text: String, origin: DeclarationOrigin) -> FontSynthesisWeight? {
    keyword(text, origin: origin)
  }
}

/// `font-synthesis-style`, whether slanted glyphs are synthesized for a font without an italic or oblique face. It
/// isn't a presentation attribute, as SVG 2 doesn't list it.
enum FontSynthesisStyleProperty: StyleProperty {
  static let id = PropertyID.fontSynthesisStyle
  static let isInherited = true
  static let initial = FontSynthesisStyle.auto
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.fontSynthesisStyle }

  static func accepts(attributeOn _: SVGElementName) -> Bool {
    false
  }

  static func parse(_ text: String, origin: DeclarationOrigin) -> FontSynthesisStyle? {
    keyword(text, origin: origin)
  }
}

/// A property that chooses glyphs by the features of fonts. Its values are kept apart from the ones that most elements
/// have, and only `font-variant`, the shorthand of some of them, is a presentation attribute.
protocol FontVariantProperty: StyleProperty {}

extension FontVariantProperty {
  static var isInherited: Bool { true }

  static func accepts(attributeOn _: SVGElementName) -> Bool {
    false
  }

  /// Most elements and their parents have none of the values.
  static func inherit(in resolver: inout StyleResolver) {
    guard resolver.style.hasRareValues || resolver.parent.hasRareValues else { return }
    resolver.style[keyPath: computed] = resolver.parent[keyPath: computed]
  }
}

extension FontVariantProperty where Specified: RawRepresentable & CaseIterable, Specified.RawValue == String {
  static func parse(_ text: String, origin: DeclarationOrigin) -> Specified? {
    keyword(text, origin: origin)
  }
}

/// `font-synthesis-small-caps`, whether small capitals are synthesized for a font without them.
enum FontSynthesisSmallCapsProperty: FontVariantProperty {
  static let id = PropertyID.fontSynthesisSmallCaps
  static let initial = FontSynthesisSmallCaps.auto
  static var computed: WritableKeyPath<ComputedStyle, FontSynthesisSmallCaps> & Sendable { \.fontVariants.synthesisSmallCaps }
}

enum FontKerningProperty: FontVariantProperty {
  static let id = PropertyID.fontKerning
  static let initial = FontKerning.auto
  static var computed: WritableKeyPath<ComputedStyle, FontKerning> & Sendable { \.fontVariants.kerning }
}

enum FontVariantLigaturesProperty: FontVariantProperty {
  static let id = PropertyID.fontVariantLigatures
  static let initial: [FontVariantKeyword] = []
  static var computed: WritableKeyPath<ComputedStyle, [FontVariantKeyword]> & Sendable { \.fontVariants.ligatures }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> [FontVariantKeyword]? {
    FontVariantKeyword.value(of: text.split(whereSeparator: \.isWhitespace).map { $0.lowercased() }, property: .ligatures)
  }
}

enum FontVariantCapsProperty: FontVariantProperty {
  static let id = PropertyID.fontVariantCaps
  static let initial = FontVariantCaps.normal
  static var computed: WritableKeyPath<ComputedStyle, FontVariantCaps> & Sendable { \.fontVariants.caps }
}

enum FontVariantNumericProperty: FontVariantProperty {
  static let id = PropertyID.fontVariantNumeric
  static let initial: [FontVariantKeyword] = []
  static var computed: WritableKeyPath<ComputedStyle, [FontVariantKeyword]> & Sendable { \.fontVariants.numeric }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> [FontVariantKeyword]? {
    FontVariantKeyword.value(of: text.split(whereSeparator: \.isWhitespace).map { $0.lowercased() }, property: .numeric)
  }
}

enum FontVariantEastAsianProperty: FontVariantProperty {
  static let id = PropertyID.fontVariantEastAsian
  static let initial: [FontVariantKeyword] = []
  static var computed: WritableKeyPath<ComputedStyle, [FontVariantKeyword]> & Sendable { \.fontVariants.eastAsian }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> [FontVariantKeyword]? {
    FontVariantKeyword.value(of: text.split(whereSeparator: \.isWhitespace).map { $0.lowercased() }, property: .eastAsian)
  }
}

enum FontVariantPositionProperty: FontVariantProperty {
  static let id = PropertyID.fontVariantPosition
  static let initial = FontVariantPosition.normal
  static var computed: WritableKeyPath<ComputedStyle, FontVariantPosition> & Sendable { \.fontVariants.position }
}

/// `font-feature-settings`, OpenType tags with their values.
enum FontFeatureSettingsProperty: FontVariantProperty {
  static let id = PropertyID.fontFeatureSettings
  static let initial: [FontFeatureSetting] = []
  static var computed: WritableKeyPath<ComputedStyle, [FontFeatureSetting]> & Sendable { \.fontVariants.settings }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> [FontFeatureSetting]? {
    var input = _CSSParser.Parser(input: ParserInput(input: text))
    return parse(css: &input)
  }

  static func parse(css input: inout _CSSParser.Parser) -> [FontFeatureSetting]? {
    let isNormal = attempt(&input) { input -> Bool? in
      guard case .success(.ident(let name)) = input.next(), name.lowercased() == "normal" else { return nil }
      return input.isExhausted() ? true : nil
    }
    if isNormal != nil { return [] }
    var values = [String: Int]()
    repeat {
      guard case .success(.quotedString(let tag)) = input.next(), tag.unicodeScalars.count == 4,
        tag.unicodeScalars.allSatisfy({ (0x20...0x7E).contains($0.value) })
      else { return nil }
      // The last value of a tag is the one that it has.
      values[tag] = attempt(&input, value) ?? 1
    } while input.tryParse({ $0.expectComma() }).isSuccess
    guard input.isExhausted() else { return nil }
    return values.sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }.map(FontFeatureSetting.init)
  }

  private static func value(_ input: inout _CSSParser.Parser) -> Int? {
    switch input.next() {
    case .success(.number(let number)): number.intValue.flatMap { $0 >= 0 ? Int($0) : nil }
    case .success(.ident(let name)) where name.lowercased() == "on": 1
    case .success(.ident(let name)) where name.lowercased() == "off": 0
    default: nil
    }
  }
}

/// `font-variation-settings`, the axes of a variable font with their values. It isn't a presentation attribute, as SVG 2
/// doesn't list it.
enum FontVariationSettingsProperty: StyleProperty {
  static let id = PropertyID.fontVariationSettings
  static let isInherited = true
  static let initial: [FontVariationSetting] = []
  static var computed: WritableKeyPath<ComputedStyle, [FontVariationSetting]> & Sendable { \.fontVariationSettings }

  static func accepts(attributeOn _: SVGElementName) -> Bool {
    false
  }

  /// Most elements and their parents have no value.
  static func inherit(in resolver: inout StyleResolver) {
    guard resolver.style.hasRareValues || resolver.parent.hasRareValues else { return }
    resolver.style.fontVariationSettings = resolver.parent.fontVariationSettings
  }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> [FontVariationSetting]? {
    FontVariationSetting.parse(text)
  }

  static var isInterpolable: Bool { true }

  /// Settings are interpolated only between lists of the same axes.
  static func interpolates(_ from: [FontVariationSetting], _ to: [FontVariationSetting], in _: StyleResolver) -> Bool {
    !from.isEmpty && from.map(\.tag) == to.map(\.tag)
  }

  static func interpolated(
    _ from: [FontVariationSetting], _ to: [FontVariationSetting], progress: Double, in resolver: StyleResolver
  ) -> [FontVariationSetting] {
    guard interpolates(from, to, in: resolver) else { return discrete(from, to, progress: progress) }
    return zip(from, to).map { FontVariationSetting(tag: $0.tag, value: $0.value.animated(to: $1.value, progress: progress)) }
  }
}

enum WritingModeProperty: StyleProperty {
  static let id = PropertyID.writingMode
  static let isInherited = true
  static let initial = WritingMode.horizontalTB
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.writingMode }

  static func parse(_ text: String, origin: DeclarationOrigin) -> WritingMode? {
    if let value: WritingMode = keyword(text, origin: origin) { return value }
    // SVG 2 keeps the values of SVG 1.1, which compute to the values of CSS.
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let value = origin == .css ? text.lowercased() : text
    return switch value {
    case "lr", "lr-tb", "rl", "rl-tb": .horizontalTB
    case "tb", "tb-rl": .verticalRL
    default: nil
    }
  }
}

/// `text-orientation`, which way the glyphs of vertical text stand. It isn't a presentation attribute, as SVG 2 lists
/// none for it and Chrome and Firefox read none, while `glyph-orientation-vertical` is one.
enum TextOrientationProperty: StyleProperty {
  static let id = PropertyID.textOrientation
  static let isInherited = true
  static let initial = TextOrientation.mixed
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.textOrientation }

  static func accepts(attributeOn _: SVGElementName) -> Bool {
    false
  }

  static func parse(_ text: String, origin: DeclarationOrigin) -> TextOrientation? {
    keyword(text, origin: origin)
  }
}

/// `glyph-orientation-vertical` of SVG 1.1, which SVG 2 keeps as `text-orientation`: `auto` is `mixed`, `0` is
/// `upright`, and `90` is `sideways`.
enum GlyphOrientationVerticalProperty: StyleProperty {
  static let id = PropertyID.glyphOrientationVertical
  static let isInherited = true
  static let initial: TextOrientation? = nil
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.glyphOrientationVertical }

  static func parse(_ text: String, origin: DeclarationOrigin) -> TextOrientation?? {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return switch origin == .css ? text.lowercased() : text {
    case "auto": .some(nil)
    case "0", "0deg": .some(.upright)
    case "90", "90deg": .some(.sideways)
    default: nil
    }
  }
}

enum ColorProperty: StyleProperty {
  static let id = PropertyID.color
  static let isInherited = true
  static var interpolatesColors: Bool { true }
  static var initial: ElementColor { ElementColor(color: .named(SVGColorName(name: "black"))) }
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.elementColor }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> ColorValue? {
    ColorValue(text)
  }

  static func inherit(in resolver: inout StyleResolver) {
    resolver.style.inheritColor(from: resolver.parent)
  }

  /// The color, where `currentColor` is the color of the parent, with its missing components and its hue, which
  /// `currentcolor` takes from the parent too.
  static func compute(_ value: ColorValue, in resolver: StyleResolver) -> ElementColor {
    let parent = resolver.parent
    switch value {
    case .color(let color):
      return ElementColor(color: color)
    case .currentColor:
      return parent.elementColor
    case .expression(let expression):
      return ElementColor(
        color: expression.resolved(currentColor: parent.color, currentMissing: parent.colorMissing),
        missing: expression.missingColor(currentColor: parent.color, currentMissing: parent.colorMissing))
    }
  }

  /// The colors between two colors, where a missing component takes the value of the other, which SMIL animations
  /// interpolate in sRGB.
  static func interpolates(_ from: ElementColor, _ to: ElementColor, in resolver: StyleResolver) -> Bool {
    from.interpolatedPair(to: to, inSRGB: resolver.interpolatesColorsInSRGB).interpolates
  }

  static func interpolated(
    _ from: ElementColor, _ to: ElementColor, progress: Double, in resolver: StyleResolver
  ) -> ElementColor {
    ElementColor(
      color: from.interpolatedPair(to: to, inSRGB: resolver.interpolatesColorsInSRGB).animated(progress: progress))
  }
}

enum FillProperty: StyleProperty {
  static let id = PropertyID.fill
  static let isInherited = true
  static var interpolatesColors: Bool { true }
  static var initial: Paint { .color(.named(SVGColorName(name: "black"))) }
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.fill }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> Paint? {
    Paint(text)
  }

  /// The paint between two paints, with `currentColor` as the color of the element, which can be animated too.
  static func interpolates(_ from: Paint, _ to: Paint, in resolver: StyleResolver) -> Bool {
    resolver.style.resolvedForInterpolation(from, to, inSRGB: resolver.interpolatesColorsInSRGB).interpolates
  }

  static func interpolated(_ from: Paint, _ to: Paint, progress: Double, in resolver: StyleResolver) -> Paint {
    resolver.style.resolvedForInterpolation(from, to, inSRGB: resolver.interpolatesColorsInSRGB).animated(progress: progress)
  }

  static func added(_ value: Paint, to underlying: Paint, in resolver: StyleResolver) -> Paint? {
    resolver.style.resolved(underlying).adding(resolver.style.resolved(value))
  }

  /// A paint that isn't a color replaces the paint under it, as only colors are added.
  static let unaddedValue = SMILUnaddedValue.replacing

  static func distance(_ from: Paint, _ to: Paint, in resolver: StyleResolver) -> Double? {
    resolver.style.resolved(from).pacedDistance(to: resolver.style.resolved(to))
  }
}

enum FillOpacityProperty: StyleProperty {
  static let id = PropertyID.fillOpacity
  static let isInherited = true
  static let initial = 1.0
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.fillOpacity }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> Double? {
    opacity(text)
  }

  static func interpolated(_ from: Double, _ to: Double, progress: Double, in _: StyleResolver) -> Double {
    clampedOpacity(from.animated(to: to, progress: progress))
  }

  static func added(_ value: Double, to underlying: Double, in _: StyleResolver) -> Double? {
    clampedOpacity(underlying + value)
  }
}

enum FillRuleProperty: StyleProperty {
  static let id = PropertyID.fillRule
  static let isInherited = true
  static let initial = FillRule.nonzero
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.fillRule }

  static func parse(_ text: String, origin: DeclarationOrigin) -> FillRule? {
    keyword(text, origin: origin)
  }
}

enum StrokeProperty: StyleProperty {
  static let id = PropertyID.stroke
  static let isInherited = true
  static var interpolatesColors: Bool { true }
  static let initial = Paint.none
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.stroke }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> Paint? {
    Paint(text)
  }

  /// The paint between two paints, with `currentColor` as the color of the element, which can be animated too.
  static func interpolates(_ from: Paint, _ to: Paint, in resolver: StyleResolver) -> Bool {
    resolver.style.resolvedForInterpolation(from, to, inSRGB: resolver.interpolatesColorsInSRGB).interpolates
  }

  static func interpolated(_ from: Paint, _ to: Paint, progress: Double, in resolver: StyleResolver) -> Paint {
    resolver.style.resolvedForInterpolation(from, to, inSRGB: resolver.interpolatesColorsInSRGB).animated(progress: progress)
  }

  static func added(_ value: Paint, to underlying: Paint, in resolver: StyleResolver) -> Paint? {
    resolver.style.resolved(underlying).adding(resolver.style.resolved(value))
  }

  /// A paint that isn't a color replaces the paint under it, as only colors are added.
  static let unaddedValue = SMILUnaddedValue.replacing

  static func distance(_ from: Paint, _ to: Paint, in resolver: StyleResolver) -> Double? {
    resolver.style.resolved(from).pacedDistance(to: resolver.style.resolved(to))
  }
}

enum StrokeOpacityProperty: StyleProperty {
  static let id = PropertyID.strokeOpacity
  static let isInherited = true
  static let initial = 1.0
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.strokeOpacity }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> Double? {
    opacity(text)
  }

  static func interpolated(_ from: Double, _ to: Double, progress: Double, in _: StyleResolver) -> Double {
    clampedOpacity(from.animated(to: to, progress: progress))
  }

  static func added(_ value: Double, to underlying: Double, in _: StyleResolver) -> Double? {
    clampedOpacity(underlying + value)
  }
}

enum StrokeWidthProperty: StyleProperty {
  static let id = PropertyID.strokeWidth
  static let isInherited = true
  static let initial = SVGLength.number(1)
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.strokeWidth }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> SVGLength? {
    SVGLength(property: text, isNonNegative: true)
  }

  static func compute(_ width: SVGLength, in resolver: StyleResolver) -> SVGLength {
    resolvingFontRelative(width, in: resolver)
  }

  /// The width between two widths, which isn't negative.
  static func interpolated(_ from: SVGLength, _ to: SVGLength, progress: Double, in _: StyleResolver) -> SVGLength {
    from.animated(to: to, progress: progress).nonNegative
  }

  /// The sum of two widths, which isn't negative.
  static func added(_ value: SVGLength, to underlying: SVGLength, in _: StyleResolver) -> SVGLength? {
    underlying.adding(value)?.nonNegative
  }
}

enum StrokeLinecapProperty: StyleProperty {
  static let id = PropertyID.strokeLinecap
  static let isInherited = true
  static let initial = CGLineCap.butt
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.strokeLinecap }

  static func parse(_ text: String, origin: DeclarationOrigin) -> CGLineCap? {
    switch keyword(text, origin: origin) as LineCap? {
    case .butt: .butt
    case .round: .round
    case .square: .square
    case nil: nil
    }
  }

  private enum LineCap: String, CaseIterable {
    case butt, round, square
  }
}

enum StrokeLinejoinProperty: StyleProperty {
  static let id = PropertyID.strokeLinejoin
  static let isInherited = true
  static let initial = CGLineJoin.miter
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.strokeLinejoin }

  static func parse(_ text: String, origin: DeclarationOrigin) -> CGLineJoin? {
    switch keyword(text, origin: origin) as LineJoin? {
    case .miter: .miter
    case .round: .round
    case .bevel: .bevel
    case nil: nil
    }
  }

  private enum LineJoin: String, CaseIterable {
    case miter, round, bevel
  }
}

enum StrokeMiterlimitProperty: StyleProperty {
  static let id = PropertyID.strokeMiterlimit
  static let isInherited = true
  static let initial = 4.0
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.strokeMiterlimit }

  /// A number of at least 1, with nothing after it, since the limit isn't a length.
  static func parse(_ text: String, origin _: DeclarationOrigin) -> Double? {
    scanning(text) { scanner in
      guard let limit = scanner.scanNumber(), limit >= 1, scanner.reader.consumeWhitespace() == nil else { return nil }
      return limit
    }
      // A math function is clamped to the range of the limit, as CSS Values 4 specifies.
      ?? mathFunctionNumber(text).map { max($0, 1) }
  }

  /// The limit between two limits, which is at least 1.
  static func interpolated(_ from: Double, _ to: Double, progress: Double, in _: StyleResolver) -> Double {
    max(from.animated(to: to, progress: progress), 1)
  }

  /// The sum of two limits, which is at least 1.
  static func added(_ value: Double, to underlying: Double, in _: StyleResolver) -> Double? {
    max(underlying + value, 1)
  }
}

enum StrokeDasharrayProperty: StyleProperty {
  static let id = PropertyID.strokeDasharray
  static let isInherited = true
  static let initial: [SVGLength] = []
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.strokeDasharray }

  /// The lengths of the dashes, separated by commas or white space, or no dashes for `none`. A length that isn't
  /// valid or is negative makes the whole list invalid.
  static func parse(_ text: String, origin _: DeclarationOrigin) -> [SVGLength]? {
    if keyword(text) == "none" { return [] }
    let dashes = listItems(text).map { SVGLength(property: $0, isNonNegative: true) }
    let lengths = dashes.compactMap(\.self)
    guard !lengths.isEmpty, lengths.count == dashes.count, lengths.allSatisfy({ $0 == $0.nonNegative }) else {
      return nil
    }
    return lengths
  }

  static func compute(_ dashes: [SVGLength], in resolver: StyleResolver) -> [SVGLength] {
    dashes.map { resolvingFontRelative($0, in: resolver) }
  }

  /// The dashes between two lists of dashes, which aren't negative.
  static func interpolated(
    _ from: [SVGLength], _ to: [SVGLength], progress: Double, in _: StyleResolver
  ) -> [SVGLength] {
    from.animated(to: to, progress: progress).map(\.nonNegative)
  }
}

enum StrokeDashoffsetProperty: StyleProperty {
  static let id = PropertyID.strokeDashoffset
  static let isInherited = true
  static let initial = SVGLength.number(0)
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.strokeDashoffset }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> SVGLength? {
    SVGLength(property: text)
  }

  static func compute(_ offset: SVGLength, in resolver: StyleResolver) -> SVGLength {
    resolvingFontRelative(offset, in: resolver)
  }
}

enum PaintOrderProperty: StyleProperty {
  static let id = PropertyID.paintOrder
  static let isInherited = true
  static let initial = PaintOrder.normal
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.paintOrder }

  /// `normal`, or the fill, the stroke and the markers that are painted first, each at most once.
  static func parse(_ text: String, origin: DeclarationOrigin) -> PaintOrder? {
    let words = text.split(whereSeparator: \.isWhitespace).map { keyword(String($0), origin: origin) as Word? }
    if words == [.normal] { return .normal }
    let layers = words.compactMap(\.?.layer)
    guard !layers.isEmpty, layers.count == words.count, Set(layers).count == layers.count else { return nil }
    return PaintOrder(first: layers)
  }

  private enum Word: String, CaseIterable {
    case normal, fill, stroke, markers

    var layer: PaintOrder.Layer? {
      switch self {
      case .normal: nil
      case .fill: .fill
      case .stroke: .stroke
      case .markers: .markers
      }
    }
  }
}

enum ShapeRenderingProperty: StyleProperty {
  static let id = PropertyID.shapeRendering
  static let isInherited = true
  static let initial = ShapeRendering.auto
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.shapeRendering }

  static func parse(_ text: String, origin: DeclarationOrigin) -> ShapeRendering? {
    keyword(text, origin: origin)
  }
}

enum ImageRenderingProperty: StyleProperty {
  static let id = PropertyID.imageRendering
  static let isInherited = true
  static let initial = ImageRendering.auto
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.imageRendering }

  static func parse(_ text: String, origin: DeclarationOrigin) -> ImageRendering? {
    keyword(text, origin: origin)
  }
}

/// Whether a bitmap image is drawn in the orientation that its metadata gives, as CSS Images 3 defines it. It isn't a
/// presentation attribute, and its legacy values of an angle and `flip` aren't accepted, as no browser accepts them.
enum ImageOrientationProperty: StyleProperty {
  static let id = PropertyID.imageOrientation
  static let isInherited = true
  static let initial = ImageOrientation.fromImage
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.imageOrientation }

  static func accepts(attributeOn _: SVGElementName) -> Bool {
    false
  }

  static func parse(_ text: String, origin: DeclarationOrigin) -> ImageOrientation? {
    keyword(text, origin: origin)
  }
}

/// Where an element is the target of pointer events, and of hit testing.
enum PointerEventsProperty: StyleProperty {
  static let id = PropertyID.pointerEvents
  static let isInherited = true
  static let initial = PointerEvents.auto
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.pointerEvents }

  static func parse(_ text: String, origin: DeclarationOrigin) -> PointerEvents? {
    keyword(text, origin: origin)
  }
}

/// How an element blends with what's behind it. It isn't a presentation attribute.
enum MixBlendModeProperty: StyleProperty {
  static let id = PropertyID.mixBlendMode
  static let isInherited = false
  static let initial = MixBlendMode.normal
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.mixBlendMode }

  static func accepts(attributeOn _: SVGElementName) -> Bool {
    false
  }

  static func parse(_ text: String, origin: DeclarationOrigin) -> MixBlendMode? {
    keyword(text, origin: origin)
  }
}

/// Whether an element makes an isolation group. It isn't a presentation attribute.
enum IsolationProperty: StyleProperty {
  static let id = PropertyID.isolation
  static let isInherited = false
  static let initial = Isolation.auto
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.isolation }

  static func accepts(attributeOn _: SVGElementName) -> Bool {
    false
  }

  static func parse(_ text: String, origin: DeclarationOrigin) -> Isolation? {
    keyword(text, origin: origin)
  }
}

/// Whether a `<mask>` element masks with the luminance or the alpha of its content. Only the `<mask>` element takes it
/// as a presentation attribute.
enum MaskTypeProperty: StyleProperty {
  static let id = PropertyID.maskType
  static let isInherited = false
  static let initial = MaskType.luminance
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.maskType }

  static func accepts(attributeOn name: SVGElementName) -> Bool {
    name == .mask
  }

  static func parse(_ text: String, origin: DeclarationOrigin) -> MaskType? {
    keyword(text, origin: origin)
  }
}

/// Whether an element is stroked in the coordinates of the view, which isn't inherited.
enum VectorEffectProperty: StyleProperty {
  static let id = PropertyID.vectorEffect
  static let isInherited = false
  static let initial = VectorEffect.none
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.vectorEffect }

  static func parse(_ text: String, origin: DeclarationOrigin) -> VectorEffect? {
    keyword(text, origin: origin)
  }
}

/// The width of the area that the lines of a text wrap in, which SVG 2 defines and isn't inherited.
///
/// SVGUIView doesn't wrap text by it, as no browser does, although SVG 2 defines how. Typing into a text with it
/// writes the lines that wrap in it as elements, which every renderer draws. SVG 2 ignores the positions of the
/// characters of text that wraps, so a renderer that wraps it ignores the positions of the lines and wraps the text
/// itself.
enum InlineSizeProperty: StyleProperty {
  static let id = PropertyID.inlineSize
  static let isInherited = false
  static let initial = InlineSize.auto
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.inlineSize }

  static func accepts(attributeOn name: SVGElementName) -> Bool {
    name == .text
  }

  static func parse(_ text: String, origin: DeclarationOrigin) -> InlineSize? {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if (origin == .css ? text.lowercased() : text) == "auto" { return .auto }
    // A negative length is invalid, and a math function is clamped at 0.
    guard !text.hasPrefix("-") else { return nil }
    return SVGLength(property: text, isNonNegative: true).map { .length($0) }
  }

  static func compute(_ size: InlineSize, in resolver: StyleResolver) -> InlineSize {
    if case .length(let length) = size { .length(resolvingFontRelative(length, in: resolver)) } else { size }
  }
}

enum ClipRuleProperty: StyleProperty {
  static let id = PropertyID.clipRule
  static let isInherited = true
  static let initial = FillRule.nonzero
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.clipRule }

  static func parse(_ text: String, origin: DeclarationOrigin) -> FillRule? {
    keyword(text, origin: origin)
  }
}

enum TextAnchorProperty: StyleProperty {
  static let id = PropertyID.textAnchor
  static let isInherited = true
  static let initial = TextAnchor.start
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.textAnchor }

  static func parse(_ text: String, origin: DeclarationOrigin) -> TextAnchor? {
    keyword(text, origin: origin)
  }
}

/// `direction`, the direction that bidirectional text goes in, which `text-anchor` and `unicode-bidi` use.
enum DirectionProperty: StyleProperty {
  static let id = PropertyID.direction
  static let isInherited = true
  static let initial = TextDirection.ltr
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.direction }

  static func parse(_ text: String, origin: DeclarationOrigin) -> TextDirection? {
    keyword(text, origin: origin)
  }
}

/// `unicode-bidi`, how the characters of an element are embedded in the bidirectional text around them.
enum UnicodeBidiProperty: StyleProperty {
  static let id = PropertyID.unicodeBidi
  static let isInherited = false
  static let initial = UnicodeBidi.normal
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.unicodeBidi }

  static func parse(_ text: String, origin: DeclarationOrigin) -> UnicodeBidi? {
    keyword(text, origin: origin)
  }
}

enum WhiteSpaceProperty: StyleProperty {
  static let id = PropertyID.whiteSpace
  static let isInherited = true
  static let initial = CSSWhiteSpace.normal
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.whiteSpace }

  static func parse(_ text: String, origin: DeclarationOrigin) -> CSSWhiteSpace? {
    keyword(text, origin: origin)
  }
}

/// `text-decoration-line`, whose lines aren't inherited but decorate the text of the descendants too, which
/// ``ComputedStyle/textDecorationsInEffect`` has, so the computed value of an element has only its own lines, as
/// browsers give it. It isn't a presentation attribute, as SVG 2 makes only the shorthand `text-decoration` one, and
/// browsers read none.
enum TextDecorationLineProperty: StyleProperty {
  static let id = PropertyID.textDecorationLine
  static let isInherited = false
  static let initial: TextDecorationLines = []
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.textDecorationLine }

  static func accepts(attributeOn _: SVGElementName) -> Bool {
    false
  }

  static func parse(_ text: String, origin: DeclarationOrigin) -> TextDecorationLines? {
    TextDecorationLines(line: text, origin: origin)
  }

}

/// `text-decoration-style`, which isn't a presentation attribute, as `text-decoration-line` isn't.
enum TextDecorationStyleProperty: StyleProperty {
  static let id = PropertyID.textDecorationStyle
  static let isInherited = false
  static let initial = TextDecorationStyle.solid
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.textDecorationStyle }

  static func accepts(attributeOn _: SVGElementName) -> Bool {
    false
  }

  static func parse(_ text: String, origin: DeclarationOrigin) -> TextDecorationStyle? {
    keyword(text, origin: origin)
  }
}

/// `text-decoration-color`, which isn't a presentation attribute, as `text-decoration-line` isn't. SVGUIView reads it
/// but doesn't draw it, as SVG 2 paints the lines with the paints of the element that declares them, and browsers
/// paint them so.
enum TextDecorationColorProperty: StyleProperty {
  static let id = PropertyID.textDecorationColor
  static let isInherited = false
  static var interpolatesColors: Bool { true }
  static let initial = ColorValue.currentColor
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.textDecorationColor }

  static func accepts(attributeOn _: SVGElementName) -> Bool {
    false
  }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> ColorValue? {
    ColorValue(text)
  }

  /// The color between two colors, with `currentColor` as the color of the element, which can be animated too.
  static func interpolates(_ from: ColorValue, _ to: ColorValue, in resolver: StyleResolver) -> Bool {
    resolver.style.resolvedForInterpolation(from, to, inSRGB: resolver.interpolatesColorsInSRGB).interpolates
  }

  static func interpolated(
    _ from: ColorValue, _ to: ColorValue, progress: Double, in resolver: StyleResolver
  ) -> ColorValue {
    .color(resolver.style.resolvedForInterpolation(from, to, inSRGB: resolver.interpolatesColorsInSRGB).animated(progress: progress))
  }

  static func added(_ value: ColorValue, to underlying: ColorValue, in resolver: StyleResolver) -> ColorValue? {
    resolver.style.resolved(underlying).adding(resolver.style.resolved(value)).map { .color($0) }
  }

  static func distance(_ from: ColorValue, _ to: ColorValue, in resolver: StyleResolver) -> Double? {
    resolver.style.resolved(from).pacedDistance(to: resolver.style.resolved(to))
  }
}

/// `text-decoration-thickness`, which isn't a presentation attribute, as `text-decoration-line` isn't.
enum TextDecorationThicknessProperty: StyleProperty {
  static let id = PropertyID.textDecorationThickness
  static let isInherited = false
  static let initial = TextDecorationThickness.auto
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.textDecorationThickness }

  static func accepts(attributeOn _: SVGElementName) -> Bool {
    false
  }

  static func parse(_ text: String, origin: DeclarationOrigin) -> TextDecorationThickness? {
    TextDecorationThickness(text, origin: origin)
  }

  static func compute(_ thickness: TextDecorationThickness, in resolver: StyleResolver) -> TextDecorationThickness {
    if case .length(let length) = thickness { .length(resolvingFontRelative(length, in: resolver)) } else { thickness }
  }
}

/// `text-underline-offset`, which CSS Text Decoration 4 inherits, and which isn't a presentation attribute, as
/// `text-decoration-line` isn't. SVGUIView reads it but doesn't move the underline by it, as Chrome and Safari don't
/// move the underline of the text of SVG.
enum TextUnderlineOffsetProperty: StyleProperty {
  static let id = PropertyID.textUnderlineOffset
  static let isInherited = true
  static let initial = TextUnderlineOffset.auto
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.textUnderlineOffset }

  static func accepts(attributeOn _: SVGElementName) -> Bool {
    false
  }

  static func parse(_ text: String, origin: DeclarationOrigin) -> TextUnderlineOffset? {
    TextUnderlineOffset(text, origin: origin)
  }

  static func compute(_ offset: TextUnderlineOffset, in resolver: StyleResolver) -> TextUnderlineOffset {
    if case .length(let length) = offset { .length(resolvingFontRelative(length, in: resolver)) } else { offset }
  }
}

/// The shorthand `text-decoration`, which sets the line, the style, the color and the thickness. SVG 2 makes it a
/// presentation attribute, unlike its longhands.
enum TextDecorationShorthand {
  static let name = "text-decoration"

  static var longhands: [any StyleProperty.Type] {
    [
      TextDecorationLineProperty.self, TextDecorationStyleProperty.self, TextDecorationColorProperty.self,
      TextDecorationThicknessProperty.self,
    ]
  }

  /// The declarations of the longhands in a style sheet, or `nil` if the value is invalid.
  static func declarations(css input: inout _CSSParser.Parser) -> [PropertyDeclaration]? {
    if let keyword = wideKeyword(&input) {
      return keywordDeclarations(keyword, of: longhands)
    }
    let start = input.position
    while case .success = input.next() {}
    return TextDecoration(removingComments(from: input.slice(from: start)), origin: .css).map(declarations)
  }

  /// The declarations of the longhands of the presentation attribute, or `nil` if the value is invalid.
  static func declarations(attribute text: String) -> [PropertyDeclaration]? {
    if keyword(text) == "inherit" {
      return keywordDeclarations(.inherit, of: longhands)
    }
    // A value with `var()` is read as CSS once the custom properties are substituted, as browsers read it.
    if containsVariable(text) {
      let value = UnparsedValue(text: text, shorthand: name)
      return longhands.map { PropertyDeclaration($0.id, unparsed: value) }
    }
    return TextDecoration(text, origin: .attribute).map(declarations)
  }

  private static func declarations(_ value: TextDecoration) -> [PropertyDeclaration] {
    [
      PropertyDeclaration(TextDecorationLineProperty.self, .value(value.lines)),
      PropertyDeclaration(TextDecorationStyleProperty.self, .value(value.style)),
      PropertyDeclaration(TextDecorationColorProperty.self, .value(value.color)),
      PropertyDeclaration(TextDecorationThicknessProperty.self, .value(value.thickness)),
    ]
  }
}

extension TextDecorationThickness: Animatable {
  /// The thickness between two lengths, as the other thicknesses change discretely.
  func interpolated(to other: Self, progress: Double) -> Self? {
    guard case .length(let from) = self, case .length(let to) = other else { return nil }
    return from.interpolated(to: to, progress: progress).map { .length($0) }
  }

  func adding(_ other: Self) -> Self? {
    guard case .length(let value) = self, case .length(let underlying) = other else { return nil }
    return value.adding(underlying).map { .length($0) }
  }

  func pacedDistance(to other: Self) -> Double? {
    guard case .length(let from) = self, case .length(let to) = other else { return nil }
    return from.pacedDistance(to: to)
  }
}

extension TextUnderlineOffset: Animatable {
  /// The offset between two lengths, as `auto` changes discretely.
  func interpolated(to other: Self, progress: Double) -> Self? {
    guard case .length(let from) = self, case .length(let to) = other else { return nil }
    return from.interpolated(to: to, progress: progress).map { .length($0) }
  }

  func adding(_ other: Self) -> Self? {
    guard case .length(let value) = self, case .length(let underlying) = other else { return nil }
    return value.adding(underlying).map { .length($0) }
  }

  func pacedDistance(to other: Self) -> Double? {
    guard case .length(let from) = self, case .length(let to) = other else { return nil }
    return from.pacedDistance(to: to)
  }
}

/// A spacing of text, `normal` or a length, whose `normal` is 0.
private func spacing(_ text: String, origin: DeclarationOrigin) -> SVGLength? {
  let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
  if (origin == .css ? text.lowercased() : text) == "normal" { return .number(0) }
  return SVGLength(property: text)
}

/// `letter-spacing`, the space after each character of text.
enum LetterSpacingProperty: StyleProperty {
  static let id = PropertyID.letterSpacing
  static let isInherited = true
  static let initial = SVGLength.number(0)
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.letterSpacing }

  static func parse(_ text: String, origin: DeclarationOrigin) -> SVGLength? {
    spacing(text, origin: origin)
  }

  static func compute(_ length: SVGLength, in resolver: StyleResolver) -> SVGLength {
    resolvingFontRelative(length, in: resolver)
  }
}

/// `word-spacing`, the space added to each space between words.
enum WordSpacingProperty: StyleProperty {
  static let id = PropertyID.wordSpacing
  static let isInherited = true
  static let initial = SVGLength.number(0)
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.wordSpacing }

  static func parse(_ text: String, origin: DeclarationOrigin) -> SVGLength? {
    spacing(text, origin: origin)
  }

  static func compute(_ length: SVGLength, in resolver: StyleResolver) -> SVGLength {
    resolvingFontRelative(length, in: resolver)
  }
}

/// `dominant-baseline`, which SVG 2 inherits.
enum DominantBaselineProperty: StyleProperty {
  static let id = PropertyID.dominantBaseline
  static let isInherited = true
  static let initial = DominantBaseline.auto
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.dominantBaseline }

  static func parse(_ text: String, origin: DeclarationOrigin) -> DominantBaseline? {
    keyword(text, origin: origin)
  }

  /// The baseline, where `no-change` and `reset-size` of SVG 1.1 keep the one of the parent.
  static func compute(_ baseline: DominantBaseline, in resolver: StyleResolver) -> DominantBaseline {
    switch baseline {
    case .noChange, .resetSize: resolver.parent.dominantBaseline
    default: baseline
    }
  }
}

enum AlignmentBaselineProperty: StyleProperty {
  static let id = PropertyID.alignmentBaseline
  static let isInherited = false
  static let initial = AlignmentBaseline.auto
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.alignmentBaseline }

  static func parse(_ text: String, origin: DeclarationOrigin) -> AlignmentBaseline? {
    keyword(text, origin: origin)
  }
}

enum BaselineShiftProperty: StyleProperty {
  static let id = PropertyID.baselineShift
  static let isInherited = false
  static let initial = BaselineShift.baseline
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.baselineShift }

  static func parse(_ text: String, origin: DeclarationOrigin) -> BaselineShift? {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    switch origin == .css ? text.lowercased() : text {
    case "baseline": return .baseline
    case "sub": return .sub
    case "super": return .super
    default: return SVGLength(property: text).map { .length($0) }
    }
  }

  static func compute(_ shift: BaselineShift, in resolver: StyleResolver) -> BaselineShift {
    if case .length(let length) = shift { .length(resolvingFontRelative(length, in: resolver)) } else { shift }
  }
}

enum VisibilityProperty: StyleProperty {
  static let id = PropertyID.visibility
  static let isInherited = true
  static let initial = CSSVisibility.visible
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.visibility }
  /// SMIL animations change keywords discretely, as SVG says. CSS animations interpolate with the rules of CSS.
  static let isInterpolable = false

  static func parse(_ text: String, origin: DeclarationOrigin) -> CSSVisibility? {
    keyword(text, origin: origin)
  }
}

/// `color-interpolation`, whose computed value is `nil` where no element declares it, so that each element can
/// choose the color space it uses then.
enum ColorInterpolationProperty: StyleProperty {
  static let id = PropertyID.colorInterpolation
  static let isInherited = true
  static let initial: SVGColorInterpolation? = nil
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.colorInterpolation }

  static func parse(_ text: String, origin: DeclarationOrigin) -> SVGColorInterpolation?? {
    (keyword(text, origin: origin) as SVGColorInterpolation?).map { .some($0) }
  }
}

/// `color-interpolation-filters`, whose computed value is `nil` where no element declares it, so that each filter
/// primitive can choose the color space it uses then.
enum ColorInterpolationFiltersProperty: StyleProperty {
  static let id = PropertyID.colorInterpolationFilters
  static let isInherited = true
  static let initial: SVGColorInterpolation? = nil
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.colorInterpolationFilters }

  static func parse(_ text: String, origin: DeclarationOrigin) -> SVGColorInterpolation?? {
    (keyword(text, origin: origin) as SVGColorInterpolation?).map { .some($0) }
  }
}

enum OpacityProperty: StyleProperty {
  static let id = PropertyID.opacity
  static let isInherited = false
  static let initial = 1.0
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.opacity }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> Double? {
    opacity(text)
  }

  static func interpolated(_ from: Double, _ to: Double, progress: Double, in _: StyleResolver) -> Double {
    clampedOpacity(from.animated(to: to, progress: progress))
  }

  static func added(_ value: Double, to underlying: Double, in _: StyleResolver) -> Double? {
    clampedOpacity(underlying + value)
  }
}

enum TransformProperty: StyleProperty {
  static let id = PropertyID.transform
  static let isInherited = false
  static let initial = TransformList.none
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.transform }

  /// A gradient and a pattern take `gradientTransform` and `patternTransform` as the presentation attributes of the
  /// property, as SVG 2 says, and not `transform`.
  static func accepts(attributeOn name: SVGElementName) -> Bool {
    name != .linearGradient && name != .radialGradient && name != .pattern
  }

  static func parse(_ text: String, origin: DeclarationOrigin) -> TransformList? {
    var input = _CSSParser.Parser(input: ParserInput(input: text))
    return TransformList.parse(&input, origin: origin)
  }

  static func parse(css input: inout _CSSParser.Parser) -> TransformList? {
    TransformList.parse(&input, origin: .css)
  }

  /// The list with lengths relative to a font in pixels. Percentages are of the reference box, which is known only
  /// when drawing.
  static func compute(_ list: TransformList, in resolver: StyleResolver) -> TransformList {
    TransformList(
      functions: list.functions.map {
        guard case .translate(let x, let y) = $0 else { return $0 }
        return .translate(resolvingFontRelative(x, in: resolver), resolvingFontRelative(y, in: resolver))
      })
  }
}

enum TransformOriginProperty: StyleProperty {
  static let id = PropertyID.transformOrigin
  static let isInherited = false
  static let initial = TransformOrigin.zero
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.transformOrigin }

  static func parse(_ text: String, origin: DeclarationOrigin) -> TransformOrigin? {
    var input = _CSSParser.Parser(input: ParserInput(input: text))
    return TransformOrigin.parse(&input, origin: origin)
  }

  static func parse(css input: inout _CSSParser.Parser) -> TransformOrigin? {
    TransformOrigin.parse(&input, origin: .css)
  }

  /// The origin with lengths relative to a font in pixels.
  static func compute(_ origin: TransformOrigin, in resolver: StyleResolver) -> TransformOrigin {
    TransformOrigin(x: resolvingFontRelative(origin.x, in: resolver), y: resolvingFontRelative(origin.y, in: resolver))
  }
}

/// The reference box of transforms. It isn't a presentation attribute.
enum TransformBoxProperty: StyleProperty {
  static let id = PropertyID.transformBox
  static let isInherited = false
  static let initial = TransformBox.viewBox
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.transformBox }

  static func accepts(attributeOn _: SVGElementName) -> Bool {
    false
  }

  static func parse(_ text: String, origin: DeclarationOrigin) -> TransformBox? {
    keyword(text, origin: origin)
  }

  /// The box of an SVG element: an SVG element has no box of CSS layout, so `content-box` is `fill-box`, and
  /// `border-box` is `stroke-box`.
  static func compute(_ box: TransformBox, in _: StyleResolver) -> TransformBox {
    switch box {
    case .contentBox: .fillBox
    case .borderBox: .strokeBox
    default: box
    }
  }
}

enum ClipPathProperty: StyleProperty {
  static let id = PropertyID.clipPath
  static let isInherited = false
  static let initial = SVGClipPath.none
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.clipPath }

  /// SMIL animations change clip paths discretely, as they change other values that aren't numbers. CSS animations
  /// interpolate basic shapes with the rules of CSS Shapes 1.
  static let isInterpolable = false

  static func parse(_ text: String, origin: DeclarationOrigin) -> SVGClipPath? {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if let clipPath = SVGClipPath(description: text) { return clipPath }
    var input = _CSSParser.Parser(input: ParserInput(input: text))
    return SVGClipPath.parseShape(&input, origin: origin)
  }
}

enum MaskProperty: StyleProperty {
  static let id = PropertyID.mask
  static let isInherited = false
  static let initial = SVGMask.none
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.mask }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> SVGMask? {
    SVGMask(description: text.trimmingCharacters(in: .whitespacesAndNewlines))
  }
}

enum FilterProperty: StyleProperty {
  static let id = PropertyID.filter
  static let isInherited = false
  static var interpolatesColors: Bool { true }
  static let initial = SVGFilter.none
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.filter }

  /// SMIL animations change filters discretely, as Chrome and Safari do. CSS animations interpolate the filter
  /// functions with the rules of Filter Effects 1.
  static let isInterpolable = false

  static func parse(_ text: String, origin _: DeclarationOrigin) -> SVGFilter? {
    SVGFilter(description: text.trimmingCharacters(in: .whitespacesAndNewlines))
  }

  static func interpolates(_ from: SVGFilter, _ to: SVGFilter, in resolver: StyleResolver) -> Bool {
    from.interpolated(to: to, progress: 0.5, colors: colors(in: resolver)) != nil
  }

  /// The filter between two filters, where the colors of drop shadows are interpolated as the colors of other
  /// properties, with `currentColor` as the color of the element.
  static func interpolated(_ from: SVGFilter, _ to: SVGFilter, progress: Double, in resolver: StyleResolver) -> SVGFilter {
    from.interpolated(to: to, progress: progress, colors: colors(in: resolver)) ?? discrete(from, to, progress: progress)
  }

  /// The color between the colors of two drop shadows, or `nil` if they can't be interpolated.
  private static func colors(in resolver: StyleResolver) -> (ColorValue, ColorValue, Double) -> ColorValue? {
    { from, to, progress in
      let colors = resolver.style.resolvedForInterpolation(from, to, inSRGB: resolver.interpolatesColorsInSRGB)
      return colors.interpolates ? .color(colors.animated(progress: progress)) : nil
    }
  }
}

/// A property of the marker at some vertices of a shape, which is inherited.
protocol MarkerProperty: StyleProperty where Specified == SVGMarkerReference, Computed == SVGMarkerReference {}

extension MarkerProperty {
  static var isInherited: Bool { true }
  static var initial: SVGMarkerReference { .none }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> SVGMarkerReference? {
    SVGMarkerReference(description: text.trimmingCharacters(in: .whitespacesAndNewlines))
  }
}

enum MarkerStartProperty: MarkerProperty {
  static let id = PropertyID.markerStart
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.markerStart }
}

enum MarkerMidProperty: MarkerProperty {
  static let id = PropertyID.markerMid
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.markerMid }
}

enum MarkerEndProperty: MarkerProperty {
  static let id = PropertyID.markerEnd
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.markerEnd }
}

/// The shorthand `marker`, which sets the markers at every vertex. It's a property of CSS only, so the attribute
/// `marker` isn't read.
enum MarkerShorthand {
  static let name = "marker"

  static var longhands: [any StyleProperty.Type] {
    [MarkerStartProperty.self, MarkerMidProperty.self, MarkerEndProperty.self]
  }

  /// The declarations of the longhands, or `nil` if the value is invalid.
  static func declarations(css input: inout _CSSParser.Parser) -> [PropertyDeclaration]? {
    if let keyword = wideKeyword(&input) {
      return keywordDeclarations(keyword, of: longhands)
    }
    guard let marker = MarkerStartProperty.parse(css: &input) else { return nil }
    return [
      PropertyDeclaration(MarkerStartProperty.self, .value(marker)),
      PropertyDeclaration(MarkerMidProperty.self, .value(marker)),
      PropertyDeclaration(MarkerEndProperty.self, .value(marker)),
    ]
  }
}

/// The shorthand `font`, which sets the style, the weight, the width, the size and the family of the font, as CSS Fonts 4
/// defines it. It's a property of CSS only, so the attribute `font` isn't read.
///
/// The line height is read but not kept, since SVGUIView doesn't have the property. A system font, such as `caption`, is
/// `system-ui` in the initial size, since its family and size are the user agent's, which browsers don't agree on.
enum FontShorthand {
  static let name = "font"

  static var longhands: [any StyleProperty.Type] {
    [
      FontStyleProperty.self, FontWeightProperty.self, FontStretchProperty.self, FontSizeProperty.self,
      FontFamilyProperty.self,
    ]
      + FontVariantShorthand.longhands + [
        FontSizeAdjustProperty.self, FontKerningProperty.self, FontFeatureSettingsProperty.self,
        FontVariationSettingsProperty.self,
      ]
  }

  private static let systemFonts: Set<String> = [
    "caption", "icon", "menu", "message-box", "small-caption", "status-bar",
  ]
  /// The keywords that a family name without quotes can't have.
  private static let reservedNames: Set<String> = [
    "inherit", "initial", "unset", "default", "revert", "revert-layer",
  ]

  /// The declarations of the longhands, or `nil` if the value is invalid.
  static func declarations(css input: inout _CSSParser.Parser) -> [PropertyDeclaration]? {
    if let keyword = wideKeyword(&input) {
      return keywordDeclarations(keyword, of: longhands)
    }
    let isSystemFont = attempt(&input) { input -> Bool? in
      guard case .success(.ident(let name)) = input.next(), systemFonts.contains(name.lowercased()) else { return nil }
      return input.isExhausted() ? true : nil
    }
    if isSystemFont != nil {
      return declarations(
        style: .normal, caps: .normal, weight: .normal, width: FontStretchProperty.initial, size: .medium,
        family: "system-ui")
    }
    var prefix = Prefix()
    while prefix.read(&input) {}
    guard let size = attempt(&input, fontSize) else { return nil }
    if attempt(&input, { input -> Void? in input.expectDelim(expectedValue: "/").isSuccess ? () : nil }) != nil {
      guard attempt(&input, lineHeight) != nil else { return nil }
    }
    guard let family = family(&input) else { return nil }
    return declarations(
      style: prefix.style ?? .normal, caps: prefix.hasVariant ? .smallCaps : .normal, weight: prefix.weight ?? .normal,
      width: prefix.width ?? FontStretchProperty.initial, size: size, family: family)
  }

  private static func declarations(
    style: FontStyle, caps: FontVariantCaps, weight: SVGUIFont.Weight, width: Double, size: SVGUIFont.Size, family: String
  ) -> [PropertyDeclaration] {
    // The shorthand sets the other properties of glyphs to their initial values too.
    keywordDeclarations(.initial, of: longhands.filter { !Self.values.contains($0.id) }) + [
      PropertyDeclaration(FontStyleProperty.self, .value(style)),
      PropertyDeclaration(FontWeightProperty.self, .value(weight)),
      PropertyDeclaration(FontStretchProperty.self, .value(width)),
      PropertyDeclaration(FontSizeProperty.self, .value(size)),
      PropertyDeclaration(FontFamilyProperty.self, .value(family)),
      PropertyDeclaration(FontVariantCapsProperty.self, .value(caps)),
    ]
  }

  /// The longhands that the shorthand has values for.
  private static let values: Set<PropertyID> = [
    .fontStyle, .fontWeight, .fontStretch, .fontSize, .fontFamily, .fontVariantCaps,
  ]

  /// The style, the variant, the weight and the width before the size, which come in any order, each at most once.
  /// `normal` is one of them that hasn't come yet.
  private struct Prefix {
    var style: FontStyle?
    var weight: SVGUIFont.Weight?
    var hasVariant = false
    var width: Double?
    var normals = 0

    private var count: Int {
      normals + [style != nil, weight != nil, hasVariant, width != nil].count(where: { $0 })
    }

    /// Reads one of them, or returns `false` with the input as it was.
    mutating func read(_ input: inout _CSSParser.Parser) -> Bool {
      guard count < 4 else { return false }
      let start = input.state
      switch input.next() {
      case .success(.ident(let name)):
        switch name.lowercased() {
        case "normal":
          normals += 1
          return true
        case "italic" where style == nil:
          style = .italic
          return true
        case "oblique" where style == nil:
          // An angle can follow, and another dimension is the size.
          let angle = attempt(&input) { input -> String? in
            guard case .success(.dimention(let dimension)) = input.next(),
              ["deg", "grad", "rad", "turn"].contains(dimension.unit.lowercased())
            else { return nil }
            return input.slice(from: start.sourcePosition)
          }
          guard let value = FontStyleProperty.parse(angle ?? "oblique", origin: .css) else { break }
          style = value
          return true
        case "small-caps" where !hasVariant:
          hasVariant = true
          return true
        case let name where width == nil && FontStretchProperty.keywords[name] != nil:
          width = FontStretchProperty.keywords[name]
          return true
        case let name where weight == nil && ["bold", "bolder", "lighter"].contains(name):
          weight = FontWeightProperty.parse(name, origin: .css)
          return true
        default:
          break
        }
      case .success(.number(let number)) where weight == nil && number.value >= 1 && number.value <= 1000:
        weight = .number(Double(number.value))
        return true
      default:
        break
      }
      input.reset(state: start)
      return false
    }
  }

  /// The size, which is one component value.
  private static func fontSize(_ input: inout _CSSParser.Parser) -> SVGUIFont.Size? {
    componentValueText(&input).flatMap { FontSizeProperty.parse(removingComments(from: $0), origin: .css) }
  }

  /// A line height, which is `normal`, a number, a length or a percentage.
  private static func lineHeight(_ input: inout _CSSParser.Parser) -> Void? {
    let start = input.state
    switch input.next() {
    case .success(.ident(let name)) where name.lowercased() == "normal": return ()
    case .success(.number(let number)) where number.value >= 0: return ()
    default: input.reset(state: start)
    }
    return lengthPercentage(&input, origin: .css).map { _ in () }
  }

  /// The families, which are the rest of the value: names separated by commas, each of them a string or identifiers.
  private static func family(_ input: inout _CSSParser.Parser) -> String? {
    input.skipWhitespace()
    let start = input.position
    var hasName = false
    while true {
      switch input.next() {
      case .success(.quotedString) where !hasName:
        hasName = true
        // A string is the whole name.
        if case .success(let token) = input.next() {
          guard case .comma = token else { return nil }
          hasName = false
        }
      case .success(.ident(let name)) where !reservedNames.contains(name.lowercased()):
        hasName = true
      case .success(.comma) where hasName:
        hasName = false
      case .failure:
        guard hasName else { return nil }
        return FontFamilyProperty.parse(removingComments(from: input.slice(from: start)), origin: .css)
      default:
        return nil
      }
    }
  }
}

/// The shorthand `font-synthesis`, which lists what is synthesized for the faces that a font doesn't have. It's a
/// property of CSS only, and the shorthand `font` doesn't reset it, as CSS Fonts 4 says.
///
/// `position` is read but not kept, since SVGUIView doesn't synthesize the glyphs of `font-variant-position`.
enum FontSynthesisShorthand {
  static let name = "font-synthesis"

  static var longhands: [any StyleProperty.Type] {
    [FontSynthesisWeightProperty.self, FontSynthesisStyleProperty.self, FontSynthesisSmallCapsProperty.self]
  }

  /// The declarations of the longhands, or `nil` if the value is invalid.
  static func declarations(css input: inout _CSSParser.Parser) -> [PropertyDeclaration]? {
    if let keyword = wideKeyword(&input) {
      return keywordDeclarations(keyword, of: longhands)
    }
    var names = [String]()
    while !input.isExhausted() {
      guard case .success(.ident(let name)) = input.next() else { return nil }
      names.append(name.lowercased())
    }
    // Each value comes once, in any order, and `none` comes alone.
    let values = Set(names)
    guard !names.isEmpty, values.count == names.count,
      names == ["none"] || values.isSubset(of: ["weight", "style", "oblique-only", "small-caps", "position"]),
      !values.isSuperset(of: ["style", "oblique-only"])
    else { return nil }
    let style: FontSynthesisStyle =
      values.contains("style") ? .auto : values.contains("oblique-only") ? .obliqueOnly : .none
    return [
      PropertyDeclaration(FontSynthesisWeightProperty.self, .value(values.contains("weight") ? .auto : .none)),
      PropertyDeclaration(FontSynthesisStyleProperty.self, .value(style)),
      PropertyDeclaration(FontSynthesisSmallCapsProperty.self, .value(values.contains("small-caps") ? .auto : .none)),
    ]
  }
}

/// The shorthand `font-variant`, whose values choose glyphs by the features of fonts. SVG 2 makes it a presentation
/// attribute, which takes the values that style sheets do.
///
/// The values of `font-variant-alternates` and `font-variant-emoji` aren't supported, and make the shorthand invalid.
enum FontVariantShorthand {
  static let name = "font-variant"

  static var longhands: [any StyleProperty.Type] {
    [
      FontVariantLigaturesProperty.self, FontVariantCapsProperty.self, FontVariantNumericProperty.self,
      FontVariantEastAsianProperty.self, FontVariantPositionProperty.self,
    ]
  }

  /// The declarations of the longhands, or `nil` if the value is invalid.
  static func declarations(css input: inout _CSSParser.Parser) -> [PropertyDeclaration]? {
    if let keyword = wideKeyword(&input) {
      return keywordDeclarations(keyword, of: longhands)
    }
    var names = [String]()
    while !input.isExhausted() {
      guard case .success(.ident(let name)) = input.next() else { return nil }
      names.append(name.lowercased())
    }
    return declarations(names)
  }

  /// The declarations of the longhands of the presentation attribute, or `nil` if the value is invalid.
  static func declarations(attribute text: String) -> [PropertyDeclaration]? {
    if keyword(text) == "inherit" {
      return keywordDeclarations(.inherit, of: longhands)
    }
    if containsVariable(text) {
      let value = UnparsedValue(text: text, shorthand: name)
      return longhands.map { PropertyDeclaration($0.id, unparsed: value) }
    }
    return declarations(text.split(whereSeparator: \.isWhitespace).map { $0.lowercased() })
  }

  /// The longhands of the values, which come in any order, each at most once. `normal` and `none` come alone.
  private static func declarations(_ names: [String]) -> [PropertyDeclaration]? {
    var caps: FontVariantCaps?
    var position: FontVariantPosition?
    var keywords = [FontVariantKeyword]()
    if names != ["normal"] {
      for name in names {
        if name == "normal" {
          return nil
        } else if let value = FontVariantCaps(rawValue: name), caps == nil {
          caps = value
        } else if let value = FontVariantPosition(rawValue: name), position == nil {
          position = value
        } else if let value = FontVariantKeyword(rawValue: name), value != .noLigatures || names.count == 1,
          !keywords.contains(where: { $0.group == value.group })
        {
          keywords.append(value)
        } else {
          return nil
        }
      }
      guard !names.isEmpty else { return nil }
    }
    func values(_ property: FontVariantKeyword.Property) -> [FontVariantKeyword] {
      FontVariantKeyword.sorted(keywords.filter { $0.property == property })
    }
    return [
      PropertyDeclaration(FontVariantLigaturesProperty.self, .value(values(.ligatures))),
      PropertyDeclaration(FontVariantCapsProperty.self, .value(caps ?? .normal)),
      PropertyDeclaration(FontVariantNumericProperty.self, .value(values(.numeric))),
      PropertyDeclaration(FontVariantEastAsianProperty.self, .value(values(.eastAsian))),
      PropertyDeclaration(FontVariantPositionProperty.self, .value(position ?? .normal)),
    ]
  }
}

enum DisplayProperty: StyleProperty {
  static let id = PropertyID.display
  static let isInherited = false
  static let initial = CSSDisplay.inline
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.display }

  static func parse(_ text: String, origin: DeclarationOrigin) -> CSSDisplay? {
    keyword(text, origin: origin)
  }

  /// One of the values, which is the one that isn't `none` between `none` and another value, so that an element
  /// shows while it's animated to or from `none`, as CSS Display specifies. Other values change halfway.
  static func interpolated(_ from: CSSDisplay, _ to: CSSDisplay, progress: Double, in _: StyleResolver) -> CSSDisplay {
    guard from != to, from == .none || to == .none else { return discrete(from, to, progress: progress) }
    if progress <= 0 { return from }
    if progress >= 1 { return to }
    return from == .none ? to : from
  }
}

/// `overflow`, whose computed value is `nil` where the element doesn't declare it, so that each element can choose
/// its default, such as `hidden` for an `<svg>` element.
enum OverflowProperty: StyleProperty {
  static let id = PropertyID.overflow
  static let isInherited = false
  static let initial = SVGOverflow.visible
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.overflow }

  static func parse(_ text: String, origin: DeclarationOrigin) -> SVGOverflow? {
    keyword(text, origin: origin)
  }
}

enum StopColorProperty: StyleProperty {
  static let id = PropertyID.stopColor
  static let isInherited = false
  static var interpolatesColors: Bool { true }
  static var initial: ColorValue { .color(.named(SVGColorName(name: "black"))) }
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.stopColor }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> ColorValue? {
    ColorValue(text)
  }

  /// The color between two colors, with `currentColor` as the color of the element, which can be animated too.
  static func interpolates(_ from: ColorValue, _ to: ColorValue, in resolver: StyleResolver) -> Bool {
    resolver.style.resolvedForInterpolation(from, to, inSRGB: resolver.interpolatesColorsInSRGB).interpolates
  }

  static func interpolated(
    _ from: ColorValue, _ to: ColorValue, progress: Double, in resolver: StyleResolver
  ) -> ColorValue {
    .color(resolver.style.resolvedForInterpolation(from, to, inSRGB: resolver.interpolatesColorsInSRGB).animated(progress: progress))
  }

  static func added(_ value: ColorValue, to underlying: ColorValue, in resolver: StyleResolver) -> ColorValue? {
    resolver.style.resolved(underlying).adding(resolver.style.resolved(value)).map { .color($0) }
  }

  static func distance(_ from: ColorValue, _ to: ColorValue, in resolver: StyleResolver) -> Double? {
    resolver.style.resolved(from).pacedDistance(to: resolver.style.resolved(to))
  }
}

enum StopOpacityProperty: StyleProperty {
  static let id = PropertyID.stopOpacity
  static let isInherited = false
  static let initial = 1.0
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.stopOpacity }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> Double? {
    opacity(text)
  }

  static func interpolated(_ from: Double, _ to: Double, progress: Double, in _: StyleResolver) -> Double {
    clampedOpacity(from.animated(to: to, progress: progress))
  }

  static func added(_ value: Double, to underlying: Double, in _: StyleResolver) -> Double? {
    clampedOpacity(underlying + value)
  }
}

enum FloodColorProperty: StyleProperty {
  static let id = PropertyID.floodColor
  static let isInherited = false
  static var interpolatesColors: Bool { true }
  static var initial: ColorValue { .color(.named(SVGColorName(name: "black"))) }
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.floodColor }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> ColorValue? {
    ColorValue(text)
  }

  /// The color between two colors, with `currentColor` as the color of the element, which can be animated too.
  static func interpolates(_ from: ColorValue, _ to: ColorValue, in resolver: StyleResolver) -> Bool {
    resolver.style.resolvedForInterpolation(from, to, inSRGB: resolver.interpolatesColorsInSRGB).interpolates
  }

  static func interpolated(
    _ from: ColorValue, _ to: ColorValue, progress: Double, in resolver: StyleResolver
  ) -> ColorValue {
    .color(resolver.style.resolvedForInterpolation(from, to, inSRGB: resolver.interpolatesColorsInSRGB).animated(progress: progress))
  }

  static func added(_ value: ColorValue, to underlying: ColorValue, in resolver: StyleResolver) -> ColorValue? {
    resolver.style.resolved(underlying).adding(resolver.style.resolved(value)).map { .color($0) }
  }

  static func distance(_ from: ColorValue, _ to: ColorValue, in resolver: StyleResolver) -> Double? {
    resolver.style.resolved(from).pacedDistance(to: resolver.style.resolved(to))
  }
}

enum FloodOpacityProperty: StyleProperty {
  static let id = PropertyID.floodOpacity
  static let isInherited = false
  static let initial = 1.0
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.floodOpacity }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> Double? {
    opacity(text)
  }

  static func interpolated(_ from: Double, _ to: Double, progress: Double, in _: StyleResolver) -> Double {
    clampedOpacity(from.animated(to: to, progress: progress))
  }

  static func added(_ value: Double, to underlying: Double, in _: StyleResolver) -> Double? {
    clampedOpacity(underlying + value)
  }
}

enum LightingColorProperty: StyleProperty {
  static let id = PropertyID.lightingColor
  static let isInherited = false
  static var interpolatesColors: Bool { true }
  static var initial: ColorValue { .color(.named(SVGColorName(name: "white"))) }
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.lightingColor }

  static func parse(_ text: String, origin _: DeclarationOrigin) -> ColorValue? {
    ColorValue(text)
  }

  /// The color between two colors, with `currentColor` as the color of the element, which can be animated too.
  static func interpolates(_ from: ColorValue, _ to: ColorValue, in resolver: StyleResolver) -> Bool {
    resolver.style.resolvedForInterpolation(from, to, inSRGB: resolver.interpolatesColorsInSRGB).interpolates
  }

  static func interpolated(
    _ from: ColorValue, _ to: ColorValue, progress: Double, in resolver: StyleResolver
  ) -> ColorValue {
    .color(resolver.style.resolvedForInterpolation(from, to, inSRGB: resolver.interpolatesColorsInSRGB).animated(progress: progress))
  }

  static func added(_ value: ColorValue, to underlying: ColorValue, in resolver: StyleResolver) -> ColorValue? {
    resolver.style.resolved(underlying).adding(resolver.style.resolved(value)).map { .color($0) }
  }

  static func distance(_ from: ColorValue, _ to: ColorValue, in resolver: StyleResolver) -> Double? {
    resolver.style.resolved(from).pacedDistance(to: resolver.style.resolved(to))
  }
}

/// A geometry property of SVG 2, a length of the shape of an element, whose computed value is `nil` for `auto` or
/// no value. The elements that take it as a presentation attribute read it from their style.
protocol GeometryLengthProperty: StyleProperty where Specified == SVGLength?, Computed == SVGLength? {
  /// The elements that take the property as a presentation attribute.
  static var elements: Set<SVGElementName> { get }
  /// Whether a style sheet can give the property a negative length, which isn't valid for a radius or a size.
  static var allowsNegative: Bool { get }
}

extension GeometryLengthProperty {
  static var isInherited: Bool { false }
  static var initial: SVGLength? { nil }
  static var allowsNegative: Bool { true }

  static func accepts(attributeOn name: SVGElementName) -> Bool {
    elements.contains(name)
  }

  /// The length, or `nil` for `auto`. A negative length that the property doesn't allow isn't valid in a style
  /// sheet, while a presentation attribute keeps it for the element to treat as an error. A number without a unit
  /// other than 0 is a length only in a presentation attribute, as SVG 2 says, and not in a style sheet or the
  /// `style` attribute, as CSS Values says.
  static func parse(_ text: String, origin: DeclarationOrigin) -> SVGLength?? {
    if keyword(text) == "auto" { return .some(nil) }
    if let length = SVGLength(text) {
      if origin == .css, case .number(let number) = length, number != 0 { return nil }
      if origin == .css, !allowsNegative, length != length.nonNegative { return nil }
      return length
    }
    // A math function is clamped to the range of the property where it's used, so it isn't invalid when it's
    // negative.
    // One of numbers is a length only in a presentation attribute, as a number is.
    let length =
      origin == .attribute
      ? SVGLength(attribute: text, isNonNegative: !allowsNegative)
      : SVGLength(mathFunction: text, isNonNegative: !allowsNegative)
    guard let length else { return nil }
    return length
  }

  static func compute(_ length: SVGLength?, in resolver: StyleResolver) -> SVGLength? {
    length.map { resolvingFontRelative($0, in: resolver) }
  }
}

/// A geometry property whose length isn't negative: a radius or a size.
protocol NonNegativeGeometryLengthProperty: GeometryLengthProperty {}

extension NonNegativeGeometryLengthProperty {
  static var allowsNegative: Bool { false }

  /// The length between two lengths, which isn't negative.
  static func interpolated(_ from: SVGLength?, _ to: SVGLength?, progress: Double, in _: StyleResolver) -> SVGLength? {
    from.animated(to: to, progress: progress)?.nonNegative
  }

  /// The sum of two lengths, which isn't negative.
  static func added(_ value: SVGLength?, to underlying: SVGLength?, in _: StyleResolver) -> SVGLength?? {
    underlying.adding(value).map { $0.map(\.nonNegative) }
  }
}

/// `x`, a geometry property of SVG 2 for `<rect>`, `<image>`, `<use>` and the outermost `<svg>`.
enum XProperty: GeometryLengthProperty {
  static let id = PropertyID.x
  static let elements: Set<SVGElementName> = [.rect, .svg, .image, .use]
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.x }
}

/// `y`, a geometry property of SVG 2 for `<rect>`, `<image>`, `<use>` and the outermost `<svg>`.
enum YProperty: GeometryLengthProperty {
  static let id = PropertyID.y
  static let elements: Set<SVGElementName> = [.rect, .svg, .image, .use]
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.y }
}

/// `width`, a geometry property of SVG 2 for `<rect>`, `<image>` and the outermost `<svg>`. The `width` of `<use>`
/// is an attribute, which the property doesn't set, as SVG 2 and the tests of WPT say.
enum WidthProperty: NonNegativeGeometryLengthProperty {
  static let id = PropertyID.width
  static let elements: Set<SVGElementName> = [.rect, .svg, .image]
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.width }
}

/// `height`, a geometry property of SVG 2 for `<rect>`, `<image>` and the outermost `<svg>`. The `height` of `<use>`
/// is an attribute, which the property doesn't set, as SVG 2 and the tests of WPT say.
enum HeightProperty: NonNegativeGeometryLengthProperty {
  static let id = PropertyID.height
  static let elements: Set<SVGElementName> = [.rect, .svg, .image]
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.height }
}

enum CXProperty: GeometryLengthProperty {
  static let id = PropertyID.cx
  static let elements: Set<SVGElementName> = [.circle, .ellipse]
  // The initial value of SVG 2, which a to-animation of SMIL starts from without an attribute.
  static let initial: SVGLength? = .number(0)
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.cx }
}

enum CYProperty: GeometryLengthProperty {
  static let id = PropertyID.cy
  static let elements: Set<SVGElementName> = [.circle, .ellipse]
  // The initial value of SVG 2, which a to-animation of SMIL starts from without an attribute.
  static let initial: SVGLength? = .number(0)
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.cy }
}

enum RProperty: NonNegativeGeometryLengthProperty {
  static let id = PropertyID.r
  static let elements: Set<SVGElementName> = [.circle]
  // The initial value of SVG 2, which a to-animation of SMIL starts from without an attribute.
  static let initial: SVGLength? = .number(0)
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.r }
}

enum RXProperty: NonNegativeGeometryLengthProperty {
  static let id = PropertyID.rx
  static let elements: Set<SVGElementName> = [.ellipse, .rect]
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.rx }
}

enum RYProperty: NonNegativeGeometryLengthProperty {
  static let id = PropertyID.ry
  static let elements: Set<SVGElementName> = [.ellipse, .rect]
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.ry }
}

/// The path data of `<path>`, which is the only element that has it.
enum DProperty: StyleProperty {
  static let id = PropertyID.d
  static let isInherited = false
  static let initial = PathData.none
  static var computed: WritableKeyPath<ComputedStyle, Computed> & Sendable { \ComputedStyle.d }

  static func accepts(attributeOn name: SVGElementName) -> Bool {
    name == .path
  }

  /// The path data of the attribute up to its first error, as SVG specifies, or the value in CSS.
  static func parse(_ text: String, origin: DeclarationOrigin) -> PathData? {
    switch origin {
    case .attribute:
      return PathData(text)
    case .css:
      var input = _CSSParser.Parser(input: ParserInput(input: text))
      return PathData.parse(&input)
    }
  }

  /// Path data whose commands don't have the same structure as the path data under it has no effect, as SVG 2 says.
  static let unaddedValue = SMILUnaddedValue.noEffect

  static func parse(css input: inout _CSSParser.Parser) -> PathData? {
    PathData.parse(&input)
  }
}
