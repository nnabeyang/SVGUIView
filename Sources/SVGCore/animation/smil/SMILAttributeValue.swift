import Foundation

/// The values of an attribute that isn't a property, which SMIL animations change before the cascade: lengths, lists
/// of lengths or numbers, path data, or other values, which change discretely.
struct SMILAttributeValues: SMILValueType {
  enum Kind: Equatable {
    case length
    /// The lengths of the characters of a text, such as its `x`. A character without a length has 0 in `dx` and `dy`.
    case characterLengths
    /// The angles of the characters of a text.
    case characterAngles
    case numbers
    /// One or two numbers, where the second one is the first one if it's left out, such as `stdDeviation`.
    case numberPair
    case path
    case other
  }

  enum Value: Equatable {
    case length(SVGLength)
    case lengths([SVGLength])
    case numbers([Double])
    case path(PathData)
    case text(String)

    /// The value as the text of an attribute.
    var text: String {
      switch self {
      case .length(let length): length.description
      case .lengths(let lengths): lengths.map(\.description).joined(separator: " ")
      case .numbers(let numbers): numbers.map { "\($0)" }.joined(separator: " ")
      case .path(let data): data.attributeText
      case .text(let text): text
      }
    }
  }

  let kind: Kind

  /// The attributes whose values are lengths.
  private static let lengths: Set<String> = [
    "x", "y", "width", "height", "cx", "cy", "r", "rx", "ry", "x1", "y1", "x2", "y2", "fx", "fy", "fr", "dx", "dy",
    "refX", "refY", "markerWidth", "markerHeight", "startOffset", "textLength", "offset",
  ]
  /// The attributes whose values are lists of numbers.
  private static let numbers: Set<String> = [
    "points", "viewBox", "kernelMatrix", "values", "tableValues", "k1", "k2", "k3", "k4", "scale",
    "surfaceScale", "diffuseConstant", "specularConstant", "specularExponent",
    "limitingConeAngle", "azimuth", "elevation", "z", "pointsAtX", "pointsAtY", "pointsAtZ", "amplitude", "exponent",
    "intercept", "slope", "seed", "numOctaves", "pathLength",
  ]

  /// The attributes whose values are two numbers, or one number for both.
  private static let numberPairs: Set<String> = ["stdDeviation", "baseFrequency", "radius"]
  /// The attributes of texts whose values are lists of lengths, which other elements have one length in.
  private static let characterLengths: Set<String> = ["x", "y", "dx", "dy"]

  /// The attributes whose values are path data: the `path` of a `<textPath>`, which SVG 2 animates as the `d`
  /// property. The `path` of an `<animateMotion>` has the same name, but SMIL doesn't animate the attributes of
  /// animations.
  private static let paths: Set<String> = ["path"]

  /// The values of an attribute of an element.
  init(attribute name: String, of element: SVGElementName) {
    let isText = element == .text || element == .tspan
    kind =
      if isText, Self.characterLengths.contains(name) {
        .characterLengths
      } else if isText, name == "rotate" {
        .characterAngles
      } else if Self.lengths.contains(name) {
        .length
      } else if Self.numberPairs.contains(name) {
        .numberPair
      } else if Self.numbers.contains(name) {
        .numbers
      } else if Self.paths.contains(name) {
        .path
      } else {
        .other
      }
  }

  /// The value of an attribute that the document doesn't have, or that is invalid, under the animations.
  var initial: Value {
    switch kind {
    case .length: .length(.number(0))
    case .characterLengths: .lengths([])
    case .numbers, .characterAngles: .numbers([])
    case .numberPair: .numbers([0])
    case .path: .path(.none)
    case .other: .text("")
    }
  }

  var isInterpolable: Bool { kind != .other }

