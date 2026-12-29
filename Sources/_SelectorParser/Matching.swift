public struct ElementSelectorFlags: OptionSet, Sendable {
  public let rawValue: UInt
  public init(rawValue: UInt) {
    self.rawValue = rawValue
  }

  public static let hasSlowSelector = Self(rawValue: 1 << 0)
  public static let hasSlowSelectorLaterSiblings = Self(rawValue: 1 << 1)
  public static let hasSlowSelectorNth = Self(rawValue: 1 << 2)
  public static let hasSlowSelectorNthOf = Self(rawValue: 1 << 3)
  public static let hasEdgeChildSelector = Self(rawValue: 1 << 4)
  public static let hasEmptySelector = Self(rawValue: 1 << 5)
  public static let anchorsRelativeSelector = Self(rawValue: 1 << 6)
  public static let anchorsRelativeSelectorNonSubject = Self(rawValue: 1 << 7)
  public static let relativeSelectorSearchDirectionSibling = Self(rawValue: 1 << 8)
  public static let relativeSelectorSearchDirectionAncestor = Self(rawValue: 1 << 9)
  public static let relativeSelectorSearchDirectionAncestorSibling: Self = [
    .relativeSelectorSearchDirectionSibling,
    .relativeSelectorSearchDirectionAncestor,
  ]
}

public struct LocalMatchingContext<Impl: SelectorImpl> {
  public let shared: MatchingContext<Impl>
  public let rightmost: SubjectOrPseudoElement
  public let quirksData: SelectorIter<Impl>?

  public init(shared: MatchingContext<Impl>, rightmost: SubjectOrPseudoElement, quirksData: SelectorIter<Impl>?) {
    self.shared = shared
    self.rightmost = rightmost
    self.quirksData = quirksData
  }
}

public enum SubjectOrPseudoElement: Equatable {
  case yes
  case no
}

/// Whether the name of an element is the name of a type selector.
///
/// The names are compared as written, because an SVG document is an XML document, which has no HTML element whose
/// name is compared in lowercase (Selectors 4).
func matchesLocalName<E: Element>(element: E, localName: LocalName<E.Impl>) -> Bool {
  element.hasLocalName(localName.name)
}

package func compoundMatchesFeaturelessHost<Impl: SelectorImpl>(
  iter: inout SelectorIter<Impl>,
  scopeMatchesFeaturelessHost: Bool,
) -> MatchesFeaturelessHost {
  var matches: MatchesFeaturelessHost = .only
  while let component = iter.next() {
    switch component {
    case .scope where scopeMatchesFeaturelessHost,
      .implicitScope where scopeMatchesFeaturelessHost:
      break
    case .host, .pseudoElement:
      break
    case .is(let list), .where(let list):
      var anyYes = false
      var anyNo = false

      for selector in list.slice {
        switch selector.matchesFeaturelessHost(scopeMatchesFeaturelessHost: scopeMatchesFeaturelessHost) {
        case .never:
          anyNo = true
        case .yes:
          anyYes = true
          anyNo = true
        case .only:
          anyYes = true
        }
      }
      if !anyYes {
        return .never
      }
      if anyNo {
        matches = .yes
      }
    case .negation(let list):
      for selector in list.slice {
        guard case .only = selector.matchesFeaturelessHost(scopeMatchesFeaturelessHost: scopeMatchesFeaturelessHost) else {
          return .never
        }
      }
      break
    default:
      return .never
    }
  }
  return matches
}

public func matchesSelectorList<E: Element>(
  selectorList: SelectorList<E.Impl>,
  element: E,
  context: inout MatchingContext<E.Impl>,
) -> Bool {
  for selector in selectorList.slice {
    if matchesSelector(selector: selector, offset: 0, element: element, context: &context) {
      return true
    }
  }
  return false
}

