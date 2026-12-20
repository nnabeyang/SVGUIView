import CoreGraphics
import Foundation
import Testing
import UIKit

@testable import SVGUIView

/// Tests that a filter that changes nothing leaves the pixels of the element as they are without it, where the filter
/// region isn't on the pixels.
@MainActor
@Suite("Filters that change nothing")
struct IdentityFilterTests {
  /// A square with a stroke, whose edges and filter region aren't on the pixels, with an attribute.
  ///
  /// The filter of `url(#f)` runs in sRGB, since a conversion to linearRGB and back rounds the edges a little, and has
  /// a region that doesn't cut a pixel of the stroke, which it would make more transparent.
  private func square(_ attribute: String) -> String {
    #"<filter id="f" x="-0.5" y="-0.5" width="2" height="2" color-interpolation-filters="sRGB"><feOffset/></filter>"#
      + #"<rect x="3.3" y="2.7" width="10.1" height="9.3" fill="blue" stroke="red" stroke-width="1.3" "#
      + attribute + "/>"
  }

  /// The components of the snapshot of the content at a scale.
  private func components(_ content: String, scale: CGFloat) async throws -> [UInt8] {
    let view = SVGUIView(frame: CGRect(x: 0, y: 0, width: 20, height: 20), data: Data(document(content).utf8))
    view.configuration = SVGUIViewConfiguration(timeoutDuration: patience)
    let image = try #require(try await view.takeSnapshot(scale: scale).cgImage)
    return try pixels(of: image)
  }

  @Test(
    "the pixels of an element with a filter that changes nothing are those without it",
    arguments: [#"filter="url(#f)""#, #"style="filter: blur(0)""#, #"style="filter: sepia(0)""#], [1.0, 2.0, 3.0])
  func samePixels(attribute: String, scale: CGFloat) async throws {
    let expected = try await components(square(""), scale: scale)
    let actual = try await components(square(attribute), scale: scale)
    let differences = zip(expected, actual).map { abs(Int($0) - Int($1)) }
    let different = differences.filter { $0 > 0 }.count
    #expect(different == 0, "\(different) components differ by up to \(differences.max() ?? 0)")
  }
}
