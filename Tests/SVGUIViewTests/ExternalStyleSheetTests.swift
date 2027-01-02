import CoreGraphics
import CoreText
import Foundation
import Testing

@testable import SVGUIView

/// A folder of files in the temporary folder, which is removed when it's released.
private final class StyleFolder {
  let url: URL

  init(_ files: [String: String]) throws {
    url = FileManager.default.temporaryDirectory.appending(path: "ExternalStyleSheets-\(UUID().uuidString)")
    for (path, text) in files {
      let file = url.appending(path: path)
      try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data(text.utf8).write(to: file)
    }
  }

  deinit {
    try? FileManager.default.removeItem(at: url)
  }
}

/// Reads nothing until the task is cancelled, and tells when it starts.
private final class HeldReading: Sendable {
  private let continuation: AsyncStream<Void>.Continuation
  let started: AsyncStream<Void>

  init() {
    (started, continuation) = AsyncStream.makeStream()
  }

  var fetch: @Sendable (URL) async throws -> Data {
    { _ in
      self.continuation.yield()
      try await Task.sleep(for: .seconds(600))
      return Data()
    }
  }
}

@MainActor
@Suite("Style sheets in other files of a view")
struct ExternalStyleSheetViewTests {
  /// A document of a square of 20 whose fill a style sheet in another file sets to lime.
  private static let document =
    #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20">"#
    + #"<style>@import url(styles/lime.css);</style><rect id="r" width="20" height="20"/></svg>"#
  private static let files = ["doc.svg": document, "styles/lime.css": "#r { fill: lime }"]

  private static let lime: [UInt8] = [0, 255, 0, 255]
  private static let black: [UInt8] = [0, 0, 0, 255]

  /// The pixel at the center of the snapshot of a view of 20 by 20, at a scale of 1.
  private func center(of view: SVGUIView, timeout: Duration = patience) async throws -> [UInt8] {
    view.frame = CGRect(x: 0, y: 0, width: 20, height: 20)
    view.configuration = SVGUIViewConfiguration(
      timeoutDuration: timeout, externalResources: view.configuration.externalResources)
    let image = try #require(try await view.takeSnapshot(scale: 1).cgImage)
    return Rendering(components: try pixels(of: image), width: image.width, scale: 1).pixel(x: 10, y: 10)
  }

  @Test("the style sheets in other files go on in another view that shows the document, unless it reads no files")
  func otherView() async throws {
    let folder = try StyleFolder(Self.files)
    let document = try await SVGDocument.load(contentsOf: folder.url.appending(path: "doc.svg"))
    let first = SVGUIView()
    first.document = document
    #expect(try await center(of: first) == Self.lime)
    // The next view has the style sheet that the first one read.
    try FileManager.default.removeItem(at: folder.url.appending(path: "styles/lime.css"))
    let second = SVGUIView()
    second.document = document
    #expect(document.host === second)
    #expect(try await center(of: second) == Self.lime)
    document.element(id: "r")?.setAttribute("width", to: "15")
    #expect(try await center(of: second) == Self.lime)
    let third = SVGUIView()
    third.configuration = SVGUIViewConfiguration(externalResources: .none)
    // A snapshot of a view that doesn't show the document reads no files either.
    third.document = document
    #expect(try await center(of: third) == Self.black)
    second.document = document
    #expect(document.host === second)
    #expect(try await center(of: third) == Self.black)
  }

