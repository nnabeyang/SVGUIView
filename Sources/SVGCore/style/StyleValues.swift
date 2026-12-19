import CoreGraphics
import Foundation

/// The value of `fill` or `stroke`.
indirect enum Paint: Sendable, Equatable {
  case none
  case color(SVGColor)
  /// The value of `color`, which stays a keyword in computed values and is resolved where it's used.
  case currentColor
  /// A color that `currentcolor` is part of, such as a `color-mix()` of it, which is resolved where it's used too.
  case expression(ColorExpression)
  /// A paint server, such as a gradient or a pattern, by its ID, and the paint used instead where the server can't
  /// paint: `none`, a color or `currentColor`.
  case url(String, fallback: Paint?)
  /// The paint of the fill of the context element: the element that references the marker that the element is in,
  /// or the `<use>` element that shows it. It stays a keyword in computed values and is resolved where it's used.
  case contextFill
  /// The paint of the stroke of the context element.
  case contextStroke

  /// Whether the paint is a paint server, whose coordinates the element that it paints sets.
  var isServer: Bool {
    if case .url = self { true } else { false }
  }

  init?(_ text: String) {
    var data = text
    let paint = data.withUTF8 {
      let bytes = BufferView(unsafeBufferPointer: $0)!
      var scanner = SVGAttributeScanner(bytes: bytes)
      return scanner.scanPaint()
    }
    // A name that isn't a color, or a function that isn't supported, such as `lab()`, is invalid.
    switch paint {
    case .color(let color), .url(_, .color(let color)?):
      if color.toCGColor(opacity: 1) == nil { return nil }
    default:
      break
    }
    guard let paint else { return nil }
    self = paint
  }
}

/// The value of `color`, `stop-color` or `flood-color`.
enum ColorValue: Sendable, Equatable {
  case color(SVGColor)
  case currentColor
  /// A color that `currentcolor` is part of, such as a `color-mix()` of it, which is resolved where it's used too.
  case expression(ColorExpression)

  init?(_ text: String) {
    // A name that isn't a color, or a function that isn't supported, is invalid.
    switch SVGAttributeScanner.parseColorExpression(description: text) {
    case .color(let color)?:
      guard color.toCGColor(opacity: 1) != nil else { return nil }
      self = .color(color)
    case .currentColor?:
      self = .currentColor
    case let expression?:
      self = .expression(expression)
    case nil:
      return nil
    }
  }
}

/// The computed value of `color`: the color, with the missing components and the hue of its function where the
/// channels of the color don't keep them, which CSS Color 4 keeps in computed values and `currentcolor` takes.
struct ElementColor: Sendable, Equatable {
  var color: SVGColor
  /// The missing components and the hue that the channels of the color don't keep, as its function has them, or
  /// `nil` for a color without them.
  var missing: MissingColor?

  init(color: SVGColor, missing: MissingColor? = nil) {
    self.color = color
    self.missing = missing
  }

  /// The colors between two colors in the space that CSS Color 4 chooses for them, where a missing component of a
  /// color takes the value of the other.
  ///
  /// - Parameter inSRGB: Whether the colors are interpolated in sRGB, as SMIL animations interpolate them.
  func interpolatedPair(to other: ElementColor, inSRGB: Bool = false) -> InterpolatedPair<SVGColor> {
    func filled(_ value: ElementColor, other: SVGColor) -> SVGColor {
      if let missing = value.missing { return missing.filled(from: other, inSRGB: inSRGB) }
      return inSRGB ? value.color.interpolatingInSRGB : value.color
    }
    return InterpolatedPair(from: filled(self, other: other.color), to: filled(other, other: color))
  }
}

extension ElementColor: Animatable {
  func interpolated(to other: ElementColor, progress: Double) -> ElementColor? {
    let pair = interpolatedPair(to: other)
    return pair.from.interpolated(to: pair.to, progress: progress).map { ElementColor(color: $0) }
  }

  func adding(_ other: ElementColor) -> ElementColor? {
    color.adding(other.color).map { ElementColor(color: $0) }
  }

  func pacedDistance(to other: ElementColor) -> Double? {
    color.pacedDistance(to: other.color)
  }
}

/// The value of `fill-rule` or `clip-rule`.
enum FillRule: String, CaseIterable, Sendable {
  case nonzero
  case evenodd
}

/// How an element blends with what's behind it in its isolation group.
enum MixBlendMode: String, CaseIterable, Sendable {
  case normal, multiply, screen, overlay, darken, lighten
  case colorDodge = "color-dodge"
  case colorBurn = "color-burn"
  case hardLight = "hard-light"
  case softLight = "soft-light"
  case difference, exclusion, hue, saturation, color, luminosity

