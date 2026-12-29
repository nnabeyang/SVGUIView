import _SelectorParser

struct CSSRule: Sendable {
  let selectors: SelectorList<SVGSelectorImpl>
  let declarations: [CSSDeclaration]
  var sourceOrder: Int

  /// The selector that selects an element, the most specific one of those that do, or `nil` if none does.
  func matchSelector(element: ElementCursor) -> Selector<SVGSelectorImpl>? {
    var context = MatchingContext<SVGSelectorImpl>()
    return mostSpecificSelector(of: selectors.slice, matching: element, context: &context)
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
    return mostSpecificSelector(
      of: selectors.slice.lazy.filter { $0.pseudoElement() == .firstLetter }, matching: element, context: &context)
  }

  /// The most specific one of the selectors that match an element, whose specificity is the one of the rule for the
  /// element, as Selectors 4 says.
  private func mostSpecificSelector(
    of selectors: some Sequence<Selector<SVGSelectorImpl>>, matching element: ElementCursor,
    context: inout MatchingContext<SVGSelectorImpl>
  ) -> Selector<SVGSelectorImpl>? {
    var matched: Selector<SVGSelectorImpl>?
    for selector in selectors {
      // A selector that isn't more specific than the one that matches changes nothing.
      if let matched, matched.specificity >= selector.specificity { continue }
      if matchesSelector(selector: selector, offset: 0, element: element, context: &context) {
        matched = selector
      }
    }
    return matched
  }
}
