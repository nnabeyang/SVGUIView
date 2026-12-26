import Foundation
import Testing
import UIKit

@testable import SVGUIView

@MainActor
@Suite("Writing the shapes that text follows as paths")
struct TextShapeExportTests {
  /// A view that shows the SVG elements in a document of 100 by 100 units.
  private func view(
    _ content: String, attributes: String = #"viewBox="0 0 100 100""#,
    size: CGSize = CGSize(width: 100, height: 100)
  ) -> SVGUIView {
    let svg =
      #"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" \#(attributes)>\#(content)</svg>"#
    let view = SVGUIView(frame: CGRect(origin: .zero, size: size), data: Data(svg.utf8))
    view.configuration = SVGUIViewConfiguration(timeoutDuration: patience, animation: .none)
    return view
  }

  private func written(_ view: SVGUIView, options: SVGDocument.WritingOptions = .textShapesAsPaths) throws -> String {
    try #require(String(data: view.document.svgData(options: options), encoding: .utf8))
  }

  nonisolated private static let text = ##"<text font-size="8"><textPath href="#s" startOffset="25%">Around</textPath></text>"##

  nonisolated private static let followedShapes: [String] = [
    #"<circle id="s" cx="50" cy="50" r="33.3"/>"#,
    #"<ellipse id="s" cx="50" cy="50" rx="40" ry="20.5"/>"#,
    #"<rect id="s" x="10" y="20" width="70" height="50"/>"#,
    #"<rect id="s" x="10" y="20" width="70" height="50" rx="12"/>"#,
    #"<line id="s" x1="5" y1="10" x2="90" y2="80"/>"#,
    #"<polyline id="s" points="5,10 50,60 90,20"/>"#,
    #"<polygon id="s" points="5,10 50,60 90,20"/>"#,
    #"<circle id="s" cx="50%" cy="2em" r="30%" font-size="20"/>"#,
    #"<circle id="s" style="cx: 50px; cy: 50px; r: 30px"/>"#,
    #"<circle id="s" cx="50" cy="50" r="30" transform="rotate(30) scale(0.8)" pathLength="10"/>"#,
  ]

  nonisolated private static let otherContents: [String] = [
    // No text follows it.
    #"<circle id="s" cx="50" cy="50" r="40"/>"#,
    // The text follows its own path data.
    ##"<circle id="s" cx="50" cy="50" r="40"/><text><textPath path="M0 9H90" href="#s">a</textPath></text>"##,
    // A shape without a path.
    #"<circle id="s" cx="50" cy="50" r="0"/>"# + text,
    #"<polygon id="s" points=""/>"# + text,
    #"<rect id="s" width="10"/>"# + text,
    // The geometry is animated, or would be as a path.
    #"<circle id="s" cx="50" cy="50" r="40"><animate attributeName="r" to="9" dur="1s"/></circle>"# + text,
    ##"<circle id="s" cx="50" cy="50" r="40"/><set href="#s" attributeName="cx" to="9"/>"## + text,
    #"<circle id="s" cx="50" cy="50" r="40"><set attributeName="d" to="M0 0H9"/></circle>"# + text,
    #"<style>@keyframes k { to { r: 9px } } #s { animation: k 1s }</style><circle id="s" r="40"/>"# + text,
    #"<style>@keyframes k { to { --r: 9px } } #s { animation: k 1s; r: var(--r, 40px) }</style><circle id="s"/>"#
      + text,
  ]

  @Test(
    "text stays where it is when the shape that it follows is read again as a path",
    arguments: followedShapes)
  func geometry(shape: String) async throws {
    let original = view(shape + Self.text)
    let xml = try written(original)
    #expect(xml.contains("<path "))
    let read = SVGUIView(frame: original.frame, data: Data(xml.utf8))
    read.configuration = original.configuration
    let before = try #require(original.document.element(id: "s"))
    let after = try #require(read.document.element(id: "s"))
    #expect(after.localName == "path")
    #expect(after.totalLength() == before.totalLength())
    #expect(after.attribute("transform") == before.attribute("transform"))
    #expect(after.attribute("pathLength") == before.attribute("pathLength"))
    let text = try #require(try original.document.querySelector("text"))
    let readText = try #require(try read.document.querySelector("text"))
    #expect(readText.textPath?.startOffset == text.textPath?.startOffset)
    let layout = try #require(await text.textLayout())
    let readLayout = try #require(await readText.textLayout())
    #expect(!layout.characters.isEmpty)
    #expect(readLayout.characters == layout.characters)
  }

