import CoreGraphics
import CoreText
import Foundation

/// A font with the computed values of `font-family`, `font-size`, `font-weight`, `font-style` and
/// `font-stretch`.
struct SVGUIFont {
  let name: String
  let size: Size
  let weight: Weight
  let style: FontStyle
  /// The width of the face, as a percentage of the normal one.
  let width: Double
  let synthesisWeight: FontSynthesisWeight
  let synthesisStyle: FontSynthesisStyle
  /// The font families, in order of preference.
  let families: [String]
  /// The locale for choosing fonts, such as the fonts for Han characters, or `nil` for none.
  let specifiedLocale: String?

  /// - Parameter language: The language of the text, which chooses the fonts of its characters, such as the fonts
  ///   for Han characters, or `nil` for the language of the app.
  init(
    name: String, size: Size, weight: Weight, style: FontStyle = .normal, width: Double = FontStretchProperty.initial,
    synthesisWeight: FontSynthesisWeight = .auto, synthesisStyle: FontSynthesisStyle = .auto, language: String? = nil
  ) {
    self.name = name
    self.size = size
    self.weight = weight
    self.style = style
    self.width = width
    self.synthesisWeight = synthesisWeight
    self.synthesisStyle = synthesisStyle
    var name = name
    let families = name.withUTF8 {
      let bytes = BufferView(unsafeBufferPointer: $0)!
      var scanner = SVGAttributeScanner(bytes: bytes)
      return scanner.scanFontFamilies()
    }
    self.families = families
    specifiedLocale = language ?? Locale.current.identifier
  }

  func sizeValue(context: any SVGLengthContext, textScale: Double = 1.0) -> CGFloat {
    size.value(context: context, shouldUseFixedDefaultSize: useFixedDefaultSize) * textScale
  }

  /// Whether the font uses the fixed default size, as `monospace` does.
  private var useFixedDefaultSize: Bool {
    families.count == 1 && families[0] == FontCacheCoreText.familyNamesData[.monospace]
  }

  /// A new description of the font. Making a font cascade changes its description, so renderings that run at the
  /// same time must not share one.
  private func makeDescription() -> FontCascadeDescription {
    let description = FontCascadeDescription()
    description.setFamilies(familyNames: families)
    description.skipsObliqueFaces = style == .italic && synthesisStyle == .obliqueOnly
    if let specifiedLocale {
      description.setSpecifiedLocale(locale: specifiedLocale)
    }
    return description
  }

  func fontCascade(textScale: Double, context: any SVGLengthContext) -> FontCascade {
    Self.createFontCascade(
      size: size, weight: weight, style: style, width: width, fontDescription: makeDescription(), textScale: textScale,
      context: context)
  }

  static func createFontCascade(
    size: Size?, weight: Weight?, style: FontStyle = .normal, width: Double = FontStretchProperty.initial,
    fontDescription: FontCascadeDescription, textScale: Double, context: any SVGLengthContext
  ) -> FontCascade {
    let weight = weight ?? .normal
    // The fonts of the document are found before the fonts of the system, which the cache of fonts keeps for every
    // document.
    let fontSelector = context.documentFonts.map(DocumentFontSelector.init(fonts:)) ?? CSSFontSelector()
    let size = size ?? .medium
    let computedSize = size.value(context: context, shouldUseFixedDefaultSize: fontDescription.useFixedDefaultSize) * textScale

    fontDescription.computedSize = computedSize
    fontDescription.style = style
    fontDescription.fontSelectionRequest = FontSelectionRequest(
      weight: weight.value,
      width: FontSelectionValue(width),
      slope: style.slope
    )
    return FontCascade(fontDescription: fontDescription, fonts: FontCascadeFonts(fontSelector: fontSelector))
  }

  func ctFont(context: any SVGLengthContext, textScale: Double = 1.0) -> CTFont {
    fontAndSynthesis(context: context, textScale: textScale).font
  }

  /// The font, and what to synthesize for the glyphs of the fonts of its text, or `nil` if nothing is.
  func fontAndSynthesis(context: any SVGLengthContext, textScale: Double) -> (font: CTFont, synthesis: FontSynthesis?) {
    let font = fontCascade(textScale: textScale, context: context).primaryFont()
    return (
      font.ctFont,
      FontSynthesis(style: self, font: font.ctFont, face: font.documentFace, textScale: textScale)
    )
  }
}

extension SVGUIFont {
  enum Weight: RawRepresentable, Equatable, Sendable {
    typealias RawValue = String
    case normal
    case bold
    case lighter
    case bolder
    case number(Double)

    init?(rawValue: String) {
      switch rawValue {
      case "normal":
        self = .normal
      case "bold":
        self = .bold
      case "lighter":
        self = .lighter
      case "bolder":
        self = .bolder
      default:
        guard let value = Double(rawValue), (1...1000).contains(value) else {
          return nil
        }
        self = .number(value)
      }
    }

