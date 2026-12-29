import CoreGraphics
import Foundation

/// A `<tspan>`: a span of the text of a `<text>` with styles and positions of its own, which `SVGTextElement` lays
/// out. It's rendered only in text. An `<a>` in text is a span too, and so is a `<textPath>`, whose characters are
/// laid out along a path.
final class SVGTSpanElement: SVGDrawableElement {
  static var type: SVGElementName {
    .tspan
  }

  /// `tspan`, `textPath`, or `a` for an `<a>` in text.
  var type: SVGElementName {
    base.name
  }

  let base: SVGBaseElement
  /// The `<tspan>` and `<a>` children.
  let children: [any SVGElement]
  /// The positions that the span gives its characters. A `<textPath>` gives none.
  let positions: CharacterPositions
  /// Whether the span is the part of the `::first-letter` pseudo-element of the text in one of its elements, which has
  /// the identity of that element.
  let isFirstLetter: Bool

  /// Makes the part of the `::first-letter` pseudo-element of text that's in an element: a span around its characters
  /// with the values of the pseudo-element, which inherit from the element.
  ///
  /// - Parameters:
  ///   - cascade: The cascaded values of the pseudo-element.
  ///   - root: The computed values of the root element.
  init(firstLetterIn element: SVGBaseElement, cascade: FirstLetterCascade, root: ComputedStyle) {
    var style = ComputedStyle(cascaded: cascade.cascaded, parent: element.style, root: root)
    style.language = element.style.language
    base = SVGBaseElement(
      elementID: element.elementID, name: .tspan, texts: [""], attributes: [:], cascaded: cascade.cascaded, style: style,
      passesConditions: true)
    children = []
    positions = CharacterPositions(attributes: [:])
    isFirstLetter = true
  }

  init(base: SVGBaseElement, contents children: [any SVGElement]) {
    self.base = base
    self.children = children
    positions = CharacterPositions(attributes: base.name == .textPath ? [:] : base.attributes)
    isFirstLetter = false
  }

  /// The ID of the `<path>` or the basic shape that a `<textPath>` lays its characters out along, or `nil` if it
  /// references none.
  var pathID: String? {
    fragmentID(of: base.attributes.href)
  }

  /// The path data of the `path` attribute of a `<textPath>` up to its first error, which it lays its characters out
  /// along instead of the path that it references if the data has a segment.
  var pathData: PathData? {
    base.attributes["path"].map(PathData.init)
  }

  /// The path of the `path` attribute of a `<textPath>`, or `nil` if the attribute has no segment, so that the element
  /// follows the shape that it references.
  var ownPath: PathMeasure? {
    guard let measure = pathData.map({ PathMeasure($0) }), measure.vertexDistances.count > 1 else { return nil }
    return measure
  }

  /// Whether a `<textPath>` places its characters on the right side of its path, which reverses the path.
  var isOnRightSide: Bool {
    base.attributes["side"]?.trimmingCharacters(in: .whitespaces) == "right"
  }

  /// Whether a `<textPath>` bends its glyphs along its path, instead of only placing them on it.
  var stretchesGlyphs: Bool {
    base.attributes["method"]?.trimmingCharacters(in: .whitespaces) == "stretch"
  }

  /// How far along its path a `<textPath>` starts its characters, where a percentage is of the length of the path.
  var startOffset: SVGLength {
    SVGLength(attribute: base.attributes["startOffset"]) ?? .number(0)
  }

  /// The distance along a path that a `<textPath>` starts its characters at. It isn't finite where a `pathLength` of 0
  /// puts them off the path.
  func startOffset(on measure: PathMeasure, context: any GeometryContext) -> CGFloat {
    if case .percent(let percent) = startOffset {
      let offset = percent / 100 * measure.length
      return offset.isFinite ? offset : 0
    }
    // A sum of a percentage and a length, which an animation makes, has the percentage of the path too.
    let offset = startOffset.value(total: measure.length, context: context)
    guard offset.isFinite else { return 0 }
    guard let authorLength = measure.authorLength else { return offset }
    // A length is relative to the `pathLength` of the shape, and a `pathLength` of 0 scales it infinitely, which puts
    // the text off the path unless it's 0.
    let length = startOffset.value(total: 0, context: context)
    let percentage = offset - length
    return percentage
      + (authorLength > 0
        ? length * measure.length / authorLength : length == 0 ? 0 : length > 0 ? .infinity : -.infinity)
  }

  init(base _: SVGBaseElement, text _: String, attributes _: [String: String]) {
    fatalError()
  }
}
