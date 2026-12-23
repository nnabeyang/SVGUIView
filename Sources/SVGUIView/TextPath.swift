import CoreGraphics
import Foundation
import SVGCore

/// The shape that a text is on, and where on it, which
/// ``SVGDocument/Element/textPath`` reads and writes.
///
/// It's what the `textPath` element in a `text` element has: the shape is its
/// `href`, and the other values are its attributes of the same names.
///
/// ```swift
/// text.textPath = SVGTextPath(shape: circle, startOffset: 0.25)
/// // <text><textPath href="#badge" startOffset="25%">Around the badge</textPath></text>
/// ```
public struct SVGTextPath: Hashable, Sendable {
  /// The side of a shape that text on it stands on, as the shape goes.
  public enum Side: Hashable, Sendable {
    /// The left side, such as over a line that goes to the right, or outside
    /// a `circle` element, which goes clockwise. The text goes the way that
    /// the shape goes.
    case left
    /// The right side, such as inside a `circle` element. The text goes the
    /// other way, from the end of the shape to its start. Safari ignores it:
    /// it draws the text on the left side, and measures where the text starts
    /// from the start of the shape.
    case right
  }

  /// The `path` element or the basic shape that the text follows.
  public var shape: SVGDocument.Element
  /// Where on the shape the text starts, from 0 at the start of the shape to
  /// 1 at its end, or on the right side from 0 at its end to 1 at its start.
  ///
  /// It's the point that `text-anchor` puts the start, the middle or the end
  /// of the text at. It's a part of the length of the shape, so a text in the
  /// middle stays there when the shape changes, and neither the `transform`
  /// nor the `pathLength` of the shape matters. It's written as a percentage.
  public var startOffset: CGFloat
  /// The side of the shape that the text stands on.
  public var side: Side

  /// A place on a shape for a text.
  public init(shape: SVGDocument.Element, startOffset: CGFloat = 0, side: Side = .left) {
    self.shape = shape
    self.startOffset = startOffset
    self.side = side
  }
}

/// The place on the shape of a text that's closest to a point, which
/// ``SVGDocument/Element/textPathPosition(closestTo:sideTolerance:)`` finds.
public struct SVGTextPathPosition: Hashable, Sendable {
  /// Where on the shape the place is, as the
  /// ``SVGTextPath/startOffset`` of a text on ``side``.
  public let startOffset: CGFloat
  /// The side of the shape for the text.
  public let side: SVGTextPath.Side
  /// How far the point is from the shape, in the user space of the text.
  public let distance: CGFloat
}

@MainActor
extension SVGDocument.Element {
  /// The names of the elements that text can follow.
  private static let shapeNames: Set<String> = [
    "path", "rect", "circle", "ellipse", "line", "polyline", "polygon",
  ]

