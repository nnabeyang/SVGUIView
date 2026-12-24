import CoreGraphics
import Foundation

enum StdDeviation: Equatable {
  case iso(SVGLength)
  case hetero(x: SVGLength, y: SVGLength)
  init?(description: String) {
    var data = description
    let stdDeviation = data.withUTF8 {
      let bytes = BufferView(unsafeBufferPointer: $0)!
      var scanner = SVGAttributeScanner(bytes: bytes)
      return scanner.scanStdDeviation()
    }
    guard let stdDeviation = stdDeviation else {
      return nil
    }
    self = stdDeviation
  }
}

extension StdDeviation {
  static let zero: StdDeviation = .hetero(x: SVGLength(value: 0, unit: .number), y: SVGLength(value: 0, unit: .number))
}

package enum SVGFilterInput: Sendable, Equatable {
  case sourceGraphic
  case sourceAlpha
  case other(String)

  init?(rawValue: String) {
    guard !rawValue.isEmpty else { return nil }
    switch rawValue {
    case "SourceGraphic":
      self = .sourceGraphic
    case "SourceAlpha":
      self = .sourceAlpha
    default:
      self = .other(rawValue)
    }
  }
}

final class SVGFeGaussianBlurElement: SVGElement, SVGFilterPrimitiveElement {
  static var type: SVGElementName {
    .feGaussianBlur
  }

  var type: SVGElementName {
    .feGaussianBlur
  }

  let base: SVGBaseElement
  let x: SVGLength?
  let y: SVGLength?
  let width: SVGLength?
  let height: SVGLength?

  let result: String?

  let input: SVGFilterInput?

  let stdDeviation: StdDeviation?

  init(base: SVGBaseElement, contents _: [any SVGElement]) {
    self.base = base
    let attributes = base.attributes
    x = SVGLength(attribute: attributes["x"])
    y = SVGLength(attribute: attributes["y"])
    width = SVGLength(attribute: attributes["width"], isNonNegative: true)
    height = SVGLength(attribute: attributes["height"], isNonNegative: true)

    result = attributes["result"]

    stdDeviation = StdDeviation(description: attributes["stdDeviation", default: ""])
    input = SVGFilterInput(rawValue: attributes["in", default: ""])
  }

}
