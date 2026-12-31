import CoreText
import Foundation

/// The values of `font-kerning`.
enum FontKerning: String, CaseIterable, Sendable {
  /// The kerning of the font, without the proportional forms of East Asian characters.
  case auto
  /// The kerning of the font, with the proportional forms of East Asian characters, as CSS Fonts 4 says.
  case normal
  case none
}

/// The values of `font-synthesis-small-caps`.
enum FontSynthesisSmallCaps: String, CaseIterable, Sendable {
  case auto
  case none
}

/// The values of `font-variant-caps`.
enum FontVariantCaps: String, CaseIterable, Sendable {
  case normal
  case smallCaps = "small-caps"
  case allSmallCaps = "all-small-caps"
  case petiteCaps = "petite-caps"
  case allPetiteCaps = "all-petite-caps"
  case unicase
  case titlingCaps = "titling-caps"
}

/// The values of `font-variant-position`. Glyphs aren't synthesized for a font that doesn't have them.
enum FontVariantPosition: String, CaseIterable, Sendable {
  case normal
  case sub
  case `super`

  /// The feature that has the glyphs, or `nil` for `normal`.
  var feature: String? {
    switch self {
    case .normal: nil
    case .sub: "subs"
    case .super: "sups"
    }
  }
}

/// The keywords of `font-variant-ligatures`, `font-variant-numeric` and `font-variant-east-asian`, each of which turns
/// OpenType features on or off, in the order of the grammars.
enum FontVariantKeyword: String, CaseIterable, Sendable {
  case noLigatures = "none"
  case commonLigatures = "common-ligatures"
  case noCommonLigatures = "no-common-ligatures"
  case discretionaryLigatures = "discretionary-ligatures"
  case noDiscretionaryLigatures = "no-discretionary-ligatures"
  case historicalLigatures = "historical-ligatures"
  case noHistoricalLigatures = "no-historical-ligatures"
  case contextual
  case noContextual = "no-contextual"
  case liningNums = "lining-nums"
  case oldstyleNums = "oldstyle-nums"
  case proportionalNums = "proportional-nums"
  case tabularNums = "tabular-nums"
  case diagonalFractions = "diagonal-fractions"
  case stackedFractions = "stacked-fractions"
  case ordinal
  case slashedZero = "slashed-zero"
  case jis78
  case jis83
  case jis90
  case jis04
  case simplified
  case traditional
  case fullWidth = "full-width"
  case proportionalWidth = "proportional-width"
  case ruby

  /// The property that takes a keyword.
  enum Property: Sendable {
    case ligatures, numeric, eastAsian
  }

  /// The keywords that exclude each other, of which a value has one at most.
  enum Group: Sendable {
    case common, discretionary, historical, contextual, figure, spacing, fraction, ordinal, slashedZero, form, width, ruby
  }

  var property: Property {
    switch group {
    case .common, .discretionary, .historical, .contextual: .ligatures
    case .figure, .spacing, .fraction, .ordinal, .slashedZero: .numeric
    case .form, .width, .ruby: .eastAsian
    }
  }

  var group: Group {
    switch self {
    case .noLigatures, .commonLigatures, .noCommonLigatures: .common
    case .discretionaryLigatures, .noDiscretionaryLigatures: .discretionary
    case .historicalLigatures, .noHistoricalLigatures: .historical
    case .contextual, .noContextual: .contextual
    case .liningNums, .oldstyleNums: .figure
    case .proportionalNums, .tabularNums: .spacing
    case .diagonalFractions, .stackedFractions: .fraction
    case .ordinal: .ordinal
    case .slashedZero: .slashedZero
    case .jis78, .jis83, .jis90, .jis04, .simplified, .traditional: .form
    case .fullWidth, .proportionalWidth: .width
    case .ruby: .ruby
    }
  }

