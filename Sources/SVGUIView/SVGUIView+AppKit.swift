#if !canImport(UIKit)
public import AppKit

/// The class of AppKit that ``SVGUIView`` is a subclass of, which is one of UIKit on the other platforms.
public typealias _PlatformView = NSView

// What the view needs of AppKit. The rest of the view doesn't depend on the platform.
extension SVGUIView {
  /// How a view fits its document in its bounds, with the names of `UIView.ContentMode` of UIKit.
  public enum ContentMode: Sendable {
    /// Stretches the document to the bounds, without keeping its aspect ratio.
    case scaleToFill
    /// Shows the whole document in the bounds, and keeps its aspect ratio.
    case scaleAspectFit
    /// Fills the bounds with the document, and keeps its aspect ratio. A part of the document can be outside the
    /// bounds.
    case scaleAspectFill
    /// Stretches the document to the bounds, as ``scaleToFill`` does.
    case redraw
    /// Shows the document at its size in the center of the bounds.
    case center
    /// Shows the document at its size, at the center of the top of the bounds.
    case top
    /// Shows the document at its size, at the center of the bottom of the bounds.
    case bottom
    /// Shows the document at its size, at the center of the left of the bounds.
    case left
    /// Shows the document at its size, at the center of the right of the bounds.
    case right
    /// Shows the document at its size in the top left corner of the bounds.
    case topLeft
    /// Shows the document at its size in the top right corner of the bounds.
    case topRight
    /// Shows the document at its size in the bottom left corner of the bounds.
    case bottomLeft
    /// Shows the document at its size in the bottom right corner of the bounds.
    case bottomRight
  }

  /// The layer of the view, which draws itself in one.
  var viewLayer: CALayer {
    if layer == nil { wantsLayer = true }
    return layer ?? CALayer()
  }

  /// Whether Reduce Motion is on.
  static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

  /// Prepares the view when it's created.
  func setUpPlatformView() {
    wantsLayer = true
    // The view renders again for another size itself, after the layout.
    layerContentsRedrawPolicy = .onSetNeedsDisplay
    (clock as? DisplayLinkClock)?.view = self
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(accessibilityDisplayOptionsDidChange),
      name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    NotificationCenter.default.addObserver(
      self, selector: #selector(windowOcclusionDidChange), name: NSWindow.didChangeOcclusionStateNotification,
      object: nil)
  }

  @objc private func accessibilityDisplayOptionsDidChange() {
    updatePlayback()
  }

  @objc private func windowOcclusionDidChange(_ notification: Notification) {
    guard let window, notification.object as? NSWindow === window else { return }
    updatePlayback()
  }

  /// Whether the view can't be seen in its window: it's hidden or in a hidden view, or the window is covered, closed
  /// or in the Dock.
  var isOutOfSight: Bool {
    isHiddenOrHasHiddenAncestor || window.map { !$0.occlusionState.contains(.visible) } ?? true
  }

  /// The number of pixels in a point of the screen of the view, or of the main screen for a view that isn't in a
  /// window.
  var displayScale: CGFloat {
    window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
  }

  /// Whether the screen of the view shows colors outside sRGB, or the main screen, for a view that isn't on one.
  var displaysWideGamut: Bool {
    (window?.screen ?? NSScreen.main)?.canRepresent(.p3) ?? false
  }

  /// The origin of the view is its top left corner, as that of a document.
  override public var isFlipped: Bool { true }

  /// The view shows its document as the contents of its layer, instead of drawing it.
  override public var wantsUpdateLayer: Bool { true }

  override public func updateLayer() {
    displayLayer()
  }

  /// Marks the view for display.
  func setNeedsDisplay() {
    needsDisplay = true
    markLayerForDisplay()
  }

