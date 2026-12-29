/// The text that the `::first-letter` pseudo-element selects.
enum FirstLetter {
  /// The characters of the first letter of text: its first letter, digit or symbol, with the punctuation before it and
  /// after it, as CSS Pseudo-Elements 4 defines it, or `nil` if the text has none, such as text of punctuation.
  ///
  /// Spaces between the punctuation before the letter are in the range, and so are spaces that don't separate words
  /// after it. An ideographic space ends the range, and so do an opening bracket and a dash after the letter.
  ///
  /// - Parameter characters: The characters of the text, with their white space processed.
  static func range(in characters: [Character]) -> Range<Int>? {
    guard let letter = characters.firstIndex(where: isLetter) else { return nil }
    var start = letter
    var index = letter
    while index > 0, isPunctuation(characters[index - 1]) || isSpace(characters[index - 1]) {
      index -= 1
      if isPunctuation(characters[index]) { start = index }
    }
    var end = letter + 1
    index = end
    while index < characters.count {
      let character = characters[index]
      if isFollowingPunctuation(character) || isMark(character) {
        end = index + 1
      } else if !isSpace(character) || isWordSeparator(character) {
        break
      }
      index += 1
    }
    return start..<end
  }

  private static func category(_ character: Character) -> Unicode.GeneralCategory? {
    character.unicodeScalars.first?.properties.generalCategory
  }

  private static func isLetter(_ character: Character) -> Bool {
    switch category(character) {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber,
      .letterNumber, .otherNumber, .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
      true
    default: false
    }
  }

  private static func isPunctuation(_ character: Character) -> Bool {
    switch category(character) {
    case .openPunctuation, .dashPunctuation: true
    default: isFollowingPunctuation(character)
    }
  }

  /// Whether a character is punctuation that goes with the letter before it.
  private static func isFollowingPunctuation(_ character: Character) -> Bool {
    switch category(character) {
    case .connectorPunctuation, .closePunctuation, .initialPunctuation, .finalPunctuation, .otherPunctuation: true
    default: false
    }
  }

  /// Whether a character is a combining mark that starts an element, which belongs to the letter in the element before
  /// it.
  private static func isMark(_ character: Character) -> Bool {
    character.unicodeScalars.first?.properties.isGraphemeExtend == true
  }

  private static func isSpace(_ character: Character) -> Bool {
    category(character) == .spaceSeparator && character != "\u{3000}"
  }

  /// Whether a space separates words, of the word-separator characters of CSS Text.
  private static func isWordSeparator(_ character: Character) -> Bool {
    character == " " || character == "\u{A0}"
  }
}