  @Test("an image of a document that no view shows has the style sheets that its last view read, as it allows")
  func imageWithoutView() async throws {
    func center(of document: SVGDocument) async throws -> [UInt8] {
      let image = try await document.takeSnapshot(scale: 1, timeoutDuration: patience)
      return Rendering(components: try pixels(of: image), width: image.width, scale: 1).pixel(x: 10, y: 10)
    }
    let folder = try StyleFolder(Self.files)
    let url = folder.url.appending(path: "doc.svg")
    let document = try await SVGDocument.load(contentsOf: url)
    #expect(try await center(of: document) == Self.lime)
    // A view reads the style sheet, and the document is shown nowhere after it.
    do {
      let view = SVGUIView()
      view.document = document
      #expect(try await self.center(of: view) == Self.lime)
      view.document = SVGDocument(data: Data())
    }
    #expect(document.host == nil)
    try FileManager.default.removeItem(at: folder.url.appending(path: "styles/lime.css"))
    document.element(id: "r")?.setAttribute("width", to: "15")
    #expect(try await center(of: document) == Self.lime)
    let closed = SVGUIView()
    closed.configuration = SVGUIViewConfiguration(externalResources: .none)
    closed.document = document
    closed.document = SVGDocument(data: Data())
    #expect(try await center(of: document) == Self.black)
  }

  @Test("a document opened from a URL, or given with a base URL, takes the style sheets in other files")
  func styleSheets() async throws {
    let folder = try StyleFolder(Self.files)
    let url = folder.url.appending(path: "doc.svg")
    #expect(try await center(of: try #require(SVGUIView(contentsOf: url))) == Self.lime)
    let view = SVGUIView()
    await view.setData(Data(Self.document.utf8), baseURL: url)
    #expect(try await center(of: view) == Self.lime)
    // Data without a base URL reads no files.
    #expect(try await center(of: SVGUIView(data: Data(Self.document.utf8))) == Self.black)
  }

  @Test("the configuration decides whether the style sheets in other files are read, also after they were read")
  func configuration() async throws {
    let folder = try StyleFolder(Self.files)
    let view = try #require(SVGUIView(contentsOf: folder.url.appending(path: "doc.svg")))
    #expect(try await center(of: view) == Self.lime)
    view.configuration = SVGUIViewConfiguration(externalResources: .none)
    #expect(try await center(of: view) == Self.black)
    view.configuration = SVGUIViewConfiguration()
    #expect(try await center(of: view) == Self.lime)
  }

  @Test("the changes of the document API stay with the document that takes the style sheets")
  func documentChanges() async throws {
    let folder = try StyleFolder(Self.files)
    let view = try #require(SVGUIView(contentsOf: folder.url.appending(path: "doc.svg")))
    view.document.element(id: "r")?.setAttribute("width", to: "5")
    #expect(try await center(of: view) == [0, 0, 0, 0])
    view.frame = CGRect(x: 0, y: 0, width: 20, height: 20)
    let image = try #require(try await view.takeSnapshot(scale: 1).cgImage)
    #expect(Rendering(components: try pixels(of: image), width: image.width, scale: 1).pixel(x: 2, y: 10) == Self.lime)
  }

  @Test("a style element that the document API inserts or changes reads the style sheets in other files")
  func changedStyleElements() async throws {
    let folder = try StyleFolder(Self.files.merging(["styles/blue.css": "#r { fill: blue }"]) { $1 })
    let view = try #require(SVGUIView(contentsOf: folder.url.appending(path: "doc.svg")))
    #expect(try await center(of: view) == Self.lime)
    let style = try #require(view.document.rootElement?.children.first)
    style.textContent = "@import url(styles/blue.css);"
    #expect(try await center(of: view) == [0, 0, 255, 255])
    style.remove()
    #expect(try await center(of: view) == Self.black)
    let inserted = view.document.createElement("style")
    inserted.textContent = "@import url(styles/lime.css);"
    try view.document.rootElement?.append(inserted)
    #expect(try await center(of: view) == Self.lime)
  }

  @Test("a use element shows an element of another document with the style sheets of that document")
  func externalUse() async throws {
    let folder = try StyleFolder([
      "doc.svg": #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20"><use href="shapes/s.svg#r"/></svg>"#,
      "shapes/s.svg": #"<?xml-stylesheet href="s.css" type="text/css"?>"#
        + #"<svg xmlns="http://www.w3.org/2000/svg"><rect id="r" width="20" height="20"/></svg>"#,
      "shapes/s.css": "#r { fill: lime }",
    ])
    #expect(try await center(of: try #require(SVGUIView(contentsOf: folder.url.appending(path: "doc.svg")))) == Self.lime)
  }

