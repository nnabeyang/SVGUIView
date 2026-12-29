import CoreGraphics
import Foundation

/// Builds the render tree of a document for a rendering.
///
/// The builder follows the drawing code that the elements had step by step, so that the render tree paints what that
/// code drew: the same elements, with lengths resolved in the same contexts, and references followed or stopped at
/// the same places.
package struct RenderTreeBuilder {
  let base: SVGBaseContext
  /// The rectangle that the document is rendered into.
  let viewPort: CGRect
  /// The scale of the image being rendered.
  let scale: CGFloat
  /// The nodes of the render tree of another time that the tree can reuse.
  private let previous: RenderNodeCache
  /// The elements whose nodes can differ from the nodes of `previous` since the document changed, or `nil` if it
  /// hasn't, where only the nodes of the elements that animations don't change are reused.
  private let changed: Set<ElementID>?
  /// The nodes that the tree makes or reuses that the tree of another time can reuse.
  private let reused = RenderNodeCollector()
  /// The elements in masks whose masks close cycles of masks, which they're drawn without.
  let cyclicMasks: Set<ElementID>
  /// Reads the files that the document references.
  let resources: ExternalResourceLoader
  /// The images that the `<image>` elements show, read once for the tree.
  let images = LoadedImageCollector()
  /// The documents in other files that the `<use>` elements show, read once for the tree and the builders of those
  /// documents.
  let documents: ExternalDocumentCollector
  /// The builder of the document of the `<use>` element that shows an element of this document, where this is the
  /// builder of another file, or `nil`.
  let outer: OuterBuilder?
  /// The files of the documents that show this document through `<use>` elements, and of this document last, which
  /// stop a document from showing itself again.
  let documentChain: [URL]
  /// How the root element is placed in the rectangle of the `<image>` element that shows the document as an SVG
  /// image, or `nil` if the document isn't an image.
  private let imageFit: PreserveAspectRatio?
  /// The view box that the `<view>` element that the URL of an SVG image names gives its root element instead of its
  /// own, or `nil`.
  private let imageViewBox: CGRect?
  /// How many SVG images the document is in, which limits the images in images.
  let imageDepth: Int
  /// The time in seconds of the timeline of the document that the SVG images show their animations at.
  let time: Double
  /// The SVG images that the renderings of the document have parsed.
  let imageDocuments: SVGImageDocuments
  /// The SVG images whose animations change them, which the tree has.
  let animatedImages = AnimatedImageCollector()
  /// Whether the shapes have the areas where they're hit, which a tree for hit testing needs, and the trees that are
  /// painted don't.
  package var collectsHitAreas = false
  /// The elements from the root to an element, whose children that aren't on the way to it the tree leaves out, so
  /// that a tree of one element doesn't make the nodes of the rest of the document, or `nil` for every element.
  private var along: (chain: Set<ElementID>, target: ElementID)?

  /// The deepest SVG image in SVG images that is drawn. Each image is a document of its own, so the limit keeps
  /// images that show themselves again and again from making too many.
  static let maxImageDepth = 3

  /// - Parameters:
  ///   - previous: The nodes of the render tree of the document at another time, for the same rectangle, scale and
  ///     fit, which the nodes of elements that make the same nodes at every time reuse.
  ///   - changed: The elements whose nodes can differ from the nodes of `previous` since the document changed, or
  ///     `nil` if it hasn't. The nodes of the other elements are reused, also in a document without animations.
  ///   - resources: Reads the files that the document references. By default, none is read.
  ///   - time: The time in seconds of the timeline of the document, which the SVG images show their animations at.
  ///   - imageDocuments: The SVG images that the renderings of the document have parsed, which the tree parses the
  ///     others into. By default, the tree parses its images for itself.
  package init(
    base: SVGBaseContext, viewPort: CGRect, scale: CGFloat, reusing previous: RenderNodeCache = .init(),
    changed: Set<ElementID>? = nil, resources: ExternalResourceLoader = .none, time: Double = 0,
    imageDocuments: SVGImageDocuments = SVGImageDocuments()
  ) {
    self.init(
      base: base, viewPort: viewPort, scale: scale, reusing: previous, changed: changed, resources: resources,
      imageFit: nil, imageViewBox: nil, imageDepth: 0, time: time, imageDocuments: imageDocuments)
  }

  /// The builder of a document in another file that a `<use>` element of the document of a builder shows.
  ///
  /// - Parameters:
  ///   - outer: The builder of the document of the `<use>` element.
  ///   - resources: Reads the files that the document references, relative to its file.
  ///   - chain: The files of the documents that show the document, and of the document last.
  init(external base: SVGBaseContext, of outer: RenderTreeBuilder, resources: ExternalResourceLoader, chain: [URL]) {
    self.init(
      base: base, viewPort: outer.viewPort, scale: outer.scale, reusing: .init(), changed: nil, resources: resources,
      imageFit: nil,
      imageViewBox: nil, imageDepth: outer.imageDepth, time: outer.time, imageDocuments: outer.imageDocuments,
      documents: outer.documents, outer: OuterBuilder(outer), documentChain: chain)
    collectsHitAreas = outer.collectsHitAreas
  }

  private init(
    base: SVGBaseContext, viewPort: CGRect, scale: CGFloat, reusing previous: RenderNodeCache,
    changed: Set<ElementID>?, resources: ExternalResourceLoader, imageFit: PreserveAspectRatio?, imageViewBox: CGRect?, imageDepth: Int,
    time: Double, imageDocuments: SVGImageDocuments, documents: ExternalDocumentCollector = .init(),
    outer: OuterBuilder? = nil, documentChain: [URL]? = nil
  ) {
    self.base = base
    self.viewPort = viewPort
    self.scale = scale
    self.previous = previous
    self.changed = changed
    self.resources = resources
    self.imageFit = imageFit
    self.imageViewBox = imageViewBox
    self.imageDepth = imageDepth
    self.time = time
    self.imageDocuments = imageDocuments
    self.documents = documents
    self.outer = outer
    self.documentChain = documentChain ?? resources.resolvedBaseURL.map { [$0] } ?? []
    cyclicMasks = Self.findCyclicMasks(in: base)
  }

  /// The render tree, or `nil` if building it is cancelled.
  package func build(fit: ContentFit) async -> RenderTree? {
    guard let svg = base.root else { return RenderTree(rootTransforms: [], root: nil) }
    let viewBox = svg.getViewBox(size: viewPort.size)
    var context = ResolveContext(base: base, viewPort: viewPort, scale: scale, viewBox: viewBox)
    let (width, height) = rootSize(of: svg, context: context)
    // The view places the box of the width and the height of the root element, which places its view box in that
    // box itself. A box without an area shows nothing.
    var transforms = [CGAffineTransform]()
    if width > 0, height > 0 {
      transforms.append(fit.transform(size: CGSize(width: width, height: height), in: viewPort.size))
    }
    // A stroke that doesn't scale is stroked in the coordinates of the view, where the root transforms place the root.
    if base.usesNonScalingStroke {
      context.hostSpace = HostSpace(transforms.reversed().reduce(CGAffineTransform.identity) { $0.concatenating($1) })
    }
    let root = await node(of: svg, context: context, mode: .root, guard: ReferenceGuard(), instance: [])
    guard !Task.isCancelled else { return nil }
    var tree = RenderTree(rootTransforms: transforms, root: root, reusableNodes: reused.cache)
    tree.animatedImages = foundAnimatedImages(in: root)
    return tree
  }

  /// The SVG images whose animations change them, of a tree whose root is a node.
  private func foundAnimatedImages(in root: RenderNode?) -> AnimatedImages {
    var found = AnimatedImages()
    guard !animatedImages.hosts.isEmpty else { return found }
    found.hosts = animatedImages.hosts
    found.end = animatedImages.end
    // The hosts that the nodes of the tree don't show are in paints, clip paths, masks or markers.
    var shown = Set<ElementID>()
    root?.elements(in: animatedImages.hosts, into: &shown, ancestors: &found.ancestors)
    found.requiresFullRepaint = shown != animatedImages.hosts
    return found
  }

  /// The render tree of an element and its descendants, and of its ancestors without their other children, in which
  /// `RenderTree.subtree(of:)` finds the node of the element as it finds it in the tree of the whole document, or a
  /// tree without nodes if the document has no such element, or `nil` if building it is cancelled.
  ///
  /// The nodes are made in the contexts that `build(fit:)` makes them in, so that the element is painted as the
  /// whole document paints it.
  package func build(along element: ElementID, fit: ContentFit) async -> RenderTree? {
    guard let svg = base.root, let chain = Self.chain(to: element, from: svg) else {
      return RenderTree(rootTransforms: [], root: nil)
    }
    var builder = self
    builder.along = (Set(chain.map(\.base.elementID)), element)
    return await builder.build(fit: fit)
  }

  /// Whether a tree leaves out a child of an element, which isn't on the way to the element of the tree.
  ///
  /// Only the children of the ancestors of the element in the document are left out, and not the children of the
  /// same elements that a `<use>` element shows.
  private func leavesOut(_ child: some SVGElement, of parent: some SVGElement, instance: [ElementID]) -> Bool {
    guard let along, instance.isEmpty else { return false }
    let id = parent.base.elementID
    return id != along.target && along.chain.contains(id) && !along.chain.contains(child.base.elementID)
  }

  // MARK: - Nodes

  /// The node of an element, or `nil` if it draws nothing.
  ///
  /// An element whose node is the same at every time reuses its node of another time, which keeps the nodes in it.
  /// The content of a `<use>` element is styled by it, so it's the same only where the `<use>` elements that show it
  /// are the same too.
  func node(
    of element: any SVGDrawableElement, context: ResolveContext, mode: DrawMode, guard references: ReferenceGuard,
    instance: [ElementID]
  ) async -> RenderNode? {
    let unstable = base.restyleScope?.unstable
    func isStable(_ id: ElementID) -> Bool {
      !(unstable?.contains(id) ?? false) && !(changed?.contains(id) ?? false)
    }
    // A paint server of a context element is placed by the bounds of the element, which change with the elements
    // around this one, and a stroke that doesn't scale changes with the transforms of the ancestors, so a node
    // painted with either is built again.
    guard unstable != nil || changed != nil, isStable(element.base.elementID), instance.allSatisfy(isStable),
      context.contextPaint?.hasServer != true, context.hostSpace == nil
    else {
      return await makeNode(of: element, context: context, mode: mode, guard: references, instance: instance)
    }
    let key = RenderNodeCache.Key(id: renderID(of: element, instance: instance), mode: mode)
    let node: RenderNode?
    if let previous = previous.nodes[key] {
      node = previous
    } else {
      node = await makeNode(of: element, context: context, mode: mode, guard: references, instance: instance)
    }
    if let node, !Task.isCancelled {
      reused.cache.nodes[key] = node
    }
    return node
  }

  private func makeNode(
    of element: any SVGDrawableElement, context: ResolveContext, mode: DrawMode, guard references: ReferenceGuard,
    instance: [ElementID]
  ) async -> RenderNode? {
    guard !Task.isCancelled else { return nil }
    // Building hardly ever suspends otherwise, so let other tasks run on this thread of the cooperative thread
    // pool between elements.
    await Task.yield()
    guard element.base.passesConditions else { return nil }
    // The lines of text-decoration that an element declares are drawn on the text in it with its styles, so only the
    // elements that can hold text declare them in the context of their content, and of the source of their filter.
    switch element {
    case let svg as SVGSVGElement:
      if svg.display == CSSDisplay.none { return nil }
      let context = declaringTextDecorations(of: svg, in: context)
      if case .filtered(let node) = await filtering(of: svg, context: context, guard: references, instance: instance) {
        return node
      }
      return await viewportNode(of: svg, context: context, mode: mode, guard: references, instance: instance)
    case let group as SVGGroupElement:
      if group.display == CSSDisplay.none { return nil }
      let context = declaringTextDecorations(of: group, in: context)
      if case .filtered(let node) = await filtering(of: group, context: context, guard: references, instance: instance) {
        return node
      }
      return await groupNode(of: group, context: context, mode: mode, guard: references, instance: instance)
    case let use as SVGUseElement:
      if use.display == CSSDisplay.none { return nil }
      let context = declaringTextDecorations(of: use, in: context)
      let references = beginsLevel(mode) ? references.beginning(.all) : references
      if case .filtered(let node) = await filtering(of: use, context: context, guard: references, instance: instance) {
        return node
      }
      return await useNode(of: use, context: context, mode: .normal, guard: references, instance: instance)
    case is SVGMaskElement, is SVGPatternElement, is SVGSymbolElement:
      return nil
    default:
      if element.display == CSSDisplay.none { return nil }
      if case .filtered(let node) = await filtering(of: element, context: context, guard: references, instance: instance) {
        return node
      }
      return await shapeNode(of: element, context: context, mode: mode, guard: references, instance: instance)
    }
  }

  /// The context with the lines of text-decoration that an element declares, or the context itself if it declares
  /// none, which is copied only for an element that declares lines.
  private func declaringTextDecorations(of element: some SVGDrawableElement, in context: ResolveContext)
    -> ResolveContext
  {
    guard ResolveContext.declaresTextDecorations(element) else { return context }
    var context = context
    context.textDecorators.declare(by: element)
    return context
  }

  private func beginsLevel(_ mode: DrawMode) -> Bool {
    switch mode {
    case .root, .filter: true
    case .normal: false
    }
  }

  func renderID(of element: some SVGElement, instance: [ElementID]) -> RenderID {
    RenderID(element: element.base.elementID, instance: instance)
  }

  /// The node of an element without its filter.
  func nodeWithoutFilter(
    of element: any SVGDrawableElement, context: ResolveContext, mode: DrawMode, guard references: ReferenceGuard,
    instance: [ElementID]
  ) async -> RenderNode? {
    switch element {
    case let svg as SVGSVGElement:
      await viewportNode(of: svg, context: context, mode: mode, guard: references, instance: instance)
    case let group as SVGGroupElement:
      await groupNode(of: group, context: context, mode: mode, guard: references, instance: instance)
    case let use as SVGUseElement:
      await useNode(of: use, context: context, mode: mode, guard: references, instance: instance)
    default:
      await shapeNode(of: element, context: context, mode: mode, guard: references, instance: instance)
    }
  }

  private func shapeNode(
    of element: any SVGDrawableElement, context: ResolveContext, mode: DrawMode, guard references: ReferenceGuard,
    instance: [ElementID]
  ) async -> RenderNode {
    let context = context.styled(by: element)
    let references = beginsLevel(mode) ? references.beginning(.all) : references
    // Text is laid out apart from its outline only when it has spans, a `::first-letter`, glyphs that the fonts draw in their colors, or
    // lines of `text-decoration`, which are painted apart from the glyphs.
    if let text = element as? SVGTextElement,
      !text.children.isEmpty || text.base.cascaded.firstLetter != nil || text.mayHaveColorGlyphs || !text.style.textDecorationsInEffect.isEmpty,
      let spans = text.spans(in: context, includesCells: collectsHitAreas),
      spans.count > 1 || spans.contains(where: { $0.element !== text || $0.lines != nil || !$0.colorGlyphs.isEmpty })
    {
      return await textNode(
        of: text, spans: spans, context: context, mode: mode, guard: references, instance: instance)
    }
    let path = await path(of: element, context: context, guard: references)
    var geometry: Geometry?
    var clip: ClipPathEffect?
    var mask = MaskApplication.none
    if let path {
      let frame = await frame(of: element, context: context, path: path, guard: references)
      geometry = Geometry(path: RenderPath(path), frame: frame)
      // The filter of an element drawn as its source clips and masks its result instead.
      if mode != .filter(isRoot: true) {
        clip = await clipEffect(of: element, frame: frame, context: context, guard: references)
        mask = await maskApplication(
          of: element, frame: frame, context: context, guard: references, instance: instance)
      }
    }
    let transform =
      mode != .filter(isRoot: true)
      ? await transform(of: element, context: context, frame: geometry?.frame ?? .zero, guard: references) : .identity
    let isClipped = if case .clipToZero = mask { true } else { false }
    // The paints and the markers of the element are in its user space, where a context paint is placed.
    let (content, markers) =
      if !context.tracksPlacement {
        await paints(
          of: element, path: path, frame: geometry?.frame ?? .zero, drawsMarkers: !isClipped, context: context,
          mode: mode, guard: references, instance: instance)
      } else {
        await paints(
          of: element, path: path, frame: geometry?.frame ?? .zero, drawsMarkers: !isClipped,
          entering: mode != .filter(isRoot: true) ? transform : nil, context: context, mode: mode,
          guard: references, instance: instance)
      }
    let id = renderID(of: element, instance: instance)
    let order = element.style.paintOrder
    // The fill and the stroke are painted as shapes of their own when the stroke is painted first, or the markers
    // between them.
    let parts: (fill: ShapeContent, stroke: ShapeContent)? =
      if case .vector(let fill, let stroke, let fillRule)? = content,
        order.strokesFirst || (!markers.isEmpty && order.layers[1] == .markers)
      {
        (.vector(fill: fill, stroke: nil, fillRule: fillRule), .vector(fill: nil, stroke: stroke, fillRule: fillRule))
      } else {
        nil
      }
    // `shape-rendering` applies to shapes, and not to text or images.
    let antialiases =
      element is SVGTextElement || element is SVGImageElement ? true : element.style.shapeRendering.antialiases
    // Text is hit on the cells of its glyphs, and a stroke that doesn't scale on its outline.
    let strokeOutline: CGPath? =
      switch content {
      case .vector(_, let stroke?, _)?, .image(_, let stroke?)?: stroke.outline?.cgPath
      default: nil
      }
    let hitArea = path.flatMap { path in
      collectsHitAreas
        ? hitArea(
          of: element, fill: (element as? SVGTextElement)?.cells(in: context) ?? path, stroked: path,
          strokeOutline: strokeOutline, frame: geometry?.frame ?? path.boundingBoxOfPath,
          isCells: element is SVGTextElement, context: context)
        : nil
    }
    guard !markers.isEmpty || parts != nil else {
      var node = ShapeNode(
        id: id, transform: transform, geometry: geometry, clip: clip, mask: mask, opacity: opacity(of: element, mode: mode),
        content: content, antialiases: antialiases, blendMode: blendMode(of: element, mode: mode))
      node.hitArea = hitArea
      return .shape(node)
    }
    // The shape and the markers are drawn in the paint order, with the effects of the shape. The first shape is hit
    // where the element is, and the markers aren't hit, as browsers hit-test them.
    var shapeCount = 0
    func shape(_ content: ShapeContent?) -> RenderNode {
      defer { shapeCount += 1 }
      var node = ShapeNode(
        id: partID(id, part: shapeCount), transform: .identity, geometry: geometry, clip: nil, mask: .none,
        opacity: 1, content: content, antialiases: antialiases)
      node.hitArea = shapeCount == 0 ? hitArea : nil
      return .shape(node)
    }
    var children = [RenderNode]()
    for layer in order.layers {
      switch (layer, parts) {
      case (.markers, _): children += markers
      case (.fill, let parts?): children.append(shape(parts.fill))
      case (.stroke, let parts?): children.append(shape(parts.stroke))
      case (.fill, nil): children.append(shape(content))
      case (.stroke, nil): break
      }
    }
    let groupMask: MaskEffect? = if case .mask(let effect) = mask { effect } else { nil }
    return .group(
      GroupNode(
        id: id, transform: transform, opacity: opacity(of: element, mode: mode), clip: clip, mask: groupMask, children: children,
        blendMode: blendMode(of: element, mode: mode)))
  }

  /// What a shape paints: its fill and its stroke, or its image and its stroke, and its markers.
  ///
  /// It's inlined, so that a shape doesn't make one more asynchronous call than it did without context paints, which
  /// the instruction counts of the benchmarks showed.
  ///
  /// - Parameters:
  ///   - frame: The bounds of the shape, which the paint servers of its context paints use.
  ///   - drawsMarkers: Whether the markers are drawn, which they aren't where a mask clips everything.
  ///   - context: The context of the shape in its user space.
  @inline(__always)
  private func paints(
    of element: any SVGDrawableElement, path: CGPath?, frame: CGRect, drawsMarkers: Bool, context: ResolveContext,
    mode: DrawMode, guard references: ReferenceGuard, instance: [ElementID]
  ) async -> (content: ShapeContent?, markers: [RenderNode]) {
    var content: ShapeContent?
    if let path, element.style.visibility == .visible {
      let stroke = await stroke(
        of: element, path: path, context: context, mode: mode, guard: references, instance: instance)
      if let image = element as? SVGImageElement {
        let paint = await imagePaint(of: image, in: path.boundingBoxOfPath)
        if let end = paint?.animationEnd {
          animatedImages.record(element.base.elementID, end: end)
        }
        content = .image(paint, stroke: stroke)
      } else {
        let fill = await fillPaint(
          of: element, path: path, context: context, mode: mode, guard: references, instance: instance)
        content = .vector(fill: fill, stroke: stroke, fillRule: element.pathFillRule)
      }
    }
    let markers: [RenderNode] =
      if drawsMarkers, let shape = element as? any ShapeGeometry {
        await markerNodes(of: shape, frame: frame, context: context, guard: references, instance: instance)
      } else {
        []
      }
    return (content, markers)
  }

  /// What a shape paints, with the context paint of a context placed in the user space of the shape.
  ///
  /// It's apart from ``paints(of:path:frame:drawsMarkers:context:mode:guard:instance:)``, which most shapes use, so
  /// that only the shapes with a context paint keep a second context in the frame of their task.
  ///
  /// - Parameter transform: The transform of the shape, or `nil` for one drawn as the source of its filter.
  private func paints(
    of element: any SVGDrawableElement, path: CGPath?, frame: CGRect, drawsMarkers: Bool,
    entering transform: CGAffineTransform?, context: ResolveContext, mode: DrawMode, guard references: ReferenceGuard,
    instance: [ElementID]
  ) async -> (content: ShapeContent?, markers: [RenderNode]) {
    let placed = await entering(transform, of: element, context: context, frame: frame, guard: references)
    return await paints(
      of: element, path: path, frame: frame, drawsMarkers: drawsMarkers, context: placed, mode: mode,
      guard: references, instance: instance)
  }

  /// The mask of an element with its bounds, where a line that has a mask and no area clips everything.
  func maskApplication(
    of element: any SVGDrawableElement, frame: CGRect, context: ResolveContext, guard references: ReferenceGuard,
    instance: [ElementID]
  ) async -> MaskApplication {
    let lineWidth = element.style.strokeWidth.value(context: context, mode: .other)
    if self.mask(of: element) != nil, element.type == .line, frame.width == lineWidth || frame.height == lineWidth {
      return .clipToZero
    }
    let effect = await maskEffect(
      self.mask(of: element), frame: frame, context: context, guard: references,
      instance: instance + [element.base.elementID])
    return effect.map { .mask($0) } ?? .none
  }

  /// The opacity of an element, which the filter of an element drawn as its source applies to its result instead.
  private func opacity(of element: some SVGDrawableElement, mode: DrawMode) -> CGFloat {
    mode == .filter(isRoot: true) ? 1 : element.opacity
  }

  /// How an element blends with what's behind it, which the filter of an element drawn as its source does instead.
  private func blendMode(of element: some SVGElement, mode: DrawMode) -> CGBlendMode {
    mode == .filter(isRoot: true) ? .normal : element.style.mixBlendMode.cgBlendMode
  }

  /// The identity of a part of the shape of an element that's painted as shapes of its own: the first part has the
  /// identity of the element, and the instance chain tells the others apart, as it does the copies of markers.
  func partID(_ id: RenderID, part: Int) -> RenderID {
    guard part > 0 else { return id }
    return RenderID(element: id.element, instance: id.instance + [id.element, ElementID(rawValue: Int.min + part)])
  }

  /// The identity of the node of an element of text. A part of the `::first-letter` pseudo-element is a part of the
  /// element that it's in, so that hit testing finds the element.
  private func spanID(of element: any SVGDrawableElement, instance: [ElementID]) -> RenderID {
    let id = renderID(of: element, instance: instance)
    return (element as? SVGTSpanElement)?.isFirstLetter == true
      ? RenderID(element: id.element, instance: id.instance + [id.element, RenderID.firstLetter]) : id
  }

  /// The node of text whose `<tspan>` descendants have glyphs: a group with the effects of the text, and a shape
  /// with the paints of each element for its glyphs.
  ///
  /// The shapes have the bounds of the whole text, so that a paint that they inherit from the text covers it as one.
  private func textNode(
    of text: SVGTextElement, spans: [TextSpan], context: ResolveContext, mode: DrawMode,
    guard references: ReferenceGuard, instance: [ElementID]
  ) async -> RenderNode {
    let frame = spans.reduce(CGRect.null) { $0.union($1.frame) }
    let isFilterRoot = mode == .filter(isRoot: true)
    let clip = isFilterRoot ? nil : await clipEffect(of: text, frame: frame, context: context, guard: references)
    let mask =
      isFilterRoot
      ? nil
      : await maskEffect(
        self.mask(of: text), frame: frame, context: context, guard: references,
        instance: instance + [text.base.elementID])
    let transform =
      mode != .filter(isRoot: true)
      ? await transform(of: text, context: context, frame: frame, guard: references) : .identity
    // The spans are painted in the user space of the text, where a context paint is placed.
    let context =
      if !context.tracksPlacement {
        context
      } else {
        await entering(
          mode != .filter(isRoot: true) ? transform : nil, of: text, context: context, frame: frame, guard: references)
      }
    // The nodes of the shapes, with the spans that each one is in.
    var children = [(node: RenderNode, spans: [any SVGDrawableElement])]()
    for span in spans {
      let element = span.element
      let context = context.styled(by: element)
      // The shapes of the span in the paint order: its lines and its glyphs, each painted apart, the lines first in
      // each step, so that a paint order of the stroke first paints the strokes of both before their fills, as
      // browsers paint them.
      var shapes: [(path: CGPath, content: ShapeContent?)] = [(span.path, nil)]
      if element.style.visibility == .visible {
        let fillRule = element.pathFillRule
        var paths = [span.path]
        if let lines = span.lines {
          paths.insert(lines, at: 0)
        }
        var fills = [FillPaint?]()
        var strokes = [StrokeStyle?]()
        for path in paths {
          fills.append(
            await fillPaint(of: element, path: path, context: context, mode: mode, guard: references, instance: instance))
          strokes.append(
            await stroke(of: element, path: path, context: context, mode: mode, guard: references, instance: instance))
        }
        if paths.count == 1 {
          // A stroke that's painted first is a shape of its own, before the fill.
          shapes =
            element.style.paintOrder.strokesFirst
            ? [
              (span.path, .vector(fill: nil, stroke: strokes[0], fillRule: fillRule)),
              (span.path, .vector(fill: fills[0], stroke: nil, fillRule: fillRule)),
            ] : [(span.path, .vector(fill: fills[0], stroke: strokes[0], fillRule: fillRule))]
        } else {
          let fillShapes = paths.indices.map { (paths[$0], ShapeContent?.some(.vector(fill: fills[$0], stroke: nil, fillRule: fillRule))) }
          let strokeShapes = paths.indices.compactMap { index -> (CGPath, ShapeContent?)? in
            strokes[index].map { (paths[index], .vector(fill: nil, stroke: $0, fillRule: fillRule)) }
          }
          shapes = element.style.paintOrder.strokesFirst ? strokeShapes + fillShapes : fillShapes + strokeShapes
        }
      }
      // The lines that an element around the text declares are a copy of its own in the text, which the instance
      // chain tells apart from the node of the element, as it does the copies of markers.
      let id =
        span.isAroundText
        ? RenderID(element: element.base.elementID, instance: instance + [text.base.elementID])
        : spanID(of: element, instance: instance)
      // A span is hit on the cells of its glyphs, and the lines that an element around the text declares aren't hit
      // apart from the text. A stroke is hit on the glyphs and the lines.
      let stroked =
        span.lines.map { lines in
          let path = CGMutablePath()
          path.addPath(span.path)
          path.addPath(lines)
          return path
        } ?? span.path
      let hitArea =
        collectsHitAreas && !span.isAroundText
        ? hitArea(
          of: element, fill: span.cells ?? stroked, stroked: stroked, frame: span.frame, isCells: true,
          context: context) : nil
      for (part, shape) in shapes.enumerated() {
        var node = ShapeNode(
          id: partID(id, part: part), transform: .identity,
          geometry: Geometry(path: RenderPath(shape.path), frame: frame), clip: nil, mask: .none, opacity: 1,
          content: shape.content)
        node.hitArea = part == 0 ? hitArea : nil
        children.append((.shape(node), span.spans))
      }
      // The glyphs that the fonts draw in their colors are drawn after the other glyphs, without the paints of the
      // element: a fill that isn't `none` draws them with its opacity, as browsers draw them.
      if !span.colorGlyphs.isEmpty {
        let bounds = CGMutablePath()
        for glyph in span.colorGlyphs { bounds.addRect(glyph.bounds) }
        let draws = element.style.visibility == .visible && !isNone(element.style.fill, in: context)
        children.append(
          (
            .shape(
              ShapeNode(
                id: partID(id, part: 1 << 17), transform: .identity,
                geometry: Geometry(path: RenderPath(bounds), frame: frame), clip: nil, mask: .none, opacity: 1,
                content: draws ? .colorGlyphs(span.colorGlyphs, opacity: element.style.fillOpacity) : nil)),
            span.spans
          ))
      }
    }
    // The shapes of each span with an opacity, a clip path, a mask, a filter or a blend mode, which SVG 2 applies to
    // spans as to graphics elements, are a group of their own, from the innermost spans out, at the place of their
    // first shape. Their units are the bounds of the whole text, as the units of their paints are.
    let spanMode: DrawMode = mode == .filter(isRoot: true) ? .filter(isRoot: false) : mode
    var effected = [any SVGDrawableElement]()
    for span in spans {
      for element in span.spans where hasEffect(element) && !effected.contains(where: { $0 === element }) {
        effected.append(element)
      }
    }
    for element in effected.reversed() {
      let members = children.indices.filter { index in children[index].spans.contains { $0 === element } }
      guard let first = members.first else { continue }
      let outer = Array(children[first].spans.prefix { $0 !== element })
      let node = await effectNode(
        of: element, children: members.map { children[$0].node }, frame: frame, context: context, mode: spanMode,
        guard: references, instance: instance)
      for index in members.reversed() {
        children.remove(at: index)
      }
      if let node {
        children.insert((node, outer), at: first)
      }
    }
    return .group(
      GroupNode(
        id: renderID(of: text, instance: instance), transform: transform, opacity: opacity(of: text, mode: mode), clip: clip,
        mask: mask, children: children.map(\.node), blendMode: blendMode(of: text, mode: mode)))
  }

  /// Whether a span has an opacity, a clip path, a mask, a filter or a blend mode, which make its shapes a group.
  private func hasEffect(_ span: any SVGDrawableElement) -> Bool {
    span.opacity != 1 || span.clipPath != nil || mask(of: span) != nil || span.filter != nil
      || span.style.mixBlendMode != .normal
  }

  /// The shapes of a span in a group with its opacity, clip path, mask, filter and blending, whose units are the
  /// bounds of the whole text, or `nil` if its filter draws nothing.
  ///
  /// - Parameter context: The context of the text.
  private func effectNode(
    of span: any SVGDrawableElement, children: [RenderNode], frame: CGRect, context: ResolveContext, mode: DrawMode,
    guard references: ReferenceGuard, instance: [ElementID]
  ) async -> RenderNode? {
    let context = context.styled(by: span)
    let id = spanID(of: span, instance: instance)
    let clip = await clipEffect(span.clipPath, frame: frame, context: context, guard: references)
    let mask = await maskEffect(
      self.mask(of: span), frame: frame, context: context, guard: references, instance: instance + [span.base.elementID])
    if let functions = span.filter {
      switch filterElements(of: functions, guard: references) {
      case .none:
        break
      case .drawsNothing:
        return nil
      case .filters(let filters):
        let source = RenderNode.group(
          GroupNode(id: partID(id, part: functions.count), transform: .identity, opacity: 1, clip: nil, mask: nil, children: children))
        return await applyingFilters(
          functions, filters: filters, of: span, to: source, frame: frame, transform: .identity, clip: clip,
          mask: mask.map { .mask($0) } ?? .none, filterContext: context, functionContext: context, guard: references,
          id: id, instance: instance)
      }
    }
    return .group(
      GroupNode(
        id: id, transform: .identity, opacity: opacity(of: span, mode: mode), clip: clip, mask: mask, children: children,
        blendMode: blendMode(of: span, mode: mode)))
  }

  private func groupNode(
    of group: SVGGroupElement, context: ResolveContext, mode: DrawMode, guard references: ReferenceGuard,
    instance: [ElementID]
  ) async -> RenderNode {
    let context = context.styled(by: group)
    let references = beginsLevel(mode) ? references.beginning([.clipPaths, .masks]) : references
    var clip: ClipPathEffect?
    var mask: MaskEffect?
    var frame: CGRect?
    if mode != .filter(isRoot: true), group.clipPath != nil || self.mask(of: group) != nil {
      let groupFrame = await self.frame(of: group, context: context, path: nil, guard: references)
      clip = await clipEffect(of: group, frame: groupFrame, context: context, guard: references)
      mask = await maskEffect(
        self.mask(of: group), frame: groupFrame, context: context, guard: references,
        instance: instance + [group.base.elementID])
      frame = groupFrame
    }
    let transform =
      mode != .filter(isRoot: true)
      ? await transform(of: group, context: context, frame: frame, guard: references) : .identity
    let childMode = mode == .filter(isRoot: true) ? .filter(isRoot: false) : mode
    // The children are in the user space of the group, where a context paint is placed.
    let children =
      if !context.tracksPlacement {
        await childNodes(of: group, context: context, mode: childMode, guard: references, instance: instance)
      } else {
        await childNodes(
          of: group, entering: mode != .filter(isRoot: true) ? transform : nil, frame: frame, context: context,
          mode: childMode, guard: references, instance: instance)
      }
    return .group(
      GroupNode(
        id: renderID(of: group, instance: instance), transform: transform, opacity: opacity(of: group, mode: mode), clip: clip,
        mask: mask, children: children, blendMode: blendMode(of: group, mode: mode),
        isolates: group.style.isolation == .isolate))
  }

  /// The nodes of the children of a group that it renders, in a context of its user space.
  private func childNodes(
    of group: SVGGroupElement, context: ResolveContext, mode: DrawMode, guard references: ReferenceGuard,
    instance: [ElementID]
  ) async -> [RenderNode] {
    var children = [RenderNode]()
    for child in renderedChildren(of: group) {
      guard let child = child as? (any SVGDrawableElement), !leavesOut(child, of: group, instance: instance) else {
        continue
      }
      if let node = await node(of: child, context: context, mode: mode, guard: references, instance: instance) {
        children.append(node)
      }
    }
    return children
  }

  /// The nodes of the children of a group, with the context paint of a context placed in the user space of the
  /// group. It's apart from ``childNodes(of:context:mode:guard:instance:)`` so that only the groups with a context
  /// paint keep a second context in the frame of their task.
  ///
  /// - Parameter transform: The transform of the group, or `nil` for one drawn as the source of its filter.
  private func childNodes(
    of group: SVGGroupElement, entering transform: CGAffineTransform?, frame: CGRect?, context: ResolveContext,
    mode: DrawMode, guard references: ReferenceGuard, instance: [ElementID]
  ) async -> [RenderNode] {
    let placed = await entering(transform, of: group, context: context, frame: frame, guard: references)
    return await childNodes(of: group, context: placed, mode: mode, guard: references, instance: instance)
  }

  /// The children of a group that it renders. A `<switch>` renders only its first child whose conditional processing
  /// attributes evaluate to true, even if `display` hides that child. Its children that can't be rendered directly,
  /// such as `<defs>` and `<clipPath>`, aren't chosen, and neither are the elements that SVGUIView doesn't render,
  /// such as `<foreignObject>`, so that a later child is the fallback for them.
  private func renderedChildren(of group: SVGGroupElement) -> [any SVGElement] {
    guard group.base.name == .switch else { return group.children }
    let chosen = group.children.first { child in
      switch child {
      case is SVGDefsElement, is SVGMaskElement, is SVGPatternElement, is SVGSymbolElement, is SVGFilterElement:
        false
      case let child as any SVGDrawableElement:
        child.base.passesConditions
      default:
        false
      }
    }
    return chosen.map { [$0] } ?? []
  }

  private func viewportNode(
    of svg: SVGSVGElement, context: ResolveContext, mode: DrawMode, guard references: ReferenceGuard,
    instance: [ElementID]
  ) async -> RenderNode {
    let context = context.styled(by: svg)
    let id = renderID(of: svg, instance: instance)
    let isRoot = svg.base.elementID == base.root?.base.elementID
    // The viewport of a symbol has no transform of its own, as SVG 1.1 has, and as WebKit draws it.
    let transform =
      mode != .filter(isRoot: true) && svg.base.name != .symbol
      ? await transform(of: svg, context: context, frame: nil, guard: references) : .identity
    var (translation, layout) = viewport(of: svg, context: context, isRoot: isRoot)
    // A context paint is placed in the user space of the content, also where the filter moves the content.
    var placement: [CGAffineTransform]?
    if let layout, context.tracksPlacement {
      let placing =
        mode == .filter(isRoot: true) && svg.base.name != .symbol
        ? await self.transform(of: svg, context: context, frame: nil, guard: references) : transform
      placement = [placing, translation, layout.viewBoxTransform]
    }
    // The filter of the element moves the content to the viewport and to the position of the element instead.
    if mode == .filter(isRoot: true) {
      translation = .identity
      layout = layout.map { ViewportLayout(viewBoxTransform: .identity, rect: $0.rect, context: $0.context) }
    }
    guard let layout else {
      return .viewport(
        ViewportNode(id: id, transform: transform, translation: translation, opacity: opacity(of: svg, mode: mode), content: nil))
    }
    var inner = layout.context
    for transform in placement ?? [] {
      inner = inner.entering(transform)
    }
    var overflowClip: CGRect?
    // The view shows the viewport of the root element, which clips it whatever its overflow is. The overflow of the
    // `<image>` element that shows an SVG image clips the image instead.
    switch isRoot ? (imageFit == nil ? .hidden : .visible) : svg.overflow {
    case .visible, .auto:
      break
    default:
      if svg.width != nil, svg.height != nil {
        overflowClip = layout.rect
      }
    }
    let references = beginsLevel(mode) ? references.beginning([.clipPaths, .masks]) : references
    // The filter of the element clips and masks its result instead.
    let isFilterRoot = mode == .filter(isRoot: true)
    let clip = isFilterRoot ? nil : await clipEffect(svg.clipPath, frame: inner.viewBox, context: inner, guard: references)
    let mask =
      isFilterRoot
      ? nil
      : await maskEffect(
        self.mask(of: svg), frame: inner.viewBox, context: inner, guard: references,
        instance: instance + [svg.base.elementID])
    let childMode = mode == .filter(isRoot: true) ? .filter(isRoot: false) : mode
    var children = [RenderNode]()
    for child in svg.children {
      guard let child = child as? (any SVGDrawableElement), !leavesOut(child, of: svg, instance: instance) else {
        continue
      }
      if let node = await node(of: child, context: inner, mode: childMode, guard: references, instance: instance) {
        children.append(node)
      }
    }
    return .viewport(
      ViewportNode(
        id: id, transform: transform, translation: translation, opacity: opacity(of: svg, mode: mode),
        content: ViewportContent(
          viewBoxTransform: layout.viewBoxTransform, overflowClip: overflowClip, clip: clip, mask: mask,
          children: children), blendMode: blendMode(of: svg, mode: mode), isolates: svg.style.isolation == .isolate))
  }

  /// The content of a viewport, which has an area.
  struct ViewportLayout {
    /// The transform from the coordinates of the content to the viewport.
    let viewBoxTransform: CGAffineTransform
    /// The viewport in the coordinates of its content.
    let rect: CGRect
    /// The context of the content.
    let context: ResolveContext
  }

  /// The translation of a viewport by `x` and `y`, and its content, or `nil` if it has no area, in a context styled by
  /// the `svg` element. The view places the viewport of the root element, so its `x` and `y` don't apply.
  ///
  /// The root element of an SVG image fills the rectangle of the `<image>` element, which is the viewport of the
  /// builder: the `preserveAspectRatio` of the `<image>` element places its view box there, or the box of its width
  /// and height if it has no view box, instead of its own `preserveAspectRatio`.
  func viewport(
    of svg: SVGSVGElement, context: ResolveContext, isRoot: Bool
  ) -> (translation: CGAffineTransform, layout: ViewportLayout?) {
    if isRoot, let imageFit {
      let viewBox = viewBoxOfImage(svg)
      let natural = naturalBoxOfImage(svg)
      guard viewBox.width > 0, viewBox.height > 0, viewPort.width > 0, viewPort.height > 0 else {
        return (.identity, nil)
      }
      // The `preserveAspectRatio` of the `<image>` element places the box of the natural aspect ratio in its
      // rectangle, which is the viewport of the image, and the view box is stretched to it, as the `preserveAspectRatio`
      // of the root element is ignored.
      let stretch =
        natural == viewBox
        ? CGAffineTransform.identity
        : CGAffineTransform(translationX: -viewBox.minX, y: -viewBox.minY)
          .concatenating(
            CGAffineTransform(scaleX: natural.width / viewBox.width, y: natural.height / viewBox.height))
      let transform = stretch.concatenating(imageFit.getTransform(viewBox: natural, size: viewPort.size))
      let rect = CGRect(origin: .zero, size: viewPort.size).applying(transform.inverted())
      return (
        CGAffineTransform(translationX: viewPort.minX, y: viewPort.minY),
        ViewportLayout(viewBoxTransform: transform, rect: rect, context: context.with(viewBox: viewBox))
      )
    }
    let translation: CGAffineTransform =
      if isRoot {
        .identity
      } else {
        CGAffineTransform(
          translationX: (svg.x ?? .pixel(0)).value(context: context, mode: .width),
          y: (svg.y ?? .pixel(0)).value(context: context, mode: .height))
      }
    let (width, height) =
      isRoot
      ? rootSize(of: svg, context: context)
      : (
        (svg.width ?? .percent(100)).value(context: context, mode: .width),
        (svg.height ?? .percent(100)).value(context: context, mode: .height)
      )
    guard height > 0, width > 0 else { return (translation, nil) }
    let viewPortSize = CGSize(width: width, height: height)
    let transform = svg.viewBox.map { svg.getTransform(viewBox: $0.toCGRect(), size: viewPortSize) } ?? .identity
    let rect = CGRect(origin: .zero, size: viewPortSize).applying(transform.inverted())
    return (
      translation,
      ViewportLayout(
        viewBoxTransform: transform, rect: rect, context: context.with(viewBox: svg.viewBox?.toCGRect() ?? rect))
    )
  }

  private func useNode(
    of use: SVGUseElement, context: ResolveContext, mode: DrawMode, guard references: ReferenceGuard,
    instance: [ElementID]
  ) async -> RenderNode {
    let context = context.styled(by: use)
    let isFilterRoot = mode == .filter(isRoot: true)
    let references = isFilterRoot ? references.beginning(.all) : references
    var clip: ClipPathEffect?
    var mask: MaskEffect?
    var frame: CGRect?
    if !isFilterRoot, use.clipPath != nil || self.mask(of: use) != nil {
      let useFrame = await self.frame(of: use, context: context, path: nil, guard: references)
      clip = await clipEffect(use.clipPath, frame: useFrame, context: context, guard: references)
      mask = await maskEffect(
        self.mask(of: use), frame: useFrame, context: context, guard: references,
        instance: instance + [use.base.elementID])
      frame = useFrame
    }
    let transform =
      isFilterRoot ? .identity : await transform(of: use, context: context, frame: frame, guard: references)
    // The `<use>` element is the context element of what it shows, in its user space. Its bounds are found only
    // for a paint server, which they place.
    let style = use.style
    let useFrame =
      style.fill.isServer || style.stroke.isServer
      ? await self.frame(of: use, context: context, path: nil, guard: references) : CGRect.zero
    let (contextPaint, hostSpace) =
      if !context.tracksPlacement {
        (ContextPaint(of: use, frame: useFrame, context: context, builder: self), HostSpace?.none)
      } else {
        await placement(
          of: use, frame: useFrame, entering: isFilterRoot ? nil : transform, context: context,
          useFrame: frame, guard: references)
      }
    let content = await withReferencedElement(of: use, context: context, guard: references) { referenced in
      let translation = translation(of: use, context: context)
      var context = referenced.context
      context.contextPaint = contextPaint.entering(translation)
      context.hostSpace = hostSpace?.entering(translation)
      return UseInstance(
        translation: translation, opacity: opacity(of: use, mode: mode),
        content: await referenced.builder.node(
          of: referenced.element, context: context, mode: .normal, guard: referenced.references,
          instance: instance + [use.base.elementID] + referenced.instance))
    }
    return .use(
      UseNode(
        id: renderID(of: use, instance: instance), transform: transform, clip: clip, mask: mask, instance: content,
        blendMode: blendMode(of: use, mode: mode), isolates: use.style.isolation == .isolate))
  }

  /// The paints of a `<use>` element as the context element, and where its user space is in the view, for a context
  /// that follows them. It's apart from `useNode`, so that only those `<use>` elements keep a second context in the
  /// frame of their task.
  ///
  /// - Parameters:
  ///   - frame: The bounds of the `<use>` element, which its paint servers use.
  ///   - transform: The transform of the `<use>` element, or `nil` for one drawn as the source of its filter.
  ///   - useFrame: The bounds that its transform is about, if they're known.
  private func placement(
    of use: SVGUseElement, frame: CGRect, entering transform: CGAffineTransform?, context: ResolveContext,
    useFrame: CGRect?, guard references: ReferenceGuard
  ) async -> (ContextPaint, HostSpace?) {
    let placed = await entering(transform, of: use, context: context, frame: useFrame, guard: references)
    return (ContextPaint(of: use, frame: frame, context: placed, builder: self), placed.hostSpace)
  }

  // MARK: - `<use>`

  /// Calls `body` with the element that the `<use>` element shows, with its computed values computed again with
  /// the `<use>` element as its parent, and the guard with the elements added, or returns `nil` if there is none or
  /// showing it would make a cycle.
  ///
  /// An element of another document is built by the builder of that document, in a context whose references find
  /// its elements. Its copy is styled by the style sheets of that document, and inherits from the `<use>` element,
  /// whose paints and markers stay references of the document of the `<use>` element. The other document is shown
  /// without animations, at time zero, as an SVG image is.
  func withReferencedElement<T>(
    of use: SVGUseElement, context: ResolveContext, guard references: ReferenceGuard,
    _ body: (ReferencedElement) async -> T
  ) async -> T? {
    // A `<use>` element follows its reference also where no level of `<use>` elements has begun, such as in the
    // bounds of a group or in a clip path of a group, and the level stops a cycle from there.
    var references = references.uses == nil ? references.beginning(.uses) : references
    _ = references.insert(use: use.index)
    let builder: RenderTreeBuilder
    let element: any SVGDrawableElement
    if let parentId = use.parentId, let found = base[parentId] {
      builder = self
      element = found
    } else if let href = use.externalHref, let external = await externalBuilder(for: href.url),
      let found = external.base[href.id]
    {
      builder = external
      element = found
    } else {
      return nil
    }
    guard references.insert(use: element.index), !element.contains(index: use.index) else { return nil }
    let isExternal = builder.base.root !== base.root
    // The copy is styled in a tree of its own, where selectors don't see the ancestors of the element.
    let restyled = element.restyled(
      parent: isExternal ? OuterReference.marking(use.style) : use.style, root: base.root?.style ?? use.style,
      animations: !isExternal && base.isAnimated ? base.animations : nil,
      userAgentDeclarations: element is SVGSVGElement ? CascadedValues.userAgentDeclarationsOfInstanceRoot : [],
      instance: builder.base.instanceStyles.cascades(ofCopyOf: element.base.elementID))
    let shown: any SVGDrawableElement
    if let svg = restyled as? SVGSVGElement {
      shown = svg.sized(width: use.width, height: use.height)
    } else if let symbol = restyled as? SVGSymbolElement {
      // A symbol shows its children in a viewport, as an `<svg>` element with its attributes does.
      shown = SVGSVGElement(base: symbol.base, contents: symbol.children).sized(width: use.width, height: use.height)
    } else if let restyled = restyled as? (any SVGDrawableElement) {
      shown = restyled
    } else {
      return nil
    }
    return await body(
      ReferencedElement(
        element: shown, references: references, builder: builder,
        context: isExternal ? context.with(base: builder.base) : context,
        instance: isExternal ? [builder.externalDocumentMarker] : []))
  }

  private func translation(of use: SVGUseElement, context: ResolveContext) -> CGAffineTransform {
    let x = use.x?.value(context: context, mode: .width) ?? 0
    let y = use.y?.value(context: context, mode: .height) ?? 0
    return CGAffineTransform(translationX: x, y: y)
  }

  // MARK: - Geometry

  /// The shape of an element, in a context styled by the element.
  func path(
    of element: any SVGDrawableElement, context: ResolveContext, guard references: ReferenceGuard
  ) async -> CGPath? {
    switch element {
    case let image as SVGImageElement:
      return await imageRect(of: image, context: context).map { CGPath(rect: $0, transform: nil) }
    case let shape as any ShapeGeometry:
      return shape.path(in: context)
    case let use as SVGUseElement:
      // An element with display none isn't rendered, also where a use element references it.
      let path = await withReferencedElement(of: use, context: context, guard: references) { referenced in
        referenced.element.display == CSSDisplay.none
          ? nil
          : await referenced.builder.path(
            of: referenced.element, context: referenced.context.styled(by: referenced.element),
            guard: referenced.references)
      }
      var translation = translation(of: use, context: context)
      return path.flatMap { $0 }.flatMap { $0.copy(using: &translation) }
    default:
      // Groups, viewports and elements that aren't rendered, such as `<defs>`, `<mask>` and `<pattern>`, have no
      // shape.
      return nil
    }
  }

  /// The transform of an element about its transform origin, in a context styled by the element.
  ///
  /// - Parameter frame: The bounds of the element, if they're known.
  func transform(
    of element: any SVGDrawableElement, context: ResolveContext, frame: CGRect?, guard references: ReferenceGuard
  ) async -> CGAffineTransform {
    if let svg = element as? SVGSVGElement, svg.base.elementID == base.root?.base.elementID {
      return context.transform(of: svg.style, box: rootBox(of: svg, context: context))
    }
    let transform = await transform(of: element.style, context: context) { box in
      await referenceBox(box, of: element, context: context, frame: frame, guard: references)
    }
    // The motion of `<animateMotion>` applies after the transform, in the coordinates of the parent.
    return transform.concatenating(element.style.motion)
  }

  /// The reference box of an element for transforms and basic shapes, in a context styled by the element.
  ///
  /// - Parameter frame: The bounds of the element, if they're known, which are its `fill-box`.
  func referenceBox(
    _ box: TransformBox, of element: any SVGDrawableElement, context: ResolveContext, frame: CGRect?,
    guard references: ReferenceGuard
  ) async -> CGRect {
    // The box of `view-box` starts at the origin of user space, also for a `viewBox` that doesn't.
    if box == .viewBox { return CGRect(origin: .zero, size: context.viewBoxSize) }
    if box == .fillBox || box == .contentBox, let frame { return frame }
    let path = await path(of: element, context: context, guard: references)
    return await self.frame(
      of: element, context: context, path: path, includesStroke: box == .strokeBox || box == .borderBox,
      guard: references)
  }

  /// The transform of computed values about their transform origin.
  ///
  /// - Parameter reference: The reference box of the element for `fill-box` or `stroke-box`, which is found only for
  ///   a transform that isn't `none`.
  func transform(
    of style: ComputedStyle, context: ResolveContext, reference: (TransformBox) async -> CGRect
  ) async -> CGAffineTransform {
    guard !style.transform.functions.isEmpty else { return .identity }
    // The box of `view-box` starts at the origin of user space, also for a `viewBox` that doesn't.
    let box =
      style.transformBox == .viewBox ? CGRect(origin: .zero, size: context.viewBoxSize) : await reference(style.transformBox)
    return context.transform(of: style, box: box)
  }

  /// The box of CSS layout of the root element, which is the reference box of its transform for every
  /// `transform-box`: its viewport, in the coordinates that the view or the `<image>` element places it in. Its
  /// transform applies outside the transform of its view box.
  private func rootBox(of svg: SVGSVGElement, context: ResolveContext) -> CGRect {
    if imageFit != nil { return viewPort }
    let (width, height) = rootSize(of: svg, context: context)
    return CGRect(x: 0, y: 0, width: width, height: height)
  }

  /// The size of the root element in the view. Without a view box, it's the box that ``SVGSVGElement/getViewBox(size:)``
  /// finds, whose percentages and viewport units are of the view, since its content is in that box: resolving them in
  /// the content would make them a part of themselves.
  func rootSize(of svg: SVGSVGElement, context: ResolveContext) -> (width: CGFloat, height: CGFloat) {
    if svg.viewBox == nil {
      let box = svg.getViewBox(size: viewPort.size)
      return (box.width, box.height)
    }
    let size = svg.outermostSize { length, mode in length.value(context: context, mode: mode) }
    return (size.width, size.height)
  }

  /// The bounds that units relative to an element use, in a context styled by the element.
  ///
  /// - Parameter includesStroke: Whether the bounds are the stroke bounding box, which includes the strokes without
  ///   their dashes, instead of the object bounding box.
  func frame(
    of element: any SVGDrawableElement, context: ResolveContext, path: CGPath?, includesStroke: Bool = false,
    guard references: ReferenceGuard
  ) async -> CGRect {
    switch element {
    case let shape as any ShapeGeometry:
      let frame = shape.frame(in: context, path: path)
      // The bounds don't depend on what the stroke is painted with.
      guard includesStroke, !(shape is SVGTextElement), let path,
        let stroke = strokeStyle(of: shape, context: context, paint: .color(CGColor.opaqueBlack))
      else { return frame }
      let strokePath = path.copy(
        strokingWithWidth: stroke.width, lineCap: stroke.cap, lineJoin: stroke.join, miterLimit: stroke.miterLimit)
      return CGRectUnion(frame, strokePath.boundingBoxOfPath)
    case let group as SVGGroupElement:
      return await frame(
        of: renderedChildren(of: group), context: context, includesStroke: includesStroke, guard: references) ?? .zero
    case let svg as SVGSVGElement:
      // The bounds of the children, each with its transform, in the coordinates that the viewport is placed in.
      let (translation, layout) = viewport(
        of: svg, context: context, isRoot: svg.base.elementID == base.root?.base.elementID)
      guard let layout,
        let frame = await frame(
          of: svg.children, context: layout.context, includesStroke: includesStroke, guard: references)
      else { return .zero }
      return frame.applying(layout.viewBoxTransform.concatenating(translation))
    case let use as SVGUseElement:
      let frame = await withReferencedElement(of: use, context: context, guard: references) { referenced in
        let builder = referenced.builder
        let context = referenced.context.styled(by: referenced.element)
        return await builder.frame(
          of: referenced.element, context: context,
          path: await builder.path(of: referenced.element, context: context, guard: referenced.references),
          includesStroke: includesStroke, guard: referenced.references)
      }
      return (frame ?? .zero).applying(translation(of: use, context: context))
    default:
      return path?.boundingBoxOfPath ?? .zero
    }
  }

  /// The union of the bounds of elements, each with its transform, as the bounds of a group are, or `nil` if none of
  /// them is rendered.
  func frame(
    of children: [any SVGElement], context: ResolveContext, includesStroke: Bool = false,
    guard references: ReferenceGuard
  ) async -> CGRect? {
    var rect: CGRect?
    for child in children {
      guard let child = child as? (any SVGDrawableElement), child.base.passesConditions else { continue }
      if case .none = child.display ?? .inline {
        continue
      }
      let context = context.styled(by: child)
      let childPath = await self.path(of: child, context: context, guard: references)
      let childFrame = await frame(
        of: child, context: context, path: childPath, includesStroke: includesStroke, guard: references)
      let transform = await transform(
        of: child, context: context, frame: includesStroke ? nil : childFrame, guard: references)
      let transformed = childFrame.applying(transform)
      rect = rect.map { CGRectUnion($0, transformed) } ?? transformed
    }
    return rect
  }

  // MARK: - Paint

  /// The paint of the fill of an element, or `nil` if it paints nothing.
  func fillPaint(
    of element: any SVGDrawableElement, path: CGPath, context: ResolveContext, mode: DrawMode,
    guard references: ReferenceGuard, instance: [ElementID]
  ) async -> FillPaint? {
    await paint(
      element.style.fill, opacity: element.style.fillOpacity, of: element, path: path, context: context, mode: mode,
      guard: references, instance: instance)
  }

  /// What a value of `fill` or `stroke` paints with, or `nil` if it paints nothing. The units of a paint server
  /// are the bounds of the element without its stroke, for its fill and its stroke alike.
  ///
  /// - Parameter knownFrame: The bounds of the element, if they're known, such as the bounds of a context element,
  ///   which can't be found again inside the `<use>` element that is the context element.
  private func paint(
    _ value: Paint, opacity: CGFloat, of element: any SVGDrawableElement, path: CGPath, context: ResolveContext,
    mode: DrawMode, guard references: ReferenceGuard, instance: [ElementID], frame knownFrame: CGRect? = nil
  ) async -> FillPaint? {
    if let channel = context.contextPaint?.channel(for: value) {
      return await paint(channel, opacity: opacity, of: element, mode: mode, guard: references, instance: instance)
    }
    let style = element.style
    switch style.resolved(value) {
    case .none:
      return nil
    case .contextFill, .contextStroke:
      // Without a context element, or with one whose paint is `none`, nothing is painted.
      return nil
    case .color(let color):
      // A color that isn't known, such as a misspelled name, paints nothing.
      return color.toCGColor(opacity: opacity).map { .color($0) }
    case .url(let id, let fallback):
      // An element without width or height has no bounding box for a paint server with objectBoundingBox units,
      // which paints the fallback instead.
      let bounds = path.boundingBoxOfPath
      let isEmpty = bounds.width == 0 || bounds.height == 0
      let fallbackPaint: FillPaint? =
        if case .color(let color)? = fallback { color.toCGColor(opacity: opacity).map { .color($0) } } else { nil }
      // A paint that the copy of an element of another document inherits from the `<use>` element that shows it
      // names a paint server of the document of the `<use>` element.
      let owner = owner(ofReference: id)
      if owner.id != id {
        return await owner.builder.paint(
          .url(owner.id, fallback: fallback), opacity: opacity, of: element, path: path,
          context: context.with(base: owner.builder.base), mode: mode, guard: references, instance: instance,
          frame: knownFrame)
      }
      if let server = base.pservers[id] {
        // Display doesn't apply to paint servers, which are never rendered themselves.
        let gradient = gradientPaint(of: server, context: context, opacity: opacity)
        if isEmpty, gradient?.units == .objectBoundingBox { return fallbackPaint }
        // A gradient that its transform makes flat can't be used, as a pattern can't, and paints the fallback.
        if let gradient, !gradient.transform.isInvertible { return fallbackPaint }
        return .gradient(gradient)
      } else if let pattern = base.patterns[id] {
        // A cycle of patterns stops the pattern, which paints black.
        var references = references
        if references.insert(pattern: id) {
          let merged = mergedPattern(pattern, guard: references).pattern
          if isEmpty,
            merged.patternUnits ?? .objectBoundingBox == .objectBoundingBox
              || merged.patternContentUnits == .objectBoundingBox
          {
            return fallbackPaint
          }
          let frame =
            if let knownFrame {
              knownFrame
            } else {
              await frame(of: element, context: context, path: path, guard: references)
            }
          // A pattern without width or height, such as one that references nothing for them, paints the fallback.
          let size = merged.size(frame: frame, context: context)
          guard size.width > 0, size.height > 0 else { return fallbackPaint }
          // A pattern that its transform makes flat, such as `scale(0)`, can't be used, and paints the fallback, as
          // browsers paint it.
          let transform = merged.patternTransform?.matrix(box: context.viewBoxSize, context: context) ?? .identity
          guard transform.isInvertible else { return fallbackPaint }
          return .pattern(
            await patternPaint(
              pattern, frame: frame, opacity: opacity, context: context, mode: mode, guard: references,
              instance: instance + [element.base.elementID]))
        }
        return .color(CGColor.opaqueBlack)
      }
      // A reference to an element that doesn't exist or isn't a paint server paints the fallback, or nothing.
      return fallbackPaint
    case .currentColor, .expression:
      preconditionFailure("currentColor is resolved")
    }
  }

  /// The context in the user space that the transform of an element establishes, where a context paint is placed.
  /// The callers look for a context paint first, which most contexts don't have, so that they don't make an
  /// asynchronous call for nothing.
  ///
  /// - Parameter transform: The transform of the element, or `nil` for one drawn as the source of its filter, which
  ///   moves the result instead, and whose transform is found if there is a context paint.
  func entering(
    _ transform: CGAffineTransform?, of element: any SVGDrawableElement, context: ResolveContext, frame: CGRect?,
    guard references: ReferenceGuard
  ) async -> ResolveContext {
    guard context.tracksPlacement else { return context }
    if let transform { return context.entering(transform) }
    return context.entering(await self.transform(of: element, context: context, frame: frame, guard: references))
  }

  /// What `context-fill` or `context-stroke` paints with, or `nil` if it paints nothing: the paint of the context
  /// element, with `currentcolor` as the color of the painted element, and the opacity of the painted element. A
  /// gradient or a pattern paints in the user space and the bounding box of the context element.
  private func paint(
    _ channel: ContextPaint.Channel, opacity: CGFloat, of element: any SVGDrawableElement, mode: DrawMode,
    guard references: ReferenceGuard, instance: [ElementID]
  ) async -> FillPaint? {
    let source = channel.source
    let value = element.style.resolved(source.value)
    guard value.isServer else {
      if case .color(let color) = value { return color.toCGColor(opacity: opacity).map { .color($0) } }
      return nil
    }
    let painted = await source.builder.paint(
      value, opacity: opacity, of: source.element, path: CGPath(rect: source.frame, transform: nil),
      context: source.context, mode: mode, guard: references, instance: instance, frame: source.frame)
    // The fallback color paints as it is.
    guard let painted, !painted.isColor else { return painted }
    return .context(painted, frame: source.frame, transform: channel.fromContext)
  }

  /// Whether a value of `fill` or `stroke` is `none`, or `context-fill` or `context-stroke` where the context
  /// element doesn't paint, or there is no context element.
  func isNone(_ value: Paint, in context: ResolveContext) -> Bool {
    switch value {
    case .none: true
    case .contextFill, .contextStroke: context.contextPaint?.channel(for: value) == nil
    default: false
    }
  }

  /// The gradient with the attributes of the gradients that it references, which it doesn't have.
  ///
  /// A reference to a gradient that's already been followed ends the references, and the gradient has the
  /// attributes of the ones before it.
  private func gradientPaint(
    of server: any SVGGradientServer, context: ResolveContext, opacity: CGFloat
  ) -> GradientPaint? {
    var merged = server
    var followed: Set<String> = server.id.map { [$0] } ?? []
    while let id = merged.parentId, followed.insert(id).inserted, let parent = base.pservers[id] {
      merged = merged.merged(other: parent)
    }
    return merged.paint(context: context, opacity: opacity)
  }

  /// The image of an `<image>` element placed in its rectangle by its `preserveAspectRatio`, or `nil` if its data
  /// isn't an image, or is an SVG image deeper in SVG images than the ones that are drawn.
  ///
  /// The data is a data URL, or a file that the loader reads. It's decoded as a bitmap, or else parsed as an SVG
  /// image: a document of its own, which shows its animations at the time of the timeline of the document, and can't
  /// reference anything outside it.
  private func imagePaint(of element: SVGImageElement, in rect: CGRect) async -> ImagePaint? {
    guard let image = await loadedImage(of: element) else { return nil }
    let clips =
      switch element.style.overflow {
      case .visible, .auto: false
      default: true
      }
    return await imagePaint(
      image: image, preserveAspectRatio: element.preserveAspectRatio, clips: clips,
      interpolates: element.style.imageRendering.interpolates, orientation: element.style.imageOrientation, in: rect)
  }

  /// An image of data, a bitmap or an SVG image, placed in a rectangle by its `preserveAspectRatio`, or `nil` if the
  /// data isn't an image.
  ///
  /// A bitmap is drawn in the orientation that its metadata gives, whatever `image-orientation` is, as Chrome and
  /// Firefox draw the image of a `feImage`.
  ///
  /// - Parameters:
  ///   - clips: Whether the rectangle clips the image where it overflows the rectangle.
  ///   - interpolates: Whether a bitmap is interpolated where it's scaled.
  func imagePaint(
    data: Data, preserveAspectRatio: PreserveAspectRatio, clips: Bool, interpolates: Bool, in rect: CGRect
  ) async -> ImagePaint? {
    guard let image = loadImage(data: data, fragment: nil) else { return nil }
    return await imagePaint(
      image: image, preserveAspectRatio: preserveAspectRatio, clips: clips, interpolates: interpolates,
      orientation: .fromImage, in: rect)
  }

  /// An image, a bitmap or an SVG image, placed in a rectangle by its `preserveAspectRatio`, or `nil` if an SVG image
  /// has no view box with an area.
  ///
  /// - Parameter orientation: Whether a bitmap is drawn in the orientation that its metadata gives.
  private func imagePaint(
    image: LoadedImage, preserveAspectRatio: PreserveAspectRatio, clips: Bool, interpolates: Bool,
    orientation: ImageOrientation, in rect: CGRect
  ) async -> ImagePaint? {
    let content: ImageContent
    let viewBox: CGRect
    var animationEnd: Double?
    switch image.content {
    case .bitmap(let bitmap, let imageOrientation):
      let turn = orientation == .fromImage ? imageOrientation : .up
      content = .bitmap(bitmap, orientation: turn)
      viewBox = CGRect(origin: .zero, size: LoadedImage.size(of: bitmap, in: turn))
    case .document(let untimed, let end):
      // The image shows its animations at the time of the timeline of the document.
      let document = untimed.isAnimated ? untimed.at(time: time) : untimed
      guard let svg = document.root else { return nil }
      let builder = RenderTreeBuilder(
        base: document, viewPort: rect, scale: scale, reusing: .init(), changed: nil, resources: .none,
        imageFit: preserveAspectRatio, imageViewBox: image.viewBox, imageDepth: imageDepth + 1, time: time,
        imageDocuments: imageDocuments)
      let context = ResolveContext(
        base: document, viewPort: rect, scale: scale, viewBox: CGRect(origin: .zero, size: rect.size))
      guard
        let node = await builder.node(of: svg, context: context, mode: .root, guard: ReferenceGuard(), instance: [])
      else { return nil }
      content = .document(node)
      // The image changes while its animations or the ones of the images in it do.
      if untimed.isAnimated || !builder.animatedImages.hosts.isEmpty {
        animationEnd = max(untimed.isAnimated ? end : 0, builder.animatedImages.end)
      }
      // The image is placed by its natural aspect ratio, with its view box stretched to it.
      guard builder.viewBoxOfImage(svg).width > 0, builder.viewBoxOfImage(svg).height > 0 else { return nil }
      viewBox = builder.naturalBoxOfImage(svg)
    }
    let placed = viewBox.applying(preserveAspectRatio.getTransform(viewBox: viewBox, size: rect.size))
      .offsetBy(dx: rect.minX, dy: rect.minY)
    let clip: CGRect? = clips && !rect.contains(placed) ? rect : nil
    return ImagePaint(
      content: content, rect: placed, clip: clip, interpolates: interpolates, animationEnd: animationEnd)
  }

  /// The view box of the root element of an SVG image: the one of the `<view>` that the URL of the image names, its
  /// own, or the box of its width and height if it has none. The percentages of the width and the height are of the
  /// rectangle of the `<image>` element.
  private func viewBoxOfImage(_ svg: SVGSVGElement) -> CGRect {
    imageViewBox ?? svg.getViewBox(size: viewPort.size)
  }

  /// The box of the natural aspect ratio of an SVG image, which the `preserveAspectRatio` of the `<image>` element
  /// places in its rectangle: the box of the `width` and the `height` of the root element where both are absolute
  /// lengths and their ratio differs from that of the view box, and the view box otherwise, as SVG 2 defines the
  /// natural aspect ratio.
  private func naturalBoxOfImage(_ svg: SVGSVGElement) -> CGRect {
    let viewBox = viewBoxOfImage(svg)
    guard let size = svg.naturalSize, viewBox.width > 0, viewBox.height > 0,
      abs(size.width / size.height - viewBox.width / viewBox.height) > 1e-9 * (viewBox.width / viewBox.height)
    else { return viewBox }
    return CGRect(origin: .zero, size: size)
  }

  /// The stroke of an element, or `nil` if it paints none.
  private func stroke(
    of element: any SVGDrawableElement, path: CGPath, context: ResolveContext, mode: DrawMode,
    guard references: ReferenceGuard, instance: [ElementID]
  ) async -> StrokeStyle? {
    let style = element.style
    guard
      let paint = await paint(
        style.stroke, opacity: style.strokeOpacity, of: element, path: path, context: context, mode: mode,
        guard: references, instance: instance)
    else { return nil }
    return strokeStyle(of: element, context: context, paint: paint, path: path)
  }

  /// The stroke of an element with what it's painted with, or `nil` if the element has no stroke.
  ///
  /// A stroke with `vector-effect: non-scaling-stroke` is outlined in the coordinates of the view, where it's as wide
  /// as its `stroke-width` and its dashes are as long as they're given, and the outline is placed back in the user
  /// space, as SVG 2 strokes it in the host coordinate space. Where the context doesn't know where the user space is
  /// in the view, as in the content of a clip path, a mask or a pattern, it's stroked as any other stroke.
  ///
  /// - Parameter path: The path that the stroke follows, which a stroke that doesn't scale is outlined along, or
  ///   `nil` if only the width is needed.
  private func strokeStyle(
    of element: any SVGDrawableElement, context: ResolveContext, paint: FillPaint, path: CGPath? = nil
  ) -> StrokeStyle? {
    let style = element.style
    if isNone(style.stroke, in: context) { return nil }
    let dashing = dashes(of: element, context: context)
    let stroke = StrokeStyle(
      paint: paint,
      dashes: dashing?.lengths,
      dashOffset: dashing?.phase ?? style.strokeDashoffset.value(context: context, mode: .other),
      width: style.strokeWidth.value(context: context, mode: .other),
      cap: style.strokeLinecap,
      join: style.strokeLinejoin,
      miterLimit: style.strokeMiterlimit)
    guard style.vectorEffect == .nonScalingStroke, let host = context.hostSpace else { return stroke }
    // A user space that the view flattens shows no stroke.
    guard host.transform.isInvertible else { return nil }
    let outline = path.flatMap { stroke.width > 0 ? Self.outline(of: $0, stroke: stroke, in: host.transform) : nil }
    return StrokeStyle(
      paint: stroke.paint, dashes: stroke.dashes, dashOffset: stroke.dashOffset, width: stroke.width / host.scale,
      cap: stroke.cap, join: stroke.join, miterLimit: stroke.miterLimit, outline: outline.map(RenderPath.init))
  }

  /// The dashes of the stroke of an element and the distance into them that the stroke starts at, or `nil` if the
  /// stroke isn't dashed: no dash is longer than 0.
  ///
  /// The `pathLength` of a shape scales them by the length of its path over the `pathLength`. A `pathLength` of 0
  /// scales them infinitely, as SVG 2 specifies: a dash longer than 0 becomes infinite, and one of 0 stays 0, so the
  /// stroke is solid if its first dash is longer than 0, and is otherwise only the dash of 0 at the start of the path,
  /// which only its caps show, as Chrome draws it.
  private func dashes(
    of element: any SVGDrawableElement, context: ResolveContext
  ) -> (lengths: [CGFloat], phase: CGFloat)? {
    let style = element.style
    var lengths = style.strokeDasharray.map { $0.value(context: context, mode: .other) }
    guard lengths.contains(where: { $0 > 0 }) else { return nil }
    var phase = style.strokeDashoffset.value(context: context, mode: .other)
    if let pathLength = authorPathLength(of: element), let shape = element as? any ShapeGeometry {
      let length = PathMeasure(shape.markerPath(in: context) ?? PathData(commands: [])).length
      guard length > 0 else { return (lengths, phase) }
      if pathLength == 0 {
        // A gap longer than the path ends the stroke after the dash of 0.
        guard lengths[0] == 0 else { return nil }
        return ([0, length + 1], 0)
      }
      let scale = length / pathLength
      lengths = lengths.map { $0 * scale }
      phase *= scale
    }
    return (lengths, phase)
  }

  /// The outline of a stroke along a path, made in the coordinates of a transform from the user space and placed
  /// back in the user space, or `nil` if the path can't be placed there.
  private static func outline(of path: CGPath, stroke: StrokeStyle, in host: CGAffineTransform) -> CGPath? {
    var toHost = host
    guard let placed = (stroke.cap == .square ? path.squareCapped : path).copy(using: &toHost) else { return nil }
    var outline = placed
    if let dashes = stroke.dashes {
      outline = outline.copy(dashingWithPhase: stroke.dashOffset, lengths: dashes)
    }
    outline = outline.copy(
      strokingWithWidth: stroke.width, lineCap: stroke.cap, lineJoin: stroke.join, miterLimit: stroke.miterLimit)
    var toUser = host.inverted()
    return outline.copy(using: &toUser)
  }

  /// Where an element is hit, in a context styled by the element: its fill, and its stroke with its dashes, caps and
  /// joins, also where its paints are `none` or it's hidden, which `pointer-events` can target.
  ///
  /// - Parameters:
  ///   - fill: The area of the fill, which is the cells of the glyphs of text.
  ///   - stroked: The path that the stroke follows.
  ///   - strokeOutline: The outline of a stroke that doesn't scale, which is hit as it's painted, or `nil` to outline
  ///     the stroke in the user space.
  ///   - isCells: Whether the fill is the cells of glyphs, where both the fill and the stroke are hit.
  private func hitArea(
    of element: any SVGDrawableElement, fill: CGPath, stroked: CGPath, strokeOutline: CGPath? = nil, frame: CGRect,
    isCells: Bool, context: ResolveContext
  ) -> HitArea {
    let style = element.style
    let width = style.strokeWidth.value(context: context, mode: .other)
    var stroke: RenderPath?
    if let strokeOutline, !isCells {
      stroke = RenderPath(strokeOutline)
    } else if width > 0, !isCells {
      var outline = stroked
      if let dashing = dashes(of: element, context: context) {
        outline = outline.copy(dashingWithPhase: dashing.phase, lengths: dashing.lengths)
      }
      stroke = RenderPath(
        outline.copy(
          strokingWithWidth: width, lineCap: style.strokeLinecap, lineJoin: style.strokeLinejoin,
          miterLimit: style.strokeMiterlimit))
    }
    let fillsPainted = isNone(style.fill, in: context) ? element is SVGImageElement : true
    let strokesPainted = !isNone(style.stroke, in: context)
    return HitArea(
      pointerEvents: style.pointerEvents, isVisible: style.visibility == .visible, fillsPainted: fillsPainted,
      strokesPainted: strokesPainted, fill: RenderPath(fill), fillRule: isCells ? .fill : element.pathFillRule,
      stroke: stroke, bounds: frame, isCells: isCells)
  }
}
