import CoreGraphics
import Foundation

/// The `@keyframes` rules and the SMIL animations of a document, and the time that its animations are at.
struct DocumentAnimations: Sendable {
  /// The rules by their names. Of rules with the same name, the last one in the document wins.
  let keyframes: [String: KeyframesRule]
  /// The SMIL animations in document order.
  var smil: [SMILAnimation] = []
  /// The time since the document was loaded, in seconds.
  var time: Double
  /// The effects of the SMIL animations at the time, by the elements that they change, in the order that they apply
  /// in.
  var smilEffects: [ElementID: [SMILEffect]] = [:]
  /// How the CSS animations play, for the ones that don't play from the time that the document was loaded, such as
  /// the ones that the document API pauses.
  var playback = [CSSAnimationID: AnimationPlayback]()
  /// The transitions that changes of the document started, by the elements and the properties that they change.
  var transitions = [ElementID: [PropertyID: CSSTransition]]()
  /// The CSS animations that the SMIL animations apply, and when they start.
  var smilStarted = SMILStartedAnimations()

  /// Finds the CSS animations that the SMIL animations apply in a document.
  mutating func findSMILStartedAnimations(in document: DocumentTree, stylesheet: Stylesheet) {
    smilStarted = SMILStartedAnimations(
      document: document, stylesheet: stylesheet, animations: self, passes: SVGBaseContext.endPasses)
  }
}

