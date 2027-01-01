import CoreGraphics
import Foundation
import Testing

@testable import SVGCore

@Suite("Render tree")
struct RenderTreeBuilderTests {
  /// The render tree of a document rendered into a rectangle of 20 by 20 at a scale of 1, at the time in seconds.
  ///
  /// - Parameters:
  ///   - attributes: More attributes of the root `<svg>` element.
  ///   - languages: The languages of the user, which `systemLanguage` matches.
  private func renderTree(
    _ content: String, at time: Double = 0, attributes: String = "", languages: [String] = ["en-US"]
  ) async throws -> RenderTree {
    let svg =
      #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20" "# + attributes + ">" + content + "</svg>"
    let base = SVGParser.parse(data: Data(svg.utf8), languages: languages).at(time: time)
    let builder = RenderTreeBuilder(base: base, viewPort: CGRect(x: 0, y: 0, width: 20, height: 20), scale: 1)
    return try #require(
      await builder.build(
        fit: ContentFit(
          preserveAspectRatio: PreserveAspectRatio(xAlign: .mid, yAlign: .mid, option: .meet))))
  }

  /// The children of the root `<svg>` element.
  private func children(of tree: RenderTree) throws -> [RenderNode] {
    let viewport = try #require(tree.root?.viewport, "The root isn't a viewport")
    return try #require(viewport.content).children
  }

  private func use(_ node: RenderNode, sourceLocation: SourceLocation = #_sourceLocation) throws -> UseNode {
    try #require(node.use, "The node isn't a use element: \(node)", sourceLocation: sourceLocation)
  }

  private func shape(_ node: RenderNode?, sourceLocation: SourceLocation = #_sourceLocation) throws -> ShapeNode {
    try #require(node?.shape, "The node isn't a shape: \(String(describing: node))", sourceLocation: sourceLocation)
  }

  @Test("a symbol isn't drawn itself, and a use element shows it in a viewport of its size and with its opacity")
  func symbolViewport() async throws {
    let tree = try await renderTree(
      ##"""
      <symbol id="s" viewBox="0 0 10 10" opacity="0.5" transform="skewX(30)"><rect width="10" height="10"/></symbol>
      <use href="#s" width="5" height="5" opacity="0.8"/>
      """##)
    let nodes = try children(of: tree)
    #expect(nodes.count == 1)
    let use = try use(try #require(nodes.first))
    #expect(use.instance?.opacity == 0.8)
    let viewport = try #require(use.instance?.content?.viewport, "The use element doesn't show a viewport")
    let content = try #require(viewport.content)
    #expect(viewport.opacity == 0.5)
    // A symbol has no transform of its own.
    #expect(viewport.transform == .identity)
    #expect(content.viewBoxTransform == CGAffineTransform(scaleX: 0.5, y: 0.5))
    // A symbol hides its overflow, as a nested svg element does.
    #expect(content.overflowClip == CGRect(x: 0, y: 0, width: 10, height: 10))
  }

  @Test("x and y move a nested svg element, and not the root element, which the view places")
  func rootPosition() async throws {
    let tree = try await renderTree(
      #"<svg x="5" y="5" width="10" height="10"><rect width="10" height="10"/></svg>"#, attributes: #"x="3" y="3""#)
    let root = try #require(tree.root?.viewport, "The root isn't a viewport")
    let nested = try #require(try children(of: tree).first?.viewport, "The child isn't a viewport")
    #expect(root.translation == .identity)
    #expect(nested.translation == CGAffineTransform(translationX: 5, y: 5))
  }

  @Test("the size of the root element that a style sheet sets in viewport units is a part of the view")
  func rootSizeInViewportUnits() async throws {
    // The view is 20 by 20, so the root element is 2 by 4, and its view box of 20 by 20 is scaled to fit.
    let tree = try await renderTree(#"<rect width="20" height="20"/>"#, attributes: #"style="width: 10vw; height: 20vh""#)
    let root = try #require(tree.root?.viewport, "The root isn't a viewport")
    let content = try #require(root.content)
    #expect(content.viewBoxTransform.a == 0.1 && content.viewBoxTransform.d == 0.1)
  }

  @Test(
    "a root element without a view box sized in viewport units or percentages shows a part of the view",
    arguments: [#"style="width: 10vw; height: 10vh""#, #"width="10%" height="10%""#])
  func rootSizeOfViewWithoutViewBox(attributes: String) async throws {
    let svg = #"<svg xmlns="http://www.w3.org/2000/svg" "# + attributes + #"><rect width="100%" height="100%"/></svg>"#
    let base = SVGParser.parse(data: Data(svg.utf8), languages: ["en-US"])
    let builder = RenderTreeBuilder(base: base, viewPort: CGRect(x: 0, y: 0, width: 200, height: 100), scale: 1)
    let tree = try #require(
      await builder.build(
        fit: ContentFit(
          preserveAspectRatio: PreserveAspectRatio(xAlign: .min, yAlign: .min, option: .meet))))
    let rect = try #require(try shape(try children(of: tree).first).geometry).frame
    #expect(rect == CGRect(x: 0, y: 0, width: 20, height: 10))
  }

  @Test("style sheets don't set the position and the size of nested svg elements, which are attributes")
  func nestedViewportIgnoresStyles() async throws {
    let tree = try await renderTree(
      #"<style>svg svg { width: 50px; height: 50px; x: 3px }</style><svg x="1" width="5" height="6" style="y: 2px"/>"#)
    let nested = try #require(try children(of: tree).last?.viewport, "The child isn't a viewport")
    #expect(nested.translation == CGAffineTransform(translationX: 1, y: 0))
    #expect(nested.content?.overflowClip == CGRect(x: 0, y: 0, width: 5, height: 6))
  }

  @Test(
    "the intrinsic size of the root element is its absolute width and height, and otherwise the default size of an image",
    arguments: [
      // A view box alone fits its ratio in 300 × 150, as Chrome and Safari size the document in an img element.
      (#"viewBox="0 0 24 24""#, CGSize(width: 150, height: 150)),
      (#"viewBox="0 0 200 100""#, CGSize(width: 300, height: 150)),
      (#"viewBox="0 0 100 200""#, CGSize(width: 75, height: 150)),
      ("", CGSize(width: 300, height: 150)),
      // Percentages and viewport units aren't sizes, which no view gives yet.
      (#"width="50%" viewBox="0 0 24 24""#, CGSize(width: 150, height: 150)),
      (#"width="50%" height="50%""#, CGSize(width: 300, height: 150)),
      (#"style="width: 10vw; height: 20px""#, CGSize(width: 300, height: 20)),
      // One size takes the other one from the ratio, or from the default size without one.
      (#"width="60" viewBox="0 0 20 10""#, CGSize(width: 60, height: 30)),
      (#"width="60""#, CGSize(width: 60, height: 150)),
      (#"width="60" height="40" viewBox="0 0 20 10""#, CGSize(width: 60, height: 40)),
      (#"width="60" height="40""#, CGSize(width: 60, height: 40)),
    ])
  func intrinsicSize(attributes: String, size: CGSize) throws {
    let svg = #"<svg xmlns="http://www.w3.org/2000/svg" \#(attributes)/>"#
    let root = try #require(SVGParser.parse(data: Data(svg.utf8)).root)
    #expect(root.size == size)
  }

  /// The transform of a rotation by 90 degrees about a point.
  private static func rotation(about x: CGFloat, _ y: CGFloat) -> CGAffineTransform {
    CGAffineTransform(translationX: -x, y: -y).concatenating(CGAffineTransform(rotationAngle: .pi / 2))
      .concatenating(CGAffineTransform(translationX: x, y: y))
  }

  /// Attributes of the root element of 40 by 20, and its transform, about the center of its viewport if the transform
  /// origin isn't declared, in the coordinates outside its view box.
  private static let rootTransforms: [(String, CGAffineTransform)] = [
    (#"transform="rotate(90)""#, rotation(about: 20, 10)),
    (#"transform="rotate(90)" transform-origin="0 0""#, CGAffineTransform(rotationAngle: .pi / 2)),
    (#"style="transform: rotate(90deg); transform-origin: 100% 0""#, rotation(about: 40, 0)),
    (#"transform="rotate(90)" transform-box="fill-box""#, rotation(about: 20, 10)),
    (#"style="transform: translate(50%, 10px)""#, CGAffineTransform(translationX: 20, y: 10)),
  ]

  @Test("the transform of the root element applies about the center of its viewport", arguments: rootTransforms)
  func rootTransform(attributes: String, transform: CGAffineTransform) async throws {
    let tree = try await renderTree(
      #"<svg width="10" height="10" transform="rotate(90)"/>"#, attributes: #"width="40" height="20" "# + attributes)
    let root = try #require(tree.root?.viewport, "The root isn't a viewport")
    let nested = try #require(try children(of: tree).first?.viewport, "The child isn't a viewport")
    expectClose(root.transform, transform)
    // The transform of a nested svg element applies about the origin of its user space.
    expectClose(nested.transform, CGAffineTransform(rotationAngle: .pi / 2))
  }

  @Test("a style sheet sets the transform origin of the root element")
  func rootTransformOriginInStyleSheet() async throws {
    let tree = try await renderTree(
      "<style>svg { transform-origin: 0 0 }</style>", attributes: #"width="40" height="20" transform="rotate(90)""#)
    let root = try #require(tree.root?.viewport, "The root isn't a viewport")
    expectClose(root.transform, CGAffineTransform(rotationAngle: .pi / 2))
  }

  @Test(
    "the filter of the root element applies inside its viewBox and its transform, which its source doesn't apply again"
  )
  func rootTransformWithFilter() async throws {
    let tree = try await renderTree(
      #"<filter id="f"><feOffset dx="1"/></filter><rect width="10" height="10"/>"#,
      attributes: #"width="40" height="20" transform="rotate(90)" filter="url(#f)""#)
    let filtered = try #require(tree.root?.filtered, "The root isn't filtered")
    let source = try #require(filtered.source?.viewport, "The source isn't a viewport")
    // The viewBox of 20 by 20 is centered in the viewport of 40 by 20.
    expectClose(filtered.transform, CGAffineTransform(translationX: 10, y: 0).concatenating(Self.rotation(about: 20, 10)))
    #expect(source.transform == .identity)
    #expect(source.content?.viewBoxTransform == .identity)
  }

  @Test(
    "an svg element that a use element shows transforms about the center of its viewport, unless it declares an origin"
  )
  func useSVGTransformOrigin() async throws {
    let tree = try await renderTree(
      ##"<defs><svg id="s" width="4" height="4" transform="scale(2)"><rect width="4" height="4"/></svg>"##
        + ##"<svg id="t" width="4" height="4" transform="scale(2)" transform-origin="0 0"><rect width="4" height="4"/></svg></defs>"##
        + ##"<use href="#s"/><use href="#t"/><svg width="4" height="4" transform="scale(2)"><rect width="4" height="4"/></svg>"##)
    let nodes = try children(of: tree)
    func viewportTransform(_ node: RenderNode) -> CGAffineTransform? {
      switch node {
      case .use(let use):
        guard case .viewport(let viewport) = use.instance?.content else { return nil }
        return viewport.transform
      case .viewport(let viewport):
        return viewport.transform
      default:
        return nil
      }
    }
    #expect(nodes.count == 4)
    // The viewport of the document is 20 by 20, whose center is 10, 10.
    #expect(viewportTransform(nodes[1]) == CGAffineTransform(a: 2, b: 0, c: 0, d: 2, tx: -10, ty: -10))
    #expect(viewportTransform(nodes[2]) == CGAffineTransform(scaleX: 2, y: 2))
    // An svg element in the document has a parent, so its origin is 0 0.
    #expect(viewportTransform(nodes[3]) == CGAffineTransform(scaleX: 2, y: 2))
  }

  /// Attributes of an image of 2 by 1 in a rectangle of 10 by 10 at 5, 5, where the image is drawn, and the rectangle
  /// that clips it.
  private static let imagePlacements: [(String, CGRect, CGRect?)] = [
    ("", CGRect(x: 5, y: 7.5, width: 10, height: 5), nil),
    (#"preserveAspectRatio="xMaxYMax""#, CGRect(x: 5, y: 10, width: 10, height: 5), nil),
    (#"preserveAspectRatio="none""#, CGRect(x: 5, y: 5, width: 10, height: 10), nil),
    (
      #"preserveAspectRatio="xMinYMin slice""#, CGRect(x: 5, y: 5, width: 20, height: 10),
      CGRect(x: 5, y: 5, width: 10, height: 10)
    ),
    (#"preserveAspectRatio="xMinYMin slice" overflow="visible""#, CGRect(x: 5, y: 5, width: 20, height: 10), nil),
  ]

  @Test("an image is placed in its rectangle by its preserveAspectRatio, and clipped there", arguments: imagePlacements)
  func imagePlacement(attributes: String, rect: CGRect, clip: CGRect?) async throws {
    let png = "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAYAAAD0In+KAAAADklEQVR4nGP4z8DwH4QBEfcD/ePF9e8AAAAASUVORK5CYII="
    let tree = try await renderTree(
      #"<image x="5" y="5" width="10" height="10" href="data:image/png;base64,\#(png)" "# + attributes + "/>")
    let image = try #require(try shape(try children(of: tree).first).content?.image?.paint, "The image isn't decoded")
    #expect(image.rect == rect)
    #expect(image.clip == clip)
  }

  /// Content with an image, and whether the image is interpolated where it's scaled.
  private static let imageRenderings: [(String, Bool)] = [
    ("", true),
    (#"image-rendering="optimizeQuality""#, true),
    (#"image-rendering="optimizeSpeed""#, false),
    (#"image-rendering="pixelated""#, false),
    (#"style="image-rendering: crisp-edges""#, false),
    (#"image-rendering="invalid""#, true),
  ]

  @Test("image-rendering decides whether an image is interpolated", arguments: imageRenderings)
  func imageRendering(attributes: String, interpolates: Bool) async throws {
    let png = "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAYAAAD0In+KAAAADklEQVR4nGP4z8DwH4QBEfcD/ePF9e8AAAAASUVORK5CYII="
    let tree = try await renderTree(
      #"<image width="10" height="10" href="data:image/png;base64,\#(png)" "# + attributes + "/>")
    #expect(try imagePaint(of: tree).interpolates == interpolates)
  }

  @Test("image-rendering is inherited by an image")
  func imageRenderingInherited() async throws {
    let png = "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAYAAAD0In+KAAAADklEQVR4nGP4z8DwH4QBEfcD/ePF9e8AAAAASUVORK5CYII="
    let tree = try await renderTree(
      #"<g image-rendering="pixelated"><image width="10" height="10" href="data:image/png;base64,\#(png)"/></g>"#)
    let group = try group(try children(of: tree).first)
    let image = try #require(try shape(group.children.first).content?.image?.paint, "The image isn't in the group")
    #expect(!image.interpolates)
  }

  /// An `<image>` element in the rectangle of 10 by 10 at 5, 5 with an SVG image of the data, and more attributes.
  private func svgImage(_ data: String, _ attributes: String = "") -> String {
    #"<image x="5" y="5" width="10" height="10" href="\#(data)" "# + attributes + "/>"
  }

  /// The data URL of an SVG image whose view box is 2 by 1 at 1, 1, with the content, and more attributes of its root.
  private func svgImageURL(
    _ content: String = #"<rect x="1" y="1" width="2" height="1"/>"#, root attributes: String = ""
  ) -> String {
    let svg = #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="1 1 2 1" "# + attributes + ">" + content + "</svg>"
    return "data:image/svg+xml;base64," + Data(svg.utf8).base64EncodedString()
  }

  /// The image that the first child of a document shows.
  private func imagePaint(of tree: RenderTree) throws -> ImagePaint {
    try #require(try shape(try children(of: tree).first).content?.image?.paint, "The image isn't decoded")
  }

  @Test(
    "an SVG image is placed in its rectangle by the preserveAspectRatio of the image element, and clipped there",
    arguments: imagePlacements)
  func svgImagePlacement(attributes: String, rect: CGRect, clip: CGRect?) async throws {
    let image = try imagePaint(of: try await renderTree(svgImage(svgImageURL(), attributes)))
    #expect(image.rect == rect)
    #expect(image.clip == clip)
    let root = try #require(image.content.document?.viewport, "The image isn't a document")
    let content = try #require(root.content)
    // The root of the image places the corner of its view box at the corner of the rectangle where it's drawn.
    let corner = CGPoint(x: 1, y: 1).applying(content.viewBoxTransform).applying(root.translation)
    #expect(abs(corner.x - rect.minX) < 1e-9 && abs(corner.y - rect.minY) < 1e-9, "\(corner)")
    #expect(content.overflowClip == nil)
    #expect(shapes(of: content.children).count == 1)
  }

  /// Attributes of the root of an SVG image of 2 by 1, which don't change where it's placed: its
  /// `preserveAspectRatio` is ignored, and a width and a height in the ratio of its view box give the same ratio.
  private static let svgImageRoots = [
    #"preserveAspectRatio="xMinYMin""#, #"preserveAspectRatio="none""#, #"preserveAspectRatio="xMaxYMax slice""#,
    #"width="40" height="20""#, #"width="40" height="20" preserveAspectRatio="xMinYMax meet""#,
  ]

  /// The placements of an SVG image with each attribute of its root.
  private static let svgImageRootPlacements: [(String, String, CGRect, CGRect?)] = svgImageRoots.flatMap { root in
    imagePlacements.map { (root, $0.0, $0.1, $0.2) }
  }

  @Test(
    "the preserveAspectRatio of the root of an SVG image is ignored, and the image element places its view box",
    arguments: svgImageRootPlacements)
  func svgImageRootIgnored(root: String, attributes: String, rect: CGRect, clip: CGRect?) async throws {
    let image = try imagePaint(of: try await renderTree(svgImage(svgImageURL(root: root), attributes)))
    #expect(image.rect == rect)
    #expect(image.clip == clip)
    let viewport = try #require(image.content.document?.viewport, "The image isn't a document")
    let content = try #require(viewport.content)
    // The view box fills the rectangle where the image is drawn, from corner to corner.
    let transform = content.viewBoxTransform.concatenating(viewport.translation)
    let start = CGPoint(x: 1, y: 1).applying(transform)
    let end = CGPoint(x: 3, y: 2).applying(transform)
    #expect(abs(start.x - rect.minX) < 1e-9 && abs(start.y - rect.minY) < 1e-9, "\(start)")
    #expect(abs(end.x - rect.maxX) < 1e-9 && abs(end.y - rect.maxY) < 1e-9, "\(end)")
  }

  /// SVG images of the same document of 2 by 1: gzipped, and without a media type.
  private static let svgImageURLs = [
    "data:image/svg+xml;base64,H4sICAAAAAAC/2ltYWdlLnN2ZwAVy8ENgzAMBdBVrD8ANumtinPoKiVNIqVQBQszPvT+XtyPQue3r7uimv2ezO4"
      + "++WPaRuEgInwL0NGyv7ZTISQUaEaKI7+NvC1WFQFUcyvVFDPo03pXjLyAU/z/dAGZZzLZZwAAAA==",
    "data:;base64,"
      + Data(#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2 1"><rect width="2" height="1"/></svg>"#.utf8)
      .base64EncodedString(),
  ]

  @Test("an SVG image is read gzipped, or without a media type", arguments: svgImageURLs)
  func svgImageData(url: String) async throws {
    let image = try imagePaint(of: try await renderTree(svgImage(url)))
    #expect(image.rect == CGRect(x: 5, y: 7.5, width: 10, height: 5))
    try #require(image.content.document != nil, "The image isn't a document")
  }

  @Test("SVG images in SVG images are drawn three deep")
  func svgImageDepth() async throws {
    // Each image shows the next one, deeper than the images that are drawn.
    var url = svgImageURL()
    for _ in 0..<4 {
      url = svgImageURL(#"<image x="1" y="1" width="2" height="1" href="\#(url)"/>"#)
    }
    var depth = 0
    var paint: ImagePaint? = try imagePaint(of: try await renderTree(svgImage(url)))
    while let image = paint {
      depth += 1
      guard case .document(.viewport(let root)) = image.content, let first = root.content?.children.first,
        case .image(let next, _)? = try shape(first).content
      else { break }
      paint = next
    }
    #expect(depth == 3)
  }

  @Test("an unknown element isn't rendered with its content, but a use element shows an element in it")
  func unknownElementContent() async throws {
    let tree = try await renderTree(
      ##"""
      <random><rect id="r" width="10" height="10"/></random>
      <html:div xmlns:html="http://www.w3.org/1999/xhtml"><rect id="s" width="5" height="5"/></html:div>
      <use href="#r"/><use href="#s"/>
      """##)
    let nodes = try children(of: tree)
    #expect(nodes.count == 2)
    #expect(try shape(try #require(try use(nodes[0]).instance).content).geometry?.frame.width == 10)
    #expect(try shape(try #require(try use(nodes[1]).instance).content).geometry?.frame.width == 5)
  }

  @Test("unknown elements don't count as the children of filters, gradients and patterns")
  func unknownChildren() async throws {
    let tree = try await renderTree(
      ##"""
      <filter id="f"><feUnknown/></filter>
      <linearGradient id="a"><stop stop-color="blue"/><stop offset="1" stop-color="white"/></linearGradient>
      <linearGradient id="b" href="#a"><desc>A gradient with the stops of another</desc></linearGradient>
      <rect width="1" height="1" filter="url(#f)"/>
      <rect width="1" height="1" fill="url(#b)"/>
      """##)
    // A filter without primitives draws nothing, and a gradient without stops takes the ones that it references.
    let drawn = shapes(of: try children(of: tree)).filter { $0.geometry != nil }
    #expect(drawn.count == 1)
    let gradient = try #require(drawn.first?.content?.vector?.fill?.gradient, "The rect isn't filled with a gradient")
    #expect(gradient != nil, "The gradient paints nothing")
  }

  @Test("a switch element skips an unknown element with content")
  func switchUnknownChild() async throws {
    #expect(
      try await reds(#"<switch><random><rect width="1" height="1"/></random><rect width="1" height="1" fill="blue"/></switch>"#)
        == [0])
  }

  @Test("each use element makes its own copy of the content, which keeps the identity of the element")
  func useInstances() async throws {
    let tree = try await renderTree(
      ##"<defs><rect id="r" width="10" height="10"/></defs><use href="#r"/><use href="#r" x="10"/>"##)
    let nodes = try children(of: tree)
    #expect(nodes.count == 3)
    let first = try use(nodes[1])
    let second = try use(nodes[2])
    let firstShape = try shape(try #require(first.instance).content)
    let secondShape = try shape(try #require(second.instance).content)
    #expect(firstShape.id.element == secondShape.id.element)
    #expect(firstShape.id.instance == [first.id.element])
    #expect(secondShape.id.instance == [second.id.element])
    #expect(firstShape.id != secondShape.id)
    #expect(try #require(second.instance).translation == CGAffineTransform(translationX: 10, y: 0))
  }

  @Test("a use element that references an element that contains it shows nothing")
  func useCycle() async throws {
    let tree = try await renderTree(##"<g id="g"><use href="#g"/></g>"##)
    let group = try #require(try children(of: tree).first?.group, "The first child isn't a group")
    #expect(try use(try #require(group.children.first)).instance == nil)
  }

  @Test("the SMIL animations of an element apply to its copies in use elements")
  func animatedUseInstances() async throws {
    let tree = try await renderTree(
      ##"<defs><rect id="r" width="10" height="10"><set attributeName="opacity" to="0.5"/></rect></defs><use href="#r"/>"##,
      at: 1)
    let copy = try use(try #require(try children(of: tree).last))
    #expect(try shape(try #require(copy.instance).content).opacity == 0.5)
  }

  @Test("a gradient takes the stops of the gradient that it references")
  func gradientReference() async throws {
    let tree = try await renderTree(
      ##"""
      <linearGradient id="a"><stop offset="0" stop-color="lime"/><stop offset="1" stop-color="blue"/></linearGradient>
      <linearGradient id="b" href="#a" x2="0" y2="1"/>
      <rect width="20" height="20" fill="url(#b)"/>
      """##)
    let rect = try shape(try children(of: tree).last)
    let gradient = try #require(
      rect.content?.vector?.fill?.gradient??.linear, "The rectangle isn't filled with a linear gradient")
    #expect(gradient.colors.count == 2)
    #expect(gradient.locations == [0, 1])
    #expect(gradient.x2 == 0)
    #expect(gradient.y2 == 1)
  }

  @Test("a cycle of gradient references ends at the gradient that's already been followed")
  func gradientReferenceCycle() async throws {
    let tree = try await renderTree(
      ##"""
      <linearGradient id="a" href="#b"/>
      <linearGradient id="b" href="#c"><stop offset="0" stop-color="lime"/><stop offset="1" stop-color="blue"/></linearGradient>
      <linearGradient id="c" href="#a" x2="0"/>
      <rect width="20" height="20" fill="url(#c)"/>
      """##)
    let rect = try shape(try children(of: tree).last)
    let gradient = try #require(
      rect.content?.vector?.fill?.gradient??.linear, "The rectangle isn't filled with a linear gradient")
    #expect(gradient.locations == [0, 1])
    #expect(gradient.x2 == 0)
  }

  /// Stops, and the locations of the colors of the gradient with them.
  private static let stopOffsets: [(String, [CGFloat])] = [
    (#"<stop offset="-1" stop-color="lime"/><stop offset="2" stop-color="blue"/>"#, [0, 1]),
    (#"<stop offset="-10%" stop-color="lime"/><stop offset="50%" stop-color="blue"/>"#, [0, 0.5]),
    // An offset smaller than the one before it, or a missing one, which is 0, is the offset before it.
    (
      #"<stop offset="0" stop-color="red"/><stop offset="0.7" stop-color="lime"/><stop offset="0.1" stop-color="blue"/>"#,
      [0, 0.7, 0.7]
    ),
    (#"<stop offset="0.1" stop-color="red"/><stop stop-color="lime"/><stop offset="1" stop-color="blue"/>"#, [0.1, 0.1, 1]),
    // A single stop paints its color everywhere.
    (#"<stop offset="0.6" stop-color="lime"/>"#, [0, 1]),
  ]

  @Test("the offsets of stops are clamped to 0...1 and to the offset before them", arguments: stopOffsets)
  func stopLocations(stops: String, locations: [CGFloat]) async throws {
    let tree = try await renderTree(
      #"<linearGradient id="g">\#(stops)</linearGradient><rect width="20" height="20" fill="url(#g)"/>"#)
    let rect = try shape(try children(of: tree).last)
    let gradient = try #require(
      rect.content?.vector?.fill?.gradient??.linear, "The rectangle isn't filled with a linear gradient")
    #expect(gradient.locations == locations)
    #expect(gradient.colors.count == locations.count)
  }

  /// Gradients, and the transform of the gradient that the last rectangle is filled with.
  private static let gradientTransforms: [(String, CGAffineTransform)] = [
    (
      #"<linearGradient id="g" gradientTransform="translate(5 10) scale(2)"><stop stop-color="lime"/></linearGradient>"#,
      CGAffineTransform(a: 2, b: 0, c: 0, d: 2, tx: 5, ty: 10)
    ),
    (
      #"<radialGradient id="g" gradientTransform="translate(5, 10)"><stop stop-color="lime"/></radialGradient>"#,
      CGAffineTransform(translationX: 5, y: 10)
    ),
    // A gradient takes the transform of the gradient that it references, of either kind, if it has none.
    (
      ##"""
      <radialGradient id="a" gradientTransform="translate(5)"><stop stop-color="lime"/></radialGradient>
      <linearGradient id="g" href="#a"/>
      """##,
      CGAffineTransform(translationX: 5, y: 0)
    ),
    (
      ##"""
      <linearGradient id="a" gradientTransform="translate(5)"><stop stop-color="lime"/></linearGradient>
      <linearGradient id="g" href="#a" gradientTransform="scale(3)"/>
      """##,
      CGAffineTransform(scaleX: 3, y: 3)
    ),
    (#"<linearGradient id="g" gradientTransform="("><stop stop-color="lime"/></linearGradient>"#, .identity),
  ]

  @Test(
    "a gradient transform is the transform of the gradient, and is ignored if it isn't valid",
    arguments: gradientTransforms)
  func gradientTransform(gradients: String, transform: CGAffineTransform) async throws {
    let tree = try await renderTree(gradients + #"<rect width="20" height="20" fill="url(#g)"/>"#)
    let rect = try shape(try children(of: tree).last)
    switch rect.content {
    case .vector(.gradient(.linear(let gradient)), _, _):
      #expect(gradient.transform == transform)
    case .vector(.gradient(.radial(let gradient)), _, _):
      #expect(gradient.transform == transform)
    default:
      Issue.record("The rectangle isn't filled with a gradient")
    }
  }

  @Test("lengths in percentages and text scale with the viewBox of a nested svg element")
  func nestedViewBox() async throws {
    let tree = try await renderTree(
      #"<svg width="20" height="20" viewBox="0 0 10 10"><rect width="50%" height="50%"/></svg>"#)
    let nested = try #require(try children(of: tree).first?.viewport, "The first child isn't a viewport")
    let rect = try shape(try #require(nested.content).children.first)
    #expect(try #require(rect.geometry).frame == CGRect(x: 0, y: 0, width: 5, height: 5))
  }

  /// Text, and text with the same bounds whose white space is drawn as it's written.
  private static let textWhiteSpaces: [(String, String)] = [
    ("<text x=\"10\" y=\"10\" font-size=\"4\">\n    A\n    B\n  </text>", "A B"),
    (#"<text x="10" y="10" font-size="4" xml:space="preserve">  A\#nB  </text>"#, "  A B  "),
    (#"<g xml:space="preserve"><text x="10" y="10" font-size="4">  A  B</text></g>"#, "  A  B"),
    (#"<g xml:space="preserve"><text x="10" y="10" font-size="4" xml:space="default">  A  B</text></g>"#, "A B"),
    (#"<text x="10" y="10" font-size="4" xml:space="preserve" white-space="normal">  A  </text>"#, "A"),
    (#"<style>text { white-space: normal }</style><text x="10" y="10" font-size="4" xml:space="preserve"> A </text>"#, "A"),
  ]

  @Test("text is drawn with its white space processed, as white-space or xml:space says", arguments: textWhiteSpaces)
  func textWhiteSpace(text: String, drawn: String) async throws {
    let tree = try await renderTree(
      text + #"<text x="10" y="10" font-size="4" style="white-space: pre">"# + drawn + "</text>")
    let nodes = try children(of: tree).flatMap { node -> [RenderNode] in
      if case .group(let group) = node { group.children } else { [node] }
    }
    let texts = try nodes.compactMap { node -> Geometry? in
      if case .shape = node { try shape(node).geometry } else { nil }
    }
    try #require(texts.count == 2)
    #expect(texts[1].frame.width > 0)
    #expect(abs(texts[0].frame.minX - texts[1].frame.minX) < 0.001)
    #expect(abs(texts[0].frame.width - texts[1].frame.width) < 0.001)
  }

  @Test("text with line breaks and indents around it is anchored at its end at x")
  func textAnchorWithWhiteSpace() async throws {
    let tree = try await renderTree("<text x=\"10\" y=\"10\" font-size=\"4\" text-anchor=\"end\">\n    Text\n  </text>")
    let text = try #require(try shape(try children(of: tree).first).geometry)
    #expect(text.frame.width > 0)
    #expect(abs(text.frame.maxX - 10) < 0.001)
  }

  /// Text with positions of its characters, and texts that draw the same glyphs.
  private static let characterPositions: [(String, String)] = [
    (#"<text x="2 8 14" y="10">abc</text>"#, #"<text x="2" y="10">a</text><text x="8" y="10">b</text><text x="14" y="10">c</text>"#),
    (#"<text x="2 8" y="10 14">ab</text>"#, #"<text x="2" y="10">a</text><text x="8" y="14">b</text>"#),
    // The characters after the list follow the last character with a position, on one line.
    (#"<text x="2 8" y="10">abc</text>"#, #"<text x="2" y="10">a</text><text x="8" y="10">bc</text>"#),
    (#"<text x="2" dx="3" y="10" dy="2">ab</text>"#, #"<text x="5" y="12">ab</text>"#),
    (#"<text x="2 8" dx="1, 1" y="10">ab</text>"#, #"<text x="3 9" y="10">ab</text>"#),
    // A list with a value that isn't a length is ignored.
    (#"<text x="2 a" y="10">ab</text>"#, #"<text y="10">ab</text>"#),
    // The last rotation applies to the characters after the list.
    (#"<text x="2" y="10" rotate="0 180">TTT</text>"#, #"<text x="2" y="10" rotate="0 180 180">TTT</text>"#),
    // Each text chunk is anchored at its absolute position.
    (
      #"<text x="10 20" y="10" text-anchor="end">ab</text>"#,
      #"<text x="10" y="10" text-anchor="end">a</text><text x="20" y="10" text-anchor="end">b</text>"#
    ),
    // The values count code points, and a letter with a combining mark is placed as one, by the values of the letter.
    (#"<text x="2 8 14" y="10">q\#u{301}b</text>"#, #"<text x="2" y="10">q\#u{301}</text><text x="14" y="10">b</text>"#),
    (#"<text x="2 8" y="10 16">q\#u{301}b</text>"#, #"<text x="2" y="10">q\#u{301}b</text>"#),
    // The dx and dy of the combining marks add up for the next character, which has its own too.
    (
      #"<text x="2" y="10" dx="0 1 2 4" dy="0 1 1 1">q\#u{301}\#u{323}b</text>"#,
      #"<text x="2" y="10" dx="0 0 0 7" dy="0 0 0 3">q\#u{301}\#u{323}b</text>"#
    ),
    (#"<text x="2" y="10" dx="0 3" dy="0 2">q\#u{301}</text>"#, #"<text x="2" y="10">q\#u{301}</text>"#),
    // The rotation of a combining mark isn't applied, but the last one also applies to the characters after the list.
    (#"<text x="2" y="10" rotate="0 90 180">q\#u{301}TT</text>"#, #"<text x="2" y="10" rotate="0 0 180 180">q\#u{301}TT</text>"#),
    (#"<text x="2" y="10" rotate="0 180">q\#u{301}T</text>"#, #"<text x="2" y="10" rotate="0 0 180">q\#u{301}T</text>"#),
    // A character with a code point above U+FFFF is one.
    (#"<text x="2 8 14" y="10">\#u{1D400}bc</text>"#, #"<text x="2" y="10">\#u{1D400}</text><text x="8" y="10">b</text><text x="14" y="10">c</text>"#),
  ]

  @Test("x, y, dx, dy and rotate place the characters of text", arguments: characterPositions)
  func textCharacterPositions(text: String, same: String) async throws {
    func glyphBounds(_ content: String) async throws -> CGRect {
      let tree = try await renderTree(#"<g font-size="4">"# + content + "</g>")
      let group = try group(try children(of: tree).first)
      return try group.children.map { try #require(try shape($0).geometry).path.cgPath.boundingBoxOfPath }
        .reduce(CGRect.null) { $0.union($1) }
    }
    let actual = try await glyphBounds(text)
    let expected = try await glyphBounds(same)
    #expect(!actual.isEmpty)
    for (a, e) in [(actual.minX, expected.minX), (actual.minY, expected.minY), (actual.maxX, expected.maxX), (actual.maxY, expected.maxY)] {
      #expect(abs(a - e) < 0.001, "\(actual) isn't \(expected)")
    }
  }

  /// Shapes whose geometry properties a style sheet sets, and the bounds of their paths.
  private static let styledShapes: [(String, CGRect)] = [
    (#"<style>circle { cx: 10px; cy: 8px; r: 4px }</style><circle/>"#, CGRect(x: 6, y: 4, width: 8, height: 8)),
    // The percentages of cx and cy are of the width and the height of the view box, and of r of its normalized
    // diagonal, which is 20 for a square of 20.
    (#"<style>circle { cx: 50%; cy: 25%; r: 10% }</style><circle/>"#, CGRect(x: 8, y: 3, width: 4, height: 4)),
    // ry: auto takes rx.
    (#"<style>ellipse { rx: 4px; ry: auto }</style><ellipse cx="10" cy="10"/>"#, CGRect(x: 6, y: 6, width: 8, height: 8)),
    (#"<style>ellipse { rx: 4px; ry: 2px }</style><ellipse cx="10" cy="10" rx="1" ry="1"/>"#, CGRect(x: 6, y: 8, width: 8, height: 4)),
    // A declaration in a style sheet that isn't valid leaves the attribute.
    (#"<style>circle { r: -4px }</style><circle cx="10" cy="10" r="2"/>"#, CGRect(x: 8, y: 8, width: 4, height: 4)),
    (#"<style>rect { rx: 2px }</style><rect width="10" height="10"/>"#, CGRect(x: 0, y: 0, width: 10, height: 10)),
    // The position and the size of an image are geometry properties, whose presentation attributes are read as CSS.
    (#"<style>image { x: 2px; width: 6px; height: 4px }</style><image/>"#, CGRect(x: 2, y: 0, width: 6, height: 4)),
    (#"<image x="calc(1px + 1px)" y="3" width="5" height="calc(2px * 2)"/>"#, CGRect(x: 2, y: 3, width: 5, height: 4)),
  ]

  @Test(
    "style sheets set the geometry properties of circles, ellipses, rectangles and images", arguments: styledShapes)
  func styledGeometry(content: String, bounds: CGRect) async throws {
    let tree = try await renderTree(content)
    let path = try #require(try shape(try children(of: tree).first).geometry).path.cgPath
    let box = path.boundingBoxOfPath
    for (a, e) in [(box.minX, bounds.minX), (box.minY, bounds.minY), (box.maxX, bounds.maxX), (box.maxY, bounds.maxY)] {
      #expect(abs(a - e) < 0.001, "\(box) isn't \(bounds)")
    }
  }

  @Test("the x and y of a use element are geometry properties, and its width and height are attributes")
  func useGeometry() async throws {
    let tree = try await renderTree(
      #"<defs><symbol id="s" viewBox="0 0 10 10"><rect width="10" height="10"/></symbol></defs>"#
        + #"<style>use { x: 3px }</style>"#
        + ##"<use href="#s" y="calc(2px + 2px)" width="calc(2px + 3px)" height="5" style="width: 20px; height: 20px"/>"##)
    let node = try use(try #require(try children(of: tree).last))
    let instance = try #require(node.instance)
    #expect(instance.translation == CGAffineTransform(translationX: 3, y: 4))
    // The symbol's view box of 10 fits the width and the height of 5 of the attributes, and not the properties.
    let viewport = try #require(instance.content?.viewport, "The symbol isn't a viewport")
    #expect(viewport.content?.viewBoxTransform == CGAffineTransform(scaleX: 0.5, y: 0.5))
  }

  @Test("the radius of a rectangle that a style sheet sets rounds its corners")
  func styledRectRadius() async throws {
    let tree = try await renderTree(#"<style>rect { rx: 5px }</style><rect width="10" height="10"/>"#)
    let path = try #require(try shape(try children(of: tree).first).geometry).path.cgPath
    // The corner is cut, so the corner point isn't in the shape.
    #expect(!path.contains(CGPoint(x: 0.2, y: 0.2)))
    #expect(path.contains(CGPoint(x: 5, y: 5)))
  }

  @Test("rotate turns each glyph about its origin, clockwise")
  func textRotation() async throws {
    let tree = try await renderTree(#"<text x="10" y="10" font-size="4" rotate="180">T</text>"#)
    let glyphs = try #require(try shape(try children(of: tree).first).geometry).path.cgPath.boundingBoxOfPath
    // Turned half a turn about (10, 10), the letter is left of x and below the baseline.
    #expect(glyphs.maxX <= 10.001 && glyphs.minX < 10)
    #expect(glyphs.minY >= 9.999 && glyphs.maxY > 10)
  }

  /// Text on a path, and text that draws the same glyphs. The paths are in `<defs>`, and the glyphs are 4 high.
  private static let textPaths: [(String, String)] = [
    // On a straight path, the glyphs are where they are on a line from its start.
    (##"<text><textPath href="#h">ab</textPath></text>"##, ##"<text x="2" y="10">ab</text>"##),
    (##"<defs><path id="t" d="M0 0 H100" transform="translate(2 10)"/></defs><text><textPath href="#t">ab</textPath></text>"##, ##"<text x="2" y="10">ab</text>"##),
    (##"<text><textPath href="#h" startOffset="3">ab</textPath></text>"##, ##"<text x="5" y="10">ab</text>"##),
    (##"<text><textPath href="#h" startOffset="10%">ab</textPath></text>"##, ##"<text x="11.8" y="10">ab</text>"##),
    // The x of a character on a path is a distance along it, and its y doesn't apply.
    (##"<text x="4" y="30"><textPath href="#h">ab</textPath></text>"##, ##"<text x="6" y="10">ab</text>"##),
    (##"<text><textPath href="#h">a<tspan dx="1" dy="2">b</tspan></textPath></text>"##, ##"<text x="2" y="10">a<tspan dx="1" dy="2">b</tspan></text>"##),
    (
      ##"<text text-anchor="middle"><textPath href="#h" startOffset="50">ab</textPath></text>"##,
      ##"<text x="52" y="10" text-anchor="middle">ab</text>"##
    ),
    // A glyph whose middle isn't on the path isn't drawn.
    (##"<text><textPath href="#s">ab</textPath></text>"##, ##"<text x="2" y="10">a</text>"##),
    // The characters after a path start at its end.
    (##"<text><textPath href="#s">a</textPath>b</text>"##, ##"<text x="2" y="10">a</text><text x="4.5" y="10">b</text>"##),
    // The path attribute is used instead of the reference, up to its first error, unless it has no segment.
    (##"<text><textPath path="M2 10 H100" href="#s">ab</textPath></text>"##, ##"<text x="2" y="10">ab</text>"##),
    (##"<text><textPath path="M2 10 H4.5 error H100">ab</textPath></text>"##, ##"<text x="2" y="10">a</text>"##),
    (##"<text><textPath path="error" href="#h">ab</textPath></text>"##, ##"<text x="2" y="10">ab</text>"##),
    (##"<text><textPath path="M2 10" href="#h">ab</textPath></text>"##, ##"<text x="2" y="10">ab</text>"##),
    // A basic shape is a path of the same shape, as SVG 2 specifies.
    (##"<defs><line id="l" x1="2" y1="10" x2="100" y2="10"/></defs><text><textPath href="#l">ab</textPath></text>"##, ##"<text x="2" y="10">ab</text>"##),
    (##"<defs><rect id="r" x="2" y="10" width="98" height="5"/></defs><text><textPath href="#r">ab</textPath></text>"##, ##"<text x="2" y="10">ab</text>"##),
    // A length of startOffset is relative to the `pathLength` of the shape that's referenced, and a percentage isn't.
    (##"<defs><path id="p" d="M2 10 H100" pathLength="49"/></defs><text><textPath href="#p" startOffset="3">ab</textPath></text>"##, ##"<text x="8" y="10">ab</text>"##),
    (##"<defs><path id="p" d="M2 10 H100" pathLength="49"/></defs><text><textPath href="#p" startOffset="10%">ab</textPath></text>"##, ##"<text x="11.8" y="10">ab</text>"##),
    (##"<defs><path id="p" d="M2 10 H100" pathLength="0"/></defs><text><textPath href="#p" startOffset="0">ab</textPath></text>"##, ##"<text x="2" y="10">ab</text>"##),
    (##"<defs><path id="p" d="M2 10 H100" pathLength="-1"/></defs><text><textPath href="#p" startOffset="3">ab</textPath></text>"##, ##"<text x="5" y="10">ab</text>"##),
    (##"<defs><line id="p" x1="2" y1="10" x2="100" y2="10" pathLength="49"/></defs><text><textPath href="#p" startOffset="3">ab</textPath></text>"##, ##"<text x="8" y="10">ab</text>"##),
    // The path attribute has no `pathLength`.
    (##"<defs><path id="p" d="M2 10 H100" pathLength="49"/></defs><text><textPath path="M2 10 H100" href="#p" startOffset="3">ab</textPath></text>"##, ##"<text x="5" y="10">ab</text>"##),
    // The right side reverses the path.
    (##"<text><textPath path="M100 10 H2" side="right">ab</textPath></text>"##, ##"<text x="2" y="10">ab</text>"##),
    // On a straight path, bending the glyphs along it draws them as they are.
    (##"<text><textPath href="#h" method="stretch">ab</textPath></text>"##, ##"<text x="2" y="10">ab</text>"##),
    (
      ##"<text><textPath href="#h" method="stretch" text-decoration="underline">ab</textPath></text>"##,
      ##"<text x="2" y="10" text-decoration="underline">ab</text>"##
    ),
    // A textPath that references no path isn't rendered with its characters, and neither is one in a textPath.
    (##"<text x="2" y="10">a<textPath href="#none">b</textPath>c</text>"##, ##"<text x="2" y="10">ac</text>"##),
    (##"<text><textPath href="#h">a<textPath href="#h">b</textPath></textPath></text>"##, ##"<text x="2" y="10">a</text>"##),
  ]

  @Test("the glyphs of textPath are placed along its path", arguments: textPaths)
  func textPath(text: String, same: String) async throws {
    func glyphBounds(_ content: String) async throws -> CGRect {
      let defs = ##"<defs><path id="h" d="M2 10 H100"/><path id="s" d="M2 10 H4.5"/></defs>"##
      let tree = try await renderTree(##"<g font-size="4">"## + defs + content + "</g>")
      // The `<defs>` is a shape without geometry.
      return try shapes(of: children(of: tree)).compactMap { $0.geometry?.path.cgPath.boundingBoxOfPath }
        .reduce(CGRect.null) { $0.union($1) }
    }
    let actual = try await glyphBounds(text)
    let expected = try await glyphBounds(same)
    #expect(!actual.isEmpty)
    for (a, e) in [(actual.minX, expected.minX), (actual.minY, expected.minY), (actual.maxX, expected.maxX), (actual.maxY, expected.maxY)] {
      #expect(abs(a - e) < 0.001, "\(actual) isn't \(expected)")
    }
  }

  @Test("a pathLength of 0 puts text that starts at a distance other than 0 off the path", arguments: ["1", "-1", "60"])
  func zeroPathLength(startOffset: String) async throws {
    let tree = try await renderTree(
      ##"<g font-size="4"><defs><path id="p" d="M2 10 H100" pathLength="0"/></defs><text><textPath href="#p" startOffset=""##
        + startOffset + ##"">ab</textPath></text></g>"##)
    #expect(try shapes(of: children(of: tree)).allSatisfy { $0.geometry?.path.cgPath.isEmpty ?? true })
  }

  @Test("a glyph on a path turns in the direction of the path, and dy moves it across the path")
  func textPathDirection() async throws {
    func glyphBounds(_ content: String) async throws -> CGRect {
      let defs = ##"<defs><path id="v" d="M10 2 V100"/></defs>"##
      let tree = try await renderTree(##"<g font-size="4">"## + defs + content + "</g>")
      // The `<defs>` is a shape without geometry.
      return try shapes(of: children(of: tree)).compactMap { $0.geometry?.path.cgPath.boundingBoxOfPath }
        .reduce(CGRect.null) { $0.union($1) }
    }
    // Down the path, the tops of the glyphs are to the right of it, and dy moves them to the left.
    let plain = try await glyphBounds(##"<text><textPath href="#v">T</textPath></text>"##)
    #expect(plain.minX >= 10 - 0.001 && plain.maxX > 12)
    #expect(plain.minY >= 2 - 0.001)
    let moved = try await glyphBounds(##"<text dy="3"><textPath href="#v">T</textPath></text>"##)
    #expect(abs(moved.minX - (plain.minX - 3)) < 0.001)
    #expect(abs(moved.minY - plain.minY) < 0.001)
  }

  @Test("method=\"stretch\" moves each point of the glyphs to a curved path, instead of placing the glyphs whole")
  func textPathStretch() async throws {
    func glyphs(_ method: String) async throws -> CGPath {
      let tree = try await renderTree(
        ##"<g font-size="4"><text><textPath path="M2 12 A8 8 0 0 1 18 12" method=""## + method + ##"">——</textPath></text></g>"##)
      let paths = try shapes(of: children(of: tree)).compactMap { $0.geometry?.path.cgPath }
      return try #require(paths.first)
    }
    // The corners of a dash move to the arc on their own, so the dash isn't the rectangle that's placed whole.
    let bent = try await glyphs("stretch")
    let placed = try await glyphs("align")
    #expect(bent.boundingBoxOfPath != placed.boundingBoxOfPath)
    #expect(!bent.boundingBoxOfPath.isEmpty)
  }

  /// Text whose characters are shaped as one line across its spans, and text that draws the same glyphs.
  private static let textLines: [(String, String)] = [
    // The glyphs of a font are kerned across the span.
    (#"<text x="2" y="10">A<tspan>V</tspan>A</text>"#, #"<text x="2" y="10">AVA</text>"#),
    // The spacing of a character doesn't go on to the characters after it.
    (#"<text x="2" y="10" word-spacing="3">a bc</text>"#, #"<text x="2" y="10">a <tspan dx="3">bc</tspan></text>"#),
    // The letters of Arabic join across the span.
    (#"<text x="2" y="10">مر<tspan>حبا</tspan></text>"#, #"<text x="2" y="10">مرحبا</text>"#),
  ]

  @Test("text is shaped as one line across its spans", arguments: textLines)
  func textLine(text: String, same: String) async throws {
    func glyphBounds(_ content: String) async throws -> CGRect {
      let tree = try await renderTree(#"<g font-size="4">"# + content + "</g>")
      return try shapes(of: children(of: tree)).compactMap { $0.geometry?.path.cgPath.boundingBoxOfPath }
        .reduce(CGRect.null) { $0.union($1) }
    }
    let actual = try await glyphBounds(text)
    let expected = try await glyphBounds(same)
    #expect(!actual.isEmpty)
    for (a, e) in [(actual.minX, expected.minX), (actual.minY, expected.minY), (actual.maxX, expected.maxX), (actual.maxY, expected.maxY)] {
      #expect(abs(a - e) < 0.001, "\(actual) isn't \(expected)")
    }
  }

  // MARK: - Bidirectional text

  /// Text in a direction, and text that draws the same glyphs.
  private static let textDirections: [(String, String)] = [
    // The start of text in the right-to-left direction is its right end, and its end is its left end.
    (#"<text x="10" y="10" direction="rtl">Text</text>"#, #"<text x="10" y="10" text-anchor="end">Text</text>"#),
    (#"<text x="10" y="10" direction="rtl" text-anchor="end">Text</text>"#, #"<text x="10" y="10">Text</text>"#),
    (
      #"<text x="10" y="10" direction="rtl" text-anchor="middle">Text</text>"#,
      #"<text x="10" y="10" text-anchor="middle">Text</text>"#
    ),
    // Cursive scripts aren't spaced by letter-spacing.
    (#"<text x="2" y="10" letter-spacing="2">مرحبا</text>"#, #"<text x="2" y="10">مرحبا</text>"#),
  ]

  @Test("direction sets the start and the end of text-anchor, and cursive scripts aren't spaced", arguments: textDirections)
  func textDirection(text: String, same: String) async throws {
    func glyphBounds(_ content: String) async throws -> CGRect {
      let tree = try await renderTree(#"<g font-size="4">"# + content + "</g>")
      return try shapes(of: children(of: tree)).compactMap { $0.geometry?.path.cgPath.boundingBoxOfPath }
        .reduce(CGRect.null) { $0.union($1) }
    }
    let actual = try await glyphBounds(text)
    let expected = try await glyphBounds(same)
    #expect(!actual.isEmpty)
    for (a, e) in [(actual.minX, expected.minX), (actual.minY, expected.minY), (actual.maxX, expected.maxX), (actual.maxY, expected.maxY)] {
      #expect(abs(a - e) < 0.001, "\(actual) isn't \(expected)")
    }
  }

  /// Text without a position along the line, whose first character goes from right to left, and the attribute that
  /// puts it at 0.
  private static let textsWithoutPosition: [(attributes: String, content: String, position: String)] = [
    ("", "אבג a", "x"),
    (#"text-anchor="middle""#, "אבג a", "x"),
    (#"text-anchor="end""#, "אבג a", "x"),
    (#"direction="rtl""#, "a אבג", "x"),
    (#"direction="rtl" text-anchor="middle""#, "אבג a", "x"),
    (#"direction="rtl" text-anchor="end""#, "a אבג", "x"),
    // The characters that embed and override the direction.
    ("", "\u{202E}Text\u{202C} a", "x"),
    (#"direction="rtl""#, "\u{202B}Text\u{202C} a", "x"),
    (#"dx="3""#, "אבג", "x"),
    (#"textLength="20""#, "אבג", "x"),
    (#"textLength="20" lengthAdjust="spacingAndGlyphs""#, "אבג", "x"),
    ("", #"אב<tspan x="12">גד</tspan>"#, "x"),
    (#"writing-mode="vertical-rl""#, "אבג", "y"),
    (#"writing-mode="vertical-rl" text-anchor="middle""#, "אבג", "y"),
  ]

  @Test("text without a position starts at 0 from right to left too", arguments: textsWithoutPosition)
  func textWithoutPosition(attributes: String, content: String, position: String) async throws {
    func glyphBounds(_ attributes: String) async throws -> CGRect {
      let tree = try await renderTree(#"<g font-size="4"><text \#(attributes)>\#(content)</text></g>"#)
      return try shapes(of: children(of: tree)).compactMap { $0.geometry?.path.cgPath.boundingBoxOfPath }
        .reduce(CGRect.null) { $0.union($1) }
    }
    let actual = try await glyphBounds(attributes)
    let expected = try await glyphBounds(#"\#(attributes) \#(position)="0""#)
    #expect(!actual.isEmpty)
    for (a, e) in [(actual.minX, expected.minX), (actual.minY, expected.minY), (actual.maxX, expected.maxX), (actual.maxY, expected.maxY)] {
      #expect(abs(a - e) < 0.001, "\(actual) isn't \(expected)")
    }
  }

  /// Text with two spans, and whether the first span is left of the second one.
  private static let spanOrders: [(String, Bool)] = [
    // The paragraph is in the direction of the text, also if it starts with a right-to-left character.
    (#"<text x="2" y="10"><tspan>א</tspan> <tspan>b</tspan></text>"#, true),
    (#"<text x="2" y="10" direction="rtl"><tspan>א</tspan> <tspan>b</tspan></text>"#, false),
    (#"<text x="2" y="10"><tspan>a</tspan><tspan>b</tspan></text>"#, true),
    // bidi-override orders the characters in the direction.
    (#"<text x="2" y="10" direction="rtl" unicode-bidi="bidi-override"><tspan>a</tspan><tspan>b</tspan></text>"#, false),
    (#"<text x="2" y="10"><tspan>א</tspan><tspan>ב</tspan></text>"#, false),
    (
      #"<text x="2" y="10"><tspan unicode-bidi="bidi-override"><tspan>א</tspan><tspan>ב</tspan></tspan></text>"#,
      true
    ),
  ]

  @Test("the characters of text are ordered by the direction of the text and unicode-bidi", arguments: spanOrders)
  func textOrder(text: String, isFirstLeft: Bool) async throws {
    let tree = try await renderTree(#"<g font-size="4">"# + text + "</g>")
    let frames = try shapes(of: children(of: tree)).compactMap { $0.geometry?.path.cgPath.boundingBoxOfPath }
      .filter { !$0.isEmpty }
    try #require(frames.count == 2)
    #expect((frames[0].midX < frames[1].midX) == isFirstLeft, "\(frames)")
  }

  // MARK: - Vertical text

  /// The bounds of the outlines of the glyphs of text in a group with a font size of 4.
  private func verticalGlyphBounds(_ content: String) async throws -> CGRect {
    let tree = try await renderTree(#"<g font-size="4">"# + content + "</g>")
    return try shapes(of: children(of: tree)).compactMap { $0.geometry?.path.cgPath.boundingBoxOfPath }
      .reduce(CGRect.null) { $0.union($1) }
  }

  /// Vertical text, and text that draws the same glyphs.
  private static let verticalTexts: [(String, String)] = [
    // SVG 1.1 values are the values of CSS, and writing-mode applies to text and not to its spans.
    (#"<text x="10" y="2" writing-mode="tb">Ab</text>"#, #"<text x="10" y="2" writing-mode="vertical-rl">Ab</text>"#),
    (#"<text x="10" y="2" writing-mode="tb-rl">Ab</text>"#, #"<text x="10" y="2" writing-mode="vertical-rl">Ab</text>"#),
    (#"<g writing-mode="tb"><text x="10" y="2">Ab</text></g>"#, #"<text x="10" y="2" writing-mode="vertical-rl">Ab</text>"#),
    (#"<text x="2" y="10" writing-mode="lr">Ab</text>"#, #"<text x="2" y="10">Ab</text>"#),
    (#"<text x="2" y="10"><tspan writing-mode="tb">Ab</tspan></text>"#, #"<text x="2" y="10">Ab</text>"#),
    // dy moves vertical text along its line, and dx across it.
    (#"<text x="10" y="2" dx="1" dy="3" writing-mode="tb">Ab</text>"#, #"<text x="11" y="5" writing-mode="tb">Ab</text>"#),
    // The sideways modes turn the line, and sideways-lr goes up, which its y and dy are in the other direction of.
    (#"<text x="10" y="2" writing-mode="sideways-rl">Ab</text>"#, #"<text x="10" y="2" writing-mode="tb">Ab</text>"#),
    (
      #"<text x="10" y="18" dx="1" dy="-3" writing-mode="sideways-lr">Ab</text>"#,
      #"<text x="11" y="15" writing-mode="sideways-lr">Ab</text>"#
    ),
    (
      #"<text x="10" y="18 9" writing-mode="sideways-lr">Ab</text>"#,
      #"<text x="10" y="18" writing-mode="sideways-lr">A<tspan y="9">b</tspan></text>"#
    ),
    // vi is of the size of the viewport along the line.
    (
      #"<text x="10" y="2" dy="10vi" writing-mode="sideways-rl">Ab</text>"#,
      #"<text x="10" y="2" dy="10vh" writing-mode="sideways-rl">Ab</text>"#
    ),
  ]

  @Test("vertical text is laid out down its line", arguments: verticalTexts)
  func verticalText(text: String, same: String) async throws {
    let actual = try await verticalGlyphBounds(text)
    let expected = try await verticalGlyphBounds(same)
    #expect(!actual.isEmpty)
    for (a, e) in [(actual.minX, expected.minX), (actual.minY, expected.minY), (actual.maxX, expected.maxX), (actual.maxY, expected.maxY)] {
      #expect(abs(a - e) < 0.001, "\(actual) isn't \(expected)")
    }
  }

  @Test(
    "a line of the sideways modes is the horizontal one turned about its start, with its decoration and its length",
    arguments: [("sideways-rl", CGFloat.pi / 2), ("sideways-lr", -CGFloat.pi / 2)],
    ["", #"text-decoration="underline""#, #"text-decoration="overline""#, #"textLength="14""#, #"text-anchor="end""#])
  func sidewaysText(mode: (name: String, angle: CGFloat), attributes: String) async throws {
    let actual = try await verticalGlyphBounds(
      #"<text x="10" y="20" writing-mode="\#(mode.name)" dominant-baseline="alphabetic" \#(attributes)>Ab</text>"#)
    let horizontal = try await verticalGlyphBounds(#"<text x="10" y="20" \#(attributes)>Ab</text>"#)
    let turn = CGAffineTransform(translationX: 10, y: 20).rotated(by: mode.angle).translatedBy(x: -10, y: -20)
    let expected = horizontal.applying(turn)
    #expect(!actual.isEmpty)
    for (a, e) in [(actual.minX, expected.minX), (actual.minY, expected.minY), (actual.maxX, expected.maxX), (actual.maxY, expected.maxY)] {
      #expect(abs(a - e) < 0.001, "\(actual) isn't \(expected)")
    }
  }

  @Test("Latin letters in vertical text are turned with the line, and stand upright with glyph-orientation-vertical 0")
  func verticalLetters() async throws {
    let horizontal = try await verticalGlyphBounds(#"<text x="2" y="10">Ab</text>"#)
    let vertical = try await verticalGlyphBounds(#"<text x="10" y="2" writing-mode="tb">Ab</text>"#)
    #expect(abs(vertical.width - horizontal.height) < 0.001)
    #expect(abs(vertical.height - horizontal.width) < 0.001)
    // The central baseline is at x.
    #expect(vertical.minX < 10 && vertical.maxX > 10)
    // A narrow letter that stands upright is narrow across the line, and tall when it's turned.
    let upright = try await verticalGlyphBounds(#"<text x="10" y="2" writing-mode="tb" glyph-orientation-vertical="0">ll</text>"#)
    let turned = try await verticalGlyphBounds(#"<text x="10" y="2" writing-mode="tb">ll</text>"#)
    #expect(upright.width < 1.5, "\(upright) \(turned)")
    #expect(turned.width > 2)
  }

  @Test("ideographs in vertical text stand upright down the line, centered on x")
  func verticalIdeographs() async throws {
    let tree = try await renderTree(#"<g font-size="4"><text x="10" y="2" writing-mode="tb"><tspan>日</tspan><tspan>本</tspan></text></g>"#)
    let frames = try shapes(of: children(of: tree)).compactMap { $0.geometry?.path.cgPath.boundingBoxOfPath }
      .filter { !$0.isEmpty }
    try #require(frames.count == 2)
    #expect(frames[1].midY > frames[0].midY + 2)
    #expect(abs(frames[0].midX - 10) < 0.5 && abs(frames[1].midX - 10) < 0.5, "\(frames)")
  }

  @Test("text-anchor anchors vertical text along its line")
  func verticalAnchors() async throws {
    func bounds(_ anchor: String) async throws -> CGRect {
      try await verticalGlyphBounds(#"<text x="10" y="10" writing-mode="tb" text-anchor=""# + anchor + #"">Ab</text>"#)
    }
    let start = try await bounds("start")
    let middle = try await bounds("middle")
    let end = try await bounds("end")
    #expect(start.minY >= 10 - 0.001)
    #expect(end.maxY <= 10 + 0.001)
    #expect(abs((start.minY + end.minY) / 2 - middle.minY) < 0.001)
    #expect(abs(start.midX - end.midX) < 0.001)
  }

  /// The shapes of the nodes and their descendants, in order.
  private func shapes(of nodes: [RenderNode]) -> [ShapeNode] {
    nodes.flatMap { node -> [ShapeNode] in
      switch node {
      case .shape(let shape): [shape]
      case .group(let group): shapes(of: group.children)
      default: []
      }
    }
  }

  /// The color that a shape is filled with, or `nil` if it isn't filled with a color.
  private func fillColor(of shape: ShapeNode) -> CGColor? {
    if case .vector(.color(let color), _, _) = shape.content { color } else { nil }
  }

  /// The red components of the fills of the shapes of a document, which tell the red shapes from the blue ones.
  private func reds(_ content: String, languages: [String] = ["en-US"]) async throws -> [CGFloat?] {
    let tree = try await renderTree(content, languages: languages)
    return shapes(of: try children(of: tree)).map { fillColor(of: $0)?.components?.first }
  }

  @Test("a switch element renders its first child whose conditions are true, with its own attributes")
  func switchChild() async throws {
    let tree = try await renderTree(
      ##"""
      <switch fill="blue" transform="scale(2)">
        <rect width="1" height="1" fill="red" requiredExtensions="http://example.org/bogus"/>
        <rect width="2" height="2" requiredFeatures="http://www.w3.org/TR/SVG11/feature#Shape"/>
        <rect width="3" height="3" fill="red"/>
      </switch>
      """##)
    let group = try #require(try children(of: tree).first?.group, "The switch element isn't a group")
    #expect(group.transform == CGAffineTransform(scaleX: 2, y: 2))
    let shapes = shapes(of: group.children)
    #expect(shapes.count == 1)
    #expect(shapes.first.flatMap(fillColor(of:))?.components == [0, 0, 1, 1])
  }

  @Test("a switch element renders nothing if display hides the child that it chooses")
  func switchHiddenChild() async throws {
    #expect(try await reds(#"<switch><rect width="1" height="1" display="none"/><rect width="1" height="1"/></switch>"#).isEmpty)
  }

  /// Children of a switch element that it doesn't choose.
  private static let skippedSwitchChildren = [
    #"<defs><rect width="1" height="1"/></defs>"#, #"<foreignObject width="1" height="1"/>"#,
  ]

  @Test(
    "a switch element skips the children that aren't rendered directly, and the ones that SVGUIView doesn't render",
    arguments: skippedSwitchChildren)
  func switchSkippedChildren(child: String) async throws {
    #expect(try await reds("<switch>" + child + #"<rect width="1" height="1" fill="blue"/></switch>"#) == [0])
  }

  /// The values of `systemLanguage` and whether they match a user of `en-US`.
  private static let systemLanguages: [(String, Bool)] = [
    ("en", true), ("en-US", true), ("EN-us", true), ("en-GB", true), ("ru, en", true), ("ru-RU", false), ("is", false),
    ("", false), (" , ", false),
  ]

  @Test("systemLanguage is true if one of its languages matches the language of the user", arguments: systemLanguages)
  func systemLanguage(value: String, matches: Bool) async throws {
    let content = #"<rect width="1" height="1" systemLanguage="\#(value)"/>"#
    #expect(try await reds(content).count == (matches ? 1 : 0))
  }

  @Test("requiredExtensions is false with any value, and requiredFeatures is ignored")
  func requiredAttributes() async throws {
    #expect(try await reds(#"<rect width="1" height="1" requiredExtensions=""/>"#).isEmpty)
    #expect(try await reds(#"<rect width="1" height="1" requiredFeatures=""/>"#).count == 1)
    #expect(try await reds(#"<rect width="1" height="1" requiredFeatures="INVALID"/>"#).count == 1)
  }

  @Test("the conditions of an element stop rendering it and its descendants, but not references to them")
  func conditionsAndReferences() async throws {
    let content = ##"""
      <g systemLanguage="ru"><rect id="inGroup" width="1" height="1" fill="red"/></g>
      <rect id="hidden" width="1" height="1" fill="red" systemLanguage="ru"/>
      <defs systemLanguage="ru">
        <linearGradient id="lg"><stop stop-color="blue"/><stop offset="1" stop-color="white"/></linearGradient>
      </defs>
      <clipPath id="clip" systemLanguage="ru"><rect width="1" height="1"/></clipPath>
      <use href="#inGroup" fill="blue"/>
      <use href="#hidden"/>
      <rect width="2" height="2" fill="url(#lg)" clip-path="url(#clip)"/>
      """##
    let tree = try await renderTree(content)
    let nodes = try children(of: tree)
    #expect(try use(nodes[nodes.count - 3]).instance?.content != nil)
    #expect(try use(nodes[nodes.count - 2]).instance?.content == nil)
    let rect = try shape(nodes.last)
    #expect(rect.clip != nil)
    let gradient = try #require(rect.content?.vector?.fill?.gradient, "The rect isn't filled with a gradient")
    #expect(gradient != nil, "The gradient paints nothing")
  }

  @Test("a tspan whose conditions are false renders no characters")
  func conditionalTSpan() async throws {
    let tree = try await renderTree(
      #"<text y="10" font-size="4"><tspan fill="blue">T</tspan><tspan fill="red" systemLanguage="ru">T</tspan></text>"#)
    #expect(shapes(of: try children(of: tree)).compactMap { fillColor(of: $0)?.components?.first } == [0])
  }

  @Test("a tspan is a shape of its own in the group of its text, with its fill and the fill that it inherits")
  func tspanShapes() async throws {
    let tree = try await renderTree(
      #"<text x="2" y="10" font-size="4" fill="red">a<tspan fill="lime">b<tspan>c</tspan></tspan>d</text>"#)
    let text = try #require(try children(of: tree).first?.group, "The text isn't a group")
    let shapes = shapes(of: text.children)
    #expect(shapes.count == 3)
    #expect(Set(shapes.map(\.id.element)).count == 3)
    #expect(shapes.map { fillColor(of: $0)?.components ?? [] } == [[1, 0, 0, 1], [0, 1, 0, 1], [0, 1, 0, 1]])
    // The shapes have the bounds of the whole text.
    #expect(Set(shapes.map { $0.geometry?.frame.width ?? 0 }).count == 1)
  }

  @Test("an a element outside text is a group with its transform, whose children take its fill")
  func aGroup() async throws {
    let tree = try await renderTree(
      #"<a href="https://example.com" transform="translate(5)" fill="lime"><rect width="10" height="10"/></a>"#)
    let group = try #require(try children(of: tree).first?.group, "The a isn't a group")
    #expect(group.transform == CGAffineTransform(translationX: 5, y: 0))
    let shapes = shapes(of: group.children)
    #expect(shapes.count == 1)
    #expect(shapes.map { fillColor(of: $0)?.components ?? [] } == [[0, 1, 0, 1]])
  }

  @Test("an a element in text or in a tspan is a span of the text with its own fill")
  func aSpans() async throws {
    let tree = try await renderTree(
      #"<text x="2" y="10" font-size="4" fill="red">a<a fill="lime">b</a><tspan>c<a fill="blue">d</a></tspan></text>"#)
    let text = try #require(try children(of: tree).first?.group, "The text isn't a group")
    #expect(
      shapes(of: text.children).map { fillColor(of: $0)?.components ?? [] }
        == [[1, 0, 0, 1], [0, 1, 0, 1], [1, 0, 0, 1], [0, 0, 1, 1]])
  }

  @Test("an animation of an a element changes what its children inherit")
  func aAnimation() async throws {
    let tree = try await renderTree(
      #"<a fill="red"><set attributeName="fill" to="lime" dur="1s"/><rect width="10" height="10"/></a>"#, at: 0.5)
    #expect(shapes(of: try children(of: tree)).map { fillColor(of: $0)?.components ?? [] } == [[0, 1, 0, 1]])
  }

  @Test("a style sheet selects a elements")
  func aSelector() async throws {
    let tree = try await renderTree(#"<style>a { fill: lime }</style><a><rect width="10" height="10"/></a>"#)
    #expect(shapes(of: try children(of: tree)).map { fillColor(of: $0)?.components ?? [] } == [[0, 1, 0, 1]])
  }

  /// Text with tspans, and texts that draw the same glyphs.
  private static let tspanTexts: [(String, String)] = [
    // White space collapses across the elements.
    (#"<text x="2" y="10">a <tspan> b </tspan> c</text>"#, #"<text x="2" y="10">a b c</text>"#),
    (#"<text x="2" y="10">a<tspan x="8">b</tspan></text>"#, #"<text x="2" y="10">a</text><text x="8" y="10">b</text>"#),
    (
      #"<text x="2 8 14" y="10">a<tspan dy="3">b</tspan>c</text>"#,
      #"<text x="2" y="10">a</text><text x="8" y="13">b</text><text x="14" y="13">c</text>"#
    ),
    // The code points of a tspan count in the lists of its text, and its own dy wins for each of them.
    (
      #"<text x="2 8 14 17" y="10"><tspan>q\#u{301}b</tspan>c</text>"#,
      #"<text x="2" y="10">q\#u{301}</text><text x="14" y="10">b</text><text x="17" y="10">c</text>"#
    ),
    (
      #"<text x="2" y="10" dy="0 1 4"><tspan dy="0 2">q\#u{301}</tspan>b</text>"#,
      #"<text x="2" y="10" dy="0 0 6">q\#u{301}b</text>"#
    ),
    // The positions of a tspan win over the positions of its text.
    (#"<text x="2 8" y="10">a<tspan x="20">b</tspan></text>"#, #"<text x="2" y="10">a</text><text x="20" y="10">b</text>"#),
    (#"<text x="2" y="10">a<tspan display="none">b</tspan>c</text>"#, #"<text x="2" y="10">ac</text>"#),
    // An a element in text is a span, whose white space collapses with the text around it.
    (##"<text x="2" y="10">a <a href="#x"> b </a> c</text>"##, #"<text x="2" y="10">a b c</text>"#),
    (
      #"<text x="2 8" y="10">a<tspan font-size="8">b</tspan></text>"#,
      #"<text x="2" y="10">a</text><text x="8" y="10" font-size="8">b</text>"#
    ),
    // The element of the first character of a chunk anchors it.
    (
      #"<text x="10" y="10"><tspan text-anchor="end">a</tspan>b</text>"#,
      #"<text x="10" y="10" text-anchor="end">ab</text>"#
    ),
  ]

  @Test("tspans place their characters, and the white space of text collapses across them", arguments: tspanTexts)
  func tspanPositions(text: String, same: String) async throws {
    func glyphBounds(_ content: String) async throws -> CGRect {
      let tree = try await renderTree(#"<g font-size="4">"# + content + "</g>")
      return try shapes(of: children(of: tree)).map { try #require($0.geometry).path.cgPath.boundingBoxOfPath }
        .reduce(CGRect.null) { $0.union($1) }
    }
    let actual = try await glyphBounds(text)
    let expected = try await glyphBounds(same)
    #expect(!actual.isEmpty)
    for (a, e) in [(actual.minX, expected.minX), (actual.minY, expected.minY), (actual.maxX, expected.maxX), (actual.maxY, expected.maxY)] {
      #expect(abs(a - e) < 0.001, "\(actual) isn't \(expected)")
    }
  }

  @Test("a tspan outside text isn't rendered, and a hidden tspan takes its place without painting")
  func tspanOutsideTextAndHidden() async throws {
    let outside = try await renderTree(#"<g><tspan x="2" y="10">a</tspan></g>"#)
    let group = try #require(try children(of: outside).first?.group, "The g isn't a group")
    #expect(group.children.isEmpty)
    let hidden = try await renderTree(#"<text x="2" y="10" font-size="4">a<tspan visibility="hidden">b</tspan>c</text>"#)
    let shapes = shapes(of: try children(of: hidden))
    #expect(shapes.count == 2)
    #expect(shapes.map { $0.content == nil } == [false, true])
  }

  @Test("the animations of a tspan apply to its glyphs")
  func tspanAnimation() async throws {
    let tree = try await renderTree(
      #"<text x="2" y="10" font-size="4">a<tspan fill="red">b<set attributeName="fill" to="lime" begin="1s"/></tspan></text>"#,
      at: 2)
    let shapes = shapes(of: try children(of: tree))
    #expect(shapes.last.flatMap(fillColor(of:))?.components == [0, 1, 0, 1])
  }

  /// The children of the group of the text in a group, after the definitions.
  private func textChildren(_ content: String, definitions: String = "") async throws -> [RenderNode] {
    let tree = try await renderTree("<defs>" + definitions + #"</defs><g font-size="4">"# + content + "</g>")
    let text = try #require(try children(of: tree).last?.group, "The text isn't a group")
    return try #require(text.children.first?.group, "The text isn't a group in a group").children
  }

  private func group(_ node: RenderNode?, sourceLocation: SourceLocation = #_sourceLocation) throws -> GroupNode {
    try #require(node?.group, "The node isn't a group: \(String(describing: node))", sourceLocation: sourceLocation)
  }

  @Test("the glyphs of a tspan with opacity are a group with it, and the glyphs around it aren't")
  func tspanOpacity() async throws {
    let nodes = try await textChildren(#"<text x="2" y="10">a<tspan opacity="0.5">b</tspan>c</text>"#)
    // The text has a and c, and the tspan has b.
    #expect(nodes.count == 2)
    _ = try shape(nodes.first)
    let span = try group(nodes.last)
    #expect(span.opacity == 0.5)
    #expect(span.children.count == 1)
  }

  @Test("the group of a tspan has its clip path and mask, with the bounds of the whole text as their units")
  func tspanClipAndMask() async throws {
    let defs =
      #"<clipPath id="c" clipPathUnits="objectBoundingBox"><rect width="0.5" height="1"/></clipPath>"#
      + #"<mask id="m"><rect width="20" height="20" fill="white"/></mask>"#
    let nodes = try await textChildren(
      #"<text x="2" y="10">a<tspan clip-path="url(#c)" mask="url(#m)">b</tspan></text>"#, definitions: defs)
    let span = try group(nodes.last)
    #expect(span.clip != nil)
    #expect(span.mask != nil)
  }

  @Test("a tspan with a filter is filtered with the bounds of the whole text")
  func tspanFilter() async throws {
    let nodes = try await textChildren(
      #"<text x="2" y="10">aaaa<tspan filter="url(#f)">b</tspan></text>"#,
      definitions: #"<filter id="f"><feOffset dx="1"/></filter>"#)
    let textFrame = try #require(try shape(nodes.first).geometry).frame
    let filtered = try #require(nodes.last?.filtered, "The tspan isn't filtered")
    #expect(filtered.frame == textFrame)
  }

  @Test("the opacity of a tspan applies to the glyphs and the lines of the spans in it")
  func nestedTspanOpacity() async throws {
    let nodes = try await textChildren(
      #"<text x="2" y="10">a<tspan opacity="0.5" text-decoration="line-through">b<tspan>c</tspan></tspan>d</text>"#)
    // The text has a and d, and the outer tspan has the glyphs of b and of c, and the line through them.
    #expect(nodes.count == 2)
    let span = try group(nodes.last)
    #expect(span.children.count == 3)
  }

  @Test("the glyphs of a rotated character turn together about the position of the character")
  func clusterRotation() async throws {
    func glyphBounds(_ content: String) async throws -> CGRect {
      let tree = try await renderTree(#"<g font-size="8">"# + content + "</g>")
      return try shapes(of: children(of: tree)).map { try #require($0.geometry).path.cgPath.boundingBoxOfPath }
        .reduce(CGRect.null) { $0.union($1) }
    }
    // An o with a combining low line, whose glyphs Core Text gives apart.
    let plain = try await glyphBounds("<text x=\"5\" y=\"10\">o\u{0332}</text>")
    let rotated = try await glyphBounds("<text x=\"5\" y=\"10\" rotate=\"90\">o\u{0332}</text>")
    // A quarter turn clockwise about the position of the character, (5, 10).
    let expected = CGRect(x: 5 - (plain.maxY - 10), y: 10 + (plain.minX - 5), width: plain.height, height: plain.width)
    for (a, e) in [
      (rotated.minX, expected.minX), (rotated.minY, expected.minY), (rotated.maxX, expected.maxX),
      (rotated.maxY, expected.maxY),
    ] {
      #expect(abs(a - e) < 0.01, "\(rotated) isn't \(expected)")
    }
  }

  @Test("the glyphs that rotate turns, painted with a pattern, are one shape in the user space as with colors")
  func turnedGlyphPaint() async throws {
    let pattern =
      #"<pattern id="p" patternUnits="userSpaceOnUse" width="2" height="2"><rect width="1" height="1"/></pattern>"#
    let painted = shapes(
      of: try children(
        of: try await renderTree(
          pattern + #"<g font-size="8"><text x="2" y="15" rotate="30" fill="url(#p)">ab</text></g>"#)))
    let colored = shapes(
      of: try children(of: try await renderTree(#"<g font-size="8"><text x="2" y="15" rotate="30">ab</text></g>"#)))
    #expect(painted.count == 1)
    #expect(colored.count == 1)
    let shape = try #require(painted.first)
    #expect(shape.transform == .identity)
    let bounds = try #require(shape.geometry).path.cgPath.boundingBoxOfPath
    let expected = try #require(colored.first?.geometry).path.cgPath.boundingBoxOfPath
    for (a, e) in [
      (bounds.minX, expected.minX), (bounds.minY, expected.minY), (bounds.maxX, expected.maxX),
      (bounds.maxY, expected.maxY),
    ] {
      #expect(abs(a - e) < 0.01, "\(bounds) isn't \(expected)")
    }
  }

  @Test("the language of text chooses the glyphs of Han characters, and an element inherits it")
  func textLanguage() async throws {
    func outline(_ content: String) async throws -> CGPath {
      let tree = try await renderTree(#"<g font-size="16">"# + content + "</g>")
      return try #require(shapes(of: try children(of: tree)).first?.geometry).path.cgPath
    }
    let japanese = try await outline(#"<text x="2" y="16" xml:lang="ja">直</text>"#)
    let chinese = try await outline(#"<text x="2" y="16" xml:lang="zh-HANT">直</text>"#)
    let inherited = try await outline(#"<g lang="zh-Hant"><text x="2" y="16">直</text></g>"#)
    #expect(japanese != chinese)
    #expect(chinese == inherited)
  }

  /// The color glyphs of a shape of the text in a group, with their opacity, or `nil` if no shape has them.
  private func colorGlyphs(_ content: String) async throws -> (glyphs: [ColorGlyph], opacity: CGFloat)? {
    let tree = try await renderTree(#"<g font-size="16">"# + content + "</g>")
    for shape in shapes(of: try children(of: tree)) {
      if case .colorGlyphs(let glyphs, let opacity)? = shape.content { return (glyphs, opacity) }
    }
    return nil
  }

  @Test("emoji are color glyphs drawn with the opacity of the fill, and fill none draws none")
  func emojiGlyphs() async throws {
    let emoji = try #require(try await colorGlyphs(#"<text x="2" y="16" fill-opacity="0.5">a😀😁</text>"#))
    #expect(emoji.glyphs.count == 2)
    #expect(emoji.opacity == 0.5)
    // The glyphs go along the line after the a, at the baseline.
    let first = try #require(emoji.glyphs.first).transform
    let second = try #require(emoji.glyphs.last).transform
    #expect(first.tx > 2 && second.tx > first.tx)
    #expect(abs(first.ty - 16) < 0.01)
    #expect(try await colorGlyphs(#"<text x="2" y="16" fill="none">😀</text>"#) == nil)
    #expect(try await colorGlyphs(#"<text x="2" y="16">ab</text>"#) == nil)
  }

  /// Text with spacings, and text with the same glyphs placed by `dx`.
  private static let spacedTexts: [(String, String)] = [
    (#"<text x="2" y="10" letter-spacing="2">ab</text>"#, #"<text x="2" y="10" dx="0 2">ab</text>"#),
    (#"<text x="2" y="10" letter-spacing="50%">ab</text>"#, #"<text x="2" y="10" dx="0 2">ab</text>"#),
    (#"<text x="2" y="10" word-spacing="3">a b</text>"#, #"<text x="2" y="10" dx="0 0 3">a b</text>"#),
    (#"<text x="2" y="10">a<tspan letter-spacing="2">bc</tspan></text>"#, #"<text x="2" y="10" dx="0 0 2">abc</text>"#),
    // The space after the last character doesn't count in the width that text-anchor anchors.
    (
      #"<text x="10" y="10" text-anchor="end" letter-spacing="2">ab</text>"#,
      #"<text x="10" y="10" text-anchor="end" dx="0 2">ab</text>"#
    ),
  ]

  @Test("letter-spacing and word-spacing add space after characters and spaces", arguments: spacedTexts)
  func textSpacing(text: String, same: String) async throws {
    func glyphBounds(_ content: String) async throws -> CGRect {
      let tree = try await renderTree(#"<g font-size="4">"# + content + "</g>")
      return try shapes(of: children(of: tree)).map { try #require($0.geometry).path.cgPath.boundingBoxOfPath }
        .reduce(CGRect.null) { $0.union($1) }
    }
    let actual = try await glyphBounds(text)
    let expected = try await glyphBounds(same)
    #expect(!actual.isEmpty)
    for (a, e) in [(actual.minX, expected.minX), (actual.minY, expected.minY), (actual.maxX, expected.maxX), (actual.maxY, expected.maxY)] {
      #expect(abs(a - e) < 0.01, "\(actual) isn't \(expected)")
    }
  }

  /// The bounds of the outlines of the glyphs of text, and of the shape of each element that has glyphs.
  private func textBounds(_ content: String) async throws -> (all: CGRect, shapes: [CGRect]) {
    let tree = try await renderTree(#"<g font-size="4">"# + content + "</g>")
    let shapes = try shapes(of: children(of: tree)).map { try #require($0.geometry).path.cgPath.boundingBoxOfPath }
    return (shapes.reduce(CGRect.null) { $0.union($1) }, shapes)
  }

  @Test("textLength with spacing moves the end of the text by the change of the length")
  func textLengthSpacing() async throws {
    let short = try await textBounds(#"<text x="2" y="10" textLength="20">abc</text>"#).all
    let long = try await textBounds(#"<text x="2" y="10" textLength="30">abc</text>"#).all
    #expect(abs(long.minX - short.minX) < 0.01)
    #expect(abs(long.maxX - short.maxX - 10) < 0.01)
    // The glyphs keep their sizes.
    #expect(abs(long.height - short.height) < 0.01)
  }

  @Test("textLength with spacingAndGlyphs stretches the glyphs from the start of the text")
  func textLengthStretch() async throws {
    let short = try await textBounds(#"<text x="2" y="10" textLength="20" lengthAdjust="spacingAndGlyphs">abc</text>"#)
    let long = try await textBounds(#"<text x="2" y="10" textLength="40" lengthAdjust="spacingAndGlyphs">abc</text>"#)
    #expect(abs((long.all.maxX - 2) - 2 * (short.all.maxX - 2)) < 0.01)
    #expect(abs(long.all.height - short.all.height) < 0.01)
  }

  @Test("textLength of a tspan moves the characters after it, with the space after its last character")
  func tspanTextLength() async throws {
    let short = try await textBounds(#"<text x="2" y="10">a<tspan textLength="10">bc</tspan>d</text>"#).shapes
    let long = try await textBounds(#"<text x="2" y="10">a<tspan textLength="14">bc</tspan>d</text>"#).shapes
    // The text has a and d, and the tspan has b and c, with one space between them.
    #expect(abs(long[0].maxX - short[0].maxX - 8) < 0.01)
    #expect(abs(long[1].maxX - short[1].maxX - 4) < 0.01)
  }

  @Test("textLength doesn't move characters with absolute positions, and the textLength of descendants applies first")
  func textLengthAbsolutePositions() async throws {
    let lines = #"<tspan x="2" y="10" textLength="10">ab</tspan><tspan x="2" y="20" textLength="12">cd</tspan>"#
    let adjusted = try await textBounds(#"<text textLength="60">"# + lines + "</text>").shapes
    let plain = try await textBounds("<text>" + lines + "</text>").shapes
    #expect(adjusted.count == 2)
    for (a, p) in zip(adjusted, plain) {
      #expect(abs(a.minX - p.minX) < 0.01 && abs(a.maxX - p.maxX) < 0.01, "\(a) isn't \(p)")
    }
  }

  @Test("textLength of vertical text is along the line")
  func verticalTextLength() async throws {
    let short = try await textBounds(#"<text x="10" y="2" writing-mode="tb" textLength="20">abc</text>"#).all
    let long = try await textBounds(#"<text x="10" y="2" writing-mode="tb" textLength="30">abc</text>"#).all
    #expect(abs(long.maxY - short.maxY - 10) < 0.01)
    #expect(abs(long.width - short.width) < 0.01)
  }

  /// Text with a textLength that doesn't apply.
  private static let ignoredTextLengths = [
    #"<text x="2" y="10" textLength="-5">abc</text>"#,
    #"<text x="2" y="10" textLength="inherit">abc</text>"#,
    #"<g textLength="30"><text x="2" y="10">abc</text></g>"#,
  ]

  @Test("textLength that's negative, inherit, or on another element doesn't apply", arguments: ignoredTextLengths)
  func ignoredTextLength(text: String) async throws {
    let actual = try await textBounds(text).all
    let expected = try await textBounds(#"<text x="2" y="10">abc</text>"#).all
    #expect(actual == expected)
  }

  @Test("a spacing of 0 keeps the kerning of the font")
  func zeroSpacing() async throws {
    func glyphBounds(_ content: String) async throws -> CGRect {
      let tree = try await renderTree(#"<g font-size="4">"# + content + "</g>")
      return try #require(
        try shape(
          try children(of: tree).first.flatMap { node in
            if case .group(let group) = node { group.children.first } else { nil }
          }
        ).geometry
      ).path.cgPath.boundingBoxOfPath
    }
    let spaced = try await glyphBounds(#"<text x="2" y="10" letter-spacing="0" word-spacing="normal">AVA</text>"#)
    let plain = try await glyphBounds(#"<text x="2" y="10">AVA</text>"#)
    #expect(spaced == plain)
  }

  /// The bounds of the outlines of a shape.
  private func bounds(of shape: ShapeNode) throws -> CGRect {
    try #require(shape.geometry).path.cgPath.boundingBoxOfPath
  }

  @Test("an underline goes under the glyphs, and it's a shape of its own, painted before them")
  func underline() async throws {
    let plain = try shape(try children(of: try await renderTree(#"<text x="2" y="10" font-size="4">ab</text>"#)).first)
    let decorated = shapes(
      of: try children(
        of: try await renderTree(#"<text x="2" y="10" font-size="4" text-decoration="underline">ab</text>"#)))
    try #require(decorated.count == 2)
    let (line, glyphs) = (decorated[0], decorated[1])
    #expect(try bounds(of: glyphs) == bounds(of: plain))
    // The glyphs go a little below the baseline, and the underline further.
    #expect(try bounds(of: line).maxY > bounds(of: plain).maxY + 0.2)
    #expect(try bounds(of: line).minX <= bounds(of: plain).minX)
  }

  @Test(
    "the lines of text are shapes apart from the glyphs: the underline and the overline before, the line through after",
    arguments: [
      (#"<text x="2" y="10" font-size="4" text-decoration="underline overline line-through">ab</text>"#, 0),
      (#"<text x="2" y="10" font-size="4">a<tspan text-decoration="underline overline line-through">b</tspan></text>"#, 1),
    ])
  func decorationShapes(content: String, first: Int) async throws {
    let plain = try await renderTree(#"<text x="2" y="10" font-size="4">ab</text>"#)
    let glyphs = try bounds(of: try shape(try children(of: plain).first))
    let shapes = shapes(of: try children(of: try await renderTree(content)))
    // The underline and the overline, the glyphs that they decorate, and the line through them.
    try #require(shapes.count == first + 3)
    let (lines, through) = (try bounds(of: shapes[first]), try bounds(of: shapes[first + 2]))
    #expect(lines.minY < glyphs.minY + 1)
    #expect(lines.maxY > glyphs.maxY - 0.2)
    #expect(through.height < 1)
    #expect(through.minY > glyphs.minY && through.maxY < glyphs.maxY)
  }

  @Test(
    "a stroke painted first strokes the underline and the glyphs before it fills them, as one shape of both did",
    arguments: [("stroke", [false, false, true, true]), ("normal", [true, true, false, false])])
  func decorationPaintOrder(paintOrder: String, fills: [Bool]) async throws {
    let tree = try await renderTree(
      #"<text x="2" y="10" font-size="4" fill="blue" stroke="lime" paint-order="\#(paintOrder)" "#
        + #"text-decoration="underline">ab</text>"#)
    let shapes = shapes(of: try children(of: tree))
    try #require(shapes.count == 4)
    #expect(shapes.map { fillColor(of: $0) != nil } == fills)
    // The underline, then the glyphs, in each step.
    #expect(try bounds(of: shapes[0]).height < 1 && bounds(of: shapes[2]).height < 1)
    #expect(try bounds(of: shapes[1]).height > 1 && bounds(of: shapes[3]).height > 1)
  }

  @Test("a line declared around text is drawn with the paints of the element that declares it, under the glyphs")
  func decorationAroundText() async throws {
    let tree = try await renderTree(
      #"<g text-decoration="underline" fill="red"><text x="2" y="10" font-size="4" fill="lime">a"#
        + #"<tspan fill="blue">bcd</tspan></text></g>"#)
    let shapes = shapes(of: try children(of: tree))
    try #require(shapes.count == 3)
    #expect(shapes.map { fillColor(of: $0)?.components ?? [] } == [[1, 0, 0, 1], [0, 1, 0, 1], [0, 0, 1, 1]])
    // The underline goes under the glyphs of the text and of the tspan.
    #expect(try bounds(of: shapes[0]).minX <= bounds(of: shapes[1]).minX + 0.5)
    #expect(try bounds(of: shapes[0]).maxX >= bounds(of: shapes[2]).maxX - 0.5)
    #expect(try bounds(of: shapes[0]).minY > bounds(of: shapes[2]).maxY - 1)
    // The shape of the line is a copy in the text, which doesn't take the identity of the node of the group.
    let group = try group(try children(of: tree).first)
    #expect(shapes[0].id.element == group.id.element)
    #expect(shapes[0].id != group.id)
  }

  @Test("lines declared by elements around each other are drawn with the paints of each one, the outer one first")
  func nestedDecorationsAroundText() async throws {
    let tree = try await renderTree(
      #"<g text-decoration="underline" fill="red"><g text-decoration="overline line-through" fill="blue">"#
        + #"<text x="2" y="10" font-size="4" fill="lime">ab</text></g></g>"#)
    let shapes = shapes(of: try children(of: tree))
    try #require(shapes.count == 4)
    // The underline, the overline, the glyphs, and the line through them.
    #expect(
      shapes.map { fillColor(of: $0)?.components ?? [] } == [[1, 0, 0, 1], [0, 0, 1, 1], [0, 1, 0, 1], [0, 0, 1, 1]])
    #expect(try bounds(of: shapes[1]).minY < bounds(of: shapes[2]).minY + 1)
  }

  @Test("an element around text and a span in it that declare the same line both draw it, the outer one first")
  func sameDecorationsAroundAndInText() async throws {
    let tree = try await renderTree(
      #"<g text-decoration="underline" fill="red"><text x="2" y="10" font-size="4" fill="lime">ab"#
        + #"<tspan text-decoration="underline" fill="blue">cd</tspan></text></g>"#)
    let shapes = shapes(of: try children(of: tree))
    try #require(shapes.count == 4)
    #expect(
      shapes.map { fillColor(of: $0)?.components ?? [] } == [[1, 0, 0, 1], [0, 1, 0, 1], [0, 0, 1, 1], [0, 0, 1, 1]])
    // The line of the group goes under the characters of the span too, and the span has its own line before its
    // glyphs, which is painted over the line of the group.
    let spanGlyphs = try await renderTree(
      #"<g fill="red"><text x="2" y="10" font-size="4" fill="lime">ab<tspan fill="blue">cd</tspan></text></g>"#)
    let glyphs = try bounds(of: try #require(self.shapes(of: try children(of: spanGlyphs)).last))
    #expect(try bounds(of: shapes[0]).maxX >= glyphs.maxX - 0.5)
    #expect(try bounds(of: shapes[2]).maxY > glyphs.maxY)
  }

  @Test("a span with text-decoration none or initial keeps the lines that the elements around it declare")
  func decorationsThatSpansCantRemove() async throws {
    for value in ["none", "initial"] {
      let tree = try await renderTree(
        #"<g text-decoration="underline" fill="red"><text x="2" y="10" font-size="4">ab"#
          + #"<tspan style="text-decoration: \#(value)">cd</tspan></text></g>"#)
      let line = try bounds(of: try #require(shapes(of: try children(of: tree)).first))
      let plain = try await renderTree(#"<text x="2" y="10" font-size="4">abcd</text>"#)
      let glyphs = try bounds(of: try shape(try children(of: plain).first))
      #expect(line.maxX >= glyphs.maxX - 0.5, "\(value)")
    }
  }

  @Test("the line that an element around text declares has the thickness of the font of that element")
  func decorationAroundTextFont() async throws {
    func underline(_ size: Int) async throws -> CGRect {
      let tree = try await renderTree(
        #"<g text-decoration="underline" fill="red" font-size="\#(size)"><text x="2" y="10" font-size="4">a</text></g>"#)
      let line = try #require(shapes(of: try children(of: tree)).first)
      return try bounds(of: line)
    }
    #expect(try await underline(16).height > underline(4).height * 2)
  }

  /// The bounds of the line that an element around text declares, in a font of 20, which is the first shape.
  private func decorationAround(_ declaration: String, text: String = "ab") async throws -> CGRect {
    let tree = try await renderTree(
      #"<g style="\#(declaration)" fill="red" font-size="20"><text x="2" y="30">\#(text)</text></g>"#)
    let line = try #require(shapes(of: try children(of: tree)).first)
    return try bounds(of: line)
  }

  @Test("text-decoration-thickness sets the thickness of the line, as a length or a percentage of the font size")
  func decorationThickness() async throws {
    let auto = try await decorationAround("text-decoration: underline")
    #expect(try await decorationAround("text-decoration: underline from-font") == auto)
    let length = try await decorationAround("text-decoration: underline 4px")
    #expect(abs(length.height - 4) < 0.01)
    let percentage = try await decorationAround("text-decoration-line: underline; text-decoration-thickness: 10%")
    #expect(abs(percentage.height - 2) < 0.01)
    let em = try await decorationAround("text-decoration: underline 0.25em")
    #expect(abs(em.height - 5) < 0.01)
    // A thicker underline keeps its edge next to the glyphs and grows away from them.
    #expect(abs(length.minY - auto.minY) < 0.01)
    #expect(length.maxY > auto.maxY)
    // A line through the text grows both ways from its middle.
    let through = try await decorationAround("text-decoration: line-through")
    let thickThrough = try await decorationAround("text-decoration: line-through 4px")
    #expect(abs(through.midY - thickThrough.midY) < 0.01)
  }

  @Test("the styles of text-decoration draw two lines, dots, dashes or a wave, in proportion to the thickness")
  func decorationStyles() async throws {
    // Spaces that have no outlines, as wide as ten of them.
    let text = String(repeating: "\u{A0}", count: 10)
    let solid = try await decorationAround("text-decoration: underline 2px", text: text)
    let double = try await decorationAround("text-decoration: underline double 2px", text: text)
    #expect(abs(double.height - 6) < 0.01)
    #expect(abs(double.minY - solid.minY) < 0.01)
    let dotted = try await decorationAround("text-decoration: underline dotted 2px", text: text)
    #expect(abs(dotted.height - 2) < 0.01)
    let dashed = try await decorationAround("text-decoration: underline dashed 2px", text: text)
    #expect(abs(dashed.height - 2) < 0.01)
    #expect(abs(dashed.minX - solid.minX) < 0.01)
    let wavy = try await decorationAround("text-decoration: underline wavy 2px", text: text)
    // The wave goes up and down by 0.9 of the thickness, with the thickness of the line.
    #expect(abs(wavy.height - 5.6) < 0.1)
    #expect(abs(wavy.minY - solid.minY) < 0.1)
  }

  @Test("the dots of a line of an element around text go on across the spans of the text")
  func decorationStyleAcrossSpans() async throws {
    let tree = try await renderTree(
      #"<g style="text-decoration: underline dotted 2px" fill="red" font-size="20"><text x="2" y="30">"#
        + "\u{A0}\u{A0}<tspan>\u{A0}\u{A0}</tspan></text></g>")
    let line = try #require(shapes(of: try children(of: tree)).first)
    var centers = [CGFloat]()
    try #require(line.geometry).path.cgPath.applyWithBlock { element in
      if element.pointee.type == .moveToPoint { centers.append(element.pointee.points[0].x) }
    }
    // Each dot is an ellipse that starts at its right end, two thicknesses after the one before it.
    let gaps = zip(centers.dropFirst(), centers).map { $0 - $1 }
    #expect(!gaps.isEmpty)
    #expect(gaps.allSatisfy { abs($0 - 4) < 0.01 })
  }

  @Test("a use element that declares a line draws it with its paints on the text that it shows")
  func decorationOfUse() async throws {
    let tree = try await renderTree(
      ##"<defs><text id="t" x="2" y="10" font-size="4">a</text></defs>"##
        + ##"<use href="#t" text-decoration="underline" fill="red"/>"##)
    let node = try #require(try children(of: tree).last)
    let instance = try #require(try use(node).instance?.content)
    let shapes = shapes(of: [instance])
    try #require(shapes.count == 2)
    #expect(fillColor(of: shapes[0])?.components == [1, 0, 0, 1])
  }

  @Test("the line that a filtered element declares is drawn on the text in it")
  func decorationOfFilteredGroup() async throws {
    let tree = try await renderTree(
      ##"<filter id="f"><feOffset dx="1"/></filter>"##
        + ##"<g filter="url(#f)" text-decoration="underline" fill="red"><text x="2" y="10" font-size="4">a</text></g>"##)
    let filtered = try #require(try children(of: tree).last?.filtered, "The group isn't filtered")
    let shapes = shapes(of: [try #require(filtered.source)])
    try #require(shapes.count == 2)
    #expect(fillColor(of: shapes[0])?.components == [1, 0, 0, 1])
  }

  @Test("the lines that the elements around an element declare aren't on the text of its clip path")
  func decorationOfClippedGroup() async throws {
    let clipPath = ##"<clipPath id="c" text-decoration="underline"><text x="2" y="10" font-size="4">a</text></clipPath>"##
    let plain = try await renderTree(clipPath + ##"<rect width="20" height="20" clip-path="url(#c)"/>"##)
    // The group's font would make the underline thicker.
    let decorated = try await renderTree(
      clipPath + ##"<g text-decoration="underline" font-size="16"><rect width="20" height="20" clip-path="url(#c)"/></g>"##)
    func clipBounds(_ tree: RenderTree) throws -> CGRect {
      let rect = try #require(shapes(of: try children(of: tree)).last)
      return try #require(rect.clip).shapes.reduce(CGRect.null) { $0.union($1.path.cgPath.boundingBoxOfPath) }
    }
    #expect(try clipBounds(decorated) == clipBounds(plain))
  }

  /// The shapes of the content of the pattern that fills the last child of the root element.
  private func patternShapes(_ content: String) async throws -> [ShapeNode] {
    let tree = try await renderTree(content)
    let paint = try #require(
      try shape(try children(of: tree).last).content?.vector?.fill?.pattern, "The last child isn't filled with a pattern")
    return shapes(of: try #require(paint).content)
  }

  @Test("the line that an element around a pattern declares is drawn with its paints on the text in the pattern")
  func decorationAroundPattern() async throws {
    let shapes = try await patternShapes(
      ##"<g fill="red" text-decoration="underline"><pattern id="p" width="20" height="20" patternUnits="userSpaceOnUse">"##
        + ##"<text x="2" y="10" font-size="4" fill="blue">a</text></pattern></g>"##
        + ##"<rect width="20" height="20" fill="url(#p)"/>"##)
    try #require(shapes.count == 2)
    #expect(shapes.map { fillColor(of: $0)?.components ?? [] } == [[1, 0, 0, 1], [0, 0, 1, 1]])
  }

  @Test("a pattern that uses the children of another one draws the lines that the elements around that one declare")
  func decorationAroundReferencedPattern() async throws {
    let shapes = try await patternShapes(
      ##"<g fill="red" text-decoration="underline"><pattern id="p" width="20" height="20" patternUnits="userSpaceOnUse">"##
        + ##"<text x="2" y="10" font-size="4" fill="blue">a</text></pattern></g>"##
        + ##"<g fill="lime" text-decoration="overline"><pattern id="q" href="#p"/></g>"##
        + ##"<rect width="20" height="20" fill="url(#q)"/>"##)
    try #require(shapes.count == 2)
    #expect(shapes.map { fillColor(of: $0)?.components ?? [] } == [[1, 0, 0, 1], [0, 0, 1, 1]])
  }

  @Test("the line that an element around a mask declares is drawn with its paints on the text in the mask")
  func decorationAroundMask() async throws {
    let mask = try await lastMask(
      ##"<g fill="white" text-decoration="underline"><mask id="m">"##
        + ##"<text x="2" y="10" font-size="4" fill="gray">a</text></mask></g>"##
        + ##"<rect width="20" height="20" mask="url(#m)"/>"##)
    let shapes = shapes(of: mask.contents)
    try #require(shapes.count == 2)
    #expect(fillColor(of: shapes[0])?.components == [1, 1, 1, 1])
  }

  @Test("the line that an element around a marker declares is drawn with its paints on the text in the marker")
  func decorationAroundMarker() async throws {
    let tree = try await renderTree(
      ##"<g fill="red" text-decoration="underline"><marker id="k" markerWidth="20" markerHeight="20" "##
        + ##"markerUnits="userSpaceOnUse"><text x="2" y="10" font-size="4" fill="blue">a</text></marker></g>"##
        + ##"<path d="M0 0L1 0" stroke="black" marker-start="url(#k)"/>"##)
    let group = try group(try children(of: tree).last)
    let marker = try #require(group.children.last?.viewport, "The path has no marker")
    let shapes = shapes(of: try #require(marker.content).children)
    try #require(shapes.count == 2)
    #expect(shapes.map { fillColor(of: $0)?.components ?? [] } == [[1, 0, 0, 1], [0, 0, 1, 1]])
  }

  @Test("the line that an element around a clip path declares is in the shapes of the text in the clip path")
  func decorationAroundClipPath() async throws {
    func clipBounds(_ group: String) async throws -> CGRect {
      let tree = try await renderTree(
        group + ##"<clipPath id="c"><text x="2" y="10" font-size="4">a</text></clipPath></g>"##
          + ##"<rect width="20" height="20" clip-path="url(#c)"/>"##)
      let rect = try #require(shapes(of: try children(of: tree)).last)
      return try #require(rect.clip).shapes.reduce(CGRect.null) { $0.union($1.path.cgPath.boundingBoxOfPath) }
    }
    let plain = try await clipBounds("<g>")
    let decorated = try await clipBounds(##"<g text-decoration="underline" font-size="4">"##)
    // The line has the thickness of the font of the element that declares it.
    let thick = try await clipBounds(##"<g text-decoration="underline" font-size="16">"##)
    #expect(decorated.maxY > plain.maxY)
    #expect(thick.maxY > decorated.maxY)
  }

  @Test(
    "a line declared with var() is drawn with the paints of the element that declares it",
    arguments: [
      #"<tspan fill="blue" style="--d: line-through; text-decoration: var(--d)">b</tspan>"#,
      #"<tspan fill="blue" text-decoration="var(--d)">b</tspan>"#,
    ])
  func lineThroughWithVariable(span: String) async throws {
    let tree = try await renderTree(
      #"<text x="2" y="10" font-size="4" style="--d: line-through">a"# + span + "c</text>")
    let shapes = shapes(of: try children(of: tree))
    try #require(shapes.count == 3)
    #expect(shapes[2].id == shapes[1].id)
    #expect(fillColor(of: shapes[2])?.components == [0, 0, 1, 1])
  }

  @Test("a line declared with var() whose value isn't valid after the substitution isn't drawn")
  func invalidLineWithVariable() async throws {
    let tree = try await renderTree(
      #"<text x="2" y="10" font-size="4">a<tspan fill="blue" style="--d: red; text-decoration: var(--d)">b</tspan>c</text>"#)
    #expect(shapes(of: try children(of: tree)).count == 2)
  }

  @Test("a line through text is drawn after all the glyphs, with the paints of the element that declares it")
  func lineThrough() async throws {
    let tree = try await renderTree(
      #"<text x="2" y="10" font-size="4">a<tspan fill="blue" text-decoration="line-through">b</tspan>c</text>"#)
    let shapes = shapes(of: try children(of: tree))
    try #require(shapes.count == 3)
    #expect(shapes[2].id == shapes[1].id)
    #expect(fillColor(of: shapes[2])?.components == [0, 0, 1, 1])
    // The line is above the baseline, over the glyph.
    let line = try bounds(of: shapes[2])
    let glyph = try bounds(of: shapes[1])
    #expect(line.maxY < 10 && line.minY > glyph.minY)
  }

  @Test("an underline follows the characters that dy moves")
  func underlineFollowsPositions() async throws {
    let tree = try await renderTree(
      #"<text x="2" y="10" font-size="4" text-decoration="underline">a<tspan dy="5">b</tspan></text>"#)
    let shapes = shapes(of: try children(of: tree))
    // The underline of the text, which is painted before its glyphs, and the glyphs of the text and of the span.
    try #require(shapes.count == 3)
    // The underline of the text goes under the glyph that dy moves down by 5.
    #expect(try bounds(of: shapes[0]).maxY > bounds(of: shapes[2]).maxY + 0.2)
    #expect(try bounds(of: shapes[2]).minY > 10)
  }

  /// Text with baselines and shifts, and text with the same glyphs placed by `dy`.
  private static let shiftedTexts: [(String, String)] = [
    (
      #"<text x="2" y="10">a<tspan baseline-shift="5">b</tspan>c</text>"#,
      #"<text x="2" y="10">a<tspan dy="-5">b</tspan><tspan dy="5">c</tspan></text>"#
    ),
    (#"<text x="2" y="10">a<tspan baseline-shift="50%">b</tspan></text>"#, #"<text x="2" y="10">a<tspan dy="-2">b</tspan></text>"#),
    // The shifts of nested tspans add up.
    (
      #"<text x="2" y="10">a<tspan baseline-shift="2">b<tspan baseline-shift="3">c</tspan></tspan></text>"#,
      #"<text x="2" y="10">a<tspan dy="-2">b</tspan><tspan dy="-3">c</tspan></text>"#
    ),
    // The shift of text itself and an invalid shift don't move the glyphs.
    (#"<text x="2" y="10" baseline-shift="5">ab</text>"#, #"<text x="2" y="10">ab</text>"#),
    (#"<text x="2" y="10">a<tspan baseline-shift="qwe">b</tspan></text>"#, #"<text x="2" y="10">ab</text>"#),
    // alignment-baseline aligns only the characters of its element.
    (
      #"<text x="2" y="10">a<tspan alignment-baseline="text-before-edge">b</tspan>c</text>"#,
      #"<text x="2" y="10">a<tspan dominant-baseline="text-before-edge">b</tspan>c</text>"#
    ),
    (
      #"<text x="2" y="10" dominant-baseline="middle">a<tspan dominant-baseline="no-change">b</tspan></text>"#,
      #"<text x="2" y="10" dominant-baseline="middle">ab</text>"#
    ),
  ]

  @Test("baseline-shift moves the glyphs of tspans up, and baselines align only the glyphs of their elements", arguments: shiftedTexts)
  func baselineShift(text: String, same: String) async throws {
    func glyphBounds(_ content: String) async throws -> CGRect {
      let tree = try await renderTree(#"<g font-size="4">"# + content + "</g>")
      return try shapes(of: children(of: tree)).map { try #require($0.geometry).path.cgPath.boundingBoxOfPath }
        .reduce(CGRect.null) { $0.union($1) }
    }
    let actual = try await glyphBounds(text)
    let expected = try await glyphBounds(same)
    #expect(!actual.isEmpty)
    for (a, e) in [(actual.minX, expected.minX), (actual.minY, expected.minY), (actual.maxX, expected.maxX), (actual.maxY, expected.maxY)] {
      #expect(abs(a - e) < 0.01, "\(actual) isn't \(expected)")
    }
  }

  @Test("text aligned by its text-before-edge is below y, and by its text-after-edge above the alphabetic baseline")
  func textEdges() async throws {
    func glyphBounds(_ baseline: String) async throws -> CGRect {
      try bounds(
        of: try shape(
          try children(
            of: try await renderTree(
              #"<text x="2" y="10" font-size="4" dominant-baseline="\#(baseline)">bg</text>"#)
          ).first))
    }
    // The ascent of the font is above the tops of the glyphs.
    #expect(try await glyphBounds("text-before-edge").minY >= 10 - 0.01)
    // The glyphs go up by the descent of the font, which a glyph can go further down than.
    #expect(try await glyphBounds("text-after-edge").maxY < glyphBounds("alphabetic").maxY - 0.2)
  }

  /// Text, and the part of its width that its `text-anchor` moves it left by.
  private static let textAnchors: [(String, CGFloat)] = [
    (#"<text x="10" y="10" font-size="4">Text</text>"#, 0),
    (#"<text x="10" y="10" font-size="4" text-anchor="middle">Text</text>"#, 0.5),
    (#"<text x="10" y="10" font-size="4" text-anchor="end">Text</text>"#, 1),
    (#"<text x="10" y="10" font-size="4" style="text-anchor: end">Text</text>"#, 1),
    (#"<g text-anchor="end"><text x="10" y="10" font-size="4">Text</text></g>"#, 1),
  ]

  @Test("text-anchor moves the bounds and the glyphs of text so that its start, middle or end is at x", arguments: textAnchors)
  func textAnchor(text: String, part: CGFloat) async throws {
    let tree = try await renderTree(#"<text x="10" y="10" font-size="4">Text</text>"# + text)
    let start = try #require(try shape(try children(of: tree).first).geometry)
    var anchored = try children(of: tree).last
    if case .group(let group) = anchored {
      anchored = group.children.first
    }
    let geometry = try #require(try shape(anchored).geometry)
    let offset = -start.frame.width * part
    #expect(start.frame.width > 0)
    #expect(abs(start.frame.minX - 10) < 0.001)
    #expect(abs(geometry.frame.minX - (10 + offset)) < 0.001)
    #expect(abs(geometry.frame.width - start.frame.width) < 0.001)
    let startGlyphs = start.path.cgPath.boundingBoxOfPath
    let glyphs = geometry.path.cgPath.boundingBoxOfPath
    #expect(abs(glyphs.minX - (startGlyphs.minX + offset)) < 0.001)
    #expect(abs(glyphs.width - startGlyphs.width) < 0.001)
  }

  @Test("a group with a clip path finds its bounds without the shapes of patterns and masks")
  func clippedGroupWithPattern() async throws {
    let tree = try await renderTree(
      #"""
      <clipPath id="c"><rect width="10" height="10"/></clipPath>
      <g clip-path="url(#c)">
        <g><pattern id="p" width="2" height="2"/><mask id="m"/></g>
        <rect x="5" y="5" width="10" height="10"/>
      </g>
      """#)
    let group = try #require(try children(of: tree).last?.group, "The last child isn't a group")
    #expect(try #require(group.clip).frame == CGRect(x: 0, y: 0, width: 15, height: 15))
  }

  /// Shapes clipped by basic shapes, and the bounds of their clip paths.
  private static let clipShapes: [(String, CGRect?)] = [
    // A circle in the stroke box by default, which goes past the bounds of the rectangle.
    (#"<rect x="5" y="5" width="10" height="10" stroke="black" stroke-width="4" style="clip-path: circle()"/>"#, CGRect(x: 3, y: 3, width: 14, height: 14)),
    (#"<rect x="5" y="5" width="10" height="10" stroke="black" stroke-width="4" style="clip-path: circle() fill-box"/>"#, CGRect(x: 5, y: 5, width: 10, height: 10)),
    // The view box starts at the origin of the viewport.
    (#"<rect x="5" y="5" width="10" height="10" clip-path="circle() view-box"/>"#, CGRect(x: 0, y: 0, width: 20, height: 20)),
    (#"<rect x="5" y="5" width="10" height="10" style="clip-path: inset(1px 2px)"/>"#, CGRect(x: 7, y: 6, width: 6, height: 8)),
    (#"<rect x="5" y="5" width="10" height="10" style="clip-path: fill-box"/>"#, CGRect(x: 5, y: 5, width: 10, height: 10)),
    // An empty shape clips everything.
    (#"<rect x="5" y="5" width="10" height="10" style="clip-path: inset(50%)"/>"#, nil),
    (#"<rect x="5" y="5" width="10" height="10" style="clip-path: circle(0)"/>"#, nil),
  ]

  @Test("a basic shape clips an element in its reference box", arguments: clipShapes)
  func basicShapeClip(content: String, frame: CGRect?) async throws {
    let tree = try await renderTree(content)
    let clip = try #require(try shape(try children(of: tree).first).clip)
    if let frame {
      let box = clip.frame
      #expect(abs(box.minX - frame.minX) < 0.001 && abs(box.minY - frame.minY) < 0.001, "\(box) isn't \(frame)")
      #expect(abs(box.maxX - frame.maxX) < 0.001 && abs(box.maxY - frame.maxY) < 0.001, "\(box) isn't \(frame)")
    } else {
      #expect(clip.frame.isNull)
    }
    #expect(clip.units == .userSpaceOnUse && clip.shapes.count == 1)
  }

  @Test("a basic shape clips a group in the bounds of its children, and keeps the fill rule of a polygon")
  func basicShapeClipOfGroup() async throws {
    let tree = try await renderTree(
      #"""
      <g style="clip-path: polygon(evenodd, 0 0, 100% 0, 0 100%) fill-box">
        <rect x="5" y="5" width="10" height="10"/>
        <rect x="10" y="10" width="5" height="5"/>
      </g>
      """#)
    let clip = try #require(try group(try children(of: tree).last).clip)
    #expect(clip.frame == CGRect(x: 5, y: 5, width: 10, height: 10))
    #expect(clip.shapes.first?.fillRule == .eoFill)
  }

  @Test("a clip path that a shape in it references again clips nothing more")
  func clipPathCycle() async throws {
    let tree = try await renderTree(
      ##"""
      <clipPath id="c"><rect width="10" height="10" clip-path="url(#c)"/></clipPath>
      <rect width="20" height="20" clip-path="url(#c)"/>
      """##)
    let clip = try #require(try shape(try children(of: tree).last).clip)
    #expect(clip.frame == CGRect(x: 0, y: 0, width: 20, height: 20))
    #expect(clip.shapes.count == 1)
    #expect(clip.shapes.first?.clip == nil)
  }

  @Test("a clip path of an element whose bounds have no pixel clips nothing")
  func clipPathOfEmptyBounds() async throws {
    let tree = try await renderTree(
      ##"<clipPath id="c"><rect width="10" height="10"/></clipPath><g clip-path="url(#c)"/>"##)
    let group = try #require(try children(of: tree).last?.group, "The last child isn't a group")
    #expect(group.clip == nil)
  }

  @Test("a group of use elements has the bounds of the elements that they reference, also in its clip path")
  func clippedGroupOfUseElements() async throws {
    let tree = try await renderTree(
      ##"""
      <defs><rect id="r" x="2" y="3" width="10" height="10"/></defs>
      <clipPath id="c"><use href="#r"/></clipPath>
      <g clip-path="url(#c)"><use href="#r" x="1"/></g>
      """##)
    let group = try #require(try children(of: tree).last?.group, "The last child isn't a group")
    let clip = try #require(group.clip)
    #expect(clip.frame == CGRect(x: 3, y: 3, width: 10, height: 10))
    #expect(clip.shapes.count == 1)
  }

  @Test("a use element in a clip path takes the clip rule of the element that it references")
  func clipRuleOfUseElement() async throws {
    let tree = try await renderTree(
      ##"""
      <defs>
        <path id="p" d="M0 0h10v10h-10z" clip-rule="evenodd"/>
        <path id="q" d="M0 0h10v10h-10z"/>
      </defs>
      <clipPath id="c">
        <use href="#p"/>
        <use href="#q" clip-rule="evenodd"/>
        <use href="#q"/>
      </clipPath>
      <rect width="20" height="20" clip-path="url(#c)"/>
      """##)
    let clip = try #require(try shape(try children(of: tree).last).clip)
    #expect(clip.shapes.map(\.fillRule) == [.eoFill, .eoFill, .fill])
  }

  @Test("each glyph of text in a clip path is a shape of its own, which its clip rule fills apart")
  func textInClipPath() async throws {
    let tree = try await renderTree(
      ##"""
      <clipPath id="c" clip-rule="evenodd">
        <text x="2" y="15" font-size="8">ab<tspan x="3">ab</tspan></text>
      </clipPath>
      <rect width="20" height="20" clip-path="url(#c)"/>
      """##)
    let clip = try #require(try shape(try children(of: tree).last).clip)
    #expect(clip.shapes.count == 4)
    #expect(clip.shapes.allSatisfy { $0.fillRule == .eoFill })
  }

  @Test("a mask covers its region, and a pattern in it paints, stopping a cycle of patterns")
  func maskWithPattern() async throws {
    let tree = try await renderTree(
      ##"""
      <pattern id="p" width="1" height="1"><rect width="1" height="1" fill="url(#p)"/></pattern>
      <mask id="m"><rect width="20" height="20" fill="url(#p)"/></mask>
      <rect width="10" height="10" mask="url(#m)"/>
      """##)
    let mask = try #require(try shape(try children(of: tree).last).mask.mask, "The rectangle isn't masked")
    #expect(mask.frame == CGRect(x: 0, y: 0, width: 10, height: 10))
    // The region is 10% past the bounding box on each side by default.
    #expect(mask.region == CGRect(x: -1, y: -1, width: 12, height: 12))
    let paint = try #require(
      try shape(mask.contents.first).content?.vector?.fill?.pattern, "The content of the mask isn't filled with a pattern")
    // The rectangle in the tile references the pattern again, which paints black.
    let tile = try #require(paint)
    let color = try #require(
      try shape(tile.content.first).content?.vector?.fill?.color, "The content of the pattern isn't filled with a color")
    #expect(color == CGColor.opaqueBlack)
  }

  /// The mask of the last child of the root element.
  private func lastMask(_ content: String) async throws -> MaskEffect {
    let tree = try await renderTree(content)
    return try #require(try shape(try children(of: tree).last).mask.mask, "The last child isn't masked")
  }

  /// The mask of the first content of a mask, or `nil` if it has none.
  private func contentMask(of mask: MaskEffect) throws -> MaskEffect? {
    try shape(mask.contents.first).mask.mask
  }

  @Test("an element in a mask whose mask leads back to the mask is drawn without its mask, wherever it's drawn")
  func maskCycles() async throws {
    let tree = try await renderTree(
      ##"""
      <mask id="m1"><rect id="r1" width="20" height="20" fill="white" mask="url(#m2)"/></mask>
      <mask id="m2"><rect id="r2" width="20" height="20" fill="white" mask="url(#m1)"/></mask>
      <rect width="20" height="10" mask="url(#m1)"/>
      <rect y="10" width="20" height="10" mask="url(#m2)"/>
      """##)
    let rects = shapes(of: try children(of: tree)).map { shape -> MaskEffect? in
      if case .mask(let mask) = shape.mask { mask } else { nil }
    }
    #expect(rects.count == 2)
    let first = try #require(rects.first ?? nil)
    let last = try #require(rects.last ?? nil)
    // The first mask comes first in the document, so the element in it drops its mask, which closes the cycle.
    #expect(try contentMask(of: first) == nil)
    let second = try #require(try contentMask(of: last))
    #expect(try contentMask(of: second) == nil)
  }

  @Test("an element in a mask that it masks is drawn without its mask, and masks without a cycle stay")
  func selfMaskCycle() async throws {
    let cyclic = try await lastMask(
      ##"""
      <mask id="m"><rect width="20" height="20" fill="white" mask="url(#m)"/></mask>
      <rect width="20" height="20" mask="url(#m)"/>
      """##)
    #expect(try contentMask(of: cyclic) == nil)
    let nested = try await lastMask(
      ##"""
      <mask id="m1"><rect width="20" height="20" fill="white"/></mask>
      <mask id="m2"><rect width="20" height="20" fill="white" mask="url(#m1)"/></mask>
      <rect width="20" height="20" mask="url(#m2)"/>
      """##)
    #expect(try contentMask(of: nested) != nil)
  }

  @Test("a stroke width that's animated from a length to a percentage is their sum, resolved in the viewBox")
  func animatedStrokeWidthSum() async throws {
    let tree = try await renderTree(
      #"<style>@keyframes w { from { stroke-width: 10px } to { stroke-width: 50% } }</style>"#
        + #"<rect width="10" height="10" stroke="black" style="animation: w 1s linear"/>"#, at: 0.5)
    let stroke = try #require(try shape(try children(of: tree).last).content?.vector?.stroke, "The rect has no stroke")
    // 5px and 25% of the viewBox of 20 by 20.
    #expect(abs(stroke.width - 10) < 0.001)
  }

  @Test("a width that SMIL animates from a number to a percentage is their sum")
  func smilWidthSum() async throws {
    let tree = try await renderTree(
      #"<rect height="10" width="10"><animate attributeName="width" from="10" to="50%" dur="1s"/></rect>"#, at: 0.5)
    let frame = try #require(try shape(try children(of: tree).last).geometry).frame
    // 5 and 25% of the viewBox of 20.
    #expect(abs(frame.width - 10) < 0.001)
  }

  @Test("the children of a mask are nodes of any kind, which keep their strokes")
  func maskContentNodes() async throws {
    let mask = try await lastMask(
      ##"""
      <mask id="m">
        <g><rect width="5" height="5" fill="white"/></g>
        <line x1="0" y1="10" x2="20" y2="10" stroke="white" stroke-width="4"/>
      </mask>
      <rect width="20" height="20" mask="url(#m)"/>
      """##)
    #expect(mask.contents.count == 2)
    let group = try group(mask.contents.first)
    #expect(group.children.count == 1)
    let stroke = try #require(try shape(mask.contents.last).content?.vector?.stroke, "The line has no stroke")
    #expect(stroke.width == 4)
  }

  @Test("percentages in the content of a mask in objectBoundingBox units are of the bounding box")
  func maskContentUnits() async throws {
    let mask = try await lastMask(
      ##"""
      <mask id="m" maskContentUnits="objectBoundingBox"><rect width="50%" height="100%" fill="white"/></mask>
      <rect width="10" height="20" mask="url(#m)"/>
      """##)
    #expect(try bounds(of: try shape(mask.contents.first)) == CGRect(x: 0, y: 0, width: 0.5, height: 1))
  }

  @Test("each masked element has its own copy of the content of the mask")
  func maskContentInstances() async throws {
    let tree = try await renderTree(
      ##"""
      <mask id="m"><rect width="20" height="20" fill="white"/></mask>
      <rect width="10" height="10" mask="url(#m)"/><rect x="10" width="10" height="10" mask="url(#m)"/>
      """##)
    let ids = try shapes(of: try children(of: tree)).map { shape in
      let mask = try #require(shape.mask.mask, "The shape isn't masked")
      return try self.shape(mask.contents.first).id
    }
    #expect(ids.count == 2)
    #expect(Set(ids).count == 2)
  }

  @Test("a pattern takes the attributes and the content of the pattern that it references")
  func patternReference() async throws {
    let tree = try await renderTree(
      ##"""
      <pattern id="a" width="1" height="1"><rect width="5" height="5"/></pattern>
      <pattern id="b" href="#a" patternUnits="userSpaceOnUse" x="2" width="10" height="10"/>
      <rect width="20" height="20" fill="url(#b)"/>
      """##)
    let rect = try shape(try children(of: tree).last)
    let paint = try #require(rect.content?.vector?.fill?.pattern, "The rectangle isn't filled with a pattern")
    let pattern = try #require(paint)
    #expect(pattern.tileSize == CGSize(width: 10, height: 10))
    #expect(pattern.origin == CGPoint(x: 2, y: 0))
    let content = try shape(pattern.content.first)
    #expect(content.id.instance == [rect.id.element])
  }

  @Test("a pattern that its content references again paints black there")
  func patternCycle() async throws {
    let tree = try await renderTree(
      ##"""
      <pattern id="p" width="1" height="1"><rect width="1" height="1" fill="url(#p)"/></pattern>
      <rect width="20" height="20" fill="url(#p)"/>
      """##)
    let paint = try #require(
      try shape(try children(of: tree).last).content?.vector?.fill?.pattern, "The rectangle isn't filled with a pattern")
    let content = try shape(try #require(paint).content.first)
    let color = try #require(content.content?.vector?.fill?.color, "The content of the pattern isn't filled with a color")
    #expect(color == CGColor.opaqueBlack)
  }

  /// The markers of a shape with markers, which is a group of the shape and the viewports of its markers.
  private func markers(_ content: String) async throws -> [ViewportNode] {
    let tree = try await renderTree(
      #"<marker id="m" markerWidth="2" markerHeight="4"><rect width="1" height="1"/></marker>"# + content)
    let group = try group(try children(of: tree).last)
    #expect(try #require(group.children.first).shape != nil)
    return group.children.dropFirst().compactMap { if case .viewport(let marker) = $0 { marker } else { nil } }
  }

  @Test("shapes and groups blend with mix-blend-mode, and groups isolate with isolation")
  func blending() async throws {
    let tree = try await renderTree(
      ##"""
      <rect width="10" height="10" style="mix-blend-mode: multiply"/>
      <g style="mix-blend-mode: screen; isolation: isolate"><rect width="10" height="10"/></g>
      <g><rect width="10" height="10"/></g>
      """##)
    let nodes = try children(of: tree)
    #expect(nodes.map(\.blendMode) == [.multiply, .screen, .normal])
    let groups = nodes.compactMap { if case .group(let group) = $0 { group } else { nil } }
    #expect(groups.map(\.isolates) == [true, false])
  }

  /// Content, and whether its last shape is antialiased.
  private static let shapeRenderings: [(String, Bool)] = [
    (#"<circle r="5" shape-rendering="crispEdges"/>"#, false),
    (#"<circle r="5" shape-rendering="optimizeSpeed"/>"#, false),
    (#"<circle r="5" shape-rendering="auto"/>"#, true),
    (#"<circle r="5" shape-rendering="geometricPrecision"/>"#, true),
    (#"<g shape-rendering="optimizeSpeed"><line x2="10" stroke="black"/></g>"#, false),
    (#"<g shape-rendering="optimizeSpeed"><line x2="10" stroke="black" shape-rendering="geometricPrecision"/></g>"#, true),
    // Text and images aren't shapes.
    (#"<text x="2" y="10" font-size="4" shape-rendering="crispEdges">A</text>"#, true),
  ]

  @Test("shape-rendering turns antialiasing off for optimizeSpeed and crispEdges on shapes", arguments: shapeRenderings)
  func shapeRendering(content: String, antialiases: Bool) async throws {
    let tree = try await renderTree(content)
    #expect(try #require(shapes(of: try children(of: tree)).last).antialiases == antialiases)
  }

  /// What the nodes paint, in their order: `fill` or `stroke` for a shape that paints only that, `shape` for one that
  /// paints both, and `marker` for a marker.
  private func layers(of nodes: [RenderNode]) -> [String] {
    nodes.map {
      switch $0 {
      case .shape(let shape):
        switch shape.content {
        case .vector(_?, nil, _)?: "fill"
        case .vector(nil, _?, _)?: "stroke"
        default: "shape"
        }
      case .viewport: "marker"
      default: "other"
      }
    }
  }

  /// Values of `paint-order` on a path with a marker at each of its two vertices, and what it paints in its order.
  private static let paintOrderLayers: [(String, [String])] = [
    ("normal", ["shape", "marker", "marker"]),
    ("stroke", ["stroke", "fill", "marker", "marker"]),
    ("markers", ["marker", "marker", "shape"]),
    ("fill markers stroke", ["fill", "marker", "marker", "stroke"]),
    ("stroke markers", ["stroke", "marker", "marker", "fill"]),
  ]

  @Test("a shape paints its fill, its stroke and its markers in its paint order", arguments: paintOrderLayers)
  func paintOrder(order: String, expected: [String]) async throws {
    let tree = try await renderTree(
      #"<marker id="m" markerWidth="2" markerHeight="4"><rect width="1" height="1"/></marker>"#
        + #"<path d="M 2 2 L 18 18" fill="lime" stroke="blue" marker-start="url(#m)" marker-end="url(#m)" "#
        + #"paint-order="\#(order)"/>"#)
    let group = try group(try children(of: tree).last)
    #expect(layers(of: group.children) == expected)
    let ids = group.children.compactMap { if case .shape(let shape) = $0 { shape.id } else { nil } }
    #expect(Set(ids).count == ids.count)
    #expect(ids.first == group.id)
  }

  @Test("a shape without markers whose stroke is painted first paints it as a shape of its own")
  func strokeFirst() async throws {
    let tree = try await renderTree(#"<rect width="10" height="10" fill="lime" stroke="blue" paint-order="stroke"/>"#)
    let group = try group(try children(of: tree).last)
    #expect(layers(of: group.children) == ["stroke", "fill"])
    let plain = try await renderTree(#"<rect width="10" height="10" fill="lime" stroke="blue" paint-order="fill"/>"#)
    #expect(layers(of: try children(of: plain)) == ["shape"])
  }

  @Test("the glyphs of a tspan element are painted in its own paint order")
  func tspanPaintOrder() async throws {
    let tree = try await renderTree(
      #"<text x="2" y="10" font-size="4" fill="lime" stroke="blue">A<tspan paint-order="stroke">B</tspan></text>"#)
    let text = try group(try children(of: tree).last)
    #expect(layers(of: text.children) == ["shape", "stroke", "fill"])
    let ids = text.children.compactMap { if case .shape(let shape) = $0 { shape.id } else { nil } }
    #expect(Set(ids).count == ids.count)
  }

  private func expectClose(
    _ a: CGAffineTransform, _ b: CGAffineTransform, sourceLocation: SourceLocation = #_sourceLocation
  ) {
    let values = [a.a - b.a, a.b - b.b, a.c - b.c, a.d - b.d, a.tx - b.tx, a.ty - b.ty]
    #expect(values.allSatisfy { abs($0) < 0.001 }, "\(a) isn't \(b)", sourceLocation: sourceLocation)
  }

  @Test("markers are drawn after a shape at the first vertex, the vertices between and the last vertex")
  func markerVertices() async throws {
    let markers = try await markers(
      #"<path d="M 2 2 L 10 2 L 10 10" marker-start="url(#m)" marker-mid="url(#m)" marker-end="url(#m)"/>"#)
    #expect(markers.map { CGPoint(x: $0.transform.tx, y: $0.transform.ty) } == [CGPoint(x: 2, y: 2), CGPoint(x: 10, y: 2), CGPoint(x: 10, y: 10)])
    let ends = try await self.markers(
      #"<polyline points="2,2 10,2 10,10" marker-end="url(#m)" style="marker-start: url(#m)"/>"#)
    #expect(ends.count == 2)
    // A line of zero length has markers too.
    #expect(try await self.markers(#"<line x1="5" y1="5" x2="5" y2="5" marker-end="url(#m)"/>"#).count == 1)
  }

  @Test("a marker turns by orient, scales by the stroke width, and puts its reference point at the vertex")
  func markerTransform() async throws {
    let auto = try await markers(
      #"<marker id="a" refX="1" orient="auto"/><path d="M 0 0 L 10 0 L 10 10" stroke-width="2" marker-mid="url(#a)"/>"#)
    expectClose(
      try #require(auto.first).transform,
      CGAffineTransform(translationX: 10, y: 0).rotated(by: .pi / 4).scaledBy(x: 2, y: 2).translatedBy(x: -1, y: 0))
    let fixed = try await markers(
      #"<marker id="f" orient="90" markerUnits="userSpaceOnUse"/><path d="M 0 0 L 10 0" stroke-width="2" marker-start="url(#f)"/>"#)
    expectClose(try #require(fixed.first).transform, CGAffineTransform(translationX: 0, y: 0).rotated(by: .pi / 2))
    let reversed = try await markers(
      #"<marker id="r" orient="auto-start-reverse"/><path d="M 0 0 L 10 0" marker-start="url(#r)" marker-end="url(#r)"/>"#)
    expectClose(try #require(reversed.first).transform, CGAffineTransform(rotationAngle: .pi))
    expectClose(try #require(reversed.last).transform, CGAffineTransform(translationX: 10, y: 0))
  }

  @Test("a marker clips its content to its viewport unless its overflow is visible, and maps its viewBox there")
  func markerViewport() async throws {
    let hidden = try #require(try await markers(#"<path d="M 0 0 L 10 0" marker-start="url(#m)"/>"#).first)
    #expect(hidden.content?.overflowClip == CGRect(x: 0, y: 0, width: 2, height: 4))
    let visible = try #require(
      try await markers(
        #"<marker id="v" overflow="visible" viewBox="0 0 10 10" markerWidth="5" markerHeight="5"/>"#
          + #"<path d="M 0 0 L 10 0" marker-start="url(#v)"/>"#
      ).first)
    #expect(visible.content?.overflowClip == nil)
    expectClose(try #require(visible.content).viewBoxTransform, CGAffineTransform(scaleX: 0.5, y: 0.5))
  }

  @Test("a negative markerWidth or markerHeight is the initial value, 3")
  func negativeMarkerSize() async throws {
    let negative = try #require(
      try await markers(
        #"<marker id="n" markerWidth="-2" markerHeight="-1"/><path d="M 0 0 L 10 0" marker-start="url(#n)"/>"#
      ).first)
    #expect(negative.content?.overflowClip == CGRect(x: 0, y: 0, width: 3, height: 3))
  }

  @Test("a marker that inherits its overflow from the root element without one doesn't clip its content")
  func markerOverflowInherit() async throws {
    let marker = try #require(
      try await markers(
        #"<marker id="i" overflow="inherit"/><path d="M 0 0 L 10 0" marker-start="url(#i)"/>"#
      ).first)
    #expect(marker.content?.overflowClip == nil)
  }

  @Test("a marker that its content references again isn't drawn there, and a shape without markers is a shape")
  func markerCycle() async throws {
    let markers = try await markers(
      #"<marker id="c"><path d="M 0 0 L 1 0" marker-end="url(#c)"/></marker>"#
        + #"<path d="M 0 0 L 10 0" marker-end="url(#c)"/>"#)
    let marker = try #require(markers.first)
    let content = try #require(marker.content).children
    #expect(try shape(content.first).geometry != nil)
    let tree = try await renderTree(#"<path d="M 0 0 L 10 0" marker-end="url(#missing)"/>"#)
    #expect(try shape(try children(of: tree).last).geometry != nil)
  }

  @Test("the dashes of a stroke are resolved with the viewport, which percentages are relative to")
  func dashLengths() async throws {
    let tree = try await renderTree(
      #"<rect width="10" height="10" stroke="black" stroke-dasharray="10% 1mm" stroke-dashoffset="5%"/>"#)
    let stroke = try #require(
      try shape(try children(of: tree).last).content?.vector?.stroke, "The rectangle has no stroke")
    // The viewport of 20 by 20 makes 100% 20, and 1mm is 96 / 25.4 pixels.
    let dashes = try #require(stroke.dashes)
    #expect(dashes.count == 2 && abs(dashes[0] - 2) < 0.001 && abs(dashes[1] - 96 / 25.4) < 0.001, "\(dashes)")
    #expect(abs(stroke.dashOffset - 1) < 0.001)
  }

  /// Dashed shapes with `pathLength`, and their dashes and the distance into them that the stroke starts at, or `nil`
  /// for a solid stroke.
  private static let pathLengthDashes: [(String, (lengths: [CGFloat], phase: CGFloat)?)] = [
    // The dashes are scaled by the length of the path over the `pathLength`.
    (#"<path d="M0 0 H100" pathLength="4" stroke-dasharray="1 1" stroke-dashoffset="1"/>"#, ([25, 25], 25)),
    (#"<rect width="10" height="10" pathLength="4" stroke-dasharray="0.5 0.5"/>"#, ([5, 5], 0)),
    (#"<line x2="50" pathLength="25" stroke-dasharray="3 1"/>"#, ([6, 2], 0)),
    (#"<circle r="10" pathLength="1" stroke-dasharray="0.5"/>"#, ([CGFloat.pi * 10], 0)),
    // A negative `pathLength` and one that isn't a number are ignored.
    (#"<path d="M0 0 H100" pathLength="-4" stroke-dasharray="1 1" stroke-dashoffset="1"/>"#, ([1, 1], 1)),
    (#"<path d="M0 0 H100" pathLength="4px" stroke-dasharray="1 1"/>"#, ([1, 1], 0)),
    // A `pathLength` of 0 makes a dash longer than 0 infinite, so the stroke is solid, or only the dash of 0 at the
    // start of the path.
    (#"<path d="M0 0 H100" pathLength="0" stroke-dasharray="1 1" stroke-dashoffset="1"/>"#, nil),
    (#"<path d="M0 0 H100" pathLength="0" stroke-dasharray="0 1" stroke-dashoffset="1"/>"#, ([0, 101], 0)),
  ]

  @Test("pathLength scales the dashes of the stroke of a shape", arguments: pathLengthDashes)
  func pathLengthScalesDashes(content: String, expected: (lengths: [CGFloat], phase: CGFloat)?) async throws {
    let tree = try await renderTree(#"<g stroke="black">"# + content + "</g>")
    let stroke = try #require(
      try shapes(of: children(of: tree)).last?.content?.vector?.stroke, "The shape has no stroke")
    guard let expected else {
      #expect(stroke.dashes == nil)
      return
    }
    let dashes = try #require(stroke.dashes)
    #expect(dashes.count == expected.lengths.count, "\(dashes)")
    for (dash, length) in zip(dashes, expected.lengths) {
      #expect(abs(dash - length) < 0.01, "\(dashes)")
    }
    #expect(abs(stroke.dashOffset - expected.phase) < 0.01, "\(stroke.dashOffset)")
  }

  @Test("a stroke takes a gradient or a pattern as a fill does, with its opacity, also on the glyphs of tspans")
  func strokePaints() async throws {
    let servers = #"""
      <linearGradient id="g"><stop stop-color="red"/></linearGradient>
      <pattern id="p" width="1" height="1"><rect width="1" height="1"/></pattern>
      """#
    func stroke(_ content: String) async throws -> StrokeStyle? {
      let shapes = shapes(of: try children(of: try await renderTree(servers + content)))
      guard case .vector(_, let stroke, _)? = try #require(shapes.last).content else { return nil }
      return stroke
    }
    let gradient = try #require(try await stroke(#"<rect width="10" height="10" stroke="url(#g)"/>"#))
    #expect(try #require(gradient.paint.gradient, "The stroke isn't a gradient") != nil)
    let pattern = try #require(
      try await stroke(#"<rect width="10" height="10" stroke="url(#p)" stroke-opacity="0.5"/>"#))
    let patternPaint = try #require(pattern.paint.pattern, "The stroke isn't a pattern")
    let paint = try #require(patternPaint)
    #expect(paint.opacity == 0.5)
    let span = try #require(
      try await stroke(#"<text x="2" y="10" font-size="4">a<tspan stroke="url(#g)">b</tspan></text>"#))
    #expect(try #require(span.paint.gradient, "The stroke of the tspan isn't a gradient") != nil)
    #expect(try await stroke(#"<rect width="10" height="10" stroke="none"/>"#) == nil)
  }

  @Test("a line without height paints the fallback of a paint server with objectBoundingBox units, or nothing")
  func emptyBoundingBox() async throws {
    let servers = #"""
      <linearGradient id="o"><stop stop-color="red"/></linearGradient>
      <linearGradient id="u" gradientUnits="userSpaceOnUse"><stop stop-color="red"/></linearGradient>
      <pattern id="p" width="1" height="1"><rect width="1" height="1"/></pattern>
      """#
    func stroke(_ attributes: String) async throws -> StrokeStyle? {
      let tree = try await renderTree(servers + #"<line x1="2" y1="10" x2="18" y2="10" "# + attributes + "/>")
      guard case .vector(_, let stroke, _)? = try shape(try children(of: tree).last).content else { return nil }
      return stroke
    }
    func color(_ stroke: StrokeStyle?) -> [CGFloat]? {
      if case .color(let color)? = stroke?.paint { color.components } else { nil }
    }
    #expect(color(try await stroke(#"stroke="url(#o) lime""#)) == [0, 1, 0, 1])
    #expect(color(try await stroke(#"stroke="url(#p) lime" stroke-opacity="0.5""#)) == [0, 1, 0, 0.5])
    #expect(try await stroke(#"stroke="url(#o)""#) == nil)
    #expect(try await stroke(#"stroke="url(#o) none""#) == nil)
    let gradient = try #require(
      try await stroke(#"stroke="url(#u) lime""#)?.paint.gradient, "A gradient with userSpaceOnUse units isn't used")
    #expect(gradient != nil)
  }

  @Test("a reference to an element that doesn't exist or isn't a paint server paints the fallback, or nothing")
  func invalidReference() async throws {
    let elements = #"<rect id="r" width="1" height="1"/><linearGradient id="empty"/>"#
    func content(_ attributes: String) async throws -> ShapeContent? {
      let tree = try await renderTree(elements + #"<rect width="10" height="10" color="lime" "# + attributes + "/>")
      return try shape(try children(of: tree).last).content
    }
    func fill(_ attributes: String) async throws -> FillPaint? {
      guard case .vector(let fill, _, _)? = try await content(attributes) else { return nil }
      return fill
    }
    func color(_ paint: FillPaint?) -> [CGFloat]? {
      if case .color(let color)? = paint { color.components } else { nil }
    }
    #expect(color(try await fill(#"fill="url(#missing) lime""#)) == [0, 1, 0, 1])
    #expect(color(try await fill(#"fill="url(#missing) currentColor""#)) == [0, 1, 0, 1])
    #expect(color(try await fill(#"fill="url(#r) lime""#)) == [0, 1, 0, 1])
    #expect(try await fill(#"fill="url(#missing) none""#) == nil)
    #expect(try await fill(#"fill="url(#missing)""#) == nil)
    let vector = try #require(try await content(#"stroke="url(#missing)""#)?.vector)
    #expect(vector.stroke == nil, "A stroke that references nothing is painted")
    // A gradient without stops is a paint server, which paints nothing instead of the fallback.
    let empty = try #require(try await fill(#"fill="url(#empty) lime""#)?.gradient, "A gradient without stops isn't used")
    #expect(empty == nil, "A gradient without stops doesn't paint nothing")
  }

  @Test("a pattern without width or height paints the fallback, and one that references another takes its own children")
  func patternFallbackAndChildren() async throws {
    func fill(_ content: String) async throws -> FillPaint? {
      guard case .vector(let fill, _, _)? = try shape(try children(of: try await renderTree(content)).last).content
      else { return nil }
      return fill
    }
    let empty = #"<pattern id="z" width="0" height="1"><rect width="1" height="1"/></pattern>"#
    let color = try #require(
      try await fill(empty + #"<rect width="10" height="10" fill="url(#z) lime"/>"#)?.color,
      "A pattern without width doesn't paint the fallback")
    #expect(color.components == [0, 1, 0, 1])
    #expect(try await fill(empty + #"<rect width="10" height="10" fill="url(#z)"/>"#) == nil)
    let referencing = #"""
      <pattern id="a" patternUnits="userSpaceOnUse" width="10" height="10"><rect width="10" height="10" fill="red"/></pattern>
      <pattern id="b" href="#a"><rect width="10" height="10" fill="lime"/></pattern>
      <rect width="10" height="10" fill="url(#b)"/>
      """#
    let patternPaint = try #require(try await fill(referencing)?.pattern, "The rectangle isn't filled with a pattern")
    let paint = try #require(patternPaint)
    #expect(paint.tileSize == CGSize(width: 10, height: 10))
    #expect(fillColor(of: try shape(paint.content.first))?.components == [0, 1, 0, 1])
  }

  @Test("the content of a pattern with objectBoundingBox content units is scaled by the box with its strokes")
  func patternContentUnits() async throws {
    let tree = try await renderTree(
      #"""
      <pattern id="p" width="1" height="1" patternContentUnits="objectBoundingBox">
        <line x2="1" y2="1" stroke="black" stroke-width="0.1"/>
      </pattern>
      <rect x="2" y="2" width="10" height="16" fill="url(#p)"/>
      """#)
    let pattern = try #require(
      try shape(try children(of: tree).last).content?.vector?.fill?.pattern, "The rectangle isn't filled with a pattern")
    let paint = try #require(pattern)
    #expect(paint.viewBoxTransform == CGAffineTransform(scaleX: 10, y: 16))
    // The line is in the units of the box, which the transform scales with its stroke.
    let line = try shape(paint.content.first)
    #expect(line.geometry?.path.cgPath.boundingBoxOfPath == CGRect(x: 0, y: 0, width: 1, height: 1))
    let stroke = try #require(line.content?.vector?.stroke, "The line has no stroke")
    #expect(stroke.width == 0.1)
  }

  @Test("groups and lines in a pattern are drawn")
  func patternGroupsAndLines() async throws {
    let tree = try await renderTree(
      #"""
      <pattern id="p" patternUnits="userSpaceOnUse" width="10" height="10">
        <g><rect width="5" height="5"/></g><line x2="10" y2="10" stroke="black"/>
      </pattern>
      <rect width="10" height="10" fill="url(#p)"/>
      """#)
    let pattern = try #require(
      try shape(try children(of: tree).last).content?.vector?.fill?.pattern, "The rectangle isn't filled with a pattern")
    let paint = try #require(pattern)
    try #require(paint.content.count == 2)
    #expect(paint.content[0].group != nil, "The group isn't drawn")
    #expect(paint.content[1].shape != nil, "The line isn't drawn")
  }

  @Test("the root svg element and a nested one composite their content with their opacity")
  func viewportOpacity() async throws {
    let tree = try await renderTree(
      #"<svg width="10" height="10" opacity="0.25"><rect width="10" height="10"/></svg>"#, attributes: #"opacity="0.5""#)
    let root = try #require(tree.root?.viewport, "The root isn't a viewport")
    let nested = try #require(try children(of: tree).first?.viewport, "The nested svg element isn't a viewport")
    #expect(root.opacity == 0.5)
    #expect(nested.opacity == 0.25)
  }

  @Test("an element with display none that a use element references has no shape in a clip path or a mask")
  func referencedDisplayNone() async throws {
    let tree = try await renderTree(
      ##"""
      <defs><rect id="n" width="20" height="20" display="none"/><use id="u" href="#n"/></defs>
      <clipPath id="c"><use href="#n"/></clipPath>
      <mask id="m"><use href="#u" fill="white"/></mask>
      <rect width="20" height="20" clip-path="url(#c)"/>
      <rect width="20" height="20" mask="url(#m)"/>
      """##)
    let shapes = shapes(of: try children(of: tree))
    #expect(try #require(shapes.dropLast().last?.clip).shapes.isEmpty)
    let last = try #require(shapes.last)
    let mask = try #require(last.mask.mask, "The rectangle isn't masked")
    // The content shows the `<use>` element that references the one without display, which shows nothing.
    let outer = try use(try #require(mask.contents.first))
    #expect(try use(try #require(outer.instance?.content)).instance?.content == nil)
  }

  /// The radial gradient of the fill of a rectangle in an svg element with a viewBox of 40 by 20.
  private func radialGradient(_ gradient: String) async throws -> RadialGradientPaint {
    let tree = try await renderTree(
      gradient + #"<svg width="20" height="10" viewBox="0 0 40 20"><rect width="40" height="20" fill="url(#g)"/></svg>"#)
    let viewport = try #require(try children(of: tree).last?.viewport, "The last child isn't a viewport")
    return try #require(
      try shape(viewport.content?.children.first).content?.vector?.fill?.gradient??.radial,
      "The rectangle isn't filled with a radial gradient")
  }

  @Test("cy and r of a radial gradient in user space are percentages of the height and of the diagonal")
  func radialGradientLengths() async throws {
    let paint = try await radialGradient(
      #"<radialGradient id="g" gradientUnits="userSpaceOnUse"><stop stop-color="red"/></radialGradient>"#)
    #expect(paint.cx == 20)
    #expect(paint.cy == 10)
    #expect(abs(paint.r - sqrt((40 * 40 + 20 * 20) / 2) / 2) < 0.001)
  }

  @Test("a radial gradient has its focal circle and its spread method, which it takes from the one it references")
  func radialGradientFocus() async throws {
    let paint = try await radialGradient(
      ##"""
      <radialGradient id="a" gradientUnits="userSpaceOnUse" fx="5" fy="4" fr="2" spreadMethod="reflect"/>
      <radialGradient id="g" href="#a"><stop stop-color="red"/></radialGradient>
      """##)
    #expect([paint.fx, paint.fy, paint.fr] == [5, 4, 2])
    #expect(paint.spreadMethod == .reflect)
    let centered = try await radialGradient(#"<radialGradient id="g"><stop stop-color="red"/></radialGradient>"#)
    #expect([centered.fx, centered.fy, centered.fr] == [0.5, 0.5, 0])
    #expect(centered.spreadMethod == .pad)
    let negative = try await radialGradient(#"<radialGradient id="g" fr="-1"><stop stop-color="red"/></radialGradient>"#)
    #expect(negative.fr == 0)
  }

  /// Attributes of a flood, and its color, premultiplied, in the order of the pixels of the bitmap.
  private static let floodColors: [(String, [Int])] = [
    (#"flood-color="lime""#, [0, 255, 0, 255]),
    (#"flood-color="rgba(0, 255, 0, 0.5)""#, [0, 128, 0, 128]),
    (#"flood-color="lime" flood-opacity="0.5""#, [0, 128, 0, 128]),
    (#"flood-color="rgba(0, 255, 0, 0.5)" flood-opacity="0.5""#, [0, 64, 0, 64]),
    (#"flood-color="hsla(120, 100%, 25%, 0.5)""#, [0, 64, 0, 128]),
    (##"flood-color="#0f0""##, [0, 255, 0, 255]),
    (##"flood-color="#0f08""##, [0, 136, 0, 136]),
    (##"flood-color="#00ff0080""##, [0, 128, 0, 128]),
  ]

  @Test("a flood premultiplies its color by the alpha of the color and the flood opacity", arguments: floodColors)
  func floodColor(attributes: String, expected: [Int]) async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f"><feFlood "## + attributes + ##"/></filter><rect width="10" height="10" filter="url(#f)"/>"##)
    let primitive = try #require(filtered.primitives.first).primitive
    let flood: [UInt8]? = if case .flood(let color) = primitive { color } else { nil }
    let color = try #require(flood, "The primitive isn't a flood")
    #expect(color.count == 4)
    for (component, value) in zip(color, expected) {
      #expect(abs(Int(component) - value) <= 1, "\(color) isn't \(expected)")
    }
  }

  @Test("an element with a filter keeps itself without the filter, which is the source image")
  func filterSource() async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f"><feOffset dx="1"/></filter><rect width="10" height="10" filter="url(#f)"/>"##)
    let source = try shape(filtered.source)
    #expect(source.geometry?.frame == CGRect(x: 0, y: 0, width: 10, height: 10))
  }

  @Test("a filter resolves its region and the values of its primitives for the bounds of the element")
  func filterValues() async throws {
    let filtered = try await filteredNode(
      ##"""
      <filter id="f" primitiveUnits="objectBoundingBox">
        <feOffset dx="0.5" result="a"/>
        <feGaussianBlur stdDeviation="0.1 0.2" in="a" x="0" width="0.5"/>
        <feMerge><feMergeNode/><feMergeNode in="SourceGraphic"/></feMerge>
      </filter>
      <rect x="10" width="10" height="5" filter="url(#f)"/>
      """##)
    #expect(filtered.frame == CGRect(x: 10, y: 0, width: 10, height: 5))
    #expect(filtered.effectRect == CGRect(x: 9, y: -0.5, width: 12, height: 6))
    #expect(filtered.primitives.first?.result == "a")
    let translation = try #require(
      filtered.primitives[0].primitive.offset, "The first primitive isn't an offset"
    ).translation
    #expect(translation == CGAffineTransform(translationX: 5, y: 0))
    #expect(filtered.primitives[1].subregion == CGRect(x: 10, y: -0.5, width: 5, height: 6))
    let blur = try #require(filtered.primitives[1].primitive.gaussianBlur, "The second primitive isn't a Gaussian blur")
    let deviations: (x: CGFloat, y: CGFloat)? =
      if case .hetero(let x, let y) = blur.standardDeviation { (x, y) } else { nil }
    let (x, y) = try #require(deviations, "The Gaussian blur doesn't have two standard deviations")
    #expect(x == 1)
    #expect(y == 1)
    let inputs = try #require(filtered.primitives[2].primitive.merge, "The third primitive isn't a merge")
    #expect(inputs.count == 2)
    #expect(try #require(inputs.first) == nil)
  }

  @Test(
    "a primitive computes in its color-interpolation-filters, which it inherits from the filter, and is linearRGB by default"
  )
  func filterColorSpaces() async throws {
    let linear = try await filteredNode(
      ##"<filter id="f"><feOffset/><feGaussianBlur color-interpolation-filters="sRGB"/></filter>"##
        + ##"<rect width="10" height="10" filter="url(#f)"/>"##)
    #expect(linear.primitives.map(\.colorSpace) == [.linearRGB, .sRGB])
    let inherited = try await filteredNode(
      ##"<filter id="f" color-interpolation-filters="sRGB"><feOffset/><feMerge color-interpolation-filters="linearRGB"/></filter>"##
        + ##"<rect width="10" height="10" filter="url(#f)"/>"##)
    #expect(inherited.primitives.map(\.colorSpace) == [.sRGB, .linearRGB])
    let fromAncestor = try await filteredNode(
      ##"<g color-interpolation-filters="sRGB"><filter id="f"><feOffset/></filter></g>"##
        + ##"<rect width="10" height="10" filter="url(#f)"/>"##)
    #expect(fromAncestor.primitives.map(\.colorSpace) == [.sRGB])
  }

  /// The matrix that changes nothing.
  private static let identityMatrix: [Float] = [1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0]

  /// Attributes of a `feColorMatrix`, and its matrix.
  private static let colorMatrices: [(String, [Float])] = [
    (
      #"values="0 1 0 0 0, 1 0 0 0 0, 0 0 1 0 0, 0 0 0 1 0.5""#,
      [0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0.5]
    ),
    // Values that are missing, too few or too many, or not numbers, leave the colors as they are.
    ("", identityMatrix),
    (#"type="matrix" values="""#, identityMatrix),
    (#"values="1 0 0 0 0""#, identityMatrix),
    (#"values="\#(Array(repeating: "0", count: 21).joined(separator: " "))""#, identityMatrix),
    (#"values="1 0 0 0 0 0 1 0 0 0 0 0 1 0 0 0 0 0 1 x""#, identityMatrix),
    (#"type="saturate""#, identityMatrix),
    (#"type="hueRotate""#, identityMatrix),
    // A type that isn't one of the types is a matrix.
    (#"type="qwe" values="0 1 0 0 0 1 0 0 0 0 0 0 1 0 0 0 0 0 1 0""#, [0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0]),
    (
      #"type="saturate" values="0""#,
      [0.213, 0.715, 0.072, 0, 0, 0.213, 0.715, 0.072, 0, 0, 0.213, 0.715, 0.072, 0, 0, 0, 0, 0, 1, 0]
    ),
    (
      #"type="hueRotate" values="180""#,
      [-0.574, 1.43, 0.144, 0, 0, 0.426, 0.43, 0.144, 0, 0, 0.426, 1.43, -0.856, 0, 0, 0, 0, 0, 1, 0]
    ),
    (#"type="luminanceToAlpha""#, [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0.2125, 0.7154, 0.0721, 0, 0]),
  ]

  @Test("a feColorMatrix multiplies the colors by the matrix of its type and values", arguments: colorMatrices)
  func colorMatrix(attributes: String, expected: [Float]) async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f"><feColorMatrix "## + attributes + ##"/></filter>"##
        + ##"<rect width="10" height="10" filter="url(#f)"/>"##)
    let matrix = try #require(filtered.primitives.first?.primitive.colorMatrix, "The primitive isn't a color matrix").matrix
    #expect(matrix.count == 20)
    #expect(zip(matrix, expected).allSatisfy { abs($0 - $1) < 0.001 }, "\(matrix)")
  }

  /// Children of a `feComponentTransfer`, and the functions of red, green, blue and alpha.
  private static let componentTransfers: [(String, [TransferFunction])] = [
    ("", [.identity, .identity, .identity, .identity]),
    (
      #"<feFuncR type="table" tableValues="0 1, 0.5"/><feFuncG type="discrete" tableValues="1 0"/>"#
        + #"<feFuncB type="linear" slope="0.5" intercept="0.25"/>"#
        + #"<feFuncA type="gamma" amplitude="2" exponent="3" offset="-1"/>"#,
      [.table([0, 1, 0.5]), .discrete([1, 0]), .linear(slope: 0.5, intercept: 0.25), .gamma(amplitude: 2, exponent: 3, offset: -1)]
    ),
    // The last function of a component is the one that the primitive uses.
    (
      #"<feFuncB type="table" tableValues="0 0 1 1"/><feFuncB type="table" tableValues="1 1 0 0"/>"#,
      [.identity, .identity, .table([1, 1, 0, 0]), .identity]
    ),
    // A missing or invalid type, and a table without values, change nothing.
    (#"<feFuncR tableValues="1 0"/><feFuncG type="random" tableValues="1 0"/>"#, [.identity, .identity, .identity, .identity]),
    (
      #"<feFuncB type="table"/><feFuncR type="table" tableValues=""/><feFuncG type="discrete" tableValues="1px"/>"#,
      [.identity, .identity, .identity, .identity]
    ),
    // A missing or invalid number has its initial value.
    (
      #"<feFuncR type="linear" slope="0.5px" intercept="50%"/><feFuncG type="gamma" amplitude="2px" offset="0.5"/>"#,
      [.linear(slope: 1, intercept: 0), .gamma(amplitude: 1, exponent: 1, offset: 0.5), .identity, .identity]
    ),
  ]

  @Test("a feComponentTransfer maps each component by the function of its last child", arguments: componentTransfers)
  func componentTransfer(children: String, expected: [TransferFunction]) async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f"><feComponentTransfer>"## + children + ##"</feComponentTransfer></filter>"##
        + ##"<rect width="10" height="10" filter="url(#f)"/>"##)
    let functions: [TransferFunction]? =
      if case .componentTransfer(_, let red, let green, let blue, let alpha) = filtered.primitives.first?.primitive {
        [red, green, blue, alpha]
      } else {
        nil
      }
    #expect(try #require(functions, "The primitive isn't a component transfer") == expected)
  }

  /// Transfer functions, components, and what they map the components to.
  private static let transfers: [(TransferFunction, Float, Float)] = [
    // A table interpolates between its values at even intervals, and its last interval includes 1.
    (.table([0, 1, 0.5]), 0.25, 0.5),
    (.table([0, 1, 0.5]), 0.75, 0.75),
    (.table([0, 1, 0.5]), 1, 0.5),
    // Steps have even widths, and the last includes 1.
    (.discrete([1, 0, 0.5]), 0.3, 1),
    (.discrete([1, 0, 0.5]), 0.5, 0),
    (.discrete([1, 0, 0.5]), 1, 0.5),
    (.linear(slope: 0.5, intercept: 0.25), 0.5, 0.5),
    (.gamma(amplitude: 2, exponent: 2, offset: 0.1), 0.5, 0.6),
    // The results are clamped to 0 to 1.
    (.table([100, -100]), 0.25, 1),
    (.linear(slope: 999_999, intercept: 999_999), 0, 1),
    (.linear(slope: 1, intercept: -2), 0.5, 0),
  ]

  @Test("a transfer function maps a component as the specification computes it", arguments: transfers)
  func transfer(function: TransferFunction, component: Float, expected: Float) {
    #expect(abs(function.apply(component) - expected) < 0.0001, "\(function.apply(component))")
  }

  @Test("a list of filters nests them, and only the last one has the transform and the opacity of the element")
  func filterList() async throws {
    let outer = try await filteredNode(
      ##"<filter id="f"><feOffset dx="1"/></filter>"##
        + ##"<rect width="10" height="10" opacity="0.5" transform="translate(5 0)" filter="url(#f) grayscale()"/>"##)
    #expect(outer.transform == CGAffineTransform(translationX: 5, y: 0))
    #expect(outer.opacity == 0.5)
    #expect(outer.colorInterpolationFilters == .sRGB)
    #expect(outer.primitives.first?.primitive.colorMatrix != nil, "The last filter isn't a matrix")
    let inner = try #require(outer.source?.filtered, "The source of the last filter isn't filtered")
    #expect(inner.transform == .identity)
    #expect(inner.opacity == 1)
    #expect(inner.effectRect == CGRect(x: -1, y: -1, width: 12, height: 12))
    #expect(inner.primitives.first?.primitive.offset != nil, "The first filter isn't the offset")
    // The function covers what the first filter paints, which is its region.
    #expect(outer.effectRect.contains(inner.effectRect))
  }

  @Test("a reference to a missing filter in a list leaves the element without filters")
  func missingFilterInList() async throws {
    let tree = try await renderTree(##"<rect width="10" height="10" filter="grayscale() url(#missing)"/>"##)
    #expect(try #require(try children(of: tree).first).shape != nil, "The element is filtered")
  }

  @Test("a blur and a shadow cover what the source paints, as far as they move it")
  func filterFunctionRegions() async throws {
    let blur = try await filteredNode(##"<rect width="10" height="10" filter="blur(2)"/>"##)
    #expect(blur.effectRect.minX <= -6 && blur.effectRect.maxX >= 16, "\(blur.effectRect)")
    let shadow = try await filteredNode(##"<rect width="10" height="10" filter="drop-shadow(20 0)"/>"##)
    #expect(shadow.effectRect.minX <= 0 && shadow.effectRect.maxX >= 30, "\(shadow.effectRect)")
    #expect(shadow.primitives.count == 4)
  }

  @Test("a feDropShadow is a colored and blurred alpha of its input, moved by the offset, under the input")
  func dropShadow() async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f"><feDropShadow result="s" x="0" width="5" flood-color="red" flood-opacity="0.5"/></filter>"##
        + ##"<rect width="10" height="10" filter="url(#f)"/>"##)
    let steps = filtered.primitives
    #expect(steps.count == 4)
    let (input, matrix) = try #require(steps[0].primitive.colorMatrix, "The first step isn't a matrix")
    let blur = try #require(steps[1].primitive.gaussianBlur, "The second step isn't a blur")
    let offset = try #require(steps[2].primitive.offset, "The third step isn't an offset").translation
    let inputs = try #require(steps[3].primitive.merge, "The fourth step isn't a merge")
    // The first primitive takes the source graphic, and the color of red is 1 in linearRGB too.
    #expect(input == .sourceGraphic)
    #expect(matrix[4] == 1 && matrix[9] == 0 && matrix[18] == 0.5)
    let deviation: CGFloat? = if case .iso(let deviation) = blur.standardDeviation { deviation } else { nil }
    #expect(try #require(deviation, "The blur doesn't have one standard deviation: \(blur)") == 2)
    #expect(offset == CGAffineTransform(translationX: 2, y: 2))
    #expect(inputs.count == 2)
    // Only the result is clipped to the subregion, and it has the name of the primitive.
    #expect(steps[2].subregion == filtered.effectRect)
    #expect(steps[3].subregion == CGRect(x: 0, y: -1, width: 5, height: 12))
    #expect(steps[3].result == "s")
  }

  @Test("a feDropShadow after another primitive takes its result, which gets a name")
  func dropShadowAfterPrimitive() async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f" primitiveUnits="objectBoundingBox"><feOffset dx="0.1"/><feDropShadow dx="0.5" dy="10%" stdDeviation="0"/></filter>"##
        + ##"<rect width="10" height="20" filter="url(#f)"/>"##)
    let steps = filtered.primitives
    #expect(steps.count == 5)
    let name = try #require(steps[0].result)
    let input = try #require(steps[1].primitive.colorMatrix, "The second step isn't a matrix").input
    let offset = try #require(steps[3].primitive.offset, "The fourth step isn't an offset").translation
    #expect(input == .other(name), "The shadow doesn't take the named result of the offset")
    // A percentage isn't a number, so the offset has its initial value of 2 times the height.
    #expect(offset == CGAffineTransform(translationX: 5, y: 40))
  }

  /// Attributes of a `feComposite`, its operator and its coefficients.
  private static let composites: [(String, SVGCompositeOperator, [Float])] = [
    ("", .over, [0, 0, 0, 0]),
    (#"operator="z""#, .over, [0, 0, 0, 0]),
    (#"operator="in""#, .in, [0, 0, 0, 0]),
    (#"operator="out""#, .out, [0, 0, 0, 0]),
    (#"operator="atop""#, .atop, [0, 0, 0, 0]),
    (#"operator="xor""#, .xor, [0, 0, 0, 0]),
    (#"operator="arithmetic" k1="0.1" k2="0.2" k3="0.3" k4="0.4""#, .arithmetic, [0.1, 0.2, 0.3, 0.4]),
    // Coefficients that are missing or aren't numbers are 0.
    (#"operator="arithmetic" k2="0.3" k3="1px" k4="z""#, .arithmetic, [0, 0.3, 0, 0]),
  ]

  @Test("a feComposite has its operator, which is over by default, and coefficients that are 0 by default", arguments: composites)
  func composite(attributes: String, expected: SVGCompositeOperator, k expectedK: [Float]) async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f"><feComposite "## + attributes + ##" in2="SourceAlpha"/></filter>"##
        + ##"<rect width="10" height="10" filter="url(#f)"/>"##)
    let composite: (operator: SVGCompositeOperator, k: [Float], input2: SVGFilterInput?)? =
      if case .composite(let compositeOperator, let k, _, let input2) = filtered.primitives.first?.primitive {
        (compositeOperator, k, input2)
      } else {
        nil
      }
    let (compositeOperator, k, input2) = try #require(composite, "The primitive isn't a composite")
    #expect(compositeOperator == expected)
    #expect(k == expectedK)
    #expect(input2 == .sourceAlpha)
  }

  @Test("a feOffset has its input, which is the result of the primitive before without in")
  func offsetInput() async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f"><feFlood result="a"/><feOffset/><feOffset in="SourceGraphic"/><feOffset in="a"/></filter>"##
        + ##"<rect width="10" height="10" filter="url(#f)"/>"##)
    let inputs: [String] = filtered.primitives.dropFirst().map {
      guard case .offset(let input, _) = $0.primitive else { return "not an offset" }
      return switch input {
      case nil: "none"
      case .sourceGraphic: "SourceGraphic"
      case .sourceAlpha: "SourceAlpha"
      case .other(let name): name
      }
    }
    #expect(inputs == ["none", "SourceGraphic", "a"])
  }

  @Test("the filter of an svg element applies in the coordinates of its content, and the result moves to its viewport")
  func viewportFilter() async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f" filterUnits="userSpaceOnUse" x="0" y="0" width="10" height="5" primitiveUnits="objectBoundingBox">"##
        + ##"<feOffset dx="0.5"/></filter>"##
        + ##"<svg x="2" y="3" width="10" height="10" viewBox="0 0 5 5" filter="url(#f)"><rect width="4" height="4"/></svg>"##)
    #expect(filtered.effectRect == CGRect(x: 0, y: 0, width: 10, height: 5))
    #expect(filtered.frame == CGRect(x: 0, y: 0, width: 4, height: 4))
    #expect(filtered.transform == CGAffineTransform(a: 2, b: 0, c: 0, d: 2, tx: 2, ty: 3))
    let translation = try #require(filtered.primitives.first?.primitive.offset, "The primitive isn't an offset").translation
    #expect(translation == CGAffineTransform(translationX: 2, y: 0))
    let viewport = try #require(filtered.source?.viewport, "The source isn't a viewport")
    #expect(viewport.translation == .identity)
    #expect(viewport.content?.viewBoxTransform == .identity)
  }

  /// Attributes of a filter in the user space of a document of 20 by 20, and its region, which the painting limits to
  /// what shows, so that a huge one keeps its size here.
  private static let userSpaceRegions: [(String, CGRect)] = [
    (#"x="-50%" y="-50%" width="200%" height="200%""#, CGRect(x: -10, y: -10, width: 40, height: 40)),
    (#"x="30" y="-15" width="5" height="50""#, CGRect(x: 30, y: -15, width: 5, height: 50)),
    (#"x="0" y="0" width="100000" height="100000""#, CGRect(x: 0, y: 0, width: 100000, height: 100000)),
    (#"x="-100000" y="0" width="200000" height="10""#, CGRect(x: -100000, y: 0, width: 200000, height: 10)),
    // A region without area stays as it is.
    (#"x="0" y="0" width="-5" height="10""#, CGRect(x: 0, y: 0, width: -5, height: 10)),
  ]

  @Test(
    "a filter region in the user space keeps its lengths, even a huge one",
    arguments: userSpaceRegions)
  func userSpaceRegion(attributes: String, expected: CGRect) async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f" filterUnits="userSpaceOnUse" "## + attributes + ##"><feOffset/></filter>"##
        + ##"<rect width="10" height="10" filter="url(#f)"/>"##)
    #expect(filtered.effectRect == expected)
  }

  @Test("a primitive subregion in the user space keeps its lengths")
  func userSpaceSubregion() async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f" filterUnits="userSpaceOnUse" x="-10" y="-10" width="40" height="40">"##
        + ##"<feFlood x="-5" y="25" width="30" height="5"/></filter><rect width="10" height="10" filter="url(#f)"/>"##)
    #expect(filtered.primitives.first?.subregion == CGRect(x: -5, y: 25, width: 30, height: 5))
  }

  /// Elements with a filter `f` and the attributes, which the placeholder `ATTRIBUTES` stands for.
  private static let filteredElements = [
    #"<rect width="10" height="10" ATTRIBUTES/>"#,
    #"<g ATTRIBUTES><rect width="10" height="10"/></g>"#,
    ##"<use href="#r" ATTRIBUTES/>"##,
    #"<svg width="10" height="10" ATTRIBUTES><rect width="10" height="10"/></svg>"#,
    #"<text y="10" ATTRIBUTES>A<tspan>B</tspan></text>"#,
  ]

  @Test("an element with a filter draws the result with its opacity, and its source without it", arguments: filteredElements)
  func filteredOpacity(element: String) async throws {
    let filtered = try await filteredNode(
      ##"<defs><rect id="r" width="10" height="10"/></defs><filter id="f"><feOffset/></filter>"##
        + element.replacingOccurrences(of: "ATTRIBUTES", with: #"opacity="0.5" filter="url(#f)""#))
    #expect(filtered.opacity == 0.5)
    #expect(try #require(filtered.source).groupOpacity == 1)
  }

  @Test(
    "an element with a filter clips and masks the result, and its source has no clip path nor mask",
    arguments: filteredElements)
  func filteredClipAndMask(element: String) async throws {
    let filtered = try await filteredNode(
      ##"<defs><rect id="r" width="10" height="10"/></defs><clipPath id="c"><rect width="5" height="5"/></clipPath>"##
        + ##"<mask id="m"><rect width="5" height="5" fill="white"/></mask><filter id="f"><feOffset/></filter>"##
        + element.replacingOccurrences(of: "ATTRIBUTES", with: ##"clip-path="url(#c)" mask="url(#m)" filter="url(#f)""##))
    #expect(filtered.clip != nil)
    #expect(filtered.mask.isMask)
    let source = try #require(filtered.source)
    switch source {
    case .shape(let shape):
      #expect(shape.clip == nil)
      #expect(!shape.mask.isMask)
    case .group(let group):
      #expect(group.clip == nil)
      #expect(group.mask == nil)
    case .use(let use):
      #expect(use.clip == nil)
      #expect(use.mask == nil)
    case .viewport(let viewport):
      #expect(viewport.content?.clip == nil)
      #expect(viewport.content?.mask == nil)
    default:
      Issue.record("The source is \(source)")
    }
  }

  @Test("only the last of the filters of an element clips and masks its result")
  func filterListClipAndMask() async throws {
    let filtered = try await filteredNode(
      ##"<clipPath id="c"><rect width="5" height="5"/></clipPath><mask id="m"><rect width="5" height="5" fill="white"/></mask>"##
        + ##"<filter id="f"><feOffset/></filter>"##
        + ##"<rect width="10" height="10" clip-path="url(#c)" mask="url(#m)" opacity="0.5" filter="url(#f) url(#f)"/>"##)
    #expect(filtered.clip != nil)
    #expect(filtered.mask.isMask)
    #expect(filtered.opacity == 0.5)
    let first = try #require(filtered.source?.filtered, "The source of the last filter isn't the first filter")
    #expect(first.clip == nil)
    #expect(!first.mask.isMask)
    #expect(first.opacity == 1)
  }

  /// Primitives of a filter of an element of 10 by 10, whose region is -1, -1, 12, 12, and the subregion of the last.
  private static let defaultSubregions: [(String, CGRect)] = [
    // The first primitive takes the source graphic.
    (#"<feOffset/>"#, CGRect(x: -1, y: -1, width: 12, height: 12)),
    (#"<feFlood x="1" y="2" width="3" height="4"/><feOffset/>"#, CGRect(x: 1, y: 2, width: 3, height: 4)),
    (#"<feFlood x="1" y="2" width="3" height="4"/><feOffset in="SourceGraphic"/>"#, CGRect(x: -1, y: -1, width: 12, height: 12)),
    (#"<feFlood x="1" y="2" width="3" height="4"/><feOffset in="SourceAlpha"/>"#, CGRect(x: -1, y: -1, width: 12, height: 12)),
    // A name that no primitive before has given is the result of the primitive before.
    (#"<feFlood x="1" y="2" width="3" height="4"/><feOffset in="z"/>"#, CGRect(x: 1, y: 2, width: 3, height: 4)),
    // Each attribute that the primitive doesn't have comes from its inputs.
    (#"<feFlood x="1" y="2" width="3" height="4"/><feOffset x="0" height="10"/>"#, CGRect(x: 0, y: 2, width: 3, height: 10)),
    (
      #"<feFlood x="0" y="0" width="2" height="2" result="a"/><feFlood x="5" y="6" width="2" height="2"/><feComposite in="a"/>"#,
      CGRect(x: 0, y: 0, width: 7, height: 8)
    ),
    (
      #"<feFlood x="0" y="0" width="2" height="2" result="a"/><feFlood x="5" y="6" width="2" height="2"/><feComposite in2="SourceGraphic"/>"#,
      CGRect(x: -1, y: -1, width: 12, height: 12)
    ),
    (
      #"<feFlood x="0" y="0" width="2" height="2" result="a"/><feFlood x="5" y="6" width="2" height="2"/><feMerge><feMergeNode in="a"/><feMergeNode/></feMerge>"#,
      CGRect(x: 0, y: 0, width: 7, height: 8)
    ),
    (#"<feFlood x="0" y="0" width="2" height="2"/><feMerge/>"#, CGRect(x: -1, y: -1, width: 12, height: 12)),
    // A later result of the same name replaces the earlier one.
    (
      #"<feFlood x="0" y="0" width="2" height="2" result="a"/><feFlood x="5" y="6" width="2" height="2" result="a"/><feGaussianBlur in="a"/>"#,
      CGRect(x: 5, y: 6, width: 2, height: 2)
    ),
    (
      #"<feFlood x="0" y="0" width="2" height="2" result="a"/><feFlood x="5" y="6" width="2" height="2"/><feDisplacementMap in="a"/>"#,
      CGRect(x: 0, y: 0, width: 7, height: 8)
    ),
    // A flood has no inputs.
    (#"<feFlood x="1" y="2" width="3" height="4"/><feFlood/>"#, CGRect(x: -1, y: -1, width: 12, height: 12)),
  ]

  @Test(
    "the attributes of a primitive subregion default to the union of the subregions of its inputs, or to the filter region",
    arguments: defaultSubregions)
  func defaultSubregion(primitives: String, expected: CGRect) async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f">"## + primitives + ##"</filter><rect width="10" height="10" filter="url(#f)"/>"##)
    #expect(filtered.primitives.last?.subregion == expected)
  }

  @Test("a feTile repeats the subregion of its input, and its own subregion defaults to the filter region")
  func tile() async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f"><feFlood x="1" y="2" width="3" height="4" result="a"/><feOffset x="0" y="0" width="5" height="6"/>"##
        + ##"<feTile/><feTile in="a"/>"##
        + ##"<feTile in="SourceGraphic"/></filter><rect width="10" height="10" filter="url(#f)"/>"##)
    let region = CGRect(x: -1, y: -1, width: 12, height: 12)
    let tiles: [CGRect?] = filtered.primitives.dropFirst(2).map {
      guard case .tile(_, let tile) = $0.primitive else { return nil }
      return tile
    }
    #expect(tiles == [CGRect(x: 0, y: 0, width: 5, height: 6), CGRect(x: 1, y: 2, width: 3, height: 4), region])
    #expect(filtered.primitives.dropFirst(2).map(\.subregion) == [region, region, region])
  }

  /// Attributes of a `feMorphology`, its operator and its radii.
  private static let morphologies: [(String, SVGMorphologyOperator, CGSize)] = [
    ("", .erode, .zero),
    (#"operator="dilate" radius="2""#, .dilate, CGSize(width: 2, height: 2)),
    (#"operator="z" radius="2 3""#, .erode, CGSize(width: 2, height: 3)),
    (#"radius="2, 0""#, .erode, CGSize(width: 2, height: 0)),
    (#"radius="-1""#, .erode, CGSize(width: -1, height: -1)),
    // Radii that aren't one or two numbers are 0.
    (#"radius="""#, .erode, .zero),
    (#"radius="1 2 3""#, .erode, .zero),
    (#"radius="2px""#, .erode, .zero),
  ]

  @Test("a feMorphology has its operator, which is erode by default, and radii that are 0 by default", arguments: morphologies)
  func morphology(attributes: String, expected: SVGMorphologyOperator, radius expectedRadius: CGSize) async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f"><feMorphology "## + attributes + ##"/></filter>"##
        + ##"<rect width="10" height="10" filter="url(#f)"/>"##)
    let (_, morphologyOperator, radius) = try #require(
      filtered.primitives.first?.primitive.morphology, "The primitive isn't a morphology")
    #expect(morphologyOperator == expected)
    #expect(radius == expectedRadius)
  }

  @Test("the radii of a feMorphology are fractions of the size of the element in the units of its bounding box")
  func morphologyBoundingBox() async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f" primitiveUnits="objectBoundingBox"><feMorphology radius="0.1 0.5"/></filter>"##
        + ##"<rect width="10" height="20" filter="url(#f)"/>"##)
    let radius = try #require(filtered.primitives.first?.primitive.morphology, "The primitive isn't a morphology").radius
    #expect(radius == CGSize(width: 1, height: 10))
  }

  /// Attributes of a `feTurbulence`, and its primitive, where `nil` is transparent black.
  private static let turbulences: [(String, TurbulencePrimitive?)] = [
    ("", TurbulencePrimitive(type: .turbulence, baseFrequency: .zero, numOctaves: 1, seed: 0, stitchTiles: false)),
    (
      #"type="fractalNoise" baseFrequency="0.1" numOctaves="3" seed="2" stitchTiles="stitch""#,
      TurbulencePrimitive(
        type: .fractalNoise, baseFrequency: CGSize(width: 0.1, height: 0.1), numOctaves: 3, seed: 2, stitchTiles: true)
    ),
    (
      #"type="z" baseFrequency="0.1, 0.2" stitchTiles="z""#,
      TurbulencePrimitive(
        type: .turbulence, baseFrequency: CGSize(width: 0.1, height: 0.2), numOctaves: 1, seed: 0, stitchTiles: false)
    ),
    // Frequencies that aren't one or two numbers are 0, and numbers of octaves that aren't integers are 1.
    (
      #"baseFrequency="1 2 3" numOctaves="1.5""#,
      TurbulencePrimitive(type: .turbulence, baseFrequency: .zero, numOctaves: 1, seed: 0, stitchTiles: false)
    ),
    (
      #"numOctaves="0""#,
      TurbulencePrimitive(type: .turbulence, baseFrequency: .zero, numOctaves: 0, seed: 0, stitchTiles: false)
    ),
    // The seed is truncated towards 0.
    (
      #"seed="-1.5""#,
      TurbulencePrimitive(type: .turbulence, baseFrequency: .zero, numOctaves: 1, seed: -1, stitchTiles: false)
    ),
    // Negative frequencies and numbers of octaves aren't supported.
    (#"baseFrequency="0.1 -0.1""#, nil),
    (#"numOctaves="-1""#, nil),
  ]

  @Test("a feTurbulence has its type, frequencies, octaves, seed and stitching", arguments: turbulences)
  func turbulence(attributes: String, expected: TurbulencePrimitive?) async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f"><feTurbulence "## + attributes + ##"/></filter>"##
        + ##"<rect width="10" height="10" filter="url(#f)"/>"##)
    let turbulence = try #require(filtered.primitives.first?.primitive.turbulence, "The primitive isn't a turbulence")
    #expect(turbulence == expected)
  }

  @Test("the frequencies of a feTurbulence are the same in the units of the bounding box")
  func turbulenceBoundingBox() async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f" primitiveUnits="objectBoundingBox"><feTurbulence baseFrequency="0.1"/></filter>"##
        + ##"<rect width="10" height="20" filter="url(#f)"/>"##)
    let turbulence = try #require(filtered.primitives.first?.primitive.turbulence, "The primitive isn't a turbulence")
    #expect(turbulence?.baseFrequency == CGSize(width: 0.1, height: 0.1))
    #expect(filtered.primitives.first?.subregion == filtered.effectRect)
  }

  /// Attributes of a `feDisplacementMap`, and its inputs, scale and components.
  private static let displacementMaps: [(String, SVGFilterInput?, SVGFilterInput?, CGSize, SVGChannelSelector, SVGChannelSelector)] = [
    ("", nil, nil, .zero, .alpha, .alpha),
    (
      #"in="SourceAlpha" in2="SourceGraphic" scale="8" xChannelSelector="R" yChannelSelector="G""#, .sourceAlpha,
      .sourceGraphic, CGSize(width: 8, height: 8), .red, .green
    ),
    (#"scale="-2" xChannelSelector="B" yChannelSelector="A""#, nil, nil, CGSize(width: -2, height: -2), .blue, .alpha),
    // Components that aren't R, G, B or A are alpha, and a scale that isn't a number is 0.
    (#"scale="2px" xChannelSelector="r" yChannelSelector="Z""#, nil, nil, .zero, .alpha, .alpha),
  ]

  @Test("a feDisplacementMap has its inputs, its scale, which is 0 by default, and its components, which are alpha by default", arguments: displacementMaps)
  func displacementMap(
    attributes: String, input expectedInput: SVGFilterInput?, input2 expectedInput2: SVGFilterInput?,
    scale expectedScale: CGSize, x expectedX: SVGChannelSelector, y expectedY: SVGChannelSelector
  ) async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f"><feDisplacementMap "## + attributes + ##"/></filter>"##
        + ##"<rect width="10" height="10" filter="url(#f)"/>"##)
    let (input, input2, scale, x, y) = try #require(
      filtered.primitives.first?.primitive.displacementMap, "The primitive isn't a displacement map")
    #expect(input == expectedInput)
    #expect(input2 == expectedInput2)
    #expect(scale == expectedScale)
    #expect(x == expectedX)
    #expect(y == expectedY)
  }

  @Test("the scale of a feDisplacementMap is a fraction of the size of the element in the units of its bounding box")
  func displacementMapBoundingBox() async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f" primitiveUnits="objectBoundingBox"><feDisplacementMap scale="0.5"/></filter>"##
        + ##"<rect width="10" height="20" filter="url(#f)"/>"##)
    let scale = try #require(
      filtered.primitives.first?.primitive.displacementMap, "The primitive isn't a displacement map"
    ).scale
    #expect(scale == CGSize(width: 5, height: 10))
  }

  /// Attributes of a `feConvolveMatrix`, and its kernel, where `nil` is transparent black.
  private static let convolveMatrices: [(String, ConvolveMatrixPrimitive?)] = [
    (
      #"kernelMatrix="1 2 3 4 5 6 7 8 9""#,
      ConvolveMatrixPrimitive(
        columns: 3, rows: 3, kernel: [1, 2, 3, 4, 5, 6, 7, 8, 9], divisor: 45, bias: 0, targetX: 1, targetY: 1,
        edgeMode: .duplicate, preserveAlpha: false)
    ),
    (
      #"order="4 2" kernelMatrix="1 0 0 0 0 0 0 -1" divisor="2" bias="0.5" targetX="0" targetY="1" edgeMode="wrap" preserveAlpha="true""#,
      ConvolveMatrixPrimitive(
        columns: 4, rows: 2, kernel: [1, 0, 0, 0, 0, 0, 0, -1], divisor: 2, bias: 0.5, targetX: 0, targetY: 1,
        edgeMode: .wrap, preserveAlpha: true)
    ),
    // A divisor of 0 is the sum of the kernel, which is 1 if it's 0, and orders that aren't integers are truncated.
    (
      #"order="2.9 1" kernelMatrix="1 -1" divisor="0" edgeMode="z""#,
      ConvolveMatrixPrimitive(
        columns: 2, rows: 1, kernel: [1, -1], divisor: 1, bias: 0, targetX: 1, targetY: 0, edgeMode: .duplicate,
        preserveAlpha: false)
    ),
    // A sum that is 0 within the rounding of the numbers is 0.
    (
      #"kernelMatrix="0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 -0.8""#,
      ConvolveMatrixPrimitive(
        columns: 3, rows: 3, kernel: [0.1, 0.1, 0.1, 0.1, 0.1, 0.1, 0.1, 0.1, -0.8], divisor: 1, bias: 0, targetX: 1,
        targetY: 1, edgeMode: .duplicate, preserveAlpha: false)
    ),
    // Orders that aren't positive and kernels of other numbers of values pass the input through.
    (#"order="0" kernelMatrix="1""#, .passThrough),
    (#"order="3 -2" kernelMatrix="1 1 1 1 1 1""#, .passThrough),
    (#"kernelMatrix="1 1 1 1 1 1 1 1""#, .passThrough),
    ("", .passThrough),
    // Targets out of the kernel are in error.
    (#"kernelMatrix="1 1 1 1 1 1 1 1 1" targetX="3""#, nil),
    (#"kernelMatrix="1 1 1 1 1 1 1 1 1" targetY="-1""#, nil),
  ]

  @Test("a feConvolveMatrix has its kernel, divisor, bias, target, edge mode and preserveAlpha", arguments: convolveMatrices)
  func convolveMatrix(attributes: String, expected: ConvolveMatrixPrimitive?) async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f"><feConvolveMatrix "## + attributes + ##"/></filter>"##
        + ##"<rect width="10" height="10" filter="url(#f)"/>"##)
    let convolveMatrix: ConvolveMatrixPrimitive?? =
      if case .convolveMatrix(_, let matrix) = filtered.primitives.first?.primitive { matrix } else { nil }
    let matrix = try #require(convolveMatrix, "The primitive isn't a convolve matrix")
    #expect(matrix == expected)
  }

  /// Lighting primitives and their light, where `nil` is transparent black.
  private static let lightings: [(String, LightingPrimitive?)] = [
    (
      #"<feDiffuseLighting><feDistantLight azimuth="45" elevation="30"/></feDiffuseLighting>"#,
      LightingPrimitive(
        reflection: .diffuse(constant: 1), surfaceScale: 1, color: SIMD3(1, 1, 1),
        lightSource: .distant(azimuth: 45, elevation: 30))
    ),
    (
      #"<feDiffuseLighting surfaceScale="5" diffuseConstant="2" lighting-color="lime"><feDistantLight/></feDiffuseLighting>"#,
      LightingPrimitive(
        reflection: .diffuse(constant: 2), surfaceScale: 5, color: SIMD3(0, 1, 0),
        lightSource: .distant(azimuth: 0, elevation: 0))
    ),
    (
      #"<feSpecularLighting color="red" lighting-color="currentcolor" specularConstant="2" specularExponent="20"><feDistantLight/></feSpecularLighting>"#,
      LightingPrimitive(
        reflection: .specular(constant: 2, exponent: 20), surfaceScale: 1, color: SIMD3(1, 0, 0),
        lightSource: .distant(azimuth: 0, elevation: 0))
    ),
    // The first light source is the one, after the children that aren't light sources.
    (
      #"<feDiffuseLighting><desc/><rect/><feDistantLight azimuth="10"/><fePointLight/></feDiffuseLighting>"#,
      LightingPrimitive(
        reflection: .diffuse(constant: 1), surfaceScale: 1, color: SIMD3(1, 1, 1),
        lightSource: .distant(azimuth: 10, elevation: 0))
    ),
    (
      #"<feDiffuseLighting><fePointLight/><feDistantLight/></feDiffuseLighting>"#,
      LightingPrimitive(
        reflection: .diffuse(constant: 1), surfaceScale: 1, color: SIMD3(1, 1, 1), lightSource: .point(position: .zero))
    ),
    (
      #"<feDiffuseLighting><fePointLight x="1" y="2" z="-3"/></feDiffuseLighting>"#,
      LightingPrimitive(
        reflection: .diffuse(constant: 1), surfaceScale: 1, color: SIMD3(1, 1, 1),
        lightSource: .point(position: SIMD3(1, 2, -3)))
    ),
    (
      #"<feDiffuseLighting><feSpotLight/></feDiffuseLighting>"#,
      LightingPrimitive(
        reflection: .diffuse(constant: 1), surfaceScale: 1, color: SIMD3(1, 1, 1),
        lightSource: .spot(position: .zero, pointsAt: .zero, specularExponent: 1, limitingConeAngle: nil))
    ),
    // An exponent of a spot light that isn't positive is 1.
    (
      #"<feDiffuseLighting><feSpotLight x="1" y="2" z="3" pointsAtX="4" pointsAtY="5" pointsAtZ="6" specularExponent="-1" limitingConeAngle="30"/></feDiffuseLighting>"#,
      LightingPrimitive(
        reflection: .diffuse(constant: 1), surfaceScale: 1, color: SIMD3(1, 1, 1),
        lightSource: .spot(
          position: SIMD3(1, 2, 3), pointsAt: SIMD3(4, 5, 6), specularExponent: 1, limitingConeAngle: 30))
    ),
    // The exponent of a spot light is from 1 to 128, and a limiting cone angle of 0 is no cone, as Chrome and Safari
    // draw them.
    (
      #"<feDiffuseLighting><feSpotLight specularExponent="0.5" limitingConeAngle="-20"/></feDiffuseLighting>"#,
      LightingPrimitive(
        reflection: .diffuse(constant: 1), surfaceScale: 1, color: SIMD3(1, 1, 1),
        lightSource: .spot(position: .zero, pointsAt: .zero, specularExponent: 1, limitingConeAngle: -20))
    ),
    (
      #"<feDiffuseLighting><feSpotLight specularExponent="200" limitingConeAngle="0"/></feDiffuseLighting>"#,
      LightingPrimitive(
        reflection: .diffuse(constant: 1), surfaceScale: 1, color: SIMD3(1, 1, 1),
        lightSource: .spot(position: .zero, pointsAt: .zero, specularExponent: 128, limitingConeAngle: nil))
    ),
    // A negative diffuse constant lights nothing, which is black, while a missing light source and a negative
    // specular constant are in error, which is transparent.
    (
      #"<feDiffuseLighting diffuseConstant="-1"><feDistantLight/></feDiffuseLighting>"#,
      LightingPrimitive(
        reflection: .diffuse(constant: -1), surfaceScale: 1, color: SIMD3(1, 1, 1),
        lightSource: .distant(azimuth: 0, elevation: 0))
    ),
    (#"<feDiffuseLighting/>"#, nil),
    (#"<feSpecularLighting specularConstant="-1"><feDistantLight/></feSpecularLighting>"#, nil),
  ]

  @Test("a lighting primitive has its reflection, its surface, its lighting-color and its first light source", arguments: lightings)
  func lighting(primitive: String, expected: LightingPrimitive?) async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f">"## + primitive + ##"</filter><rect width="10" height="10" filter="url(#f)"/>"##)
    let lighting = try #require(filtered.primitives.first?.primitive.lighting, "The primitive isn't a lighting").lighting
    #expect(lighting == expected)
  }

  @Test("the positions of the light sources are fractions of the bounding box, and z of its diagonal divided by √2")
  func lightSourceBoundingBox() async throws {
    let filtered = try await filteredNode(
      ##"<filter id="f" primitiveUnits="objectBoundingBox"><feDiffuseLighting>"##
        + ##"<fePointLight x="0.5" y="0.25" z="0.1"/></feDiffuseLighting></filter>"##
        + ##"<rect x="10" width="10" height="20" filter="url(#f)"/>"##)
    let lighting = try #require(filtered.primitives.first?.primitive.lighting, "The primitive isn't a lighting").lighting
    #expect(lighting?.lightSource == .point(position: SIMD3(15, 5, Float(0.1 * (sqrt(500.0) / sqrt(2.0))))))
  }

  @Test("SMIL animates the attributes of a light source")
  func animatedLightSource() async throws {
    let tree = try await renderTree(
      ##"<filter id="f"><feDiffuseLighting><feSpotLight limitingConeAngle="0">"##
        + ##"<animate attributeName="limitingConeAngle" from="0" to="50" dur="10s" fill="freeze"/>"##
        + ##"</feSpotLight></feDiffuseLighting></filter><rect width="10" height="10" filter="url(#f)"/>"##, at: 5)
    let filtered = try #require(try children(of: tree).last?.filtered, "The rectangle isn't filtered")
    let lighting = try #require(
      filtered.primitives.first?.primitive.lighting?.lighting, "The primitive isn't a lighting with a light source")
    let spotAngle: Float?? =
      if case .spot(_, _, _, let angle) = lighting.lightSource { angle } else { nil }
    let angle = try #require(spotAngle, "The light source isn't a spot light")
    #expect(angle == 25)
  }

  /// A PNG of one red pixel.
  private static let redPixel =
    "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg=="

  /// The primitive of the first `feImage` of the filter of the last element.
  private func imagePrimitive(_ content: String) async throws -> ImagePrimitive? {
    let filtered = try await filteredNode(content)
    return try #require(filtered.primitives.first?.primitive.image, "The primitive isn't an image")
  }

  @Test("a feImage places an image of a data URL in its subregion by its preserveAspectRatio")
  func imageOfDataURL() async throws {
    let image = try await imagePrimitive(
      ##"<filter id="f" filterUnits="userSpaceOnUse" x="0" y="0" width="20" height="20">"##
        + ##"<feImage width="10" href=""## + Self.redPixel + ##""/></filter>"##
        + ##"<rect width="10" height="10" filter="url(#f)"/>"##)
    let paint = try #require(image?.picture, "The image isn't a picture")
    #expect(paint.rect == CGRect(x: 0, y: 5, width: 10, height: 10))
  }

  @Test("image-rendering of a feImage decides whether its image is interpolated")
  func imageRenderingOfFeImage() async throws {
    let image = try await imagePrimitive(
      ##"<filter id="f"><feImage image-rendering="optimizeSpeed" href=""## + Self.redPixel + ##""/></filter>"##
        + ##"<rect width="10" height="10" filter="url(#f)"/>"##)
    let paint = try #require(image?.picture, "The image isn't a picture")
    #expect(!paint.interpolates)
  }

  @Test("a feImage draws an element of the document at the origin of its subregion")
  func imageOfElement() async throws {
    let image = try await imagePrimitive(
      ##"<defs><rect id="r" width="4" height="4"/></defs>"##
        + ##"<filter id="f" filterUnits="userSpaceOnUse" x="0" y="0" width="20" height="20">"##
        + ##"<feImage x="5" y="6" href="#r"/></filter><rect width="10" height="10" filter="url(#f)"/>"##,
    )
    let origin = try #require(image?.element, "The image isn't an element").origin
    #expect(origin == CGPoint(x: 5, y: 6))
  }

  @Test(
    "a feImage without an element or an image of a data URL draws nothing",
    arguments: [##"href="#missing""##, "", #"href="image.png""#, #"href="data:image/png;base64,AAAA""#])
  func imageOfNothing(_ attributes: String) async throws {
    let image = try await imagePrimitive(
      ##"<filter id="f"><feImage "## + attributes + ##"/></filter><rect width="10" height="10" filter="url(#f)"/>"##)
    #expect(image == nil)
  }

  @Test("an element that a feImage draws with its own filter again draws nothing, and nested filters are no cycle")
  func imageCycle() async throws {
    let cycle = try await imagePrimitive(
      ##"<filter id="f"><feImage href="#r"/></filter>"##
        + ##"<rect id="r" width="10" height="10" filter="url(#f)"/>"##)
    #expect(cycle == nil)
    let nested = try await renderTree(
      ##"<filter id="f"><feOffset/></filter><g filter="url(#f)"><g filter="url(#f)"><rect width="10" height="10"/>"##
        + ##"</g></g>"##)
    let outer = try #require(try children(of: nested).last?.filtered, "The outer filter isn't drawn")
    let group = try group(outer.source)
    let inner = try #require(group.children.first?.filtered, "The inner filter isn't drawn")
    #expect(inner.source != nil)
  }

  @Test("a filter without children draws nothing")
  func emptyFilter() async throws {
    let tree = try await renderTree(##"<filter id="f"/><rect width="10" height="10" filter="url(#f)"/>"##)
    #expect(try children(of: tree).count == 1)
  }

  @Test("a group or an svg element with display none draws nothing")
  func containersWithoutDisplay() async throws {
    let tree = try await renderTree(
      #"<g display="none"><rect width="10" height="10"/></g><svg display="none"><rect width="10" height="10"/></svg>"#)
    #expect(try children(of: tree).isEmpty)
  }

  @Test("the bounds of an svg element don't include its children with display none")
  func svgBoundsWithoutHiddenChildren() async throws {
    let tree = try await renderTree(
      ##"""
      <clipPath id="c"><rect width="10" height="10"/></clipPath>
      <g clip-path="url(#c)">
        <svg width="20" height="20"><rect x="10" width="10" height="10" display="none"/><rect width="5" height="5"/></svg>
      </g>
      """##)
    let group = try #require(try children(of: tree).last?.group, "The last child isn't a group")
    #expect(try #require(group.clip).frame == CGRect(x: 0, y: 0, width: 5, height: 5))
  }

  @Test("a group, an svg element and a use element are masked for their bounds")
  func containerMasks() async throws {
    let tree = try await renderTree(
      ##"""
      <mask id="m"><rect width="20" height="20" fill="white"/></mask>
      <g mask="url(#m)"><rect x="2" width="5" height="5"/></g>
      <svg width="10" height="10" viewBox="0 0 5 5" mask="url(#m)"><rect width="5" height="5"/></svg>
      <use href="#r" x="3" mask="url(#m)"/>
      <defs><rect id="r" width="4" height="4"/></defs>
      """##)
    let nodes = try children(of: tree)
    let group = try #require(nodes[0].group, "The first child isn't a group")
    let svg = try #require(nodes[1].viewport, "The second child isn't a viewport")
    let use = try #require(nodes[2].use, "The third child isn't a use element")
    let groupMask = try #require(group.mask)
    #expect(groupMask.frame == CGRect(x: 2, y: 0, width: 5, height: 5))
    #expect(groupMask.region == CGRect(x: 1.5, y: -0.5, width: 6, height: 6))
    let svgContent = try #require(svg.content)
    #expect(try #require(svgContent.mask).frame == CGRect(x: 0, y: 0, width: 5, height: 5))
    #expect(try #require(use.mask).frame == CGRect(x: 3, y: 0, width: 4, height: 4))
  }

  @Test("a gradient paints whether its display, or the display of its ancestor, is none")
  func gradientWithoutDisplay() async throws {
    let tree = try await renderTree(
      ##"""
      <linearGradient id="a" display="none"><stop stop-color="lime"/></linearGradient>
      <defs display="none"><linearGradient id="b"><stop stop-color="lime"/></linearGradient></defs>
      <rect width="10" height="10" fill="url(#a)"/>
      <rect width="10" height="10" fill="url(#b)"/>
      """##)
    for node in try children(of: tree).suffix(2) {
      let gradient = try #require(
        try shape(node).content?.vector?.fill?.gradient, "The rectangle isn't filled with a gradient")
      #expect(gradient != nil, "The gradient paints nothing")
    }
  }

  @Test("a transform or a pattern transform that isn't valid is ignored")
  func invalidTransforms() async throws {
    let tree = try await renderTree(
      ##"""
      <pattern id="p" width="1" height="1" patternTransform="("><rect width="1" height="1"/></pattern>
      <rect width="10" height="10" transform="(" fill="url(#p)"/>
      """##)
    let rect = try shape(try children(of: tree).last)
    #expect(rect.transform == .identity)
    let paint = try #require(rect.content?.vector?.fill?.pattern, "The rectangle isn't filled with a pattern")
    #expect(try #require(paint).transform == .identity)
  }

  /// Elements with transforms, a point and where the transform of the last element moves the point.
  private static let transformedElements: [(String, CGPoint, CGPoint)] = [
    (
      #"<rect x="5" y="5" width="10" height="10" transform="rotate(90)" transform-origin="10 10"/>"#,
      CGPoint(x: 5, y: 5), CGPoint(x: 15, y: 5)
    ),
    (
      #"<rect x="5" y="5" width="10" height="10" style="transform: scale(2); transform-box: fill-box; transform-origin: center"/>"#,
      CGPoint(x: 5, y: 5), CGPoint(x: 0, y: 0)
    ),
    (
      #"<rect x="5" y="5" width="10" height="10" stroke="black" stroke-width="2" style="transform: scale(2); transform-box: stroke-box"/>"#,
      CGPoint(x: 5, y: 5), CGPoint(x: 6, y: 6)
    ),
    (
      #"<rect x="5" y="5" width="10" height="10" stroke-width="2" style="transform: scale(2); transform-box: border-box"/>"#,
      CGPoint(x: 5, y: 5), CGPoint(x: 5, y: 5)
    ),
    (
      #"<rect width="10" height="10" style="transform: translate(50%, 25%)"/>"#,
      CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 5)
    ),
    (
      #"<rect x="2" width="4" height="8" style="transform: translate(50%, 25%); transform-box: fill-box"/>"#,
      CGPoint(x: 0, y: 0), CGPoint(x: 2, y: 2)
    ),
    (
      #"<g style="transform: rotate(180deg); transform-box: fill-box; transform-origin: 50% 50%"><rect x="2" y="2" width="4" height="4"/></g>"#,
      CGPoint(x: 2, y: 2), CGPoint(x: 6, y: 6)
    ),
    (
      ##"<defs><rect id="r" width="4" height="4"/></defs><use href="#r" x="2" y="2" style="transform: scale(2); transform-box: content-box; transform-origin: right bottom"/>"##,
      CGPoint(x: 2, y: 2), CGPoint(x: -2, y: -2)
    ),
    // The transform of a nested svg element applies before its position, and its bounds are the bounds of its
    // content in the viewport.
    (
      #"<svg x="5" y="5" width="10" height="10" transform="rotate(90)" transform-origin="10 10"><rect width="10" height="10"/></svg>"#,
      CGPoint(x: 5, y: 5), CGPoint(x: 15, y: 5)
    ),
    (
      #"<svg x="2" y="2" width="8" height="8" viewBox="0 0 4 4" style="transform: rotate(180deg); transform-box: fill-box; transform-origin: center"><rect x="1" y="1" width="2" height="2"/></svg>"#,
      CGPoint(x: 4, y: 4), CGPoint(x: 8, y: 8)
    ),
    (
      #"<g style="transform: rotate(180deg); transform-box: fill-box; transform-origin: center"><svg x="2" y="2" width="8" height="8" viewBox="0 0 4 4" transform="translate(2)"><rect x="1" y="1" width="2" height="2"/></svg></g>"#,
      CGPoint(x: 6, y: 4), CGPoint(x: 10, y: 8)
    ),
  ]

  @Test(
    "transforms apply about the transform origin, in the reference box of the transform box",
    arguments: transformedElements)
  func transformOrigins(content: String, point: CGPoint, expected: CGPoint) async throws {
    let node = try children(of: try await renderTree(content)).last
    let transform: CGAffineTransform? =
      switch node {
      case .shape(let shape): shape.transform
      case .group(let group): group.transform
      case .use(let use): use.transform
      case .viewport(let viewport): viewport.transform
      default: nil
      }
    let moved = point.applying(try #require(transform, "The node has no transform: \(String(describing: node))"))
    #expect(abs(moved.x - expected.x) < 1e-9 && abs(moved.y - expected.y) < 1e-9, "\(moved)")
  }

  @Test("the children of an svg element with a filter keep their transforms")
  func filteredViewportChildren() async throws {
    let tree = try await renderTree(
      ##"""
      <filter id="f"><feOffset dx="1"/></filter>
      <svg width="20" height="20" transform="translate(1 2)" filter="url(#f)">
        <rect width="5" height="5" transform="translate(3 4)"/>
      </svg>
      """##)
    let filtered = try #require(try children(of: tree).last?.filtered, "The svg element isn't filtered")
    let viewport = try #require(filtered.source?.viewport, "The source isn't a viewport")
    #expect(filtered.transform == CGAffineTransform(translationX: 1, y: 2))
    #expect(viewport.transform == .identity)
    let rect = try shape(try #require(viewport.content).children.first)
    #expect(rect.transform == CGAffineTransform(translationX: 3, y: 4))
  }

  @Test("the reference box of a clipPath element is the bounds of its content")
  func clipPathTransformBox() async throws {
    let tree = try await renderTree(
      ##"""
      <clipPath id="c" style="transform: scale(2); transform-box: fill-box; transform-origin: center">
        <rect x="2" y="2" width="4" height="4"/>
      </clipPath>
      <rect width="20" height="20" clip-path="url(#c)"/>
      """##)
    let clip = try #require(try shape(try children(of: tree).last).clip)
    #expect(CGPoint(x: 2, y: 2).applying(clip.transform) == .zero)
  }

  @Test("d in a style sheet overrides the attribute of a path")
  func pathDataInStyleSheet() async throws {
    let tree = try await renderTree(
      #"<style>#p { d: path("M0 0 H10 V10 Z") }</style><path id="p" d="M0 0 H5 V5 Z"/>"#)
    let path = try shape(try children(of: tree).last)
    #expect(path.geometry?.frame == CGRect(x: 0, y: 0, width: 10, height: 10))
  }

  @Test("the content of a use element is animated at the time of the document")
  func animatedUseContent() async throws {
    let tree = try await renderTree(
      ##"""
      <style>@keyframes a { from { opacity: 0 } to { opacity: 1 } }</style>
      <defs><rect id="r" width="10" height="10" style="animation: a 1s linear"/></defs>
      <use href="#r"/>
      """##, at: 0.25)
    let node = try #require(children(of: tree).last)
    let instance = try #require(try use(node).instance)
    let content = try shape(instance.content)
    #expect(content.opacity == 0.25)
  }

  private func filteredNode(_ content: String) async throws -> FilteredNode {
    let tree = try await renderTree(content)
    return try #require(try children(of: tree).last?.filtered, "The last child isn't filtered")
  }
}

extension MaskApplication {
  fileprivate var isMask: Bool {
    if case .mask = self { true } else { false }
  }
}
