import CoreGraphics
import Foundation
import Testing

@testable import SVGUIView

@MainActor
@Suite("Images of a document")
struct DocumentSnapshotTests {
  /// A document of 40 by 20 units, half of it green, whose green square turns black in 10 seconds, at once.
  private static let animated = Data(
    #"""
    <svg xmlns="http://www.w3.org/2000/svg" width="40" height="20" viewBox="0 0 40 20">
    <rect id="r" width="20" height="20" fill="#00ff00"><set attributeName="fill" to="black" begin="5s"/></rect></svg>
    """#.utf8)

  /// The green component of the pixel at a point of an image of a scale of 1.
  private func green(of image: CGImage, x: Int = 10, y: Int = 10) throws -> UInt8 {
    Rendering(components: try pixels(of: image), width: image.width, scale: 1).pixel(x: x, y: y)[1]
  }

  private func makeView(_ document: SVGDocument) -> SVGUIView {
    let view = SVGUIView(frame: CGRect(x: 30, y: 10, width: 60, height: 50))
    view.configuration = SVGUIViewConfiguration(timeoutDuration: patience, animation: .paused)
    view.isReduceMotionEnabled = { false }
    view.document = document
    return view
  }

  @Test("the image of a document is what the view displays, in its size, its content mode and at its time")
  func ofView() async throws {
    let document = SVGDocument(data: Self.animated)
    let view = makeView(document)
    for mode in [SVGUIView.ContentMode.scaleAspectFit, .scaleAspectFill, .topLeft] {
      view.contentMode = mode
      let image = try await document.takeSnapshot(scale: 2)
      #expect(image.width == 120 && image.height == 100)
      #expect(try pixels(of: image) == pixels(of: try await view.takeCGImageSnapshot(scale: 2)))
    }
    #expect(try green(of: try await document.takeSnapshot(scale: 1)) == 0xff)
    view.seek(to: .seconds(6))
    #expect(try green(of: try await document.takeSnapshot(scale: 1)) == 0)
    #expect(try green(of: try await document.takeSnapshot(at: .zero, scale: 1)) == 0xff)
    // The view hasn't rendered the change.
    document.element(id: "r")?.setAttribute("fill", to: "#008000")
    #expect(try green(of: try await document.takeSnapshot(at: .zero, scale: 1)) == 0x80)
    #expect(try await document.takeSnapshot(size: CGSize(width: 10, height: 30), scale: 1).height == 30)
    #expect(document.host === view)
  }

  @Test("a view without a size renders the image in the size of the document")
  func ofViewWithoutSize() async throws {
    let document = SVGDocument(data: Self.animated)
    let view = makeView(document)
    view.frame = .zero
    let image = try await document.takeSnapshot(scale: 1)
    #expect(image.width == 40 && image.height == 20)
  }

  @Test("a document that no view shows renders its changes, and the next view still finds them")
  func withoutView() async throws {
    let document = SVGDocument(data: Self.animated)
    let image = try await document.takeSnapshot(scale: 1, timeoutDuration: patience)
    #expect(image.width == 40 && image.height == 20)
    #expect(try green(of: image) == 0xff)
    document.element(id: "r")?.setAttribute("fill", to: "#008000")
    #expect(try green(of: try await document.takeSnapshot(scale: 1, timeoutDuration: patience)) == 0x80)
    // The document fits in another size.
    let square = try await document.takeSnapshot(size: CGSize(width: 40, height: 40), scale: 1, timeoutDuration: patience)
    #expect(try green(of: square, x: 10, y: 20) == 0x80)
    #expect(try green(of: square, x: 10, y: 5) == 0)
    #expect(document.host == nil)
    let view = makeView(document)
    #expect(try green(of: try await view.takeCGImageSnapshot(scale: 1), x: 15, y: 25) == 0x80)
  }

  @Test("a document that no view shows any more renders the time that its view stopped at, which it keeps")
  func afterView() async throws {
    let document = SVGDocument(data: Self.animated)
    let view = makeView(document)
    view.seek(to: .seconds(6))
    view.document = SVGDocument(data: Data())
    #expect(document.host == nil)
    #expect(try green(of: try await document.takeSnapshot(scale: 1, timeoutDuration: patience)) == 0)
    #expect(try green(of: try await document.takeSnapshot(at: .zero, scale: 1, timeoutDuration: patience)) == 0xff)
    #expect(makeView(document).currentTime == .seconds(6))
  }

  @Test("a document without a root, or a size without a pixel, throws")
  func failures() async throws {
    await #expect(throws: SVGRenderingError.missingRootElement) {
      try await SVGDocument(data: Data()).takeSnapshot()
    }
    let document = SVGDocument(data: Self.animated)
    await #expect(throws: SVGRenderingError.zeroSizedRect) {
      try await document.takeSnapshot(size: .zero)
    }
  }
}
