import CoreText
import SVGCore

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

extension SVGUIView {
  /// Lets text styles, such as `UICTFontTextStyleBody`, use the user's preferred sizes, which only UIKit and AppKit
  /// provide.
  static let installTextStyleFonts: Void = {
    SystemFontDatabaseCoreText.textStyleDescriptor = { textStyle in
      #if canImport(UIKit)
      UIFontDescriptor.preferredFontDescriptor(withTextStyle: UIFont.TextStyle(rawValue: textStyle)) as CTFontDescriptor
      #else
      NSFontDescriptor.preferredFontDescriptor(forTextStyle: NSFont.TextStyle(rawValue: textStyle)) as CTFontDescriptor
      #endif
    }
  }()
}
