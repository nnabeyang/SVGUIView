import CoreGraphics
import Foundation

// The shapes of the styles of the lines of `text-decoration`. CSS Text Decoration leaves their sizes to the user agent,
// so they're in proportion to the thickness, close to the ones of Chrome: dots as wide as the thickness, two of them
// in the length of the thickness, dashes twice as long as the thickness with a gap as long as it, and a wave that goes
// up and down by 0.9 of the thickness in 4.4 of it.

extension TextDecorationStyle {
  /// How far a wave goes up and down from its middle, and how long it is, for a thickness of 1.
  private static let waveAmplitude: CGFloat = 0.9
  private static let wavelength: CGFloat = 4.4

  /// How thick the band of a line of the style is across the line, for a thickness of the line.
  func bandHeight(thickness: CGFloat) -> CGFloat {
    switch self {
    case .solid, .dotted, .dashed: thickness
    case .double: thickness * 3
    case .wavy: thickness * (1 + 2 * Self.waveAmplitude)
    }
  }

  /// Adds the shape of a line of the style along a piece of the line to a path, through the transform of a glyph.
  ///
  /// - Parameters:
  ///   - minY: Where the band of the line starts across the line, in the coordinates of the line.
  ///   - thickness: How thick the line is.
  ///   - advance: How long the piece of the line is, from the origin of the glyph.
  ///   - start: How far the piece starts from the start of the line, so that the dots, the dashes and the wave go
  ///     on from the pieces before it, such as the ones of the glyphs before a glyph on a path.
  func addShape(
    minY: CGFloat, thickness: CGFloat, advance: CGFloat, start: CGFloat, glyph: PlacedGlyph, to path: CGMutablePath
  ) {
    guard thickness > 0, advance > 0, thickness.isFinite, advance.isFinite else { return }
    switch self {
    case .solid:
      glyph.add(CGRect(x: 0, y: minY, width: advance, height: thickness), to: path)
    case .double:
      glyph.add(CGRect(x: 0, y: minY, width: advance, height: thickness), to: path)
      glyph.add(CGRect(x: 0, y: minY + thickness * 2, width: advance, height: thickness), to: path)
    case .dashed:
      let period = thickness * 3
      // The dashes that the piece has, which can be cut at its ends.
      var index = (start / period).rounded(.down)
      while index * period - start < advance {
        let from = max(index * period - start, 0)
        let to = min(index * period + thickness * 2 - start, advance)
        if to > from {
          glyph.add(CGRect(x: from, y: minY, width: to - from, height: thickness), to: path)
        }
        index += 1
      }
    case .dotted:
      let period = thickness * 2
      let dots = CGMutablePath()
      // The dots whose centers are on the piece, each on one piece only.
      var index = ((start - thickness / 2) / period).rounded(.up)
      while index * period + thickness / 2 - start < advance {
        let x = index * period + thickness / 2 - start
        dots.addEllipse(in: CGRect(x: x - thickness / 2, y: minY, width: thickness, height: thickness))
        index += 1
      }
      glyph.addDecoration(dots, to: path)
    case .wavy:
      let amplitude = thickness * Self.waveAmplitude
      let wavelength = thickness * Self.wavelength
      let middle = minY + thickness / 2 + amplitude
      // The middle of the wave in cubic curves, each an eighth of a wavelength, whose control points follow the slope
      // of the sine.
      let step = wavelength / 8
      let pieces = max(Int((advance / step).rounded(.up)), 1)
      let width = advance / CGFloat(pieces)
      func point(_ x: CGFloat) -> CGPoint {
        CGPoint(x: x, y: middle + amplitude * sin(2 * .pi * (x + start) / wavelength))
      }
      func slope(_ x: CGFloat) -> CGFloat {
        amplitude * 2 * .pi / wavelength * cos(2 * .pi * (x + start) / wavelength)
      }
      let wave = CGMutablePath()
      wave.move(to: point(0))
      for piece in 0..<pieces {
        let x0 = CGFloat(piece) * width
        let x1 = x0 + width
        let p0 = point(x0)
        let p1 = point(x1)
        wave.addCurve(
          to: p1, control1: CGPoint(x: x0 + width / 3, y: p0.y + slope(x0) * width / 3),
          control2: CGPoint(x: x1 - width / 3, y: p1.y - slope(x1) * width / 3))
      }
      glyph.addDecoration(wave.copy(strokingWithWidth: thickness, lineCap: .butt, lineJoin: .round, miterLimit: 10), to: path)
    }
  }
}
