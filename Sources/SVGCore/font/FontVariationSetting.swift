import CoreText
import Foundation
import _CSSParser

/// A value of an axis of a variable font, which `font-variation-settings` sets.
struct FontVariationSetting: Sendable, Equatable {
  /// The OpenType tag, which has four characters.
  let tag: String
  let value: Double

  /// The settings of a value of the property or the descriptor `font-variation-settings`, none for `normal`, sorted by
  /// their tags, or `nil` if it isn't valid. The last value of a tag is the one that it has.
  static func parse(_ text: String) -> [FontVariationSetting]? {
    if text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "normal" { return [] }
    var input = _CSSParser.Parser(input: ParserInput(input: text))
    var values = [String: Double]()
    repeat {
      guard case .success(.quotedString(let tag)) = input.next(), tag.unicodeScalars.count == 4,
        tag.unicodeScalars.allSatisfy({ (0x20...0x7E).contains($0.value) }), let value = number(&input)
      else { return nil }
      values[tag] = value
    } while input.tryParse({ $0.expectComma() }).isSuccess
    guard input.isExhausted() else { return nil }
    return values.sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }.map(FontVariationSetting.init)
  }

  private static func number(_ input: inout _CSSParser.Parser) -> Double? {
    switch input.next() {
    case .success(.number(let number)):
      return Double(number.value)
    case .success(.function(let name)):
      let node = CalcParser(percentages: .none).parseFunction(named: name, &input, types: [.number])
      // A value out of range is the nearest number, as browsers have it.
      let limit = Double(Float.greatestFiniteMagnitude)
      return node.map { $0.constant() }.map { $0.isNaN ? 0 : min(max($0, -limit), limit) }
    default:
      return nil
    }
  }
}

/// The axes of variable fonts.
enum FontVariation {
  /// The number that Core Text has for the tag of an axis.
  static func identifier(of tag: String) -> NSNumber {
    tag.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) } as NSNumber
  }

  /// A font with the axes that it has set to the values, as near as it has them, and its other axes where they were, or
  /// the same font if it has none of the axes.
  static func font(_ font: CTFont, applying settings: [FontVariationSetting]) -> CTFont {
    guard !settings.isEmpty, let axes = CTFontCopyVariationAxes(font) as? [[CFString: Any]] else { return font }
    let values = Dictionary(settings.map { (identifier(of: $0.tag), $0.value) }) { $1 }
    var variation = CTFontCopyVariation(font) as? [NSNumber: NSNumber] ?? [:]
    var isChanged = false
    for axis in axes {
      guard let identifier = axis[kCTFontVariationAxisIdentifierKey] as? NSNumber, let value = values[identifier],
        let minimum = (axis[kCTFontVariationAxisMinimumValueKey] as? NSNumber)?.doubleValue,
        let maximum = (axis[kCTFontVariationAxisMaximumValueKey] as? NSNumber)?.doubleValue
      else { continue }
      variation[identifier] = min(max(value, minimum), maximum) as NSNumber
      isChanged = true
    }
    guard isChanged else { return font }
    let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontVariationAttribute: variation] as CFDictionary)
    return FontServer.ask { CTFontCreateCopyWithAttributes(font, 0, nil, descriptor) }
  }
}