  override public func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    needsLayout = true
  }

  override public func layout() {
    super.layout()
    viewDidLayOut()
  }

  override public func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    windowDidChange()
  }

  override public func viewDidHide() {
    super.viewDidHide()
    updatePlayback()
  }

  override public func viewDidUnhide() {
    super.viewDidUnhide()
    updatePlayback()
  }

  /// Renders again for a screen of another scale, which has other pixels, or of another gamut, which shows colors
  /// outside sRGB in another way.
  override public func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    setNeedsDisplay()
    textEditing?.showSelection()
  }

  /// Passes the event on to the views around, as a view does. Some of them, such as the table of a `List`, follow the
  /// mouse until its button is up, so that the gesture of the links never gets the end of the click. The event is then
  /// the current one when they return, and the view taps where it is.
  ///
  /// While a person types into a text, a click on the text moves its caret, and one outside it ends the editing, without
  /// tapping what's there.
  override public func mouseDown(with event: NSEvent) {
    guard !isEditingText else {
      if !clickEditedText(with: event) { super.mouseDown(with: event) }
      return
    }
    super.mouseDown(with: event)
    guard linkTaps.gesture.state == .possible, let end = window?.currentEvent, end.type == .leftMouseUp,
      end.windowNumber == event.windowNumber
    else { return }
    linkTaps.tap(from: event.locationInWindow, to: end.locationInWindow)
  }

  /// A click on a link in a window that isn't active taps it, as well as activating the window.
  override public func acceptsFirstMouse(for _: NSEvent?) -> Bool {
    respondsToTaps
  }

  /// Renders the current SVG document into an image, as it is at a time of its
  /// animations.
  ///
  /// The image includes every change made to ``document`` so far, even the
  /// ones that the view hasn't rendered yet.
  ///
  /// The image is rendered with the view's current ``contentMode``, and the
  /// view's displayed contents do not change. Its width and height in pixels
  /// are those of the rectangle times the scale, which is the scale of the
  /// view's screen by default, or of the main screen for a view that isn't in a
  /// window. The size of the image in points is its size in pixels.
  ///
  /// A view doesn't have to be in a window to render: pass the rectangle to
  /// render into. Without one, the view renders into its frame, which is empty
  /// for a view that has no frame, and the method throws
  /// ``SVGRenderingError/zeroSizedRect``.
  ///
  /// The image is in sRGB, as the view shows it. On a screen of a wide gamut, a
  /// document that paints colors outside sRGB, such as
  /// `color(display-p3 1 0 0)`, or images of a wide gamut, renders into an
  /// image in Display P3 instead, which shows those colors.
  ///
  /// The time starts at zero when the document is loaded. A view that doesn't
  /// play its animations displays time zero, and a view that plays them
  /// displays ``currentTime``. A document without animations looks the same at
  /// any time, and ``SVGDocument/animationEnd`` is the time after which a
  /// document looks the same.
  ///
  /// - Parameters:
  ///   - rect: The rectangle to render into. Pass `nil` to use the view's
  ///     frame.
  ///   - time: The time of the document's animations.
  ///   - scale: The number of pixels in a point of the image. Pass `nil` to use
  ///     the scale of the view's screen, or of the main screen for a view that
  ///     isn't in a window.
  /// - Returns: The rendered image.
  /// - Throws: ``SVGRenderingError/missingRootElement`` if the document has no
  ///   root `svg` element, ``SVGRenderingError/zeroSizedRect`` if the rectangle
  ///   has no width or no height in pixels at the scale,
  ///   ``SVGRenderingError/timedOut`` if rendering takes longer than
  ///   ``SVGUIViewConfiguration/timeoutDuration``, or
  ///   ``SVGRenderingError/cancelled`` if the task that calls this method is
  ///   cancelled before rendering finishes, or
  ///   ``SVGRenderingError/allocationFailed`` if the memory for the image
  ///   couldn't be allocated.
  public func takeSnapshot(
    rect: CGRect? = nil, at time: Duration = .zero, scale: CGFloat? = nil
  ) async throws(SVGRenderingError) -> sending NSImage {
    let image = try await snapshot(rect: rect, at: time, scale: scale)
    return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
  }
}
#endif