  /// The features that the keyword sets, and whether it turns them on.
  var features: (tags: [String], isOn: Bool) {
    switch self {
    case .noLigatures: (["liga", "clig", "dlig", "hlig", "calt"], false)
    case .commonLigatures: (["liga", "clig"], true)
    case .noCommonLigatures: (["liga", "clig"], false)
    case .discretionaryLigatures: (["dlig"], true)
    case .noDiscretionaryLigatures: (["dlig"], false)
    case .historicalLigatures: (["hlig"], true)
    case .noHistoricalLigatures: (["hlig"], false)
    case .contextual: (["calt"], true)
    case .noContextual: (["calt"], false)
    case .liningNums: (["lnum"], true)
    case .oldstyleNums: (["onum"], true)
    case .proportionalNums: (["pnum"], true)
    case .tabularNums: (["tnum"], true)
    case .diagonalFractions: (["frac"], true)
    case .stackedFractions: (["afrc"], true)
    case .ordinal: (["ordn"], true)
    case .slashedZero: (["zero"], true)
    case .jis78: (["jp78"], true)
    case .jis83: (["jp83"], true)
    case .jis90: (["jp90"], true)
    case .jis04: (["jp04"], true)
    case .simplified: (["smpl"], true)
    case .traditional: (["trad"], true)
    case .fullWidth: (["fwid"], true)
    case .proportionalWidth: (["pwid"], true)
    case .ruby: (["ruby"], true)
    }
  }

  /// The keywords of a value in the order of the grammar, or `nil` if one of them is of another property, if two of
  /// them exclude each other, or if there are none.
  static func value(of names: [String], property: Property) -> [FontVariantKeyword]? {
    if names == ["normal"] { return [] }
    let keywords = names.compactMap { FontVariantKeyword(rawValue: $0.lowercased()) }
    guard !keywords.isEmpty, keywords.count == names.count, keywords.allSatisfy({ $0.property == property }),
      Set(keywords.map(\.group)).count == keywords.count, keywords.count == 1 || !keywords.contains(.noLigatures)
    else { return nil }
    return sorted(keywords)
  }

  static func sorted(_ keywords: [FontVariantKeyword]) -> [FontVariantKeyword] {
    allCases.filter(keywords.contains)
  }
}

/// A feature of a font that `font-feature-settings` sets.
struct FontFeatureSetting: Sendable, Equatable {
  /// The OpenType tag, which has four characters.
  let tag: String
  /// 0 to turn the feature off, 1 to turn it on, or the number of one of its glyphs.
  let value: Int
}

/// The computed values of the properties that choose glyphs of a font by its features, which few elements have.
struct FontVariants: Sendable, Equatable {
  var kerning = FontKerning.auto
  var ligatures: [FontVariantKeyword] = []
  var caps = FontVariantCaps.normal
  var numeric: [FontVariantKeyword] = []
  var eastAsian: [FontVariantKeyword] = []
  var position = FontVariantPosition.normal
  /// The settings of `font-feature-settings`, each tag once, in the order of the tags.
  var settings: [FontFeatureSetting] = []
  var synthesisSmallCaps = FontSynthesisSmallCaps.auto

  static let initial = FontVariants()

  /// The features that move the outlines of glyphs from where the glyphs start, instead of choosing other glyphs.
  static let placingTags = ["palt", "halt", "vpal", "vhal"]

  private func setting(_ tag: String) -> Int? {
    settings.first { $0.tag == tag }?.value
  }

  /// Whether the font is kerned. `font-feature-settings` overrides `font-kerning`.
  var isKerned: Bool {
    setting("kern").map { $0 > 0 } ?? (kerning != .none)
  }

  /// Whether `font-feature-settings` turns a feature of ligatures on, which `letter-spacing` leaves on.
  var setsLigatures: Bool {
    Self.ligatureTags.contains { setting($0) ?? 0 > 0 }
  }

  private static let ligatureTags = ["liga", "clig", "dlig", "hlig"]

