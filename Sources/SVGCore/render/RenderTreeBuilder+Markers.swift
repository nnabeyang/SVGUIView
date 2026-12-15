import CoreGraphics
import Foundation

extension RenderTreeBuilder {
  /// The markers of a shape at the vertices of its path, which are drawn after the shape, in the order of the
  /// vertices.
  ///
  /// A marker is a viewport at its vertex, whose content is the children of the `<marker>` element with the
  /// computed values that they have where the element is, not where the shape is. Each marker is a copy of the
  /// content of its own, which the shape and the place in the instance chain tell apart. The shape is the context
  /// element of the content, whose `context-fill` and `context-stroke` paint with the paints of the shape.
  ///
  /// - Parameters:
  ///   - frame: The bounds of the shape, which its paint servers use.
  ///   - context: The context of the shape in its user space.
  func markerNodes(
    of element: any ShapeGeometry, frame: CGRect, context: ResolveContext, guard references: ReferenceGuard,
    instance: [ElementID]
  ) async -> [RenderNode] {
    let style = element.style
    let ids = (start: style.markerStart.id, mid: style.markerMid.id, end: style.markerEnd.id)
    guard ids.start != nil || ids.mid != nil || ids.end != nil, let data = element.markerPath(in: context) else {
      return []
    }
    let vertices = MarkerVertices.vertices(of: data)
    // The markers in units of the stroke width scale with the width in the user space, which a stroke that doesn't
    // scale has where the transforms to the view make it as wide as its `stroke-width` there.
    var strokeWidth = style.strokeWidth.value(context: context, mode: .other)
    if style.vectorEffect == .nonScalingStroke, let host = context.hostSpace, host.scale > 0 {
      strokeWidth /= host.scale
    }
    var references = references
    if references.markers == nil {
      references = references.beginning(.markers)
    }
    let contextPaint = ContextPaint(of: element, frame: frame, context: context, builder: self)
    var nodes = [RenderNode]()
    for (index, vertex) in vertices.enumerated() {
      let isStart = index == 0
      let isEnd = index == vertices.count - 1
      let placed: [(id: String?, isStart: Bool)] =
        if isStart || isEnd {
          [(isStart ? ids.start : nil, true), (isEnd ? ids.end : nil, false)]
        } else {
          [(ids.mid, false)]
        }
      for (id, isStart) in placed {
        guard !Task.isCancelled else { return nodes }
        guard let id else { continue }
        // A marker that the copy of an element of another document inherits from the `<use>` element that shows
        // it is a marker of the document of the `<use>` element.
        var owner = owner(ofReference: id)
        // A marker of the SVG document of a data URL is drawn by the builder of that document.
        if SVGMarkerReference.isDocumentReference(owner.id) {
          guard let hash = owner.id.firstIndex(of: "#"),
            let builder = owner.builder.dataDocumentBuilder(for: owner.id[..<hash]),
            let fragment = EmbeddedImage.fragment(ofHref: owner.id)
          else { continue }
          owner = (builder, fragment)
        }
        guard let marker = owner.builder.base.markers[owner.id] else { continue }
        var markerReferences = references
        guard markerReferences.insert(marker: id) else { continue }
        // The instance chain tells the copies of the content apart with the shape and the number of the copy.
        let copy = ElementID(rawValue: -1 - nodes.count)
        if let node = await owner.builder.markerNode(
          marker, at: vertex, isStart: isStart, strokeWidth: strokeWidth, contextPaint: contextPaint,
          context: owner.id == id ? context : context.with(base: owner.builder.base),
          guard: markerReferences, instance: instance + [element.base.elementID, copy])
        {
          nodes.append(node)
        }
      }
    }
    return nodes
  }

  /// A marker at a vertex, or `nil` if it has no area.
  private func markerNode(
    _ marker: SVGMarkerElement, at vertex: MarkerVertex, isStart: Bool, strokeWidth: CGFloat,
    contextPaint: ContextPaint, context: ResolveContext, guard references: ReferenceGuard, instance: [ElementID]
  ) async -> RenderNode? {
    // A negative size is an error, which takes the initial value, as the tests of web-platform-tests read an error of
    // a length.
    let size = CGSize(
      width: marker.width?.value(context: context, mode: .width).nonNegative ?? 3,
      height: marker.height?.value(context: context, mode: .height).nonNegative ?? 3)
    let scale = marker.units == .strokeWidth ? strokeWidth : 1
    guard size.width > 0, size.height > 0, scale > 0 else { return nil }
    let viewBox = marker.viewBox?.toCGRect()
    if let viewBox, viewBox.width <= 0 || viewBox.height <= 0 { return nil }
    let viewBoxTransform =
      viewBox.map { (marker.preserveAspectRatio ?? PreserveAspectRatio()).getTransform(viewBox: $0, size: size) }
      ?? .identity
    // The lines of text-decoration on the text in it are the ones that the elements around the marker declare.
    var contentContext = ResolveContext(
      base: base, viewPort: viewPort, scale: self.scale,
      viewBox: viewBox ?? CGRect(origin: .zero, size: size)
    ).styled(by: marker).with(textDecorators: textDecorators(around: marker))
    // The reference point is in the coordinates of the content, and is put at the vertex.
    let reference = CGPoint(
      x: marker.refX?.value(context: contentContext, mode: .width) ?? 0,
      y: marker.refY?.value(context: contentContext, mode: .height) ?? 0
    ).applying(viewBoxTransform)
    let transform = CGAffineTransform(translationX: vertex.point.x, y: vertex.point.y)
      .rotated(by: marker.angle(at: vertex, isStart: isStart) * .pi / 180)
      .scaledBy(x: scale, y: scale)
      .translatedBy(x: -reference.x, y: -reference.y)
    // The paints of the shape are placed in its user space, which the marker is placed in.
    contentContext.contextPaint = contextPaint.entering(transform).entering(viewBoxTransform)
    contentContext.hostSpace = context.hostSpace?.entering(transform).entering(viewBoxTransform)
    let overflowClip: CGRect? =
      switch marker.overflow {
      case .visible, .auto: nil
      default: CGRect(origin: .zero, size: size).applying(viewBoxTransform.inverted())
      }
    var children = [RenderNode]()
    for child in marker.children {
      guard !Task.isCancelled else { break }
      guard let child = child as? (any SVGDrawableElement) else { continue }
      if let node = await node(of: child, context: contentContext, mode: .normal, guard: references, instance: instance) {
        children.append(node)
      }
    }
    return .viewport(
      ViewportNode(
        id: renderID(of: marker, instance: instance), transform: transform, translation: .identity, opacity: 1,
        content: ViewportContent(
          viewBoxTransform: viewBoxTransform, overflowClip: overflowClip, clip: nil, mask: nil, children: children)))
  }
}

extension CGFloat {
  /// The value, or `nil` if it's negative.
  fileprivate var nonNegative: CGFloat? { self < 0 ? nil : self }
}
