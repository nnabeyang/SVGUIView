import Foundation

extension DocumentTree {
  /// The document as SVG: its elements with their attributes as written, and the character data that the tree keeps,
  /// as UTF-8 XML.
  ///
  /// The attributes are the ones as written, without the values of SMIL animations, in the order of their names, so
  /// that the same document is always written the same way. The root declares the SVG namespace, and an element of
  /// another namespace declares its namespace where it differs from its parent's. An attribute of the XLink namespace,
  /// such as `xlink:href`, is written as it is, and the root declares the XLink namespace if the document has one.
  /// Nothing is added between the elements, so that the character data, and the white space that `xml:space` keeps,
  /// are written as they are. An element whose name isn't a name of XML Namespaces (`NCName`), which only an element
  /// created with a name such as `foo:bar` or `has space` has, isn't written, and neither are its descendants, so that
  /// the XML is always read again.
  ///
  /// - Parameter textShapes: The basic shapes that are written as `<path>` elements, with the path data in place of the
  ///   attributes of their geometry.
  package func xmlData(textShapes: [ElementID: TextShape] = [:]) -> Data {
    var xml = XMLOutput()
    writeXML(textShapes: textShapes, into: &xml)
    return xml.buffer
  }

  /// Writes what ``xmlData(textShapes:)`` returns.
  package func writeXML<Failure>(
    textShapes: [ElementID: TextShape] = [:], into xml: inout XMLOutput<Failure>
  ) throws(Failure) {
    try xml.append(#"<?xml version="1.0" encoding="UTF-8"?>"# + "\n")
    if let root {
      try Self.write(
        root, parentNamespace: nil, isRoot: true, declaresXLink: Self.hasXLinkAttribute(root),
        textShapes: textShapes, into: &xml)
    }
  }

  /// An element and its descendants as an SVG document that renders them alone, as UTF-8 XML, or `nil` if the document
  /// has no such element.
  ///
  /// The root of the written document is an `svg` element with the `width`, `height`, `viewBox` and
  /// `preserveAspectRatio` of the root of this document, if it's an `svg` element. Its children are a `<defs>` element
  /// with the elements that the element and its descendants reference, if they reference any, and then the element.
  /// The references are the fragment identifiers of `url()` in the attributes, such as a `fill` or a `style`, and of
  /// `href` and `xlink:href`, found again in the referenced elements. A referenced element is written with its
  /// descendants, unless it's the element, one of its descendants or ancestors, or in another referenced element, and
  /// the referenced elements are in document order. The root element of the document is written as ``xmlData()``
  /// writes it, when it's an `svg` element. The attributes are written as ``xmlData()`` writes them, and an element
  /// whose name isn't a name of XML isn't written, as ``xmlData()`` doesn't write it.
  ///
  /// - Parameter textShapes: The basic shapes that are written as `<path>` elements where a `<textPath>` that follows
  ///   them is written too.
  package func xmlData(of id: ElementID, textShapes: [ElementID: TextShape] = [:]) -> Data? {
    var xml = XMLOutput()
    return writeXML(of: id, textShapes: textShapes, into: &xml) ? xml.buffer : nil
  }

  /// Writes what ``xmlData(of:textShapes:)`` returns, and returns whether the document has the element.
  package func writeXML<Failure>(
    of id: ElementID, textShapes: [ElementID: TextShape] = [:], into xml: inout XMLOutput<Failure>
  ) throws(Failure) -> Bool {
    guard let root, let element = cursor(at: id)?.element else { return false }
    if element === root, root.name == .svg {
      try writeXML(textShapes: textShapes, into: &xml)
      return true
    }
    // The first element of each identifier in document order, which a reference finds.
    var identified = [String: DocumentElement]()
    func identify(_ element: DocumentElement) {
      if let value = element.writtenAttributes["id"], identified[value] == nil {
        identified[value] = element
      }
      element.children.forEach(identify)
    }
    identify(root)
    var referenced = Set<ElementID>()
    var pending = [element]
    while let next = pending.popLast() {
      for target in Self.references(in: next) {
        guard let found = identified[target], !referenced.contains(found.id),
          !isElement(found.id, inSubtreeOf: id), !isElement(id, inSubtreeOf: found.id)
        else { continue }
        referenced.insert(found.id)
        pending.append(found)
      }
    }
    // The outermost referenced elements, in document order.
    var definitions = [DocumentElement]()
    func collect(_ element: DocumentElement) {
      if referenced.contains(element.id) {
        definitions.append(element)
        return
      }
      element.children.forEach(collect)
    }
    collect(root)
    let textShapes = textShapes.filter { shape in
      shape.value.textPaths.contains { textPath in
        isElement(textPath, inSubtreeOf: id) || definitions.contains { isElement(textPath, inSubtreeOf: $0.id) }
      }
    }
    try xml.append(#"<?xml version="1.0" encoding="UTF-8"?>"# + "\n")
    try xml.append(#"<svg xmlns=""# + Self.svgNamespace + #"""#)
    if Self.hasXLinkAttribute(element) || definitions.contains(where: Self.hasXLinkAttribute) {
      try xml.append(#" xmlns:xlink="http://www.w3.org/1999/xlink""#)
    }
    if root.name == .svg {
      for name in ["height", "preserveAspectRatio", "viewBox", "width"] {
        guard let value = root.writtenAttributes[name] else { continue }
        try xml.append(attribute: name, value: value)
      }
    }
    try xml.append(">")
    if !definitions.isEmpty {
      try xml.append("<defs>")
      for definition in definitions {
        try Self.write(definition, parentNamespace: Self.svgNamespace, isRoot: false, textShapes: textShapes, into: &xml)
      }
      try xml.append("</defs>")
    }
    try Self.write(element, parentNamespace: Self.svgNamespace, isRoot: false, textShapes: textShapes, into: &xml)
    try xml.append("</svg>")
    return true
  }

  /// The fragment identifiers that an element and its descendants reference with `url()` in their attributes and
  /// with `href` and `xlink:href`.
  private static func references(in element: DocumentElement) -> [String] {
    var found = [String]()
    func visit(_ element: DocumentElement) {
      for (name, value) in element.writtenAttributes {
        if name == "href" || name == "xlink:href" {
          let trimmed = value.trimmingCharacters(in: .whitespaces)
          if trimmed.hasPrefix("#"), trimmed.count > 1 {
            found.append(String(trimmed.dropFirst()))
          }
        }
        found += urlFragments(in: value)
      }
      element.children.forEach(visit)
    }
    visit(element)
    return found
  }

  /// The fragment identifiers of the `url()` in a value, quoted or not.
  private static func urlFragments(in value: String) -> [String] {
    var found = [String]()
    var rest = value[...]
    while let start = rest.range(of: "url(", options: .caseInsensitive) {
      rest = rest[start.upperBound...].drop { $0.isWhitespace }
      if let quote = rest.first, quote == "\"" || quote == "'" {
        rest = rest.dropFirst()
      }
      guard rest.first == "#" else { continue }
      let identifier = rest.dropFirst().prefix { !"\"')".contains($0) && !$0.isWhitespace }
      if !identifier.isEmpty {
        found.append(String(identifier))
      }
      rest = rest.dropFirst(identifier.count + 1)
    }
    return found
  }

  private static let svgNamespace = "http://www.w3.org/2000/svg"

  /// Whether the element or one of its descendants has an attribute of the XLink namespace, which the root then
  /// declares.
  private static func hasXLinkAttribute(_ element: DocumentElement) -> Bool {
    element.writtenAttributes.keys.contains { $0.hasPrefix("xlink:") } || element.children.contains(where: hasXLinkAttribute)
  }

  private static func write<Failure>(
    _ element: DocumentElement, parentNamespace: String?, isRoot: Bool, declaresXLink: Bool = false,
    textShapes: [ElementID: TextShape], into xml: inout XMLOutput<Failure>
  ) throws(Failure) {
    // A name that isn't a name of XML would make the XML unreadable.
    guard AttributeName.isNCName(Substring(element.localName)) else { return }
    let namespace = element.namespace ?? svgNamespace
    var localName = element.localName
    var attributes = element.writtenAttributes
    if let shape = textShapes[element.id], let replaced = element.name.shapeAttributes {
      localName = "path"
      attributes = attributes.filter { !replaced.contains($0.key) }
      attributes["d"] = shape.pathData
    }
    try xml.append("<" + localName)
    if isRoot || namespace != (parentNamespace ?? svgNamespace) {
      try xml.append(attribute: "xmlns", value: namespace)
    }
    if declaresXLink {
      try xml.append(#" xmlns:xlink="http://www.w3.org/1999/xlink""#)
    }
    for (name, value) in attributes.sorted(by: { $0.key < $1.key }) {
      try xml.append(attribute: name, value: value)
    }
    guard !element.children.isEmpty || element.texts.contains(where: { !$0.isEmpty }) else {
      try xml.append("/>")
      return
    }
    try xml.append(">")
    for (index, child) in element.children.enumerated() {
      try xml.append(text: element.texts[index])
      try write(child, parentNamespace: namespace, isRoot: false, textShapes: textShapes, into: &xml)
    }
    try xml.append(text: element.texts[element.children.count])
    try xml.append("</" + localName + ">")
  }
}