  /// The shape that a `text` element is on, and where on it, or `nil` if the
  /// text isn't on a shape. Setting it puts the text on a shape, moves it
  /// along the shape or to its other side, and setting `nil` takes it off.
  ///
  /// ```swift
  /// // Puts a text on a circle, with its middle over the center.
  /// text.setAttribute("text-anchor", to: "middle")
  /// text.textPath = SVGTextPath(shape: circle, startOffset: 0.75)
  /// // Moves it along the circle.
  /// text.textPath?.startOffset = 0.5
  /// // Makes it a straight text again.
  /// text.textPath = nil
  /// ```
  ///
  /// The text is one whose ``styledText`` isn't `nil`, and its runs keep their
  /// attributes.
  ///
  /// - **Putting it on a shape** writes its characters into a `textPath`
  ///   element. A shape without an `id` gets one. The text loses its `x`, its
  ///   `y` and its ``inlineSize``, and its line breaks become spaces, since
  ///   text on a path is one line.
  /// - **Taking it off** writes the point of the shape that it started at as
  ///   its `x` and `y`. A view that shows the document finds the point, so a
  ///   text that no view shows gets no `x` and `y`. The attributes of the
  ///   `textPath` element itself, such as a `fill`, are removed with it.
  ///
  /// Taking a text off doesn't bring back the lines, the width and the place
  /// that it had, so an app that undoes putting it on keeps ``styledText``,
  /// ``inlineSize``, `x` and `y` from before.
  ///
  /// The shape is a `path` element or a basic shape in the tree of the same
  /// document, and setting another element does nothing. Neither does a shape
  /// whose `id` an element before it has. The text follows the shape with the
  /// shape's own `transform`, and without the transforms of the ancestors of
  /// the shape, as SVG defines, so put both in the same parent. A text isn't
  /// drawn after its shape is removed, so take it off first.
  ///
  /// Only the attributes of the values that change are written. A
  /// `startOffset` that the document has as a length is read as a part of
  /// the length of the shape, which the view that shows the document
  /// measures, and is 0 without a view unless the shape has a `pathLength`.
  /// It's `nil` for a `textPath` element with path data of its own in a
  /// `path` attribute, for one whose `href` finds no shape, and for a text
  /// that has more than one `textPath` element in it.
  public var textPath: SVGTextPath? {
    get {
      guard localName == "text", let textPath = StyledTextContent.textPath(of: self),
        textPath.attribute("path") == nil,
        let id = Self.fragment(textPath.attribute("href") ?? textPath.attribute("xlink:href")),
        let shape = document.element(id: id), Self.shapeNames.contains(shape.localName)
      else { return nil }
      let side = textPath.attribute("side")?.trimmingCharacters(in: .whitespaces)
      return SVGTextPath(
        shape: shape, startOffset: textPath.startOffset(on: shape), side: side == "right" ? .right : .left)
    }
    nonmutating set {
      guard localName == "text", let styled = styledText else { return }
      if let newValue {
        guard follow(newValue, with: styled) else { return }
      } else {
        guard let textPath = StyledTextContent.textPath(of: self) else { return }
        let start = document.host?.textPath(of: textPath.id).flatMap { measure, startOffset in
          measure.point(atDistance: startOffset)?.point
        }
        textContent = ""
        if let start {
          setAttribute("x", to: Self.number(start.x, places: 3))
          setAttribute("y", to: Self.number(start.y, places: 3))
        }
        StyledTextContent.write(styled, into: self)
      }
      (document.host as? SVGUIView)?.textDidChange(of: self)
    }
  }

  /// The point at a part of the way along the shape that the text is on,
  /// where a ``SVGTextPath/startOffset`` puts the text, and the direction that
  /// the text goes in there, or `nil` if the text isn't on a shape or no view
  /// shows it.
  ///
  /// An app draws a handle there to move the text along its shape:
  ///
  /// ```swift
  /// if let path = text.textPath,
  ///   let point = text.textPathPoint(at: path.startOffset),
  ///   let transform = await text.transformToView() {
  ///   handle.position = point.location.applying(transform)
  /// }
  /// ```
  ///
  /// The point is in the user space of the text, which
  /// ``transformToView()`` takes to the view, with the `transform` of the
  /// shape. It's measured on the side of the shape that the text is on, so
  /// on the right side it goes from the end of the shape to its start. The
  /// curves are measured as ``point(atLength:)`` measures them.
  ///
  /// - Parameter offset: The part of the length of the shape, from 0 to 1. A
  ///   part less than 0 is the start, and one greater than 1 is the end.
  public func textPathPoint(at offset: CGFloat) -> SVGDocument.PathPoint? {
    guard let measure = textPathMeasure, let found = measure.point(atDistance: Double(offset) * measure.length) else {
      return nil
    }
    return SVGDocument.PathPoint(location: found.point, angle: CGFloat(found.angle * .pi / 180))
  }

  /// The place on the shape that the text is on that's closest to a point,
  /// such as where a finger drags the text to, or `nil` if the text isn't on
  /// a shape with a length or no view shows it.
  ///
  /// The side is the one that the point is on, so a text follows a finger to
  /// the other side of its shape:
  ///
  /// ```swift
  /// if let transform = await text.transformToView(), var path = text.textPath,
  ///   let position = text.textPathPosition(
  ///     closestTo: finger.applying(transform.inverted()), sideTolerance: 20) {
  ///   path.startOffset = position.startOffset
  ///   path.side = position.side
  ///   text.textPath = path
  /// }
  /// ```
  ///
  /// - Parameters:
  ///   - point: The point, in the user space of the text, which the inverse
  ///     of ``transformToView()`` takes a point of the view to.
  ///   - sideTolerance: How far from the shape a point is before it changes
  ///     the side. A handle is on the shape, so a finger that drags it along
  ///     the shape crosses the shape again and again, and the text stays on
  ///     its side while the finger is as close as this.
  public func textPathPosition(closestTo point: CGPoint, sideTolerance: CGFloat = 0) -> SVGTextPathPosition? {
    guard let side = textPath?.side, let measure = textPathMeasure, measure.length > 0,
      let found = measure.closest(to: point)
    else { return nil }
    let progress = CGFloat(found.distance / measure.length)
    // The path is measured in the direction that the text goes, where the text is on its left.
    guard found.isOnLeft == false, found.gap > Double(sideTolerance) else {
      return SVGTextPathPosition(startOffset: progress, side: side, distance: CGFloat(found.gap))
    }
    return SVGTextPathPosition(
      startOffset: 1 - progress, side: side == .left ? .right : .left, distance: CGFloat(found.gap))
  }
}

