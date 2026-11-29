import CoreFoundation
import Foundation

/// Where a paragraph of text wraps in a width, as the boxes of text of editing apps wrap it.
enum TextWrapping {
  /// The offsets of the characters that start the lines after the first one, for characters of the given advances.
  ///
  /// A line ends at the last place where Unicode allows a line break (UAX #14) before it gets wider than the width.
  /// The spaces at the end of a line hang outside the width, as CSS has them. A word that is wider than the width
  /// breaks between its characters, so that no line is wider than the width, unless one character is.
  static func breaks(of characters: [Character], advances: [CGFloat], width: CGFloat) -> [Int] {
    let opportunities = breakOpportunities(of: characters)
    var breaks = [Int]()
    var start = 0
    while start < characters.count {
      var lineWidth: CGFloat = 0
      var contentWidth: CGFloat = 0
      var lastOpportunity: Int?
      var overflow: Int?
      for index in start..<characters.count {
        if index > start, opportunities.contains(index) { lastOpportunity = index }
        lineWidth += advances[index]
        if !characters[index].isWhitespace { contentWidth = lineWidth }
        if contentWidth > width, index > start {
          overflow = index
          break
        }
      }
      guard let overflow else { break }
      let next = lastOpportunity ?? overflow
      breaks.append(next)
      start = next
    }
    return breaks
  }

  /// The offsets of the characters before which Unicode allows a line break.
  static func breakOpportunities(of characters: [Character]) -> Set<Int> {
    let string = String(characters)
    let utf16 = Array(string.utf16)
    guard !utf16.isEmpty else { return [] }
    // The offset of the character that starts at each offset in UTF-16.
    var characterAt = [Int: Int]()
    var offset = 0
    for (index, character) in characters.enumerated() {
      characterAt[offset] = index
      offset += character.utf16.count
    }
    let tokenizer = CFStringTokenizerCreate(
      nil, string as CFString, CFRange(location: 0, length: utf16.count),
      kCFStringTokenizerUnitLineBreak, nil)
    var opportunities = Set<Int>()
    while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
      let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
      if range.location > 0, let index = characterAt[range.location] { opportunities.insert(index) }
    }
    return opportunities
  }
}
