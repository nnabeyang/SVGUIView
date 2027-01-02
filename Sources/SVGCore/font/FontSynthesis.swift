import CoreGraphics
import CoreText
import Foundation
import Synchronization

/// The values of `font-synthesis-weight`.
enum FontSynthesisWeight: String, CaseIterable, Sendable {
  case auto
  case none
}

/// The values of `font-synthesis-style`.
enum FontSynthesisStyle: String, CaseIterable, Sendable {
  case auto
  case none
  /// Glyphs are slanted for `oblique`, and not in the place of an italic face.
  case obliqueOnly = "oblique-only"
}

/// The faces that the text of an element asks for, which are synthesized from the glyphs of the fonts that don't
/// have them, as CSS Fonts 4 says.
///
/// The fonts of a line aren't only the font of its element: Core Text finds other fonts for the characters that the
/// font has no glyphs for, such as Hiragino Sans for Japanese in Helvetica, which has no oblique face while Helvetica
/// has one. So each font of the line is looked at on its own.
struct FontSynthesis {
  /// The angle in degrees that glyphs are slanted at, clockwise, or 0 for upright glyphs.
  let angle: Double
  /// Whether the text asks for a bold face, with a weight of 600 or more.
  let isBold: Bool
  /// How much larger the fonts are than in the user space.
  private let textScale: CGFloat
  /// The name of the font of an `@font-face` rule, and whether it has the faces, which the descriptors of the rule and
  /// the axes of the font say instead of its traits, or of a font of the system whose axes `font-variation-settings`
  /// sets, which has the faces that it was found with, or `nil` for another font of the system.
  private let knownFont: (name: String, isSlanted: Bool, isBold: Bool)?

  /// The angle of `oblique` without an angle, which `italic` is synthesized at too.
  static let defaultAngle = 14.0

  /// What to synthesize for the style and the weight of an element, or `nil` if nothing is, whatever the fonts are.
  ///
  /// - Parameters:
  ///   - style: The font of the element, as its style gives it.
  ///   - font: The font that was found for it.
  ///   - matchedFont: The font before `font-variation-settings`, which doesn't change what is synthesized.
  ///   - face: The face of the `@font-face` rule that the font is of, or `nil` for a font of the system.
  ///   - textScale: How much larger the font is than in the user space.
  init?(style: SVGUIFont, font: CTFont, matchedFont: CTFont, face: DocumentFonts.Face?, textScale: CGFloat) {
    let angle =
      switch (style.style, style.synthesisStyle) {
      case (_, .none), (.normal, _), (.italic, .obliqueOnly): 0.0
      case (.italic, _), (.oblique(nil), _): Self.defaultAngle
      // An angle of 90 degrees would make the glyphs infinitely long.
      case (.oblique(let angle?), _): min(max(angle, -89), 89)
      }
    isBold = style.synthesisWeight == .auto && FontSelectionValue.isFontWeightBold(fontWeight: style.weight.value)
    guard angle != 0 || isBold else { return nil }
    self.angle = angle
    self.textScale = textScale
    if let face {
      knownFont = (CTFontCopyPostScriptName(font) as String, face.isSlanted(for: style.style), face.isBold)
    } else if !style.variationSettings.isEmpty {
      knownFont = (CTFontCopyPostScriptName(font) as String, Self.isSlanted(matchedFont), Self.isBold(matchedFont))
    } else {
      knownFont = nil
    }
  }

  /// What to do to the glyphs of a font of the line, or `nil` if the font has the face.
  func glyphs(of font: CTFont) -> GlyphSynthesis? {
    let hasSlant: Bool
    let hasBold: Bool
    if let knownFont, CTFontCopyPostScriptName(font) as String == knownFont.name {
      hasSlant = knownFont.isSlanted
      hasBold = knownFont.isBold
    } else {
      hasSlant = Self.isSlanted(font)
      hasBold = !isBold || Self.isBold(font)
    }
    let slant = hasSlant ? 0 : tan(angle * .pi / 180)
    let emboldening = hasBold || !isBold ? 0 : Self.emboldening(ofSize: CTFontGetSize(font) / textScale)
    return slant == 0 && emboldening == 0 ? nil : GlyphSynthesis(slant: slant, emboldening: emboldening)
  }

  private static func isSlanted(_ font: CTFont) -> Bool {
    CTFontGetSymbolicTraits(font).contains(.traitItalic)
  }

  private static func isBold(_ font: CTFont) -> Bool {
    CTFontGetSymbolicTraits(font).contains(.traitBold) || weight(of: font) >= FontWeight.semibold
  }

  /// The weight of a font of the system, from -1 to 1.
  private static func weight(of font: CTFont) -> CGFloat {
    (CTFontCopyTraits(font) as? [CFString: Any])?[kCTFontWeightTrait] as? CGFloat ?? 0
  }

