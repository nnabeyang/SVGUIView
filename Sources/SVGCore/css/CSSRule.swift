import _SelectorParser

struct CSSRule: Sendable {
  let selectors: SelectorList<SVGSelectorImpl>
  let declarations: [CSSDeclaration]
  var sourceOrder: Int

  func matchSelector(element: ElementCursor) -> Selector<SVGSelectorImpl>? {
    var context = MatchingContext<SVGSelectorImpl>()
    for selector in selectors.slice {
      if matchesSelector(selector: selector, offset: 0, element: element, context: &context) {
        return selector
      }
    }
    return nil
  }

  /// Whether a selector of the rule selects the `::first-letter` pseudo-element of elements.
  var selectsFirstLetters: Bool {
    selectors.slice.contains { $0.pseudoElement() == .firstLetter }
  }

  /// The selector that selects the `::first-letter` pseudo-element of an element, the most specific one of those that
  /// do, or `nil` if none does.
  func matchFirstLetter(of element: ElementCursor) -> Selector<SVGSelectorImpl>? {
    var context = MatchingContext<SVGSelectorImpl>(matchingMode: .forStatelessPseudoElement)
    context.pseudoElementMatchingFn = { $0 == .firstLetter }
    var matched: Selector<SVGSelectorImpl>?
    for selector in selectors.slice where selector.pseudoElement() == .firstLetter {
      if let matched, matched.specificity >= selector.specificity { continue }
      if matchesSelector(selector: selector, offset: 0, element: element, context: &context) {
        matched = selector
      }
    }
    return matched
  }
}
