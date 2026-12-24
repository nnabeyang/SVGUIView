import CoreGraphics
import Foundation

/// A value of `color-interpolation` or `color-interpolation-filters`. With `auto`, the user agent chooses the color
/// space, and SVGUIView chooses sRGB, as Chrome and Safari do.
package enum SVGColorInterpolation: String, CaseIterable, Sendable {
  case auto
  case sRGB
  case linearRGB

  /// The value that's used, which is sRGB for `auto`, so that the render tree has only sRGB and linearRGB.
  package var used: SVGColorInterpolation {
    self == .auto ? .sRGB : self
  }

  /// The color space that colors are interpolated in.
  package var colorSpace: CGColorSpace {
    switch self {
    case .auto, .sRGB:
      CGColorSpace(name: CGColorSpace.sRGB)!
    case .linearRGB:
      CGColorSpace(name: CGColorSpace.linearSRGB)!
    }
  }
}

final class SVGMaskElement: SVGDrawableElement {
  let base: SVGBaseElement
  let colorInterpolation: SVGColorInterpolation?
  let x: SVGLength?
  let y: SVGLength?
  let width: SVGLength?
  let height: SVGLength?

  static var type: SVGElementName {
    .mask
  }

  var type: SVGElementName {
    .mask
  }

  let children: [any SVGElement]
  let maskContentUnits: SVGUnitType?
  /// The units of `x`, `y`, `width` and `height`, which are `objectBoundingBox` by default.
  let maskUnits: SVGUnitType?
  let maskType: MaskType

  init(base _: SVGBaseElement, text _: String, attributes _: [String: String]) {
    fatalError()
  }

  init(base: SVGBaseElement, contents children: [any SVGElement]) {
    self.base = base
    self.children = children
    let attributes = base.attributes
    colorInterpolation = base.style.colorInterpolation
    x = SVGLength(attribute: attributes["x"])
    y = SVGLength(attribute: attributes["y"])
    width = SVGLength(attribute: attributes["width"], isNonNegative: true)
    height = SVGLength(attribute: attributes["height"], isNonNegative: true)
    maskContentUnits = SVGUnitType(rawValue: attributes["maskContentUnits", default: ""])
    maskUnits = SVGUnitType(rawValue: attributes["maskUnits", default: ""])
    maskType = base.style.maskType
  }

  func mask(context: inout SVGBaseContext) {
    if let id = id, context.masks[id] == nil {
      context.setMask(id: id, value: self)
    }
  }
}
