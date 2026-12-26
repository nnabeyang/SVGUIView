import Foundation

/// A link of a document: an `<a>` element with an `href`.
package struct DocumentLink: Equatable, Sendable {
  package let element: ElementID
  /// The `href` as written, or the `xlink:href` of an element without one.
  package let href: String
  /// The `target` as written.
  package let target: String?
  /// The SMIL animation element of the document that the link refers to, which following the link begins, or `nil`
  /// for a link to anything else.
  package let animation: ElementID?
}

/// The elements that an event on a shape bubbles to, from the shape to the root element.
package struct EventPath {
  /// The elements in the content of each `<use>` element that shows the shape, from the innermost one, and then the
  /// ones that aren't in such content. Each part is from the shape or the `<use>` element outwards.
  fileprivate var parts = [[DocumentElement]]()

  /// The elements of the path.
  package var elements: Set<ElementID> {
    Set(parts.joined().map(\.id))
  }
}

extension DocumentTree {
  /// The path of an event on a shape at a point.
  ///
  /// An event on a shape in the content of a `<use>` element bubbles through that content, and then to the `<use>`
  /// element and its ancestors. The ancestors of the element that a `<use>` element shows aren't in its content.
  package func eventPath(of hit: RenderID) -> EventPath {
    var uses = [(id: ElementID, target: String)]()
    var element = hit.element
    for id in hit.instance where id.rawValue >= 0 {
      guard let use = cursor(at: id)?.element, use.name == .use else { continue }
      guard let target = fragmentID(of: use.writtenAttributes.href) else {
        // The content is of another document, whose links and identifiers aren't the ones of this document.
        element = id
        break
      }
      uses.append((id, target))
    }
    var path = EventPath()
    for use in uses.reversed() {
      path.parts.append(ancestors(of: element, inContentOf: use.target))
      element = use.id
    }
    path.parts.append(ancestors(of: element, inContentOf: nil))
    return path
  }

  /// The link that an event on a shape follows, or `nil` if the shape is in none.
  ///
  /// A link in another link isn't active, as SVG 2 defines, so that the outermost one is found. A shape in the content
  /// of a `<use>` element is in the links of that content first, and otherwise in the ones that the `<use>` element is
  /// in.
  package func link(in path: EventPath) -> DocumentLink? {
    for elements in path.parts {
      guard let link = elements.last(where: { $0.name == .a && $0.writtenAttributes.href != nil }),
        let href = link.writtenAttributes.href
      else { continue }
      return DocumentLink(
        element: link.id, href: href, target: link.writtenAttributes["target"],
        animation: fragmentID(of: href).flatMap(animationElement(id:)))
    }
    return nil
  }

  /// Whether a tap can do something in the document: it has a link to an animation of the document, or any link.
  ///
  /// - Parameter includesAllLinks: Whether any link counts, as where the app is told about the links.
  package func hasLinks(includingAll includesAllLinks: Bool) -> Bool {
    // Only the animations that the document has can be begun.
    guard let root, includesAllLinks || mayHaveAnimationElements else { return false }
    if includesAllLinks {
      func hasLink(_ element: DocumentElement) -> Bool {
        element.name == .a && element.writtenAttributes.href != nil || element.children.contains(where: hasLink)
      }
      return hasLink(root)
    }
    // Every touch asks this, so the document is walked once, however many links it has.
    var targets = Set<String>()
    var ids = Set<String>()
    var animations = Set<String>()
    func visit(_ element: DocumentElement) {
      if element.name == .a, let target = fragmentID(of: element.writtenAttributes.href) { targets.insert(target) }
      // Of the elements with the same ID, a link refers to the first one.
      if let id = element.writtenAttributes["id"]?.trimmingCharacters(in: .whitespaces), ids.insert(id).inserted,
        element.name.isAnimation
      {
        animations.insert(id)
      }
      element.children.forEach(visit)
    }
    visit(root)
    return !targets.isDisjoint(with: animations)
  }

  /// An element and its ancestors, from the element outwards.
  ///
  /// - Parameter target: The `id` of the element that a `<use>` element shows, which is the last one, or `nil` for
  ///   every ancestor.
  private func ancestors(of id: ElementID, inContentOf target: String?) -> [DocumentElement] {
    var elements = [DocumentElement]()
    var cursor = cursor(at: id)
    while let current = cursor {
      elements.append(current.element)
      if let target, current.element.writtenAttributes["id"]?.trimmingCharacters(in: .whitespaces) == target { break }
      cursor = current.parent
    }
    return elements
  }

  /// The SMIL animation element that is the first element of the document with an `id`, or `nil` if that element is
  /// another one.
  private func animationElement(id: String) -> ElementID? {
    element(id: id).flatMap { cursor(at: $0)?.element.name.isAnimation == true ? $0 : nil }
  }
}