    var rawValue: String {
      switch self {
      case .normal: return "normal"
      case .lighter: return "lighter"
      case .bold: return "bold"
      case .bolder: return "bolder"
      case .number: return "number"
      }
    }

    var value: FontSelectionValue {
      switch self {
      case .normal: return .init(400)
      case .lighter: return .init(100)
      case .bold, .bolder: return .init(700)
      case .number(let value): return .init(value)
      }
    }

    /// The weight as a number, which `value` also gives.
    private var number: Double {
      switch self {
      case .normal: 400
      case .lighter: 100
      case .bold, .bolder: 700
      case .number(let value): value
      }
    }

    /// The computed weight of an element, from its weight and the computed weight of its parent.
    ///
    /// `lighter` and `bolder` follow the table of relative weights of CSS Fonts, with the weight of the parent as a
    /// number.
    init?(child: Weight?, parent: Weight?) {
      switch child {
      case .normal:
        self = .normal
      case .bold:
        self = .bold
      case .lighter:
        guard let parent else {
          self = .lighter
          return
        }
        self = .number(Self.lighter(than: parent.number))
      case .bolder:
        guard let parent else {
          self = .bolder
          return
        }
        self = .number(Self.bolder(than: parent.number))
      case .number(let value):
        self = .number(value)
      case .none:
        guard let parent = parent else { return nil }
        self = parent
      }
    }

    private static func lighter(than weight: Double) -> Double {
      switch weight {
      case ..<100: weight
      case ..<550: 100
      case ..<750: 400
      default: 700
      }
    }

    private static func bolder(than weight: Double) -> Double {
      switch weight {
      case ..<350: 400
      case ..<550: 700
      case ..<900: 900
      default: weight
      }
    }
  }

  enum Size: RawRepresentable, Equatable, Sendable {
    static var defaultFixedFontSize: CGFloat { 13 }
    static var defaultFontSize: CGFloat { 16 }
    typealias RawValue = String

    case xxSmall
    case xSmall
    case small
    case medium
    case large
    case xLarge
    case xxLarge
    case xxxLarge
    case smaller
    case larger
    case length(SVGLength)

    init?(rawValue: String) {
      switch rawValue {
      case "xx-small":
        self = .xxSmall
      case "x-small":
        self = .xSmall
      case "small":
        self = .small
      case "medium":
        self = .medium
      case "large":
        self = .large
      case "x-large":
        self = .xLarge
      case "xx-large":
        self = .xxLarge
      case "xxx-large":
        self = .xxxLarge
      case "smaller":
        self = .smaller
      case "larger":
        self = .larger
      default:
        guard let value = SVGLength(property: rawValue, isNonNegative: true) else {
          return nil
        }
        self = .length(value)
      }
    }

    var rawValue: String {
      switch self {
      case .xxSmall: "xx-small"
      case .xSmall: "x-small"
      case .small: "small"
      case .medium: "medium"
      case .large: "large"
      case .xLarge: "x-large"
      case .xxLarge: "xx-large"
      case .xxxLarge: "xxx-large"
      case .smaller: "smaller"
      case .larger: "larger"
      case .length(let value): value.description
      }
    }

    func value(context: any SVGLengthContext, shouldUseFixedDefaultSize: Bool) -> CGFloat {
      switch self {
      case .xxSmall: 9
      case .xSmall: shouldUseFixedDefaultSize ? 9 : 10
      case .small: shouldUseFixedDefaultSize ? 10 : 13
      case .medium: shouldUseFixedDefaultSize ? Self.defaultFixedFontSize : Self.defaultFontSize
      case .large: shouldUseFixedDefaultSize ? 16 : 18
      case .xLarge: shouldUseFixedDefaultSize ? 20 : 24
      case .xxLarge: shouldUseFixedDefaultSize ? 26 : 32
      case .xxxLarge: shouldUseFixedDefaultSize ? 40 : 48
      case .smaller, .larger: preconditionFailure("a computed font size isn't relative")
      case .length(let length):
        length.fontValue(context: context)
      }
    }

  }
}

/// The values of `font-style`.
enum FontStyle: Equatable, Sendable {
  case normal
  case italic
  /// An oblique face, at an angle in degrees, or the angle that faces of `italic` have if it has none, as WebKit
  /// chooses faces for `oblique`.
  case oblique(Double?)

  /// The slope that a face is chosen by, or `nil` for an upright face.
  ///
  /// SVGUIView doesn't tell italic faces from oblique ones, so text at any angle to the right has the italic face of
  /// its family, as browsers choose it, and text at an angle to the left has the upright face, which is slanted.
  var slope: FontSelectionValue? {
    switch self {
    case .normal: nil
    case .italic, .oblique(nil): .italicValue
    case .oblique(let angle?): angle > 0 ? .italicValue : nil
    }
  }
}
