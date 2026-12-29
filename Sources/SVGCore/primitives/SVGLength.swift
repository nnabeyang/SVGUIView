import CoreText
import Foundation

enum SVGLengthType: String {
  case unknown
  case number
  case percentage = "%"
  case ems = "em"
  case rems = "rem"
  case exs = "ex"
  case pixels = "px"
  case centimeters = "cm"
  case millimeters = "mm"
  case inches = "in"
  case points = "pt"
  case picas = "pc"
  case chs = "ch"
  case ic
  case lhs = "lh"
  case rlhs = "rlh"
  case vw
  case vh
  case vi
  case vb
  case vmin
  case vmax
  case q = "Q"
}

enum SVGLengthMode {
  case width
  case height
  case other
}

enum SVGLength: Equatable, Sendable {
  case number(CGFloat)
  case pixel(CGFloat)
  case percent(CGFloat)
  case ems(CGFloat)
  case rems(CGFloat)
  case exs(CGFloat)
  case centimeters(CGFloat)
  case millimeters(CGFloat)
  case inches(CGFloat)
  case points(CGFloat)
  case picas(CGFloat)
  case chs(CGFloat)
  case ic(CGFloat)
  case lhs(CGFloat)
  case rlhs(CGFloat)
  case vw(CGFloat)
  case vh(CGFloat)
  case vi(CGFloat)
  case vb(CGFloat)
  case vmin(CGFloat)
  case vmax(CGFloat)
  case q(CGFloat)
  /// The sum of lengths in different units, as `calc()` of CSS adds them. Only an interpolation or an addition of
  /// lengths in units that can't be added before they're resolved makes one, such as `10px` and `50%`.
  case sum(SVGLengthSum)
  /// A math function that isn't a sum, such as `min(10px, 5%)`, which is resolved where it's used.
  case calc(SVGLengthExpression)

  static let pixelsPerInch: CGFloat = 96.0

  /// The lengths that the length adds: itself, or the terms of a sum.
  var terms: [SVGLength] {
    if case .sum(let sum) = self { sum.terms } else { [self] }
  }

  /// The sum of lengths, the length if there's one, or a length of 0 if there are none. It's `nil` if the sum has more
  /// terms than ``SVGLengthSum/capacity``.
  static func sum(of lengths: [SVGLength]) -> SVGLength? {
    let terms = lengths.flatMap(\.terms)
    switch terms.count {
    case 0: return .number(0)
    case 1: return terms[0]
    default: return SVGLengthSum(terms: terms).map { .sum($0) }
    }
  }

  /// Whether the length is a percentage or a sum with one, which needs the length that it's a percentage of.
  var hasPercent: Bool {
    switch self {
    case .percent: true
    case .sum(let sum): sum.hasPercent
    case .calc(let expression): expression.node.hasPercent
    default: false
    }
  }
  static var zeroCodePoint: UniChar {
    get { 0x30 }
    set {}
  }

  init(value: Double, unit: CSSUnitType) {
    switch unit {
    case .px:
      self = .pixel(value)
    case .percentage:
      self = .percent(value)
    case .ems:
      self = .ems(value)
    case .exs:
      self = .exs(value)
    case .mm:
      self = .millimeters(value)
    case .chs:
      self = .chs(value)
    case .ic:
      self = .ic(value)
    case .rems:
      self = .rems(value)
    case .lhs:
      self = .lhs(value)
    case .rlhs:
      self = .rlhs(value)
    default:
      self = .pixel(value)
    }
  }

  init(child: SVGLength, parent: SVGLength) {
    switch child {
    case .percent(let percent):
      switch parent {
      case .number(let value):
        self = .number(value * percent / 100.0)
      case .pixel(let value):
        self = .number(value * percent / 100.0)
      case .percent(let value):
        self = .percent(value * percent / 100.0)
      case .ems(let value):
        self = .number(value * percent / 100.0)
      case .rems(let value):
        self = .number(value * percent / 100.0)
      case .exs(let value):
        self = .number(value * percent / 100.0)
      case .centimeters(let value):
        self = .number(value * percent / 100.0)
      case .millimeters(let value):
        self = .number(value * percent / 100.0)
      case .inches(let value):
        self = .number(value * percent / 100.0)
      case .points(let value):
        self = .number(value * percent / 100.0)
      case .picas(let value):
        self = .number(value * percent / 100.0)
      case .chs(let value):
        self = .number(value * percent / 100.0)
      case .ic(let value):
        self = .number(value * percent / 100.0)
      case .lhs(let value):
        self = .number(value * percent / 100.0)
      case .rlhs(let value):
        self = .number(value * percent / 100.0)
      case .vw(let value):
        self = .number(value * percent / 100.0)
      case .vh(let value):
        self = .number(value * percent / 100.0)
      case .vi(let value):
        self = .number(value * percent / 100.0)
      case .vb(let value):
        self = .number(value * percent / 100.0)
      case .vmin(let value):
        self = .number(value * percent / 100.0)
      case .vmax(let value):
        self = .number(value * percent / 100.0)
      case .q(let value):
        self = .number(value * percent / 100.0)
      case .sum:
        // A percentage of a sum is the sum of the percentages of its terms, which are as many as the terms.
        self = .sum(of: parent.terms.map { SVGLength(child: child, parent: $0) }) ?? child
      case .calc(let expression):
        self = .calc(SVGLengthExpression(.product([.number(percent / 100), expression.node])))
      }
    default:
      self = child
    }
  }