  /// The blend mode of Core Graphics, whose formulas are the ones of the specification.
  var cgBlendMode: CGBlendMode {
    switch self {
    case .normal: .normal
    case .multiply: .multiply
    case .screen: .screen
    case .overlay: .overlay
    case .darken: .darken
    case .lighten: .lighten
    case .colorDodge: .colorDodge
    case .colorBurn: .colorBurn
    case .hardLight: .hardLight
    case .softLight: .softLight
    case .difference: .difference
    case .exclusion: .exclusion
    case .hue: .hue
    case .saturation: .saturation
    case .color: .color
    case .luminosity: .luminosity
    }
  }
}

/// Whether an element makes an isolation group, which what it contains blends in.
enum Isolation: String, CaseIterable, Sendable {
  case auto, isolate
}

/// How an element is drawn apart from its transforms: `non-scaling-stroke` strokes it in the coordinates of the view,
/// as wide as `stroke-width` there whatever its transforms are. The other values of SVG 2, which no browser supports,
/// aren't read.
package enum VectorEffect: String, CaseIterable, Sendable {
  case none
  case nonScalingStroke = "non-scaling-stroke"
}

/// The width of the area that the lines of a text wrap in, or `auto` for a text whose lines don't wrap.
enum InlineSize: Equatable, Sendable {
  case auto
  case length(SVGLength)
}

/// Whether a mask masks with the luminance or the alpha of its content.
package enum MaskType: String, CaseIterable, Sendable {
  case luminance, alpha
}

/// What a shape is rendered for, which trades the precision of its edges for speed or crispness.
enum ShapeRendering: String, CaseIterable, Sendable {
  case auto
  case optimizeSpeed
  case crispEdges
  case geometricPrecision

  /// Whether the edges of a shape rendered for it are antialiased.
  var antialiases: Bool {
    switch self {
    case .auto, .geometricPrecision: true
    case .optimizeSpeed, .crispEdges: false
    }
  }
}

/// Where an element is the target of pointer events, as SVG 2 defines `pointer-events` for SVG elements.
package enum PointerEvents: String, CaseIterable, Sendable {
  /// The same as `visiblePainted`.
  case auto
  /// Over the bounding box of the element.
  case boundingBox = "bounding-box"
  case visiblePainted
  case visibleFill
  case visibleStroke
  case visible
  case painted
  case fill
  case stroke
  case all
  case none

  /// Whether the element is a target only where `visibility` is `visible`.
  var needsVisibility: Bool {
    switch self {
    case .auto, .visiblePainted, .visibleFill, .visibleStroke, .visible: true
    case .boundingBox, .painted, .fill, .stroke, .all, .none: false
    }
  }

  /// Whether the element is a target over its fill, where `painted` is whether its fill isn't `none`.
  func targetsFill(painted: Bool) -> Bool {
    switch self {
    case .auto, .visiblePainted, .painted: painted
    case .visibleFill, .visible, .fill, .all: true
    case .boundingBox, .visibleStroke, .stroke, .none: false
    }
  }

  /// Whether the element is a target over its stroke, where `painted` is whether its stroke isn't `none`.
  func targetsStroke(painted: Bool) -> Bool {
    switch self {
    case .auto, .visiblePainted, .painted: painted
    case .visibleStroke, .visible, .stroke, .all: true
    case .boundingBox, .visibleFill, .fill, .none: false
    }
  }
}

/// How a bitmap image is scaled: the values of SVG 1.1 and of CSS Images.
enum ImageRendering: String, CaseIterable, Sendable {
  case auto
  case optimizeQuality
  case optimizeSpeed
  case smooth
  case highQuality = "high-quality"
  case crispEdges = "crisp-edges"
  case pixelated

  /// Whether a bitmap scaled for it is interpolated. CSS Images scales an image for `optimizeSpeed` as for
  /// `pixelated`, without interpolating it, as resvg does.
  var interpolates: Bool {
    switch self {
    case .auto, .optimizeQuality, .smooth, .highQuality: true
    case .optimizeSpeed, .crispEdges, .pixelated: false
    }
  }
}

/// Whether a bitmap image is drawn in the orientation that its metadata, such as the EXIF orientation of a photo,
/// gives: the values of `image-orientation` in CSS Images 3.
enum ImageOrientation: String, CaseIterable, Sendable {
  case fromImage = "from-image"
  case none
}

/// The order in which a shape or text paints its fill, its stroke and its markers.
struct PaintOrder: Equatable, Sendable {
  enum Layer: Sendable {
    case fill, stroke, markers
  }

  /// The fill, the stroke and the markers in the order that they're painted.
  let layers: [Layer]

  static let normal = PaintOrder(first: [])

  /// The order that paints the given layers first, and the others after them in their normal order.
  init(first: [Layer]) {
    layers = first + [Layer.fill, .stroke, .markers].filter { !first.contains($0) }
  }

  /// Whether the stroke is painted before the fill.
  var strokesFirst: Bool {
    (layers.firstIndex(of: .stroke) ?? 0) < (layers.firstIndex(of: .fill) ?? 0)
  }
}