enum SelectorMatchingResult: Equatable {
  case matched
  case notMatchedAndRestartFromClosestLaterSibling
  case notMatchedAndRestartFromClosestDescendant
  case notMatchedGlobally
  case unknown

  func into() -> KleeneValue {
    .init(from: self)
  }
}

extension KleeneValue {
  init(from result: SelectorMatchingResult) {
    switch result {
    case .matched: self = .true
    case .unknown: self = .unknown
    case .notMatchedAndRestartFromClosestDescendant,
      .notMatchedAndRestartFromClosestLaterSibling,
      .notMatchedGlobally:
      self = .false
    }
  }
}

public func matchesSelector<E: Element>(
  selector: Selector<E.Impl>,
  offset: Int,
  element: E,
  context: inout MatchingContext<E.Impl>
) -> Bool {
  let result = matchesSelectorKleene(selector: selector, offset: offset, element: element, context: &context)
  return result.toBool(unknown: true)
}

public func matchesSelectorKleene<E: Element>(
  selector: Selector<E.Impl>,
  offset: Int,
  element: E,
  context: inout MatchingContext<E.Impl>
) -> KleeneValue {
  matchesComplexSelector(
    iter: selector.iter(from: offset),
    element: element,
    context: &context,
    rightmost: selector.isRightmost(offset: offset) ? .yes : .no)
}

func matchesComplexSelector<E: Element>(
  iter: SelectorIter<E.Impl>,
  element: E,
  context: inout MatchingContext<E.Impl>,
  rightmost: SubjectOrPseudoElement
) -> KleeneValue {
  var iter = iter
  if context.matchingMode == .forStatelessPseudoElement && !context.isNested {
    switch iter.next() {
    case .pseudoElement(let pseudo):
      if let f = context.pseudoElementMatchingFn, !f(pseudo) {
        return .false
      }
    case .some(let other):
      assertionFailure("Used MatchingMode.forStatelessPseudoElement in a non-pseudo selector \(other)")
      return .false
    case .none:
      return .unknown
    }
    if !iter.matchesForStatelessPseudoElement() {
      return .false
    }
    // The iterator has to go past the combinator in release builds too, where `assert` doesn't evaluate its condition.
    let combinator = iter.nextSequence()
    assert(combinator == .pseudoElement)
  }
  return matchesComplexSelectorInternal(
    selectorIter: iter,
    element: element,
    context: &context,
    rightmost: rightmost,
    firstSubjectCompound: .yes
  ).into()
}

func nextElementForCombinator<E: Element>(
  element: E,
  combinator: Combinator,
  context: MatchingContext<E.Impl>
) -> (nextElement: E?, featureless: Bool) {
  switch combinator {
  case .nextSibling, .laterSibling:
    return (element.prevSibling, false)
  case .child, .descendant:
    return (element.parent, false)
  default:
    return (nil, true)
  }
}