  /// How much thicker the strokes of the glyphs of a synthesized bold face are, for a size in the user space, as Chrome
  /// draws them: from a 24th of the size of a small font to a 32nd of the size of a large one.
  private static func emboldening(ofSize size: CGFloat) -> CGFloat {
    let (small, large) = (CGFloat(9), CGFloat(36))
    let progress = (min(max(size, small), large) - small) / (large - small)
    // Rounded, so that the outlines of a size are kept for every scale.
    return ((1 / 24 + progress * (1 / 32 - 1 / 24)) * 100_000).rounded() / 100_000
  }
}

/// How the glyphs of a font without an oblique or a bold face are changed to look like the face. Their advances and the
/// metrics of the font stay the same.
struct GlyphSynthesis {
  /// How far a glyph moves along its line for each unit across it.
  let slant: CGFloat
  /// How much thicker the strokes of a glyph are, half of it on each side, as a part of the size of the font.
  let emboldening: CGFloat

  /// The outline of a glyph, or `nil` if it has none. A glyph made bold is one outline without lines inside it, so that
  /// it can be stroked too.
  func outline(of glyph: CGGlyph, in font: CTFont, uprightCenter: CGFloat?) -> CGPath? {
    var transform = transform(uprightCenter: uprightCenter)
    guard emboldening > 0 else {
      return CTFontCreatePathForGlyph(font, glyph, nil)?.copy(using: &transform)
    }
    // The outlines are kept in one size, so that they aren't made again in each frame of an animation that scales text.
    let size = BoldOutlines.size
    guard let letter = CTFontCreatePathForGlyph(FontServer.ask { CTFontCreateCopyWithAttributes(font, size, nil, nil) }, glyph, nil) else {
      return nil
    }
    let scale = CTFontGetSize(font) / size
    transform = CGAffineTransform(scaleX: scale, y: scale).concatenating(transform)
    return BoldOutlines.shared.outline(of: letter, emboldening: emboldening * size).copy(using: &transform)
  }

  /// The transform that slants the outline of a glyph, in the coordinates of the font.
  ///
  /// - Parameter center: How far from its origin the center of a glyph is that stands upright in vertical text, or
  ///   `nil` for a glyph that's in the line. The line goes down past a glyph that stands upright, so its right side,
  ///   which is over the line, moves down, about its center, as CSS Fonts 4 says.
  func transform(uprightCenter center: CGFloat?) -> CGAffineTransform {
    if let center {
      CGAffineTransform(a: 1, b: -slant, c: 0, d: 1, tx: 0, ty: slant * center)
    } else {
      CGAffineTransform(a: 1, b: 0, c: slant, d: 1, tx: 0, ty: 0)
    }
  }
}

/// The outlines of the glyphs made bold, which are kept since making one takes about a thousand times as long as
/// reading a glyph from its font, and text is drawn again and again.
final class BoldOutlines: Sendable {
  /// A glyph by its outline, as fonts of different documents can have the same name.
  private struct Key: Hashable {
    let letter: RenderPath
    let emboldening: CGFloat

    static func == (a: Key, b: Key) -> Bool {
      a.emboldening == b.emboldening && a.letter.cgPath == b.letter.cgPath
    }

    func hash(into hasher: inout Hasher) {
      let bounds = letter.cgPath.boundingBoxOfPath
      hasher.combine(bounds.minX)
      hasher.combine(bounds.minY)
      hasher.combine(bounds.width)
      hasher.combine(bounds.height)
      hasher.combine(emboldening)
    }
  }

  static let shared = BoldOutlines()
  /// The size of the fonts of the glyphs.
  static let size: CGFloat = 100
  /// How far the straight lines of an outline are from the curves of its glyph at most, a 5000th of the size, which is
  /// less than a pixel in letters that fill a screen.
  private static let flatness: CGFloat = 0.02
  /// The number of outlines after which all of them are made again.
  static let capacity = 1024

  private let outlines = Mutex([Key: RenderPath]())

  var count: Int { outlines.withLock { $0.count } }

  func outline(of letter: CGPath, emboldening: CGFloat) -> CGPath {
    let key = Key(letter: RenderPath(letter), emboldening: emboldening)
    if let outline = outlines.withLock({ $0[key] }) { return outline.cgPath }
    // Made without the lock, so that renderings on other threads don't wait for it.
    let edge = letter.copy(strokingWithWidth: emboldening, lineCap: .butt, lineJoin: .miter, miterLimit: 4)
    // The union of curves that nearly touch, as those of a letter and its edge do, leaves small gaps in the stroke of the
    // outline. The union of straight lines doesn't.
    let outline = RenderPath(
      letter.flattened(threshold: Self.flatness).union(edge.flattened(threshold: Self.flatness), using: .winding))
    outlines.withLock { outlines in
      if outlines.count >= Self.capacity { outlines.removeAll(keepingCapacity: true) }
      outlines[key] = outline
    }
    return outline.cgPath
  }
}
