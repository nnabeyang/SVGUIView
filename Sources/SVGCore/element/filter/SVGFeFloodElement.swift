import CoreGraphics
import Foundation

final class SVGFeFloodElement: SVGElement, SVGFilterPrimitiveElement {
  static var type: SVGElementName {
    .feFlood
  }

  var type: SVGElementName {
    .feFlood
  }

  let base: SVGBaseElement
  let x: SVGLength?
  let y: SVGLength?
  let width: SVGLength?
  let height: SVGLength?

  let result: String?

  let floodColor: SVGColor
  let floodOpacity: Double

  init(base: SVGBaseElement, contents _: [any SVGElement]) {
    self.base = base
    let attributes = base.attributes
    x = SVGLength(attribute: attributes["x"])
    y = SVGLength(attribute: attributes["y"])
    width = SVGLength(attribute: attributes["width"], isNonNegative: true)
    height = SVGLength(attribute: attributes["height"], isNonNegative: true)

    result = attributes["result"]

    floodColor = base.style.resolved(base.style.floodColor)
    floodOpacity = base.style.floodOpacity
  }

}
