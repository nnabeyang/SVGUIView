import CoreGraphics
import CoreText
import Foundation
import _SPI

struct FontFamilySpecificationCoreText {
  let fontDescriptor: CTFontDescriptor
  func fontRanges(fontDescription: FontDescription) -> FontRanges {
    let size = fontDescription.computedSize

    let unrealizedFont = UnrealizedCoreTextFont(font: FontServer.ask { CTFontCreateWithFontDescriptor(fontDescriptor, size, nil) })
    unrealizedFont.size = size
    let font = FontCacheCoreText.preparePlatformFont(
      originalFont: unrealizedFont,
      fontDescription: fontDescription, fontCreationContext: FontCreationContext(), fontTypeForPreparation: .systemFont)!
    let platformData = FontPlatformData(
      font: font, size: size, orientation: fontDescription.orientation, widthVariant: fontDescription.widthVariant)
    let key = FontFamilySpecificationKey(fontDescriptor: fontDescriptor, fontDescription: fontDescription)
    FontFamilySpecificationCoreTextCache.shared.font(platformData, for: key)
    return FontRanges(font: FontCache.shared.fontForPlatformData(platformData: platformData))
  }
}

enum ShouldComputePhysicalTraits {
  case no
  case yes
}
