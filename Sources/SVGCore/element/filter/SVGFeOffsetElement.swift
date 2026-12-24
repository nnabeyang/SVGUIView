import CoreGraphics
import Foundation

final class SVGFeOffsetElement: SVGElement, SVGFilterPrimitiveElement {
  static var type: SVGElementName {
    .feOffset
  }

  var type: SVGElementName {
    .feOffset
  }

  let base: SVGBaseElement
  let x: SVGLength?
  let y: SVGLength?
  let width: SVGLength?
  let height: SVGLength?

  let result: String?

  let input: SVGFilterInput?
  let dx: Double?
  let dy: Double?

  init(base: SVGBaseElement, contents _: [any SVGElement]) {
    self.base = base
    let attributes = base.attributes
    x = SVGLength(attribute: attributes["x"])
    y = SVGLength(attribute: attributes["y"])
    width = SVGLength(attribute: attributes["width"], isNonNegative: true)
    height = SVGLength(attribute: attributes["height"], isNonNegative: true)

    result = attributes["result"]

    input = SVGFilterInput(rawValue: attributes["in", default: ""])
    dx = Double(attributes["dx", default: ""])
    dy = Double(attributes["dy", default: ""])
  }

}