  @Test("reading the style sheets takes part of the time of a rendering, which times out", .endsAfterPatience)
  func timeout() async throws {
    let folder = try StyleFolder(Self.files)
    let view = try #require(SVGUIView(contentsOf: folder.url.appending(path: "doc.svg")))
    let reading = HeldReading()
    await #expect(throws: SVGRenderingError.timedOut) {
      try await SVGUIView.$resourceFetch.withValue(reading.fetch) {
        _ = try await center(of: view, timeout: .milliseconds(200))
      }
    }
  }

  @Test("cancelling the task that waits for a snapshot stops reading the style sheets", .endsAfterPatience)
  func cancellation() async throws {
    let folder = try StyleFolder(Self.files)
    let view = try #require(SVGUIView(contentsOf: folder.url.appending(path: "doc.svg")))
    view.frame = CGRect(x: 0, y: 0, width: 20, height: 20)
    view.configuration = SVGUIViewConfiguration(timeoutDuration: .seconds(600))
    let reading = HeldReading()
    let task = SVGUIView.$resourceFetch.withValue(reading.fetch) {
      Task { _ = try await view.takeSnapshot() }
    }
    for await _ in reading.started { break }
    task.cancel()
    let result = await task.result
    #expect(throws: SVGRenderingError.cancelled) { try result.get() }
  }

  /// The pixels of the snapshot of a document at a URL, in a view of 60 by 20.
  private func snapshotPixels(of url: URL, configuration: SVGUIViewConfiguration = .init()) async throws -> [UInt8] {
    let view = try #require(SVGUIView(contentsOf: url))
    view.frame = CGRect(x: 0, y: 0, width: 60, height: 20)
    view.configuration = SVGUIViewConfiguration(
      timeoutDuration: patience, externalResources: configuration.externalResources)
    return try pixels(of: try #require(try await view.takeSnapshot(scale: 1).cgImage))
  }

  @Test("an @font-face rule reads a font file beside the document, which font-family finds")
  func webFont() async throws {
    // A font file of the system, copied beside the document.
    let system = CTFontCreateWithName("CourierNewPSMT" as CFString, 10, nil)
    let fontURL = try #require(CTFontCopyAttribute(system, kCTFontURLAttribute) as? URL)
    let text = #"<text x="2" y="15" font-size="14">Wy</text>"#
    func svg(_ content: String) -> String {
      #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 60 20">"# + content + "</svg>"
    }
    let folder = try StyleFolder([
      "web.svg": svg(
        #"<style>@font-face { font-family: Web; src: url(fonts/web.ttf) format("truetype") } text { font-family: Web }</style>"#
          + text),
      "system.svg": svg(#"<style>text { font-family: "Courier New" }</style>"# + text),
      "fallback.svg": svg(#"<style>text { font-family: Web }</style>"# + text),
    ])
    try FileManager.default.createDirectory(
      at: folder.url.appending(path: "fonts"), withIntermediateDirectories: true)
    try Data(contentsOf: fontURL).write(to: folder.url.appending(path: "fonts/web.ttf"))
    let web = try await snapshotPixels(of: folder.url.appending(path: "web.svg"))
    #expect(web == (try await snapshotPixels(of: folder.url.appending(path: "system.svg"))))
    // A document without the rule doesn't find the font of another document, and a view that reads no files doesn't
    // read it.
    #expect(web != (try await snapshotPixels(of: folder.url.appending(path: "fallback.svg"))))
    let unread = try await snapshotPixels(
      of: folder.url.appending(path: "web.svg"), configuration: SVGUIViewConfiguration(externalResources: .none))
    #expect(web != unread)
  }
}
