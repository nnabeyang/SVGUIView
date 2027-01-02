import CoreText
import Foundation

/// The value of `font-size-adjust`: how large a metric of every font of the text is, as a part of `font-size`, so that
/// the letters look as large in each of them.
enum FontSizeAdjust: Equatable, Sendable {
  case none
  case metric(Metric, Aspect)

  /// The metric that the fonts have in the same size.
  enum Metric: String, CaseIterable, Sendable {
    case exHeight = "ex-height"
    case capHeight = "cap-height"
    case chWidth = "ch-width"
    case icWidth = "ic-width"
    case icHeight = "ic-height"
  }

  /// The metric as a part of the size of the font.
  indirect enum Aspect: Equatable, Sendable {
    case number(Double)
    /// The aspect of a font, for `from-font`. The font is the one of the element that declares it, also in the elements
    /// that inherit it, which have the number of that element. Styles are computed before the fonts of the document are
    /// read, so the font is measured when the text is laid out.
    case font(SVGUIFont)
    /// A value of an animation between two aspects, one of which isn't known yet.
    case between(Aspect, Aspect, progress: Double)

    /// The number, which isn't negative.
    func value(of metric: Metric, context: any SVGLengthContext) -> Double {
      switch self {
      case .number(let value):
        return value
      case .font(let font):
        let font = font.unadjustedFont(context: context, textScale: 1)
        return metric.aspect(of: font.ctFont) * font.sizeAdjust
      case .between(let from, let to, let progress):
        let (from, to) = (from.value(of: metric, context: context), to.value(of: metric, context: context))
        return max(from + (to - from) * progress, 0)
      }
    }
  }

  /// The value with a number for the aspect, which measures the fonts, or `nil` for `none`.
  func resolved(in context: any SVGLengthContext) -> (metric: Metric, aspect: Double)? {
    guard case .metric(let metric, let aspect) = self else { return nil }
    return (metric, aspect.value(of: metric, context: context))
  }
}

extension FontSizeAdjust.Metric {
  /// The metric of a font as a part of its size. A font that doesn't have it has the length that CSS Values 4 gives the
  /// unit of the metric then: half of the size for `ex` and `ch`, the ascent for `cap`, and the size for `ic`.
  func aspect(of font: CTFont) -> Double {
    let size = CTFontGetSize(font)
    guard size > 0 else { return 0 }
    let length: CGFloat =
      switch self {
      case .exHeight: CTFontGetXHeight(font)
      case .capHeight: CTFontGetCapHeight(font)
      case .chWidth: Self.advance(of: "0", in: font, orientation: .horizontal)
      case .icWidth: Self.advance(of: "\u{6C34}", in: font, orientation: .horizontal)
      case .icHeight: Self.advance(of: "\u{6C34}", in: font, orientation: .vertical)
      }
    if length > 0 { return length / size }
    return switch self {
    case .exHeight, .chWidth: 0.5
    case .capHeight: CTFontGetAscent(font) / size
    case .icWidth, .icHeight: 1
    }
  }

  /// The size that a font has the metric in as an aspect of a size, or `nil` if the font isn't drawn then.
  func adjustedSize(_ size: CGFloat, to aspect: Double, in font: CTFont) -> CGFloat? {
    let adjusted = size * aspect / self.aspect(of: font)
    guard adjusted.isFinite else { return size }
    return adjusted > 0 ? adjusted : nil
  }

  /// The advance of a character, or 0 if the font has no glyph for it.
  private static func advance(of character: Unicode.Scalar, in font: CTFont, orientation: CTFontOrientation) -> CGFloat {
    var characters = Array(String(character).utf16)
    var glyphs = [CGGlyph](repeating: 0, count: characters.count)
    guard CTFontGetGlyphsForCharacters(font, &characters, &glyphs, characters.count) else { return 0 }
    return CTFontGetAdvancesForGlyphs(font, orientation, &glyphs, nil, 1)
  }
}