func matchesComplexSelectorInternal<E: Element>(
  selectorIter: SelectorIter<E.Impl>,
  element: E,
  context: inout MatchingContext<E.Impl>,
  rightmost: SubjectOrPseudoElement,
  firstSubjectCompound: SubjectOrPseudoElement
) -> SelectorMatchingResult {
  var selectorIter = selectorIter
  var rightmost = rightmost
  var firstSubjectCompound = firstSubjectCompound
  let matches = matchesCompoundSelector(selectorIter: &selectorIter, element: element, context: &context, rightmost: rightmost)

  guard let combinator = selectorIter.nextSequence() else {
    switch matches {
    case .false: return .notMatchedAndRestartFromClosestLaterSibling
    case .true: return .matched
    case .unknown: return .unknown
    }
  }
  let isPseudoCombinator = combinator.isPseudoElement
  if context.featureless && !isPseudoCombinator {
    return .notMatchedGlobally
  }

  let isSiblingCombinator = combinator.isSibling

  if matches == .false {
    return .notMatchedAndRestartFromClosestLaterSibling
  }
  if !isPseudoCombinator {
    rightmost = .no
    firstSubjectCompound = .no
  }
  let candidateNotFound: SelectorMatchingResult = isSiblingCombinator ? .notMatchedAndRestartFromClosestDescendant : .notMatchedGlobally

  var element = element
  while true {
    let (nextElement, featureless) = nextElementForCombinator(element: element, combinator: combinator, context: context)
    guard let nextElement else {
      return candidateNotFound
    }
    element = nextElement
    let result = context.withFeatureless(featureless: featureless) { context in
      matchesComplexSelectorInternal(
        selectorIter: selectorIter,
        element: element,
        context: &context,
        rightmost: rightmost,
        firstSubjectCompound: firstSubjectCompound
      )
    }
    switch result {
    case .matched:
      assert(matches.toBool(unknown: true), "Compound didn't match?")
      if !matches.toBool(unknown: false) {
        return .unknown
      }
      return result
    case .unknown, .notMatchedGlobally:
      return result
    default:
      break
    }
    switch combinator {
    case .descendant:
      break
    case .child:
      return .notMatchedAndRestartFromClosestDescendant
    case .laterSibling:
      if case .notMatchedAndRestartFromClosestDescendant = result {
        return result
      }
    case .nextSibling, .pseudoElement, .part, .slotAssignment:
      return result
    }
    if featureless {
      return candidateNotFound
    }
  }
}

public func matchesCompoundSelector<E: Element>(
  selectorIter: inout SelectorIter<E.Impl>,
  element: E,
  context: inout MatchingContext<E.Impl>,
  rightmost: SubjectOrPseudoElement
) -> KleeneValue {
  if context.featureless
    && compoundMatchesFeaturelessHost(iter: &selectorIter, scopeMatchesFeaturelessHost: true) == .never
  {
    return .false
  }
  var quirksData: SelectorIter<E.Impl>?
  if case .quirks = context.quirksMode {
    quirksData = selectorIter
  }
  var localContext = LocalMatchingContext(
    shared: context,
    rightmost: rightmost,
    quirksData: quirksData
  )
  return KleeneValue.anyFalse(iter: &selectorIter) { simple in
    matchesSimpleSelector(selector: simple, element: element, context: &localContext)
  }
}

public func matchesSimpleSelector<E: Element>(
  selector: Component<E.Impl>,
  element: E,
  context: inout LocalMatchingContext<E.Impl>
) -> KleeneValue {
  assert(context.shared.isNested || !context.shared.inNegation)
  let value: Bool
  switch selector {
  case .id(let id):
    value = element.hasId(id: id, caseSensitivity: context.shared.classesAndIdsCaseSensitivity)
  case .class(let name):
    value = element.hasClass(name: name, caseSensitivity: context.shared.classesAndIdsCaseSensitivity)
  case .localName(let localName):
    value = matchesLocalName(element: element, localName: localName)
  case .explicitUniversalType, .explicitAnyNamespace:
    value = true
  case .combinator:
    fatalError("Shouldn't try to selector-match combinators")
  case .attributeInNoNamespaceExists(let localName, _):
    value = element.attributeMatches(localName: localName, operation: .exists)
  case .attributeInNoNamespace(let localName, let op, let attributeValue, let caseSensitivity):
    value = element.attributeMatches(
      localName: localName,
      operation: .withValue(operator: op, CaseSensitivity: caseSensitivity.toUnconditional, value: attributeValue))
  case .attributeOther(let selector):
    let operation: AttrSelectorOperation<E.Impl.AttrValue> =
      switch selector.operation {
      case .exists: .exists
      case .withValue(let op, let caseSensitivity, let attributeValue):
        .withValue(operator: op, CaseSensitivity: caseSensitivity.toUnconditional, value: attributeValue)
      }
    // A selector without a namespace finds an attribute in no namespace, and one with a namespace, or with any, finds
    // the attributes that the element has in it.
    if let namespace = selector.getNamespace() {
      value = element.attributeMatches(namespace: namespace, localName: selector.localName, operation: operation)
    } else {
      value = element.attributeMatches(localName: selector.localName, operation: operation)
    }
  case .namespace(_, let url), .defaultNamespace(let url):
    value = element.hasNamespace(url)
  case .root, .scope:
    // Without a scope element, `:scope` is the root element.
    value = element.isRoot
  case .empty:
    value = element.isEmpty
  case .nth(let data):
    value = matchesNth(element: element, data: data) { !data.ty.isOfType || $0.isSameType(as: element) }
  case .nthOf(let data):
    // Only the siblings that match the selectors count, and an element that doesn't match them matches nothing.
    func matchesSelectors(_ sibling: E) -> Bool {
      matchesNested(
        list: data.selectors, element: sibling, context: context, inNegation: context.shared.inNegation)
    }
    value = matchesSelectors(element) && matchesNth(element: element, data: data.nthData, counts: matchesSelectors)
  case .negation(let list):
    value = !matchesNested(list: list.slice, element: element, context: context, inNegation: true)
  case .is(let list), .where(let list):
    value = matchesNested(
      list: list.slice, element: element, context: context, inNegation: context.shared.inNegation)
  case .nonTSPseudoClass(let pseudoClass):
    // The element decides the pseudo-classes that it can, such as `:lang()`, and others, such as the ones of user
    // actions, match no element.
    value = element.matchesNonTSPseudoClass(pseudoClass)
  default:
    // Matching doesn't support the other components, so a selector with one of them matches no element, instead of
    // every element.
    value = false
  }
  return .from(value)
}