  init?(_ description: String?) {
    guard var data = description?.trimmingCharacters(in: .whitespaces) else {
      return nil
    }
    let v: SVGLength? = data.withUTF8 {
      let bytes = BufferView(unsafeBufferPointer: $0)!
      var scanner = SVGAttributeScanner(bytes: bytes)
      guard let value = scanner.scanNumber() else { return nil }
      return SVGLength(value: value, type: scanner.scanLengthType())
    }

    if let v = v {
      self = v
      return
    }
    return nil
  }

  /// A length of the given type, or `nil` for a type that isn't known.
  init?(value: CGFloat, type: SVGLengthType) {
    switch type {
    case .unknown:
      return nil
    case .percentage:
      self = .percent(value)
    case .ems:
      self = .ems(value)
    case .rems:
      self = .rems(value)
    case .exs:
      self = .exs(value)
    case .centimeters:
      self = .centimeters(value)
    case .millimeters:
      self = .millimeters(value)
    case .inches:
      self = .inches(value)
    case .points:
      self = .points(value)
    case .picas:
      self = .picas(value)
    case .chs:
      self = .chs(value)
    case .ic:
      self = .ic(value)
    case .lhs:
      self = .lhs(value)
    case .rlhs:
      self = .rlhs(value)
    case .vw:
      self = .vw(value)
    case .vh:
      self = .vh(value)
    case .vi:
      self = .vi(value)
    case .vb:
      self = .vb(value)
    case .vmin:
      self = .vmin(value)
    case .vmax:
      self = .vmax(value)
    case .q:
      self = .q(value)
    case .pixels:
      self = .pixel(value)
    case .number:
      self = .number(value)
    }
  }

  /// A length of a dimension in CSS, whose unit is case-insensitive, or `nil` if the unit isn't one of a length.
  init?(value: CGFloat, cssUnit unit: String) {
    let unit = unit.lowercased()
    guard let type = SVGLengthType(rawValue: unit == "q" ? "Q" : unit),
      type != .number, type != .percentage
    else { return nil }
    self.init(value: value, type: type)
  }

  func calculatedLength(frame: CGRect, context: any SVGLengthContext, mode: SVGLengthMode, unitType: SVGUnitType = .userSpaceOnUse, isPosition: Bool = false) -> CGFloat {
    let value = value(context: context, mode: mode, unitType: unitType)
    let viewBoxSize = context.viewBoxSize
    switch mode {
    case .height:
      let dy: CGFloat
      switch unitType {
      case .userSpaceOnUse:
        return value
      case .objectBoundingBox:
        dy = frame.height * value
        return isPosition ? frame.minY + dy : dy
      }
    case .width:
      let dx: CGFloat
      switch unitType {
      case .userSpaceOnUse:
        return value
      case .objectBoundingBox:
        dx = frame.width * value
        return isPosition ? frame.minX + dx : dx
      }
    case .other:
      let c = sqrt(pow(viewBoxSize.width, 2) + pow(viewBoxSize.height, 2)) / sqrt(2)
      switch unitType {
      case .userSpaceOnUse:
        return min(value, 1.2 * c)
      case .objectBoundingBox:
        return c * value
      }
    }
  }

  func value(context: any SVGLengthContext, mode: SVGLengthMode, unitType: SVGUnitType = .userSpaceOnUse) -> CGFloat {
    let total: CGFloat
    if hasPercent {
      let size: CGSize
      switch unitType {
      case .userSpaceOnUse:
        size = context.viewBoxSize
      case .objectBoundingBox:
        size = CGSize(width: 1, height: 1)
      }
      switch mode {
      case .height:
        total = size.height
      case .width:
        total = size.width
      case .other:
        let h = size.height
        let w = size.width
        total = sqrt(pow(w, 2) + pow(h, 2)) / sqrt(2)
      }
    } else {
      total = 0
    }
    return value(total: total, context: context)
  }