  /// The features to set in the fonts of the text, without the ones of `font-variant-caps`, in the precedence of CSS
  /// Fonts 4: `font-kerning` and `font-variant`, then `letter-spacing`, which turns the optional ligatures off, and
  /// then `font-feature-settings`. Kerning isn't one of them, since Core Text turns it off by an attribute.
  ///
  /// - Parameters:
  ///   - isSpaced: Whether `letter-spacing` spaces the characters.
  ///   - isVertical: Whether the text is vertical, which has proportional forms of its own.
  func features(isSpaced: Bool, isVertical: Bool) -> [String: Int] {
    var features = [String: Int]()
    if kerning == .normal, isKerned { features[isVertical ? "vpal" : "palt"] = 1 }
    for keyword in ligatures + numeric + eastAsian {
      let (tags, isOn) = keyword.features
      for tag in tags { features[tag] = isOn ? 1 : 0 }
    }
    if let feature = position.feature { features[feature] = 1 }
    if isSpaced, !features.isEmpty || setsLigatures {
      for tag in Self.ligatureTags where setsLigatures || features[tag] != nil { features[tag] = 0 }
    }
    for setting in settings where setting.tag != "kern" { features[setting.tag] = setting.value }
    return features
  }

  /// The features of `font-variant-caps` that a font needs for its capitals, from the ones that are tried first, and the
  /// letters that they change, or an empty array if `font-feature-settings` turns them off.
  private var capitals: [(tags: [String], letters: Letters)] {
    let choices: [(tags: [String], letters: Letters)] =
      switch caps {
      case .normal, .titlingCaps, .unicase: []
      case .smallCaps: [(["smcp"], .lowercase)]
      case .allSmallCaps: [(["smcp", "c2sc"], .all)]
      case .petiteCaps: [(["pcap"], .lowercase), (["smcp"], .lowercase)]
      case .allPetiteCaps: [(["pcap", "c2pc"], .all), (["smcp", "c2sc"], .all)]
      }
    return choices.filter { !$0.tags.contains { setting($0) == 0 } }
  }

  /// The letters that become small capitals.
  private enum Letters {
    case lowercase, all

    func contains(_ character: Character, uppercase: String) -> Bool {
      switch self {
      case .lowercase: FontVariants.isLowercase(character, uppercase: uppercase)
      case .all: FontVariants.isLowercase(character, uppercase: uppercase) || FontVariants.isUppercase(character)
      }
    }
  }

  private static func isLowercase(_ character: Character, uppercase: String) -> Bool {
    uppercase != String(character)
  }

  private static func isUppercase(_ character: Character) -> Bool {
    character.lowercased() != String(character)
  }

