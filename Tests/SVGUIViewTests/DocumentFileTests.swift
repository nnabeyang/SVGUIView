import CoreGraphics
import Foundation
import Testing

@testable import SVGUIView

@MainActor
@Suite("Writing documents to SVG files")
struct DocumentFileTests {
  /// A directory of its own for the files of a test, and the URL of a file in it.
  private struct Files {
    let directory: URL
    var file: URL { directory.appending(component: "Drawing 絵.svg") }

    init() throws {
      directory = URL.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    var names: [String] {
      get throws { try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false)) }
    }

    func remove() {
      try? FileManager.default.removeItem(at: directory)
    }
  }

  private func view(_ content: String) -> SVGUIView {
    let svg = #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">\#(content)</svg>"#
    let view = SVGUIView(frame: CGRect(x: 0, y: 0, width: 100, height: 100), data: Data(svg.utf8))
    view.configuration = SVGUIViewConfiguration(timeoutDuration: patience, animation: .none)
    return view
  }

  private static let text =
    ##"<circle id="s" cx="50" cy="50" r="40"/><text id="t"><textPath href="#s">Around</textPath></text>"##

  @Test("the file has the data of the document, also where a character or an escape is at the end of a part")
  func contents() async throws {
    let files = try Files()
    defer { files.remove() }
    let view = view(#"<text id="long">a</text>"# + Self.text)
    let long = try #require(view.document.element(id: "long"))
    // The parts are 16 KB and the pieces 64 KB, so characters of 3 and 4 bytes are across the ends of them.
    long.setAttribute("data-x", to: String(repeating: "絵<😀&\"\t", count: 20_000))
    long.textContent = "x" + String(repeating: "é > 字\r", count: 20_000)
    for options in [[], SVGDocument.WritingOptions.textShapesAsPaths] {
      try await view.document.writeSVG(to: files.file, options: options)
      let data = view.document.svgData(options: options)
      #expect(try Data(contentsOf: files.file) == data)
      let read = SVGUIView(frame: view.frame, data: data)
      #expect(read.document.element(id: "long")?.attribute("data-x") == long.attribute("data-x"))
      #expect(read.document.element(id: "long")?.textContent == long.textContent)
    }
    #expect(try files.names == [files.file.lastPathComponent])
  }

  @Test("the file of an element has the data of the element")
  func element() async throws {
    let files = try Files()
    defer { files.remove() }
    let view = view(Self.text)
    let created = view.document.createElement("rect")
    for element in [try #require(view.document.element(id: "t")), created] {
      try await element.writeSVG(to: files.file, options: .textShapesAsPaths)
      #expect(try Data(contentsOf: files.file) == element.svgData(options: .textShapesAsPaths))
    }
  }

  @Test("the document can change while it's written")
  func changes() async throws {
    let files = try Files()
    defer { files.remove() }
    let view = view(Self.text)
    let before = view.document.svgData()
    try await SVGFileWriter.$observer.withValue({ @MainActor in
      view.document.element(id: "s")?.setAttribute("r", to: "1")
    }) {
      try await view.document.writeSVG(to: files.file)
    }
    #expect(view.document.svgData() != before)
    #expect(try Data(contentsOf: files.file) == before)
  }

  @Test("a file stays as it is when the task is cancelled")
  func cancellation() async throws {
    let files = try Files()
    defer { files.remove() }
    try Data("before".utf8).write(to: files.file)
    let view = view(Self.text)
    let url = files.file
    let task = Task {
      try await SVGFileWriter.$observer.withValue({ withUnsafeCurrentTask { $0?.cancel() } }) {
        try await view.document.writeSVG(to: url)
      }
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(try Data(contentsOf: files.file) == Data("before".utf8))
    #expect(try files.names == [files.file.lastPathComponent])
  }

  @Test("a place that can't be written to is an error, and a directory stays")
  func errors() async throws {
    let files = try Files()
    defer { files.remove() }
    let view = view(Self.text)
    await #expect(throws: CocoaError.self) {
      try await view.document.writeSVG(to: files.directory.appending(components: "missing", "a.svg"))
    }
    try Data("before".utf8).write(to: files.file)
    await #expect(throws: CocoaError.self) { try await view.document.writeSVG(to: files.directory) }
    #expect(try Data(contentsOf: files.file) == Data("before".utf8))
  }

  @Test("a symbolic link keeps referring to its file, which is replaced")
  func symbolicLink() async throws {
    let files = try Files()
    defer { files.remove() }
    try Data("before".utf8).write(to: files.file)
    let link = files.directory.appending(component: "link.svg")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: files.file)
    let view = view(Self.text)
    try await view.document.writeSVG(to: link)
    #expect(try Data(contentsOf: files.file) == view.document.svgData())
    #expect(try link.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true)
  }
}