  func fontValue(context: any SVGLengthContext) -> CGFloat {
    let total: CGFloat
    if hasPercent {
      total = context.font?.sizeValue(context: context, textScale: 1.0) ?? 16.0
    } else {
      total = 0
    }
    return value(total: total, context: context)
  }

  func value(total: CGFloat, context: any SVGLengthContext) -> CGFloat {
    switch self {
    case .percent(let percent):
      return total * percent / 100.0
    case .pixel(let pixel), .number(let pixel):
      return pixel
    // The computed size of a font isn't relative to another font, so it's resolved without the parent's font.
    case .ems(let value):
      guard let font = context.font else { return 0 }
      return Self.ems(value: value, fontSize: font.sizeValue(context: context))
    case .rems(let value):
      guard let font = context.rootFont else { return 0 }
      return Self.ems(value: value, fontSize: font.sizeValue(context: context))
    case .exs(let value):
      guard let font = context.font?.ctFont(context: context) else { return 0 }
      return Self.exs(value: value, ctFont: font)
    case .centimeters(let value):
      return value * Self.pixelsPerInch / 2.54
    case .millimeters(let value):
      return value * Self.pixelsPerInch / 25.4
    case .inches(let value):
      return value * Self.pixelsPerInch
    case .points(let value):
      return value * Self.pixelsPerInch / 72.0
    case .picas(let value):
      return value * Self.pixelsPerInch / 6.0
    case .chs(let value):
      guard let font = context.font?.ctFont(context: context) else { return 0 }
      return Self.chs(value: value, ctFont: font)
    case .ic(let value):
      guard let font = context.font?.ctFont(context: context) else { return 0 }
      return Self.ic(value: value, ctFont: font)
    case .lhs(let value):
      guard let font = context.font?.ctFont(context: context) else { return 0 }
      return Self.lhs(value: value, ctFont: font)
    case .rlhs(let value):
      guard let font = context.rootFont?.ctFont(context: context) else { return 0 }
      return Self.lhs(value: value, ctFont: font)
    case .vw(let value):
      return value * context.viewPort.width / 100.0
    case .vh(let value):
      return value * context.viewPort.height / 100.0
    case .vi(let value):
      let viewPort = context.viewPort
      let writingMode = context.writingMode ?? .horizontalTB
      let scale: CGFloat
      switch writingMode {
      case .horizontalTB:
        scale = viewPort.width / 100.0
      case .verticalLR, .verticalRL:
        scale = viewPort.height / 100.0
      }
      return value * scale
    case .vb(let value):
      let viewPort = context.viewPort
      let writingMode = context.writingMode ?? .horizontalTB
      let scale: CGFloat
      switch writingMode {
      case .horizontalTB:
        scale = viewPort.height / 100.0
      case .verticalLR, .verticalRL:
        scale = viewPort.width / 100.0
      }
      return value * scale
    case .vmin(let value):
      return value * min(context.viewPort.width, context.viewPort.height) / 100.0
    case .vmax(let value):
      return value * max(context.viewPort.width, context.viewPort.height) / 100.0
    case .q(let value):
      return value * Self.pixelsPerInch / (25.4 * 4.0)
    case .sum(let sum):
      return sum.terms.reduce(0) { $0 + $1.value(total: total, context: context) }
    case .calc(let expression):
      return expression.value(total: total, context: context)
    }
  }

  private static func ems(value: CGFloat, fontSize: CGFloat) -> CGFloat {
    value * fontSize
  }

  private static func exs(value: CGFloat, ctFont: CTFont) -> CGFloat {
    let xHeight = CTFontGetXHeight(ctFont)
    return value * xHeight
  }

  private static func chs(value: CGFloat, ctFont: CTFont) -> CGFloat {
    var glyph = CGGlyph()
    CTFontGetGlyphsForCharacters(ctFont, &Self.zeroCodePoint, &glyph, 1)
    var advance: CGSize = .zero
    CTFontGetAdvancesForGlyphs(ctFont, CTFontOrientation.default, &glyph, &advance, 1)
    let width = advance == .zero ? CTFontGetSize(ctFont) / 2.0 : advance.width
    return value * width
  }

  private static func ic(value: CGFloat, ctFont: CTFont) -> CGFloat {
    value * CTFontGetSize(ctFont)
  }