  @Test("the path has the path data of the shape in place of its geometry, and its other attributes and children")
  func attributes() throws {
    let view = view(
      #"<circle id="s" class="a" cx="50" cy="50" r="40" fill="none"><title>Badge</title></circle>"# + Self.text)
    #expect(
      try written(view).contains(
        #"<path class="a" d="M90 50A40 40 0 0 1 50 90A40 40 0 0 1 10 50A40 40 0 0 1 50 10A40 40 0 0 1 90 50Z" "#
          + #"fill="none" id="s"><title>Badge</title></path>"#))
  }

  @Test("the shapes stay as they are without the option, and in the document")
  func documentStays() throws {
    let view = view(#"<circle id="s" cx="50" cy="50" r="40"/>"# + Self.text)
    let before = try written(view, options: [])
    #expect(before.contains("<circle "))
    #expect(try written(view) != before)
    #expect(try written(view, options: []) == before)
    #expect(view.document.element(id: "s")?.localName == "circle")
  }

  @Test("a change of the document is in the path")
  func change() throws {
    let view = view(#"<circle id="s" cx="50" cy="50" r="40"/>"# + Self.text)
    view.document.element(id: "s")?.setAttribute("r", to: "20")
    #expect(try written(view).contains(#"d="M70 50A20 20"#))
  }

  @Test(
    "only the shapes that text follows are written as paths",
    arguments: otherContents)
  func otherShapes(content: String) throws {
    let view = view(content)
    #expect(try written(view) == written(view, options: []))
  }

  @Test("a second element with the same id is written as it is")
  func duplicateID() throws {
    let xml = try written(view(#"<circle id="s" r="40"/><circle id="s" r="20"/>"# + Self.text))
    #expect(xml.contains(#"<circle id="s" r="20"/>"#))
    #expect(!xml.contains(#"r="40""#))
  }

  @Test("an animation of other attributes stays in the path, and the values at the time of the view aren't written")
  func otherAnimations() throws {
    let view = view(
      #"<circle id="s" cx="50" cy="50" r="40" fill="red"><set attributeName="fill" to="lime"/>"#
        + #"<animateTransform attributeName="transform" type="rotate" to="90" dur="1s"/></circle>"# + Self.text)
    let xml = try written(view)
    #expect(xml.contains(#"fill="red" id="s"><set attributeName="fill" to="lime"/><animateTransform "#))
    #expect(xml.contains("</path>"))
  }

  @Test("a reference by xlink:href and text on the right side are followed too")
  func references() throws {
    let xml = try written(
      view(
        ##"<circle id="s" cx="50" cy="50" r="40"/><text><textPath xlink:href="#s" side="right">a</textPath></text>"##))
    #expect(xml.contains(#"<path d="M90 50A"#))
    #expect(xml.contains(#"side="right""#))
  }

  @Test("percentages are written with the size of the view, and stay in a view without a size")
  func percentages() throws {
    let circle = #"<circle id="s" cx="50%" cy="50%" r="10"/>"#
    #expect(try written(view(circle + Self.text, attributes: "")).contains(#"d="M60 50A10 10"#))
    #expect(try written(view(circle + Self.text, attributes: "", size: .zero)).contains("<circle "))
    // The `viewBox` gives the percentages their size, and lengths don't need one.
    #expect(try written(view(circle + Self.text, size: .zero)).contains(#"d="M60 50A10 10"#))
    #expect(
      try written(view(#"<circle id="s" cx="50" r="10"/>"# + Self.text, attributes: "", size: .zero))
        .contains(#"d="M60 0A10 10"#))
  }

  @Test("a document that no view shows is written as it is")
  func withoutView() throws {
    var view: SVGUIView? = view(#"<circle id="s" cx="50" cy="50" r="40"/>"# + Self.text)
    let document = try #require(view?.document)
    view = nil
    #expect(document.svgData(options: .textShapesAsPaths) == document.svgData())
  }

  @Test("an element is written with paths for the shapes that text in what's written follows")
  func elements() throws {
    let view = view(
      #"<g id="g"><circle id="s" cx="50" cy="50" r="40"/></g><g id="t">"# + Self.text
        + ##"</g><use id="u" href="#t"/>"##)
    func written(_ id: String) throws -> String {
      let element = try #require(view.document.element(id: id))
      return try #require(String(data: element.svgData(options: .textShapesAsPaths), encoding: .utf8))
    }
    #expect(try written("s").contains("<circle "))
    #expect(try written("g").contains("<circle "))
    #expect(try written("t").contains(#"<defs><path d="M90 50A"#))
    // The text is in an element that the element references.
    #expect(try written("u").contains(#"<path d="M90 50A"#))
    let root = try #require(view.document.rootElement)
    #expect(root.svgData(options: .textShapesAsPaths) == view.document.svgData(options: .textShapesAsPaths))
  }
}
