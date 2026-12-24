import CoreGraphics
import Foundation

final class SVGFeMergeElement: SVGElement, SVGFilterPrimitiveElement {
  let base: SVGBaseElement
  let x: SVGLength?
  let y: SVGLength?
  let width: SVGLength?
  let height: SVGLength?

  let result: String?

  static var type: SVGElementName {
    .feMergeNode
  }

  var type: SVGElementName {
    .feMergeNode
  }

  let children: [any SVGElement]

  init(base: SVGBaseElement, contents children: [any SVGElement]) {
    self.base = base
    self.children = children
    let attributes = base.attributes
    x = SVGLength(attribute: attributes["x"])
    y = SVGLength(attribute: attributes["y"])
    width = SVGLength(attribute: attributes["width"], isNonNegative: true)
    height = SVGLength(attribute: attributes["height"], isNonNegative: true)

    result = attributes["result"]
  }

}
