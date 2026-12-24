import CoreGraphics
import Foundation

final class SVGFeTileElement: SVGElement, SVGFilterPrimitiveElement {
  static var type: SVGElementName {
    .feTile
  }

  var type: SVGElementName {
    .feTile
  }

  let base: SVGBaseElement
  let x: SVGLength?
  let y: SVGLength?
  let width: SVGLength?
  let height: SVGLength?

  let result: String?

  let input: SVGFilterInput?

  init(base: SVGBaseElement, contents _: [any SVGElement]) {
    self.base = base
    let attributes = base.attributes
    x = SVGLength(attribute: attributes["x"])
    y = SVGLength(attribute: attributes["y"])
    width = SVGLength(attribute: attributes["width"], isNonNegative: true)
    height = SVGLength(attribute: attributes["height"], isNonNegative: true)

    result = attributes["result"]

    input = SVGFilterInput(rawValue: attributes["in", default: ""])
  }
}
