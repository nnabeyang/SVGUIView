#if !canImport(UIKit)
import AppKit

// What the editing needs of AppKit. The view doesn't take keys or show a caret yet.
extension TextEditingSession {
  func turnCaret() {}
  func textWillChange() {}
  func textDidChange() {}
  func selectionWillChange() {}
  func selectionDidChange() {}
  func showSelection() {}
}

extension SVGUIView {
  func beginInput(of session: TextEditingSession) {
    viewLayer.addSublayer(session.markLayer)
  }

  func endInput(of _: TextEditingSession) {}
  func stopTakingKeys() {}
  func reactivateDisplay(of _: TextEditingSession) {}

  /// How far from the caret a click is still on it.
  static var caretReach: CGFloat { 4 }

  /// The selection has no handles on a Mac.
  func isOnSelectionHandle(_: CGPoint) -> Bool { false }

  // MARK: - Attributes of runs

  /// Sets an attribute of the characters of a range of the text that is edited, or removes it if the value is `nil`,
  /// such as `font-weight` to `bold` or `fill` to `red`. The characters are written as a `tspan` element of a run
  /// with the attribute.
  ///
  /// Without characters in the range, the attribute is set for the characters that are typed next at the caret,
  /// until the selection moves. The attributes that place characters, such as `x` and `dy`, aren't set.
  ///
  /// ```swift
  /// svgView.setTextAttribute("font-weight", to: "bold")
  /// ```
  ///
  /// - Parameters:
  ///   - name: The name of the attribute, which is a presentation attribute of `tspan` elements, such as `fill`.
  ///   - value: The value of the attribute, or `nil` to remove it.
  ///   - range: The characters, or `nil` for the selection.
  public func setTextAttribute(_ name: String, to value: String?, in range: Range<Int>? = nil) {
    setTextAttribute(name, to: value, ofCharactersIn: range)
  }

  /// The attributes that every character of a range of the text that is edited has with the same value, or the
  /// attributes of the characters that are typed next at the caret without characters in the range, which an app
  /// shows in its controls, such as whether bold is on.
  ///
  /// - Parameter range: The characters, or `nil` for the selection.
  public func textAttributes(in range: Range<Int>? = nil) -> [String: String] {
    textAttributes(ofCharactersIn: range)
  }
}
#endif
