import _SelectorParser

/// The declarations sorted by precedence in the cascade, from lowest to highest. Of equal declarations, the later
/// one has the higher precedence.
func sortedByPrecedence(_ declarations: [CSSDeclaration]) -> [CSSDeclaration] {
  declarations.enumerated()
    .sorted { $0.element == $1.element ? $0.offset < $1.offset : $0.element < $1.element }
    .map(\.element)
}

struct RuleMatch {
  let specificity: Specificity
  let declarations: [CSSDeclaration]
  let sourceOrder: Int
}

func collectDeclarations(matches: [RuleMatch], inlineStyle declarations: [CSSDeclaration]) -> [CSSDeclaration] {
  var allDeclarations: [CSSDeclaration] = []
  for match in matches {
    allDeclarations.append(contentsOf: match.declarations)
  }
  for declaration in declarations {
    allDeclarations.append(
      CSSDeclaration(
        declaration: declaration.declaration,
        importance: declaration.importance,
        specificity: .max,
        sourceOrder: declaration.sourceOrder))
  }
  return allDeclarations
}

/// The cascaded values of an element: the user agent's style sheet, its presentation attributes, then the rules of
/// the style sheet that match it, then its `style` attribute, each overriding the ones before, and important
/// declarations overriding the others.
func cascade(element: ElementCursor, stylesheet: Stylesheet) -> CascadedValues {
  let attributes = element.element.attributes
  // SMIL animations don't change the declarations of `style`, as browsers don't animate it.
  let inlineStyle = element.element.writtenAttributes["style"].map { SVGUIInlineStyle(description: $0).declarations } ?? []
  let declarations = sortedByPrecedence(
    collectDeclarations(matches: stylesheet.matchElement(element: element), inlineStyle: inlineStyle))
  var cascaded = CascadedValues(
    CascadedValues.userAgentDeclarations(of: element.element.name, isRoot: element.isRoot)
      + CascadedValues.presentationAttributes(of: element.element.name, attributes: attributes)
      + propertyDeclarations(of: declarations), important: importantProperties(of: declarations))
  if !stylesheet.firstLetterRules.isEmpty, element.element.name == .text {
    cascaded.firstLetter = cascadeFirstLetter(of: element, stylesheet: stylesheet)
  }
  return cascaded
}

/// The cascaded values of the `::first-letter` pseudo-element of a `<text>` element: the declarations of the rules
/// that select it, of the properties that apply to it, or `nil` if there are none.
private func cascadeFirstLetter(of element: ElementCursor, stylesheet: Stylesheet) -> FirstLetterCascade? {
  let matches = stylesheet.matchFirstLetter(of: element)
  if matches.isEmpty { return nil }
  let declarations = sortedByPrecedence(collectDeclarations(matches: matches, inlineStyle: []))
    .filter { $0.declaration.id.map(FirstLetterCascade.properties.contains) ?? true }
  guard declarations.contains(where: { $0.declaration.id != nil }) else { return nil }
  return FirstLetterCascade(
    CascadedValues(propertyDeclarations(of: declarations), important: importantProperties(of: declarations)))
}

/// The properties with an important declaration. Important declarations come after the normal ones, so such a property
/// has an important one that wins.
private func importantProperties(of declarations: [CSSDeclaration]) -> Set<PropertyID> {
  Set(declarations.filter { $0.importance == .important }.compactMap(\.declaration.id))
}

private func propertyDeclarations(of declarations: [CSSDeclaration]) -> [PropertyDeclaration] {
  declarations.map { declaration in
    var property = declaration.declaration
    if property.id == nil { property.isImportant = declaration.importance == .important }
    return property
  }
}
