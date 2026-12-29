import _SelectorParser

struct Namespaces {
  let `default`: Namespace?
  let prefixes: [Prefix: Namespace]
}

extension Namespaces: Default {
  static func `default`() -> Namespaces {
    .init(default: nil, prefixes: [:])
  }
}

struct Stylesheet: Sendable {
  let rules: [CSSRule]
  /// The `@keyframes` rules by their names. Of the rules with the same name, the last one wins.
  let keyframes: [String: KeyframesRule]
  /// Whether a selector has a sibling combinator, `+` or `~`, so that an element's attributes can change what the
  /// rules give its later siblings and their descendants.
  let hasSiblingCombinators: Bool
  /// Whether a selector has a pseudo-class of the structure of the tree, such as `:first-child`, `:nth-child()` or
  /// `:empty`, so that inserting or removing an element can change what the rules give its parent and its siblings.
  let hasStructuralPseudoClasses: Bool
  /// Whether a selector has `:nth-child()` or `:nth-last-child()` with selectors after `of`, so that an element's
  /// attributes can change what the rules give its earlier and later siblings and their descendants, which count the
  /// siblings that match the selectors.
  let hasNthOfSelectors: Bool
  /// Whether a selector has an attribute selector, such as `[transform]`, so that any attribute of an element can
  /// change what the rules give it.
  let hasAttributeSelectors: Bool
  /// The rules that a selector of selects the `::first-letter` pseudo-element, which few documents have.
  let firstLetterRules: [CSSRule]
  /// The style sheets that the rules come from, where some of them are in other files, or `nil` if the rules are all
  /// in the document.
  let sources: StyleSheetSources?
  /// Whether the rules have the rules of the style sheets in other files that the loader of a rendering read.
  let hasExternalRules: Bool
  /// The fonts that the `@font-face` rules read, or `nil` if they haven't been read or there are none.
  let fonts: DocumentFonts?

  init(
    rules: [CSSRule], keyframes: [String: KeyframesRule] = [:], sources: StyleSheetSources? = nil,
    hasExternalRules: Bool = false, fonts: DocumentFonts? = nil
  ) {
    self.rules = rules
    self.keyframes = keyframes
    self.sources = sources
    self.hasExternalRules = hasExternalRules
    self.fonts = fonts
    firstLetterRules = rules.filter(\.selectsFirstLetters)
    var finder = SiblingCombinatorFinder()
    hasSiblingCombinators = rules.contains { rule in rule.selectors.slice.contains { !$0.visit(&finder) } }
    var structuralFinder = StructuralPseudoClassFinder()
    hasStructuralPseudoClasses = rules.contains { rule in
      rule.selectors.slice.contains { !$0.visit(&structuralFinder) }
    }
    var nthOfFinder = NthOfSelectorFinder()
    hasNthOfSelectors = rules.contains { rule in rule.selectors.slice.contains { !$0.visit(&nthOfFinder) } }
    var attributeFinder = AttributeSelectorFinder()
    hasAttributeSelectors = rules.contains { rule in rule.selectors.slice.contains { !$0.visit(&attributeFinder) } }
  }

  func matchElement(element: ElementCursor) -> [RuleMatch] {
    matches(of: rules) { $0.matchSelector(element: element) }
  }

  /// The rules that select the `::first-letter` pseudo-element of an element.
  func matchFirstLetter(of element: ElementCursor) -> [RuleMatch] {
    matches(of: firstLetterRules) { $0.matchFirstLetter(of: element) }
  }

  /// The declarations of the rules that a selector of matches, with the specificity of the selector.
  private func matches(of rules: [CSSRule], selector: (CSSRule) -> Selector<SVGSelectorImpl>?) -> [RuleMatch] {
    var matches = [RuleMatch]()
    for rule in rules {
      guard let selector = selector(rule) else { continue }
      let specificity = selector.specificity
      var declarations = [CSSDeclaration]()
      for declaration in rule.declarations {
        declarations.append(
          CSSDeclaration(
            declaration: declaration.declaration,
            importance: declaration.importance,
            specificity: .from(specificity),
            sourceOrder: rule.sourceOrder * 10000 + declaration.sourceOrder
          ))
      }
      matches.append(
        RuleMatch(
          specificity: .from(specificity),
          declarations: declarations,
          sourceOrder: rule.sourceOrder))
    }
    return matches
  }
}

/// Stops at the first sibling combinator of a selector, including the ones in the selectors of `:not()` and `:is()`.
private struct SiblingCombinatorFinder: SelectorVisitor {
  typealias Impl = SVGSelectorImpl

  mutating func visitSelectorList(listKind _: SelectorListKind, list: [Selector<Impl>]) -> Bool {
    list.allSatisfy { $0.visit(&self) }
  }

  mutating func visitComplexSelector(combinatorToRight: Combinator?) -> Bool {
    !(combinatorToRight?.isSibling ?? false)
  }
}

/// Stops at the first pseudo-class of the structure of the tree of a selector, including the ones in the selectors of
/// `:not()` and `:is()`.
private struct StructuralPseudoClassFinder: SelectorVisitor {
  typealias Impl = SVGSelectorImpl

  mutating func visitSelectorList(listKind _: SelectorListKind, list: [Selector<Impl>]) -> Bool {
    list.allSatisfy { $0.visit(&self) }
  }

  mutating func visitSimpleSelector(_ component: Component<Impl>) -> Bool {
    switch component {
    case .empty, .nth, .nthOf: false
    default: true
    }
  }
}

/// Stops at the first `:nth-child()` or `:nth-last-child()` with selectors after `of` of a selector, including the
/// ones in the selectors of `:not()` and `:is()`.
private struct NthOfSelectorFinder: SelectorVisitor {
  typealias Impl = SVGSelectorImpl

  mutating func visitSelectorList(listKind _: SelectorListKind, list: [Selector<Impl>]) -> Bool {
    list.allSatisfy { $0.visit(&self) }
  }

  mutating func visitSimpleSelector(_ component: Component<Impl>) -> Bool {
    if case .nthOf = component { false } else { true }
  }
}

/// Stops at the first attribute selector of a selector, including the ones in the selectors of `:not()` and `:is()`.
private struct AttributeSelectorFinder: SelectorVisitor {
  typealias Impl = SVGSelectorImpl

  mutating func visitSelectorList(listKind _: SelectorListKind, list: [Selector<Impl>]) -> Bool {
    list.allSatisfy { $0.visit(&self) }
  }

  mutating func visitSimpleSelector(_ component: Component<Impl>) -> Bool {
    switch component {
    case .attributeInNoNamespaceExists, .attributeInNoNamespace, .attributeOther: false
    default: true
    }
  }
}
