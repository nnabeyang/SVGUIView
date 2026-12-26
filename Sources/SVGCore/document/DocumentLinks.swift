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

extension DocumentTree {
  /// The link that a shape at a point is in, or `nil` if it's in none.
  ///
  /// A link in another link isn't active, as SVG 2 defines, so that the outermost one is found. A shape in the content
  /// of a `<use>` element is in the links of that content first, and otherwise in the ones that the `<use>` element is
  /// in. The ancestors of the element that a `<use>` element shows aren't in its content.
  package func link(of hit: RenderID) -> DocumentLink? {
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
    for use in uses.reversed() {
      if let link = outermostLink(of: element, inContentOf: use.target) { return link }
      element = use.id
    }
    return outermostLink(of: element, inContentOf: nil)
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

  /// The outermost link among an element and its ancestors.
  ///
  /// - Parameter target: The `id` of the element that a `<use>` element shows, whose ancestors aren't looked at, or
  ///   `nil` to look at every ancestor.
  private func outermostLink(of id: ElementID, inContentOf target: String?) -> DocumentLink? {
    var found: DocumentElement?
    var cursor = cursor(at: id)
    while let current = cursor {
      let element = current.element
      if element.name == .a, element.writtenAttributes.href != nil { found = element }
      if let target, element.writtenAttributes["id"]?.trimmingCharacters(in: .whitespaces) == target { break }
      cursor = current.parent
    }
    guard let found, let href = found.writtenAttributes.href else { return nil }
    return DocumentLink(
      element: found.id, href: href, target: found.writtenAttributes["target"],
      animation: fragmentID(of: href).flatMap(animationElement(id:)))
  }

  /// The SMIL animation element that is the first element of the document with an `id`, or `nil` if that element is
  /// another one.
  private func animationElement(id: String) -> ElementID? {
    element(id: id).flatMap { cursor(at: $0)?.element.name.isAnimation == true ? $0 : nil }
  }
}
