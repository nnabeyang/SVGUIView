import CoreGraphics
import Foundation

/// A basic shape that text follows, as the `<path>` element of the same shape that is written instead of it.
package struct TextShape: Equatable, Sendable {
  /// The path data of the shape in its user space, as the text of a `d` attribute.
  package let pathData: String
  /// The `<textPath>` elements that follow the shape.
  package fileprivate(set) var textPaths: Set<ElementID>
}

extension SVGElementName {
  /// The attributes that give a basic shape its geometry, or `nil` for the name of another element.
  var shapeAttributes: Set<String>? {
    switch self {
    case .circle: ["cx", "cy", "r"]
    case .ellipse: ["cx", "cy", "rx", "ry"]
    case .rect: ["x", "y", "width", "height", "rx", "ry"]
    case .line: ["x1", "y1", "x2", "y2"]
    case .polyline, .polygon: ["points"]
    default: nil
    }
  }
}

extension RenderTreeBuilder {
  /// The basic shapes that `<textPath>` elements of the document follow, with the path data that SVG 2 specifies for
  /// them, by the identifiers of the shapes.
  ///
  /// The path data has the values of the document without its animations if the builder has a document without them.
  /// A shape whose geometry an animation changes is left out, since a `<path>` element of it wouldn't move, and so is
  /// a shape without a path, such as a circle whose radius is zero.
  package func textShapes() -> [ElementID: TextShape] {
    var shapes = [ElementID: TextShape]()
    for case let textPath as SVGTSpanElement in base.contents.values where textPath.type == .textPath {
      guard let shape = base.shape(followedBy: textPath), let attributes = shape.type.shapeAttributes else { continue }
      let id = shape.base.elementID
      if shapes[id] == nil {
        guard !base.animatesShape(shape, attributes: attributes), let data = pathData(of: id) else { continue }
        shapes[id] = TextShape(pathData: data, textPaths: [])
      }
      shapes[id]?.textPaths.insert(textPath.base.elementID)
    }
    return shapes
  }

  /// The path data of a shape in its user space as the text of an attribute, or `nil` if the shape has no path.
  private func pathData(of id: ElementID) -> String? {
    guard let (element, context) = resolved(id), let shape = element as? any ShapeGeometry,
      let data = shape.markerPath(in: context), data.commands.count > 1,
      data.commands.allSatisfy({ $0.values.allSatisfy(\.isFinite) })
    else { return nil }
    return data.commands.map { command in
      command.type.name + command.values.map { Self.text(of: Double($0)) }.joined(separator: " ")
    }.joined()
  }

  /// A number without the fraction of a whole number.
  private static func text(of value: Double) -> String {
    Int(exactly: value).map(String.init) ?? "\(value)"
  }
}

extension SVGBaseContext {
  /// The `<path>` element or the basic shape that a `<textPath>` element references and follows, or `nil` if it
  /// references none or follows the path data of its own `path` attribute.
  func shape(followedBy textPath: SVGTSpanElement) -> (any ShapeGeometry)? {
    guard textPath.ownPath == nil else { return nil }
    return textPath.pathID.flatMap { self[$0] as? any ShapeGeometry }
  }

  /// Whether an animation changes the geometry of a shape, or would change it if the shape were a `<path>` element.
  fileprivate func animatesShape(_ shape: any ShapeGeometry, attributes: Set<String>) -> Bool {
    let attributes = attributes.union(["d"])
    let isTarget = animations.smil.contains { animation in
      animation.target == shape.base.elementID && animation.attributeName.map(attributes.contains) ?? false
    }
    if isTarget { return true }
    let properties = Set(attributes.compactMap(PropertyID.init(rawValue:)))
    return shape.style.animationName.contains { name in
      guard case .keyframes(let name) = name, let rule = animations.keyframes[name] else { return false }
      // A custom property can be in the geometry.
      return rule.keyframes.contains {
        $0.setsCustomProperties || !properties.isDisjoint(with: $0.declarations.properties)
      }
    }
  }
}
