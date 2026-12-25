import CoreGraphics
import CoreText
import Foundation

/// The faces that the text of an element asks for, which are synthesized from the glyphs of the fonts that don't
/// have them, as CSS Fonts 4 says.
///
/// The fonts of a line aren't only the font of its element: Core Text finds other fonts for the characters that the
/// font has no glyphs for, such as Hiragino Sans for Japanese in Helvetica, which has no oblique face while Helvetica
/// has one. So each font of the line is looked at on its own.
struct FontSynthesis {
  /// The angle in degrees that glyphs are slanted at, clockwise, or 0 for upright glyphs.
  let angle: Double
  /// The name and the face of the font of an `@font-face` rule, whose descriptors say what the font has instead of
  /// the font itself, or `nil` if the text is in a font of the system.
  private let documentFont: (name: String, face: DocumentFonts.Face)?

  /// The angle of `oblique` without an angle, which `italic` is synthesized at too.
  static let defaultAngle = 14.0

  /// What to synthesize for the style of an element, or `nil` if nothing is, whatever the fonts are.
  ///
  /// - Parameters:
  ///   - font: The font of the element.
  ///   - face: The face of the `@font-face` rule that the font is of, or `nil` for a font of the system.
  init?(style: FontStyle, font: CTFont, face: DocumentFonts.Face?) {
    let angle =
      switch style {
      case .normal: 0.0
      case .italic, .oblique(nil): Self.defaultAngle
      // An angle of 90 degrees would make the glyphs infinitely long.
      case .oblique(let angle?): min(max(angle, -89), 89)
      }
    guard angle != 0 else { return nil }
    self.angle = angle
    documentFont = face.map { (CTFontCopyPostScriptName(font) as String, $0) }
  }

  /// What to do to the glyphs of a font of the line, or `nil` if the font has the face.
  func glyphs(of font: CTFont) -> GlyphSynthesis? {
    let traits = CTFontGetSymbolicTraits(font)
    let isSlanted: Bool
    if let documentFont, CTFontCopyPostScriptName(font) as String == documentFont.name {
      isSlanted = documentFont.face.isSlanted
    } else {
      isSlanted = traits.contains(.traitItalic)
    }
    let slant = isSlanted ? 0 : tan(angle * .pi / 180)
    return slant == 0 ? nil : GlyphSynthesis(slant: slant)
  }
}

/// How the glyphs of a font without an oblique face are changed to look like the face. Their advances and the
/// metrics of the font stay the same.
struct GlyphSynthesis {
  /// How far a glyph moves along its line for each unit across it.
  let slant: CGFloat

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