@MainActor
extension SVGDocument.Element {
  /// The path of the text in the direction that the text goes, or `nil` if it isn't on one or no view shows it.
  private var textPathMeasure: PathMeasure? {
    guard textPath != nil, let textPath = StyledTextContent.textPath(of: self) else { return nil }
    return document.host?.textPath(of: textPath.id)?.measure
  }

  /// Writes the `textPath` of the text for a shape, and returns whether the text can be on the shape.
  private func follow(_ path: SVGTextPath, with styled: SVGStyledText) -> Bool {
    let shape = path.shape
    guard shape.document === document, shape.isConnected, Self.shapeNames.contains(shape.localName) else {
      return false
    }
    let id: String
    if let existing = shape.attribute("id"), !existing.isEmpty {
      // The reference would find the other element.
      guard document.element(id: existing) == shape else { return false }
      id = existing
    } else {
      id = (1...).lazy.map { "path\($0)" }.first { document.element(id: $0) == nil } ?? "path"
      shape.setAttribute("id", to: id)
    }
    // It's `nil` also for a `textPath` that isn't on a shape, whose attributes don't tell what the text had.
    let current = textPath
    let element: SVGDocument.Element
    if let existing = StyledTextContent.textPath(of: self) {
      element = existing
    } else {
      element = document.createElement("textPath")
      style.removeProperty("inline-size")
      for name in ["inline-size", "x", "y"] { removeAttribute(name) }
      textContent = ""
      try? append(element)
    }
    if current?.shape != shape {
      for name in ["path", "xlink:href"] { element.removeAttribute(name) }
      element.setAttribute("href", to: "#" + id.replacing("%", with: "%25"))
    }
    let startOffset = path.startOffset.isFinite ? path.startOffset : 0
    let written = element.attribute("startOffset")
    // A length is another part of another shape.
    let isLength = written.map { Self.percentage($0) == nil } ?? false
    if startOffset != current?.startOffset ?? 0 || (written != nil && current == nil)
      || (isLength && current?.shape != shape)
    {
      element.setAttribute("startOffset", to: Self.number(startOffset * 100, places: 4) + "%")
    }
    if path.side != current?.side {
      if path.side == .right {
        element.setAttribute("side", to: "right")
      } else {
        element.removeAttribute("side")
      }
    }
    StyledTextContent.write(styled, into: self)
    return true
  }

  /// The `startOffset` of a `textPath` element as a part of the length of its shape.
  private func startOffset(on shape: SVGDocument.Element) -> CGFloat {
    guard let text = attribute("startOffset")?.trimmingCharacters(in: .whitespaces) else { return 0 }
    if let percentage = Self.percentage(text) { return percentage / 100 }
    if let (measure, startOffset) = document.host?.textPath(of: id) {
      return measure.length > 0 && startOffset.isFinite ? CGFloat(startOffset / measure.length) : 0
    }
    guard let length = Double(text), let pathLength = shape.attribute("pathLength").flatMap(Double.init),
      pathLength > 0, length.isFinite, pathLength.isFinite
    else { return 0 }
    return CGFloat(length / pathLength)
  }

  /// The number of a percentage, or `nil` if the text isn't one.
  private static func percentage(_ text: String) -> CGFloat? {
    let text = text.trimmingCharacters(in: .whitespaces)
    guard text.hasSuffix("%"), let value = Double(text.dropLast()), value.isFinite else { return nil }
    return CGFloat(value)
  }

  /// The ID that a reference in the document refers to.
  private static func fragment(_ href: String?) -> String? {
    guard let text = href?.trimmingCharacters(in: .whitespaces), text.hasPrefix("#"), text.count > 1 else { return nil }
    let fragment = String(text.dropFirst())
    return fragment.removingPercentEncoding ?? fragment
  }

  /// A number with as many decimals as it needs, up to some places.
  private static func number(_ value: CGFloat, places: Int) -> String {
    let scale = pow(10, Double(places))
    let rounded = (Double(value) * scale).rounded() / scale
    return rounded == rounded.rounded() && abs(rounded) < 1e15 ? String(Int(rounded)) : String(rounded)
  }
}
