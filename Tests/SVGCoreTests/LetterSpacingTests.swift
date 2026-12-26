import CoreGraphics
import CoreText
import Foundation
import Testing

@testable import SVGCore

@Suite("Ligatures and letter-spacing")
struct LetterSpacingTests {
  private func geometry(_ content: String) async throws -> [CharacterGeometry?] {
    let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="400" height="400">\#(content)</svg>"#
    let base = await SVGParser.parse(data: Data(svg.utf8)).resolvingExternalStyleSheets(loader: .none)
    let text = try #require(base["t"] as? SVGTextElement)
    let bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
    let context = ResolveContext(base: base, viewPort: bounds, scale: 1, viewBox: bounds)
    return try #require(text.characterGeometry(of: nil, in: context)).characters
  }

  private func geometry(_ text: String, _ style: String, attributes: String = "") async throws -> [CharacterGeometry?] {
    try await geometry(#"<text id="t" font-size="100" \#(attributes) style="\#(style)">\#(text)</text>"#)
  }

  /// The advance of a whole text, in a font of 100 pixels.
  private func width(_ text: String, _ style: String, attributes: String = "") async throws -> CGFloat {
    let characters = try await geometry(text, style, attributes: attributes).compactMap(\.self)
    return try #require(characters.last).end.x - #require(characters.first).start.x
  }

  @Test("letters that are spaced aren't joined by ligatures", arguments: [("", 239.01), ("letter-spacing: 10px", 297.26), ("word-spacing: 10px", 239.01)])
  func ligatures(style: String, expected: Double) async throws {
    let width = try await width("office", "font-family: Helvetica; \(style)")
    #expect(abs(width - expected) < 0.1, "\(width)")
  }

  @Test("the letters of cursive scripts stay joined with letter-spacing")
  func cursive() async throws {
    let plain = try await width("لا", "font-family: Geeza Pro")
    #expect(abs(try await width("لا", "font-family: Geeza Pro; letter-spacing: 10px") - plain) < 0.01)
  }

  @Test("letter-spacing keeps the characters that aren't ligatures of letters whole", arguments: ["👨‍👩‍👧", "🇯🇵", "क्ष", "が"])
  func clusters(text: String) async throws {
    let plain = try await geometry(text, "font-family: Helvetica").compactMap(\.self)
    let spaced = try await geometry(text, "font-family: Helvetica; letter-spacing: 10px").compactMap(\.self)
    #expect(plain.count == spaced.count)
    let widths = [plain, spaced].map { $0.last!.end.x - $0[0].start.x }
    #expect(abs(widths[1] - widths[0] - 10 * CGFloat(text.count)) < 0.1, "\(widths)")
  }
}