  /// How the characters of a font are drawn: the text of each and its font.
  ///
  /// The capitals are the ones of the font if it has them for all of the letters, and otherwise the capital letters in
  /// a smaller size, unless `font-synthesis-small-caps` is `none`. Characters without case, such as digits, keep their
  /// size, as CSS Fonts 4 says.
  ///
  /// - Parameters:
  ///   - characters: Characters of one element that Core Text draws in the font.
  ///   - font: The font, without the features.
  ///   - features: The features to set, as ``features(isSpaced:isVertical:)`` gives them.
  ///   - language: The language of the element, whose rules the capital letters follow, or `nil` if it's unknown.
  func shapes(
    of characters: [Character], in font: CTFont, features: [String: Int], language: String?
  ) -> [CharacterShape] {
    let plain = Self.font(font, features: features)
    func shapes(_ tags: [String], in letters: (Character) -> String = { String($0) }) -> [CharacterShape] {
      let font = Self.font(font, features: features.merging(tags.map { ($0, 1) }) { set, _ in set })
      return characters.map { CharacterShape(text: letters($0), font: font) }
    }
    if caps == .normal { return shapes([]) }
    if caps == .titlingCaps { return shapes(["titl"]) }
    let locale = language.map(Locale.init(identifier:))
    let uppercase = characters.map { locale.map(String($0).uppercased(with:)) ?? $0.uppercased() }
    let small = Self.font(plain, scale: Self.smallCapitalScale)
    if caps == .unicase {
      let hasCase = zip(characters, uppercase).map { Self.isLowercase($0, uppercase: $1) || Self.isUppercase($0) }
      let letters = zip(characters, hasCase).filter(\.1).map { String($0.0) }
      if setting("unic") == 0 { return shapes([]) }
      if Self.changes(font, letters, tags: ["unic"], any: true) { return shapes(["unic"]) }
      // Only the capital letters become small capitals.
      let capitals = characters.filter(Self.isUppercase)
      let hasSmallCapitals = Self.changes(font, capitals.map { $0.lowercased() }, tags: ["smcp"])
      let smallCapitals = Self.font(font, features: features.merging(["smcp": 1]) { set, _ in set })
      return characters.map { character in
        guard Self.isUppercase(character) else { return CharacterShape(text: String(character), font: plain) }
        if hasSmallCapitals { return CharacterShape(text: character.lowercased(), font: smallCapitals) }
        guard synthesisSmallCaps == .auto else { return CharacterShape(text: String(character), font: plain) }
        return CharacterShape(text: String(character), font: small, isSmallCapital: true)
      }
    }
    guard let last = capitals.last else { return shapes([]) }
    for (tags, letters) in capitals {
      let changed = zip(characters, uppercase).filter { letters.contains($0, uppercase: $1) }.map { String($0.0) }
      // The features change characters without case too in some fonts, such as the digits of Avenir Next, also in a run
      // that has no letters.
      if changed.isEmpty {
        if Self.changes(font, characters.map { String($0) }, tags: tags, any: true) { return shapes(tags) }
      } else if Self.changes(font, changed, tags: tags) {
        return shapes(tags)
      }
    }
    guard synthesisSmallCaps == .auto else { return shapes([]) }
    return zip(characters, uppercase).map { character, uppercase in
      last.letters.contains(character, uppercase: uppercase)
        ? CharacterShape(text: uppercase, font: small, isSmallCapital: true)
        : CharacterShape(text: String(character), font: plain)
    }
  }

  /// The size of a synthesized small capital in the size of its font, as Chrome and Safari have it.
  static let smallCapitalScale: CGFloat = 0.7

  private static func font(_ font: CTFont, scale: CGFloat) -> CTFont {
    FontServer.ask { CTFontCreateCopyWithAttributes(font, CTFontGetSize(font) * scale, nil, nil) }
  }

  private static func font(_ font: CTFont, features: [String: Int]) -> CTFont {
    guard !features.isEmpty else { return font }
    let settings = features.sorted { $0.key < $1.key }.map { tag, value in
      [kCTFontOpenTypeFeatureTag: tag, kCTFontOpenTypeFeatureValue: value] as [CFString: Any]
    }
    let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontFeatureSettingsAttribute: settings] as CFDictionary)
    return FontServer.ask { CTFontCreateCopyWithAttributes(font, CTFontGetSize(font), nil, descriptor) }
  }

  /// Whether features change the glyphs of all of the letters in a font, or of any of them. Core Text lists the features
  /// of only some of the formats of fonts, so the glyphs are compared.
  private static func changes(_ font: CTFont, _ letters: [String], tags: [String], any: Bool = false) -> Bool {
    let letters = Set(letters)
    guard !letters.isEmpty else { return false }
    let featured = Self.font(font, features: Dictionary(uniqueKeysWithValues: tags.map { ($0, 1) }))
    func changes(_ letter: String) -> Bool { glyphs(of: letter, in: featured) != glyphs(of: letter, in: font) }
    return any ? letters.contains(where: changes) : letters.allSatisfy(changes)
  }

  private static func glyphs(of text: String, in font: CTFont) -> [CGGlyph] {
    let text = CFAttributedStringCreate(nil, text as CFString, [kCTFontAttributeName: font] as CFDictionary)!
    return TextLayout.glyphRuns(of: FontServer.ask { CTLineCreateWithAttributedString(text) }).flatMap(\.glyphs)
  }
}

/// The text and the font that draw a character.
struct CharacterShape {
  let text: String
  let font: CTFont
  /// Whether the character is a small capital that's synthesized by a smaller size of its font.
  var isSmallCapital = false
}