  private static func lhs(value: CGFloat, ctFont: CTFont) -> CGFloat {
    let ascent = CTFontGetAscent(ctFont)
    let lineGap = CTFontGetLeading(ctFont)
    let descent = CTFontGetDescent(ctFont)
    let lineSpacing = (ceil(ascent) + ceil(lineGap) + ceil(descent))
    return value * lineSpacing
  }
}

extension SVGLength: CustomStringConvertible {
  var description: String {
    switch self {
    case .number(let value): return "\(value)"
    case .pixel(let value): return "\(value)px"
    case .percent(let value): return "\(value)%"
    case .ems(let value): return "\(value)em"
    case .rems(let value): return "\(value)rem"
    case .exs(let value): return "\(value)ex"
    case .centimeters(let value): return "\(value)cm"
    case .millimeters(let value): return "\(value)mm"
    case .inches(let value): return "\(value)in"
    case .points(let value): return "\(value)pt"
    case .picas(let value): return "\(value)pc"
    case .chs(let value): return "\(value)ch"
    case .ic(let value): return "\(value)ic"
    case .lhs(let value): return "\(value)lh"
    case .rlhs(let value): return "\(value)rlh"
    case .vw(let value): return "\(value)vw"
    case .vh(let value): return "\(value)vh"
    case .vi(let value): return "\(value)vi"
    case .vb(let value): return "\(value)vb"
    case .vmin(let value): return "\(value)vmin"
    case .vmax(let value): return "\(value)vmax"
    case .q(let value): return "\(value)Q"
    case .sum: return "calc(\(terms.map(\.description).joined(separator: " + ")))"
    case .calc(let expression): return expression.description
    }
  }
}

/// The terms of a sum of lengths in different units, which a length keeps in itself, so that a length is trivial to
/// copy, as copying lengths is a large part of building a render tree. The numbers of the terms are in `Float`, which
/// keeps the terms in 15 bytes, and a length in 16, as a length in one unit is.
struct SVGLengthSum: Equatable, Sendable {
  /// The most terms that a sum has. An interpolation of two lengths in different units makes two terms.
  static let capacity = 3

  private var magnitudes: (Float, Float, Float)
  /// The units of the terms, and `unknown` after the last term.
  private var units: (SVGLengthType, SVGLengthType, SVGLengthType)

  /// A sum of the given terms, each in one unit, or `nil` if there are more than ``capacity``.
  init?(terms: [SVGLength]) {
    guard terms.count <= Self.capacity else { return nil }
    var magnitudes: [Float] = [0, 0, 0]
    var units: [SVGLengthType] = [.unknown, .unknown, .unknown]
    for (index, term) in terms.enumerated() {
      guard let (unit, magnitude) = term.unitAndMagnitude else { return nil }
      units[index] = unit
      magnitudes[index] = Float(magnitude)
    }
    self.magnitudes = (magnitudes[0], magnitudes[1], magnitudes[2])
    self.units = (units[0], units[1], units[2])
  }

  /// The terms, each in one unit.
  var terms: [SVGLength] {
    [(units.0, magnitudes.0), (units.1, magnitudes.1), (units.2, magnitudes.2)].compactMap { unit, magnitude in
      SVGLength(value: CGFloat(magnitude), type: unit)
    }
  }

  var hasPercent: Bool {
    units.0 == .percentage || units.1 == .percentage || units.2 == .percentage
  }

  static func == (lhs: SVGLengthSum, rhs: SVGLengthSum) -> Bool {
    lhs.terms == rhs.terms
  }
}

extension SVGLength {
  /// The unit and the number of a length in one unit, or `nil` for a sum or an expression.
  var unitAndMagnitude: (SVGLengthType, CGFloat)? {
    switch self {
    case .number(let value): (.number, value)
    case .pixel(let value): (.pixels, value)
    case .percent(let value): (.percentage, value)
    case .ems(let value): (.ems, value)
    case .rems(let value): (.rems, value)
    case .exs(let value): (.exs, value)
    case .centimeters(let value): (.centimeters, value)
    case .millimeters(let value): (.millimeters, value)
    case .inches(let value): (.inches, value)
    case .points(let value): (.points, value)
    case .picas(let value): (.picas, value)
    case .chs(let value): (.chs, value)
    case .ic(let value): (.ic, value)
    case .lhs(let value): (.lhs, value)
    case .rlhs(let value): (.rlhs, value)
    case .vw(let value): (.vw, value)
    case .vh(let value): (.vh, value)
    case .vi(let value): (.vi, value)
    case .vb(let value): (.vb, value)
    case .vmin(let value): (.vmin, value)
    case .vmax(let value): (.vmax, value)
    case .q(let value): (.q, value)
    case .sum, .calc: nil
    }
  }
}