  func value(_ text: String) -> Value? {
    switch kind {
    case .length:
      return SVGLength(attribute: text).map(Value.length)
    case .characterLengths:
      let items = attributeItems(text)
      let lengths = items.compactMap { SVGLength(attribute: $0) }
      return lengths.count == items.count && !lengths.isEmpty ? .lengths(lengths) : nil
    case .numbers, .characterAngles, .numberPair:
      let items = text.split { $0 == "," || $0.isWhitespace }
      let numbers = items.compactMap { Double($0) }
      guard numbers.count == items.count, !numbers.isEmpty else { return nil }
      return kind == .numberPair && numbers.count > 2 ? nil : .numbers(numbers)
    case .path:
      // Path data is used up to its first error, and data without a command is invalid.
      let data = PathData(text)
      return data.commands.isEmpty ? nil : .path(data)
    case .other:
      return .text(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
  }

  /// Two values with zeros for the characters of a text that has none, as browsers animate them, and with two numbers
  /// for an attribute with one number in only one of them. One number stays one, as it's resolved in another way than
  /// two in the units of a bounding box.
  private func filled(_ a: Value, _ b: Value) -> (Value, Value) {
    if kind == .numberPair, case .numbers(let first) = a, case .numbers(let second) = b, first.count != second.count {
      func pair(_ numbers: [Double]) -> Value { .numbers([numbers[0], numbers[numbers.count - 1]]) }
      return (pair(first), pair(second))
    }
    guard kind == .characterLengths || kind == .characterAngles else { return (a, b) }
    func zeros(like value: Value) -> Value {
      switch value {
      case .lengths(let lengths): .lengths(lengths.map { _ in .number(0) })
      case .numbers(let numbers): .numbers(numbers.map { _ in 0 })
      default: value
      }
    }
    return (a == initial ? zeros(like: b) : a, b == initial ? zeros(like: a) : b)
  }

  /// The lengths that combine two lists item by item, or `nil` if an item can't be combined, such as a
  /// `min()` of lengths in different units. A zero has the unit of the other length.
  private func combined(
    _ a: some Sequence<SVGLength>, _ b: some Sequence<SVGLength>, _ combine: (SVGLength, SVGLength) -> SVGLength?
  ) -> [SVGLength]? {
    func zero(_ length: SVGLength, like other: SVGLength) -> SVGLength {
      switch other {
      case .sum, .calc: length
      default: length.isZero ? other.with(magnitude: 0) : length
      }
    }
    var lengths = [SVGLength]()
    for (a, b) in zip(a, b) {
      let first = zero(a, like: b)
      let second = zero(b, like: first)
      guard let length = combine(first, second) else { return nil }
      lengths.append(length)
    }
    return lengths
  }

  func interpolated(_ from: Value, _ to: Value, progress: Double) -> Value {
    let (from, to) = filled(from, to)
    switch (from, to) {
    case (.length(let from), .length(let to)):
      return .length(from.animated(to: to, progress: progress))
    case (.lengths(let fromLengths), .lengths(let toLengths)) where fromLengths.count == toLengths.count:
      return combined(fromLengths, toLengths) { $0.interpolated(to: $1, progress: progress) }.map(Value.lengths)
        ?? discrete(from, to, progress: progress)
    case (.numbers(let from), .numbers(let to)) where from.count == to.count:
      return .numbers(zip(from, to).map { $0.interpolated(to: $1, progress: progress) ?? $0 })
    case (.path(let fromData), .path(let toData)):
      // Path data with different commands changes discretely, as `d` does.
      guard let data = fromData.interpolated(to: toData, progress: progress) else {
        return discrete(from, to, progress: progress)
      }
      return .path(data)
    default:
      return discrete(from, to, progress: progress)
    }
  }

  func added(_ value: Value, to underlying: Value) -> Value? {
    let (underlying, value) = filled(underlying, value)
    switch (underlying, value) {
    case (.length(let underlying), .length(let value)):
      return underlying.adding(value).map(Value.length)
    case (.lengths(let underlying), .lengths(let value)) where underlying.count >= value.count:
      // The characters after a shorter list keep their lengths, as in browsers.
      return combined(underlying, value) { $0.adding($1) }.map { .lengths($0 + underlying.dropFirst(value.count)) }
    case (.numbers(let underlying), .numbers(let value)) where underlying.count == value.count:
      return .numbers(zip(underlying, value).map(+))
    case (.path(let underlying), .path(let value)):
      return underlying.adding(value).map(Value.path)
    default:
      return nil
    }
  }

  /// Path data whose commands don't have the same structure as the path data under it has no effect, as SVG 2 says.
  func unadded(_ value: Value, to underlying: Value) -> SMILUnaddedValue {
    if case .path = value, case .path = underlying { return .noEffect }
    return .notAdditive
  }

  func distance(_ from: Value, _ to: Value) -> Double? {
    let (from, to) = filled(from, to)
    switch (from, to) {
    case (.length(let from), .length(let to)):
      return from.pacedDistance(to: to)
    case (.lengths(let from), .lengths(let to)) where from.count == 1 && to.count == 1:
      return from[0].pacedDistance(to: to[0])
    case (.numbers(let from), .numbers(let to)) where from.count == to.count:
      return sqrt(zip(from, to).reduce(0) { $0 + ($1.1 - $1.0) * ($1.1 - $1.0) })
    default:
      return nil
    }
  }
}

extension SMILEffect {
  /// Whether the animation changes an attribute of its target that isn't a property.
  var changesAttribute: Bool {
    switch animation.kind {
    case .animate, .set:
      animation.attributeName != nil && animation.attributeName != "transform" && property == nil
    case .animateTransform:
      animatesTransform("gradientTransform") || animatesTransform("patternTransform")
    case .animateMotion:
      false
    }
  }

  /// The attributes that SMIL animations change at their time, by the elements that they change, with the values
  /// after all the animations of each attribute, as text.
  ///
  /// - Parameter effects: The effects of the animations by the elements that they change, in the order that they
  ///   apply in.
  static func attributes(
    of effects: [ElementID: [SMILEffect]], in document: DocumentTree
  ) -> [ElementID: [String: String]] {
    let targets = effects.filter { $0.value.contains(where: \.changesAttribute) }
    guard !targets.isEmpty, let root = document.root else { return [:] }
    var elements = [ElementID: DocumentElement]()
    func find(_ element: DocumentElement) {
      if targets[element.id] != nil { elements[element.id] = element }
      element.children.forEach(find)
    }
    find(root)
    var attributes = [ElementID: [String: String]]()
    for (id, effects) in targets {
      guard let element = elements[id] else { continue }
      var values = [String: SMILAttributeValues.Value]()
      // The transform lists of `<animateTransform>`, which have values of their own.
      var transforms = [String: TransformList]()
      for effect in effects where effect.changesAttribute {
        guard let name = effect.animation.attributeName else { continue }
        if effect.animation.kind == .animateTransform {
          let underlying = transforms[name] ?? element.attributes[name].flatMap(TransformList.init(attribute:)) ?? .none
          if let list = effect.transformed(underlying) {
            transforms[name] = list
          }
          continue
        }
        let type = SMILAttributeValues(attribute: name, of: element.name)
        let underlying = values[name] ?? element.attributes[name].flatMap(type.value) ?? type.initial
        if let value = effect.value(of: type, over: underlying) {
          values[name] = value
        }
      }
      let texts = values.mapValues(\.text).merging(transforms.mapValues(\.attributeText)) { $1 }
      if !texts.isEmpty {
        attributes[id] = texts
      }
    }
    return attributes
  }
}
