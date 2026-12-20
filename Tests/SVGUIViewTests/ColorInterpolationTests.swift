import CoreGraphics
import Foundation
import Testing
import UIKit

@testable import SVGUIView

/// Tests of `color-interpolation` and `color-interpolation-filters`: the spaces that they choose, which aren't spaces
/// for compositing, as browsers composite in sRGB, and their `auto`, which is sRGB, as in Chrome and Safari.
@MainActor
@Suite("color-interpolation")
struct ColorInterpolationTests {
  /// A red square with a translucent navy square over it, whose colors differ when they're composited in
  /// linearRGB.
  private static let squares =
    #"<rect x="2" y="2" width="16" height="16" fill="red"/>"#
    + #"<rect x="2" y="2" width="16" height="16" fill="navy" opacity="0.5"/>"#

  /// The components of the snapshot of the content at a scale.
  private func components(_ content: String, scale: CGFloat = 1) async throws -> [UInt8] {
    let view = SVGUIView(frame: CGRect(x: 0, y: 0, width: 20, height: 20), data: Data(document(content).utf8))
    view.configuration = SVGUIViewConfiguration(timeoutDuration: patience)
    let image = try #require(try await view.takeSnapshot(scale: scale).cgImage)
    return try pixels(of: image)
  }

  /// Expects two contents to have the same pixels.
  private func expectSamePixels(
    _ content: String, as expected: String, sourceLocation: SourceLocation = #_sourceLocation
  ) async throws {
    let expectedComponents = try await components(expected)
    let actual = try await components(content)
    let differences = zip(expectedComponents, actual).map { abs(Int($0) - Int($1)) }
    let different = differences.filter { $0 > 0 }.count
    #expect(
      different == 0, "\(different) components differ by up to \(differences.max() ?? 0)",
      sourceLocation: sourceLocation)
  }

  @Test("the content of a pattern is composited in sRGB with any color-interpolation")
  func pattern() async throws {
    func pattern(_ attribute: String) -> String {
      #"<pattern id="p" width="20" height="20" patternUnits="userSpaceOnUse" \#(attribute)>\#(Self.squares)</pattern>"#
        + #"<rect width="20" height="20" fill="url(#p)"/>"#
    }
    try await expectSamePixels(pattern(#"color-interpolation="linearRGB""#), as: pattern(""))
    try await expectSamePixels(pattern(""), as: Self.squares)
  }

  @Test("the source of a filter is composited in sRGB with any color-interpolation of the filter")
  func filterSource() async throws {
    let filter =
      #"<filter id="f" color-interpolation="linearRGB" color-interpolation-filters="sRGB"><feOffset/></filter>"#
    try await expectSamePixels(filter + #"<g filter="url(#f)">\#(Self.squares)</g>"#, as: Self.squares)
    // The value that the filter inherits doesn't matter either.
    try await expectSamePixels(
      #"<g color-interpolation="linearRGB"><filter id="f" color-interpolation-filters="sRGB"><feOffset/></filter></g>"#
        + #"<g filter="url(#f)">\#(Self.squares)</g>"#, as: Self.squares)
  }

  @Test("auto is sRGB, and isn't the value of the parent")
  func auto() async throws {
    func gradient(_ value: String) -> String {
      #"<g color-interpolation="linearRGB"><linearGradient id="g" color-interpolation="\#(value)">"#
        + #"<stop stop-color="black"/><stop offset="1" stop-color="white"/></linearGradient></g>"#
        + #"<rect width="20" height="20" fill="url(#g)"/>"#
    }
    try await expectSamePixels(gradient("auto"), as: gradient("sRGB"))
    func filter(_ value: String) -> String {
      #"<g color-interpolation-filters="linearRGB"><filter id="f" color-interpolation-filters="\#(value)">"#
        + #"<feComponentTransfer><feFuncR type="linear" slope="0.5"/><feFuncG type="linear" slope="0.5"/>"#
        + #"<feFuncB type="linear" slope="0.5"/></feComponentTransfer></filter></g>"#
        + #"<rect width="20" height="20" fill="white" filter="url(#f)"/>"#
    }
    try await expectSamePixels(filter("auto"), as: filter("sRGB"))
  }

  @Test("auto is a computed value, and color-interpolation-method isn't a value, as browsers read them")
  func computedValues() throws {
    let svg = #"""
      <svg xmlns="http://www.w3.org/2000/svg">
      <g id="a" color-interpolation="linearRGB" color-interpolation-filters="sRGB">
      <g id="b" color-interpolation="auto" color-interpolation-filters="auto"/>
      <g id="c" style="color-interpolation: AUTO"/>
      <g id="d" style="color-interpolation: in oklab"/>
      <g id="e" color-interpolation="in oklch shorter hue"/>
      </g></svg>
      """#
    let document = SVGUIView(data: Data(svg.utf8)).document
    let expected: [(String, String, String)] = [
      ("b", "color-interpolation", "auto"), ("b", "color-interpolation-filters", "auto"),
      ("c", "color-interpolation", "auto"), ("d", "color-interpolation", "linearrgb"),
      ("e", "color-interpolation", "linearrgb"),
    ]
    for (id, property, value) in expected {
      let element = try #require(document.element(id: id))
      #expect(element.computedStyle.property(property) == value, "\(id) \(property)")
    }
  }
}