/// Whether an element matches any selector of a list in a selector, such as the argument of `:not()`, `:is()` or the
/// selectors after `of` of `:nth-child()`.
private func matchesNested<E: Element>(
  list: some Sequence<Selector<E.Impl>>,
  element: E,
  context: LocalMatchingContext<E.Impl>,
  inNegation: Bool
) -> Bool {
  var nested = context.shared
  nested.nestingLevel += 1
  nested.inNegation = inNegation
  return list.contains { selector in
    matchesSelectorKleene(selector: selector, offset: 0, element: element, context: &nested).toBool(unknown: false)
  }
}

/// Whether the position of an element among its siblings, among the siblings of its type, or among the siblings that
/// match the selectors after `of`, matches `An+B`.
///
/// - Parameter counts: Whether a sibling counts, which is every sibling for `:nth-child()` without `of`.
private func matchesNth<E: Element>(element: E, data: NthSelectorData, counts: (E) -> Bool) -> Bool {
  // The siblings that count, before or after the element.
  func count(from element: E, next: (E) -> E?) -> Int32 {
    var count: Int32 = 0
    var sibling = next(element)
    while let current = sibling {
      if counts(current) {
        count += 1
      }
      sibling = next(current)
    }
    return count
  }
  if data.ty.isOnly {
    return count(from: element, next: \.prevSibling) == 0 && count(from: element, next: \.nextSibling) == 0
  }
  let index = count(from: element, next: data.ty.isFromEnd ? \.nextSibling : \.prevSibling) + 1
  return data.anPlusB.matchesIndex(i: index)
}

extension ParsedCaseSensitivity {
  /// The case sensitivity in an SVG document, where no element is an HTML element.
  fileprivate var toUnconditional: CaseSensitivity {
    switch self {
    case .asciiCaseInsensitive: .asciiCaseInsensitive
    case .explicitCaseSensitive, .caseSensitive, .asciiCaseInsensitiveIfInHtmlElementInHtmlDocument: .caseSensitive
    }
  }
}

public func selectName<E: Element>(
  element: E,
  localName: E.Impl.LocalName,
  localNameLower: E.Impl.LocalName
) -> E.Impl.LocalName {
  if localName == localNameLower {
    localNameLower
  } else {
    localName
  }
}
