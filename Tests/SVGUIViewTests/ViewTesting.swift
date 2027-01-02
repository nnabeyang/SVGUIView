import CoreGraphics
import Foundation
import Testing

@testable import SVGUIView

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The minutes that a test waits for a rendering, which CI makes longer because its machines are busy.
private let patienceMinutes = ProcessInfo.processInfo.environment["TEST_PATIENCE_MINUTES"].flatMap(Int.init) ?? 1

/// How long a test waits for a rendering, which only catches a rendering that never ends.
let patience: Duration = .seconds(60 * patienceMinutes)

extension Trait where Self == TimeLimitTrait {
  /// Ends a test that never ends, after the patience, so that a rendering that never ends fails where the test waits
  /// for it.
  static var endsAfterPatience: Self { .timeLimit(.minutes(patienceMinutes + 1)) }
}

/// A clock that tests advance by hand.
@MainActor
final class ManualClock: AnimationClock {
  var onFrame: ((Duration) -> Void)?
  var isRunning = false

  /// Shows a frame after the time, if the clock is running.
  func advance(by time: Duration) {
    guard isRunning else { return }
    onFrame?(time)
  }
}

/// The green component of the pixel at the center of what the view shows, in its image or in its layers, or `nil`
/// if it shows nothing there.
@MainActor
func green(in view: SVGUIView) -> UInt8? {
  var components = [UInt8](repeating: 0, count: 4)
  guard
    let context = CGContext(
      data: &components, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
  else { return nil }
  context.translateBy(x: -view.bounds.midX, y: -view.bounds.midY)
  view.viewLayer.render(in: context)
  return components[3] == 0 ? nil : components[1]
}

/// Waits until the condition holds, checking it every 10 ms, and records an issue with the message if it doesn't
/// within the patience.
@MainActor
func waitUntil(
  _ message: @autoclosure () -> String, sourceLocation: SourceLocation = #_sourceLocation,
  _ condition: () -> Bool
) async throws {
  let deadline = ContinuousClock.now + patience
  while !condition() {
    guard ContinuousClock.now < deadline else {
      Issue.record(Comment(rawValue: message()), sourceLocation: sourceLocation)
      return
    }
    try await Task.sleep(for: .milliseconds(10))
  }
}

/// Waits until the green component at the center of the image that the view shows passes the check.
@MainActor
func waitForGreen(
  in view: SVGUIView, sourceLocation: SourceLocation = #_sourceLocation, _ check: (UInt8) -> Bool
) async throws {
  try await waitUntil(
    "The view shows green \(green(in: view).map(String.init) ?? "nil")", sourceLocation: sourceLocation
  ) { green(in: view).map(check) == true }
}

/// Waits until the run loop has displayed the layer of the view, and the view has shown the renderings that it
/// started.
///
/// The tests don't display the layer themselves after a change: UIKit would display it again at the next commit.
@MainActor
func waitForRendering(of view: SVGUIView, sourceLocation: SourceLocation = #_sourceLocation) async throws {
  try await waitUntil("The view is still rendering", sourceLocation: sourceLocation) {
    !view.viewLayer.needsDisplay() && !view.isRendering
  }
}

/// The document of the content in a user space of 20 by 20.
func document(_ content: String) -> String {
  #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20">"# + content + "</svg>"
}

/// The pixels of an image, the red, green, blue and alpha components of each, premultiplied, row by row from the
/// top.
func pixels(of image: CGImage, sourceLocation: SourceLocation = #_sourceLocation) throws -> [UInt8] {
  var components = [UInt8](repeating: 0, count: image.width * image.height * 4)
  let context = try #require(
    CGContext(
      data: &components, width: image.width, height: image.height, bitsPerComponent: 8,
      bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
    sourceLocation: sourceLocation)
  context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
  return components
}

/// The snapshot of a document of 20 by 20, whose pixels are indexed from the top left.
struct Rendering {
  let components: [UInt8]
  let width: Int
  /// The pixels in a unit of the user space.
  let scale: Int

  /// The red, green, blue and alpha components of a pixel, premultiplied.
  func pixel(_ column: Int, _ row: Int) -> [UInt8] {
    let offset = (row * width + column) * 4
    return Array(components[offset..<(offset + 4)])
  }

  /// The components of the pixel at the top left of a point of the user space.
  func pixel(x: Int, y: Int) -> [UInt8] {
    pixel(x * scale, y * scale)
  }
}

/// The snapshot of a document that a view of 20 by 20 renders, with 3 pixels in a point, whatever screen it runs on.
@MainActor
func render(svg: String, sourceLocation: SourceLocation = #_sourceLocation) async throws -> Rendering {
  let view = SVGUIView(frame: CGRect(x: 0, y: 0, width: 20, height: 20), data: Data(svg.utf8))
  view.configuration = SVGUIViewConfiguration(timeoutDuration: patience)
  let image = try await view.takeCGImageSnapshot(scale: 3)
  return Rendering(
    components: try pixels(of: image, sourceLocation: sourceLocation), width: image.width,
    scale: image.width / 20)
}

/// The snapshot of the content in a user space of 20 by 20.
@MainActor
func render(_ content: String, sourceLocation: SourceLocation = #_sourceLocation) async throws -> Rendering {
  try await render(svg: document(content), sourceLocation: sourceLocation)
}

/// The red, green, blue and alpha components of a pixel of the content rendered in a user space of 20 by 20,
/// premultiplied.
@MainActor
func pixel(_ content: String, x: Int, y: Int, sourceLocation: SourceLocation = #_sourceLocation) async throws
  -> [UInt8]
{
  try await render(content, sourceLocation: sourceLocation).pixel(x: x, y: y)
}

/// The red, green, blue and alpha components of a pixel of a document that a view of 20 by 20 renders,
/// premultiplied.
@MainActor
func pixel(svg: String, x: Int, y: Int, sourceLocation: SourceLocation = #_sourceLocation) async throws -> [UInt8] {
  try await render(svg: svg, sourceLocation: sourceLocation).pixel(x: x, y: y)
}

/// A window that shows the views of a test, and takes them out of it when the test ends.
///
/// The windows themselves are kept until the tests end, one for each file and size, since UIKit sometimes crashes in
/// the layout of the views when a window without a scene is released while other suites show views in theirs.
@MainActor
final class TestWindow {
  private static var windows = [String: PlatformWindow]()
  private let window: PlatformWindow
  private var views = [_PlatformView]()

  init(width: CGFloat, height: CGFloat, fileID: String = #fileID) {
    let key = "\(fileID) \(width)x\(height)"
    if let window = Self.windows[key] {
      self.window = window
    } else {
      let window = PlatformWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
      Self.windows[key] = window
      self.window = window
    }
  }

  isolated deinit {
    for view in views where view.window === window {
      view.removeFromSuperview()
    }
  }

  func addSubview(_ view: _PlatformView) {
    window.addSubview(view)
    views.append(view)
  }
}

#if canImport(UIKit)
/// Passes on what a view tells the keyboard, and records whether it told that the selection changed.
private final class KeyboardObserver: NSObject, UITextInputDelegate {
  let keyboard: (any UITextInputDelegate)?
  var hasHeardOfSelection = false

  init(keyboard: (any UITextInputDelegate)?) {
    self.keyboard = keyboard
  }

  func selectionWillChange(_ textInput: (any UITextInput)?) { keyboard?.selectionWillChange(textInput) }
  func selectionDidChange(_ textInput: (any UITextInput)?) {
    keyboard?.selectionDidChange(textInput)
    hasHeardOfSelection = true
  }
  func textWillChange(_ textInput: (any UITextInput)?) { keyboard?.textWillChange(textInput) }
  func textDidChange(_ textInput: (any UITextInput)?) { keyboard?.textDidChange(textInput) }
  @available(iOS 18.4, *)
  func conversationContext(_ context: UIConversationContext?, didChange textInput: (any UITextInput)?) {
    keyboard?.conversationContext(context, didChange: textInput)
  }
}

/// Begins editing a text, and waits until the view has told the keyboard where the selection is, which it does once
/// after the editing begins. What the view tells an input delegate that a test sets then comes from the test.
@MainActor
func beginTextEditingAndTellKeyboard(
  of element: SVGDocument.Element, in view: SVGUIView, selecting range: Range<Int>? = nil,
  sourceLocation: SourceLocation = #_sourceLocation
) async throws -> TextEditingSession {
  let session = try #require(
    await view.beginTextEditing(of: element, selecting: range) ? view.textEditing : nil, sourceLocation: sourceLocation)
  let keyboard = session.inputDelegate
  let observer = KeyboardObserver(keyboard: keyboard)
  session.inputDelegate = observer
  try await waitUntil("The view didn't tell the keyboard where the selection is", sourceLocation: sourceLocation) {
    observer.hasHeardOfSelection
  }
  session.inputDelegate = keyboard
  return session
}
#endif

#if canImport(UIKit)
typealias PlatformWindow = UIWindow
typealias PlatformImage = UIImage

/// The number of pixels in a point of the main screen.
@MainActor var mainScreenScale: CGFloat { UIScreen.main.scale }
#else
typealias PlatformImage = NSImage

/// The number of pixels in a point of the main screen.
@MainActor var mainScreenScale: CGFloat { NSScreen.main?.backingScaleFactor ?? 1 }

/// A window whose views have their origin at the top left, as in a window of UIKit.
@MainActor
final class PlatformWindow: NSWindow {
  /// Whether the views of the window can be seen, which AppKit doesn't tell for the windows of a process that isn't an
  /// app. The animations of the views stop while they can't.
  var isInSight = true {
    didSet {
      NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: self)
    }
  }

  override var occlusionState: NSWindow.OcclusionState { isInSight ? .visible : [] }

  /// The number of pixels in a point of the screen that the window is on, or `nil` for the one of its real screen.
  var scale: CGFloat?

  override var backingScaleFactor: CGFloat { scale ?? super.backingScaleFactor }

  /// The event that a view got while it followed the mouse, which is the current one then.
  var trackedEvent: NSEvent?

  override var currentEvent: NSEvent? { trackedEvent ?? super.currentEvent }

  private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
  }

  init(frame: CGRect) {
    super.init(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    isReleasedWhenClosed = false
    ignoresMouseEvents = true
    contentView = FlippedView(frame: frame)
    orderFrontRegardless()
  }

  func addSubview(_ view: NSView) {
    contentView?.addSubview(view)
  }
}

extension NSView {
  func layoutIfNeeded() {
    layoutSubtreeIfNeeded()
  }
}

extension NSImage {
  var cgImage: CGImage? {
    cgImage(forProposedRect: nil, context: nil, hints: nil)
  }

  func pngData() -> Data? {
    cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
  }
}
#endif

extension SVGUIView {
  /// Whether the view gets the keys.
  var takesKeys: Bool {
    #if canImport(UIKit)
    isFirstResponder
    #else
    window?.firstResponder === self
    #endif
  }

  #if !canImport(UIKit)
  /// Types characters, as with the method of UIKit.
  func insertText(_ text: String) {
    insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
  }

  /// Marks the characters that the input method composes, as with the method of UIKit.
  func setMarkedText(_ text: String, selectedRange: NSRange) {
    setMarkedText(text, selectedRange: selectedRange, replacementRange: NSRange(location: NSNotFound, length: 0))
  }
  #endif
}