package struct SVGBaseContext: Sendable {
  /// The parsed document, which the elements to render are made from.
  package let document: DocumentTree
  /// The style sheets of the document, which the cascade of the elements uses.
  let stylesheet: Stylesheet
  package let root: SVGSVGElement?
  private(set) var animations: DocumentAnimations
  /// Whether the document has SMIL animations or transitions, or an element runs an animation with keyframes, so that
  /// the computed values change with the time.
  package let isAnimated: Bool
  /// The elements whose computed values animations can change, or `nil` for a document without animations.
  let restyleScope: RestyleScope?
  /// The cascaded values of the copies that `<use>` elements show.
  let instanceStyles: InstanceStyles
  /// Whether an element is stroked with `vector-effect: non-scaling-stroke`, for which the render tree finds where the
  /// elements are in the view.
  private(set) var usesNonScalingStroke = false
  private(set) var pservers = [String: any SVGGradientServer]()
  private(set) var contentIdMap = [String: ObjectIdentifier]()
  private(set) var contents = [ObjectIdentifier: any SVGElement]()

  var clipPaths = [String: SVGClipPathElement]()
  var masks = [String: SVGMaskElement]()
  var patterns = [String: SVGPatternElement]()
  var filters = [String: SVGFilterElement]()
  private(set) var markers = [String: SVGMarkerElement]()
  /// What the elements reference, once ``changedNodes(since:by:)`` finds it, which a copy of the context shares.
  let elementReferences = ElementReferencesCache()
  /// The elements that declare lines of `text-decoration` around the clip paths, masks, patterns and markers, once
  /// their content is built, which a copy of the context shares.
  let effectTextDecorators = EffectTextDecoratorsCache()

  /// The context of the elements made from a document. Of elements with the same ID, the first one in the document
  /// is the one that references find.
  ///
  /// - Parameters:
  ///   - restyleScope: The elements whose computed values animations can change, which the context of the document at
  ///     a time keeps from the context that it comes from, or `nil` to find them.
  ///   - instanceStyles: The cascaded values of the copies that `<use>` elements show, which a context of the same
  ///     document and attributes keeps, or `nil` to find them for this document.
  ///   - usesNonScalingStroke: Whether an element is stroked without scaling, which the context of the document at a
  ///     time keeps from the context that it comes from, or `nil` to find it.
  init(
    document: DocumentTree, stylesheet: Stylesheet, root: SVGSVGElement?, animations: DocumentAnimations,
    restyleScope: RestyleScope? = nil, instanceStyles: InstanceStyles? = nil, usesNonScalingStroke: Bool? = nil
  ) {
    self.document = document
    self.stylesheet = stylesheet
    self.instanceStyles = instanceStyles ?? InstanceStyles(document: document, stylesheet: stylesheet)
    // The root keeps the identity of its element, so references and replacements find it.
    let root = root?.outermost
    self.root = root
    self.animations = animations
    isAnimated =
      !animations.smil.isEmpty || !animations.transitions.isEmpty
      || !animations.keyframes.isEmpty
        && (root?.elements ?? []).contains { element in
          element.style.animationName.contains {
            if case .keyframes(let name) = $0 { animations.keyframes[name] != nil } else { false }
          }
        }
    self.restyleScope = restyleScope ?? (isAnimated ? root.map { RestyleScope(root: $0, animations: animations) } : nil)
    // An animation can stroke an element without scaling at another time, which the contexts at those times keep
    // from this one without looking at the elements again.
    let findsNonScalingStroke = usesNonScalingStroke == nil
    self.usesNonScalingStroke =
      usesNonScalingStroke
      ?? (animations.keyframes.values.contains { rule in
        rule.keyframes.contains { $0.declarations.properties.contains(.vectorEffect) }
      } || animations.smil.contains { $0.attributeName == PropertyID.vectorEffect.rawValue })
    guard let root else { return }
    for content in root.elements {
      contents[content.index] = content
      addID(of: content)
      if findsNonScalingStroke, Self.isStrokedWithoutScaling(content) {
        self.usesNonScalingStroke = true
      }
    }
    root.clip(context: &self)
    root.mask(context: &self)
    root.pattern(context: &self)
    root.filter(context: &self)
  }

  /// Whether an element is stroked with `vector-effect: non-scaling-stroke`.
  private static func isStrokedWithoutScaling(_ element: any SVGElement) -> Bool {
    element.style.vectorEffect == .nonScalingStroke
  }

  /// Adds an element to the tables of the elements that IDs name, other than the ones of `clip(context:)`,
  /// `mask(context:)`, `pattern(context:)` and `filter(context:)`, unless an element before it in document order
  /// has its ID.
  ///
  /// - Parameter names: The IDs whose elements are added, or `nil` for every ID.
  private mutating func addID(of content: any SVGElement, among names: Set<String>? = nil) {
    switch content {
    case let content as any SVGDrawableElement:
      if let id = content.id, names?.contains(id) ?? true, contentIdMap[id] == nil {
        contentIdMap[id] = content.index
      }
    case let pserver as any SVGGradientServer:
      if let id = pserver.id, names?.contains(id) ?? true, pservers[id] == nil {
        pservers[id] = pserver
      }
    case let marker as SVGMarkerElement:
      if let id = marker.id, names?.contains(id) ?? true, markers[id] == nil {
        markers[id] = marker
      }
    default:
      break
    }
  }

  /// The IDs that the tables of the elements that IDs name can have an element by.
  private static func tableIDs(of element: any SVGElement) -> [String] {
    var ids = [element.base.id]
    if let element = element as? any SVGDrawableElement { ids.append(element.id) }
    if let element = element as? any SVGGradientServer { ids.append(element.id) }
    if let element = element as? SVGMarkerElement { ids.append(element.id) }
    if let element = element as? SVGClipPathElement { ids.append(element.id) }
    if let element = element as? SVGMaskElement { ids.append(element.id) }
    if let element = element as? SVGPatternElement { ids.append(element.id) }
    if let element = element as? SVGFilterElement { ids.append(element.id) }
    return ids.compactMap { $0 }
  }

  /// The context of the elements made from a document and its style sheets, with the animations at time zero.
  init(document: DocumentTree, stylesheet: Stylesheet) {
    var animations = DocumentAnimations(
      keyframes: stylesheet.keyframes, smil: SMILAnimation.animations(of: document, stylesheet: stylesheet), time: 0)
    animations.findSMILStartedAnimations(in: document, stylesheet: stylesheet)
    self.init(
      document: document, stylesheet: stylesheet,
      root: document.root.flatMap { ElementCursor(root: $0).makeElement(with: stylesheet, languages: document.languages) as? SVGSVGElement },
      animations: animations)
  }

  /// The context with a CSS animation playing as given.
  package func settingPlayback(_ playback: AnimationPlayback, of id: CSSAnimationID) -> SVGBaseContext {
    var context = self
    context.animations.playback[id] = playback
    return context
  }

  /// The context with a SMIL animation beginning at a time, as `beginElement()` makes it, or `nil` if the element
  /// isn't an animation that changes an element.
  ///
  /// - Parameter time: The time of the document in seconds.
  package func beginningSMILAnimation(_ element: ElementID, at time: Double) -> SVGBaseContext? {
    guard let index = animations.smil.firstIndex(where: { $0.elementID == element }) else { return nil }
    var context = self
    context.animations.smil[index].addedBegins.append(time)
    context.animations.findSMILStartedAnimations(in: document, stylesheet: stylesheet)
    return context
  }

  /// The time in seconds that a link to a SMIL animation moves the timeline to, or `nil` if the animation has no time
  /// that it begins at, such as with `begin="indefinite"`, or the element isn't an animation that changes an element.
  ///
  /// As SMIL Animation defines the timing of hyperlinks, it's the time that the current interval of an active
  /// animation began at, and otherwise the earliest time that the animation begins at.
  ///
  /// - Parameter time: The time of the document in seconds that the link is followed at.
  package func hyperlinkTime(of element: ElementID, at time: Double) -> Double? {
    guard let index = animations.smil.firstIndex(where: { $0.elementID == element }) else { return nil }
    let current = SMILSchedule(animations: animations.smil, until: time).intervals[index]
    if let active = current.last(where: { $0.begin <= time }), time < active.end { return active.begin }
    if let first = current.first { return first.begin }
    return SMILSchedule(animations: animations.smil, until: .infinity, passes: Self.endPasses)
      .intervals[index].first?.begin
  }

  /// The context with a SMIL animation ending at a time, as `endElement()` makes it, or `nil` if the element isn't
  /// an animation that changes an element.
  ///
  /// - Parameter time: The time of the document in seconds.
  package func endingSMILAnimation(_ element: ElementID, at time: Double) -> SVGBaseContext? {
    guard let index = animations.smil.firstIndex(where: { $0.elementID == element }) else { return nil }
    var context = self
    context.animations.smil[index].addedEnds.append(time)
    context.animations.findSMILStartedAnimations(in: document, stylesheet: stylesheet)
    return context
  }

  /// Whether a click on an element can begin or end a SMIL animation of the document.
  package var respondsToClicks: Bool {
    animations.smil.contains(where: \.respondsToClicks)
  }

  /// The context with the SMIL animations that a click begins and ends, or `nil` if it does neither.
  ///
  /// As SMIL Animation defines the sensitivity to events, a click begins or ends an animation, and never does both. It
  /// ends one that is active, unless it begins it again, which `restart` can keep it from, and otherwise only begins it.
  /// Clicks can come at the same time of the document, since its clock stops where the animations end.
  ///
  /// - Parameters:
  ///   - elements: The elements that the click is on: the clicked one, and the ones that the event bubbles to.
  ///   - time: The time of the document in seconds.
  package func clicking(_ elements: Set<ElementID>, at time: Double) -> SVGBaseContext? {
    /// The first element with each ID, which is found once for all the animations.
    var identified: [String: ElementID]?
    func element(id: String) -> ElementID? {
      if let identified { return identified[id] }
      var elements = [String: ElementID]()
      func visit(_ element: DocumentElement) {
        if let id = element.attributes["id"]?.trimmingCharacters(in: .whitespaces), elements[id] == nil {
          elements[id] = element.id
        }
        element.children.forEach(visit)
      }
      document.root.map(visit)
      identified = elements
      return elements[id]
    }
    /// The times that the click gives an animation by a `begin` or `end` list.
    func times(of values: [SMILTimeValue], for animation: SMILAnimation) -> [Double] {
      values.compactMap { value in
        guard case .click(let id, let offset) = value else { return nil }
        let clicked = if let id { element(id: id) } else { animation.target as ElementID? }
        guard let clicked, elements.contains(clicked) else { return nil }
        return time + offset
      }
    }
    var context = self
    var schedule: SMILSchedule?
    for (index, animation) in animations.smil.enumerated() where animation.respondsToClicks {
      let begins = times(of: animation.begin, for: animation)
      let ends = times(of: animation.end ?? [], for: animation)
      guard !begins.isEmpty || !ends.isEmpty else { continue }
      // The click finds every animation as it was before the click.
      let current = schedule ?? SMILSchedule(animations: animations.smil, until: time)
      schedule = current
      let active = current.intervals[index].last.flatMap { $0.begin <= time && time < $0.end ? $0 : nil }
      if let active, animation.restart != .always {
        if ends.isEmpty {
          // An active animation that doesn't begin again keeps when it began.
          context.animations.smil[index].addedBegins += begins.filter { $0 > active.begin }
        } else {
          context.animations.smil[index].end(intervalFrom: active.begin, at: ends)
        }
      } else if let active, begins.isEmpty {
        context.animations.smil[index].end(intervalFrom: active.begin, at: ends)
      } else {
        // An interval that began and ended at the time of this click begins there again, without its end.
        if animation.restart != .never {
          context.animations.smil[index].clickEnds.removeAll { begins.contains($0.intervalBegin) }
        }
        context.animations.smil[index].addedBegins += begins
      }
    }
    guard schedule != nil else { return nil }
    context.animations.findSMILStartedAnimations(in: document, stylesheet: stylesheet)
    return context
  }

  /// The context with the computed values at the given time, or the context itself if they don't change with the
  /// time.
  ///
  /// - Parameter time: The time since the document was loaded, in seconds.
  package func at(time: Double) -> SVGBaseContext {
    guard isAnimated, root != nil else { return self }
    var animations = animations
    animations.time = time
    animations.smilEffects = SMILEffect.effects(of: animations.smil, at: time)
    let context = at(animations)
    // The paths of `<mpath>` are the `d` properties of their paths at the time, which the first pass computes.
    guard let effects = context.smilEffectsAlongAnimatedPaths() else { return context }
    animations.smilEffects = effects
    return at(animations)
  }

  /// The context with the computed values for the animations at their time.
  private func at(_ animations: DocumentAnimations) -> SVGBaseContext {
    guard let root else { return self }
    let attributes = SMILEffect.attributes(of: animations.smilEffects, in: document)
    let animated: SVGSVGElement?
    let instanceStyles: InstanceStyles
    if attributes.isEmpty {
      instanceStyles = self.instanceStyles
      guard let restyleScope else {
        let animated = root.restyled(parent: nil, root: nil, animations: animations) as? SVGSVGElement
        return SVGBaseContext(
          document: document, stylesheet: stylesheet, root: animated, animations: animations,
          instanceStyles: instanceStyles, usesNonScalingStroke: usesNonScalingStroke)
      }
      var replacements = [ObjectIdentifier: any SVGElement]()
      animated =
        root.restyled(parent: nil, root: nil, animations: animations, in: restyleScope, replacements: &replacements)
        as? SVGSVGElement
      return SVGBaseContext(
        updating: self, document: document, stylesheet: stylesheet, root: animated, animations: animations,
        isAnimated: isAnimated, restyleScope: restyleScope, instanceStyles: instanceStyles, replacements: replacements,
        findsNonScalingStroke: false)
    } else {
      // Animations of attributes that aren't properties change the attributes before the cascade, so the elements
      // are made again from the document with the animated attributes.
      let animatedDocument = document.replacingAttributes(attributes)
      animated =
        animatedDocument.root.flatMap {
          ElementCursor(root: $0).makeElement(with: stylesheet, languages: document.languages, animations: animations)
        } as? SVGSVGElement
      // The copies are matched with the animated attributes too.
      instanceStyles = InstanceStyles(document: animatedDocument, stylesheet: stylesheet)
    }
    return SVGBaseContext(
      document: document, stylesheet: stylesheet, root: animated, animations: animations, restyleScope: restyleScope,
      instanceStyles: instanceStyles, usesNonScalingStroke: usesNonScalingStroke)
  }

  /// The context of the elements of this context with some of them made again, which keeps the elements that
  /// references find, with the replaced ones replaced, instead of finding them in the whole tree again.
  ///
  /// - Parameters:
  ///   - replacements: The elements that are made again, by the identities of the elements that they replace.
  ///   - findsNonScalingStroke: Whether the elements made again are looked at for a stroke without scaling, which a
  ///     change of the document makes, and the time of animations doesn't.
  private init(
    updating context: SVGBaseContext, document: DocumentTree, stylesheet: Stylesheet, root: SVGSVGElement?,
    animations: DocumentAnimations, isAnimated: Bool, restyleScope: RestyleScope?, instanceStyles: InstanceStyles,
    replacements: [ObjectIdentifier: any SVGElement], findsNonScalingStroke: Bool
  ) {
    self.document = document
    self.stylesheet = stylesheet
    self.root = root?.outermost
    self.animations = animations
    self.isAnimated = isAnimated
    self.restyleScope = restyleScope
    self.instanceStyles = instanceStyles
    func replaced<T>(_ element: T) -> T where T: SVGElement {
      replacements[element.index] as? T ?? element
    }
    contents = context.contents
    for (old, new) in replacements {
      contents[old] = nil
      contents[new.index] = new
    }
    // The elements that a change of the document makes again can be stroked without scaling. Each of them is a
    // replacement of its own, so their descendants aren't visited. The contexts of the times of animations keep the
    // value of the document, which the animations that can change it are part of, since reading the computed values
    // of the elements made again for each frame costs more than the frame does otherwise. A context that had such an
    // element keeps following where the elements are in the view, which only takes more time where none is left.
    usesNonScalingStroke =
      context.usesNonScalingStroke
      || (findsNonScalingStroke && replacements.values.contains(where: Self.isStrokedWithoutScaling))
    contentIdMap = context.contentIdMap.mapValues { replacements[$0]?.index ?? $0 }
    pservers = context.pservers.mapValues { replacements[$0.index] as? any SVGGradientServer ?? $0 }
    clipPaths = context.clipPaths.mapValues(replaced)
    masks = context.masks.mapValues(replaced)
    patterns = context.patterns.mapValues(replaced)
    filters = context.filters.mapValues(replaced)
    markers = context.markers.mapValues(replaced)
  }

  /// The context of a changed document whose elements are those of a context before the changes, with some of them
  /// made again, removed or added, and that has no animations, which keeps the elements that references find, with
  /// the replaced ones replaced, and finds again only the ones of the IDs of the removed and the added elements.
  ///
  /// - Parameter changes: The elements that replace, remove and add elements of the context.
  init(
    changing context: SVGBaseContext, document: DocumentTree, stylesheet: Stylesheet, root: SVGSVGElement?,
    animations: DocumentAnimations, changes: TreeChanges
  ) {
    self.init(
      updating: context, document: document, stylesheet: stylesheet, root: root, animations: animations,
      isAnimated: !animations.transitions.isEmpty, restyleScope: nil,
      instanceStyles: InstanceStyles(document: document, stylesheet: stylesheet), replacements: changes.replacements,
      findsNonScalingStroke: true)
    guard !changes.removed.isEmpty || !changes.added.isEmpty else { return }
    // The IDs of the removed and the added elements can name other elements, so the elements that they name are
    // found again in document order.
    var names = Set<String>()
    for element in changes.removed.flatMap(\.elements) {
      contents[element.index] = nil
      names.formUnion(Self.tableIDs(of: element))
    }
    for element in changes.added.flatMap(\.elements) {
      contents[element.index] = element
      names.formUnion(Self.tableIDs(of: element))
      if Self.isStrokedWithoutScaling(element) {
        usesNonScalingStroke = true
      }
    }
    guard !names.isEmpty, let root = self.root else { return }
    contentIdMap = contentIdMap.filter { !names.contains($0.key) }
    pservers = pservers.filter { !names.contains($0.key) }
    markers = markers.filter { !names.contains($0.key) }
    clipPaths = clipPaths.filter { !names.contains($0.key) }
    masks = masks.filter { !names.contains($0.key) }
    patterns = patterns.filter { !names.contains($0.key) }
    filters = filters.filter { !names.contains($0.key) }
    func visit(_ element: any SVGElement) {
      addID(of: element, among: names)
      for child in element.children {
        visit(child)
      }
    }
    visit(root)
    // The other tables are filled only where they have no element, so the ones of the other IDs stay.
    root.clip(context: &self)
    root.mask(context: &self)
    root.pattern(context: &self)
    root.filter(context: &self)
  }

  /// The context with the computed values of every element computed again at the given time, which `at(time:)` does
  /// only for the elements that animations can change.
  func restyledFully(at time: Double) -> SVGBaseContext {
    guard isAnimated, root != nil else { return self }
    var animations = animations
    animations.time = time
    animations.smilEffects = SMILEffect.effects(of: animations.smil, at: time)
    let context = restyledFully(animations)
    guard let effects = context.smilEffectsAlongAnimatedPaths() else { return context }
    animations.smilEffects = effects
    return restyledFully(animations)
  }

  /// The context with the computed values of every element computed again for the animations at their time.
  private func restyledFully(_ animations: DocumentAnimations) -> SVGBaseContext {
    guard let root else { return self }
    guard SMILEffect.attributes(of: animations.smilEffects, in: document).isEmpty else { return at(animations) }
    let animated = root.restyled(parent: nil, root: nil, animations: animations) as? SVGSVGElement
    return SVGBaseContext(
      document: document, stylesheet: stylesheet, root: animated, animations: animations, restyleScope: restyleScope,
      instanceStyles: instanceStyles, usesNonScalingStroke: usesNonScalingStroke)
  }

  /// The effects of the SMIL animations of this context with the paths of `<mpath>` that animations change at its
  /// time, or `nil` if none of them changes.
  ///
  /// The `d` property of a path doesn't depend on motions, so the effects that this returns are the ones of the time.
  private func smilEffectsAlongAnimatedPaths() -> [ElementID: [SMILEffect]]? {
    // Only the paths whose computed values animations can change are looked up, which most documents don't have.
    var paths = Set<ElementID>()
    for effects in animations.smilEffects.values {
      for effect in effects {
        if let path = effect.animation.motionPathElement, restyleScope?.changing.contains(path) ?? true {
          paths.insert(path)
        }
      }
    }
    guard !paths.isEmpty, let root else { return nil }
    var data = [ElementID: PathData]()
    for element in root.elements where paths.contains(element.base.elementID) {
      data[element.base.elementID] = element.style.d
    }
    var changes = false
    let effects = animations.smilEffects.mapValues { effects in
      effects.map { effect in
        guard let path = effect.animation.motionPathElement, let d = data[path], d != effect.animation.motionPathData
        else { return effect }
        changes = true
        var animation = effect.animation
        animation.motionPathData = d
        return SMILEffect(animation: animation, state: effect.state, order: effect.order)
      }
    }
    return changes ? effects : nil
  }

  mutating func setClipPath(id: String, value: SVGClipPathElement) {
    if clipPaths[id] == nil {
      clipPaths[id] = value
    }
  }

  mutating func setMask(id: String, value: SVGMaskElement) {
    if masks[id] == nil {
      masks[id] = value
    }
  }

  mutating func setPattern(id: String, value: SVGPatternElement) {
    if patterns[id] == nil {
      patterns[id] = value
    }
  }

  mutating func setFilter(id: String, value: SVGFilterElement) {
    if filters[id] == nil {
      filters[id] = value
    }
  }

  subscript(id: String) -> (any SVGDrawableElement)? {
    guard let idx = contentIdMap[id],
      let element = contents[idx] as? (any SVGDrawableElement)
    else { return nil }
    return element
  }
}
