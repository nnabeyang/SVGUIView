#if canImport(UIKit)
public import UIKit

/// The class of UIKit that ``SVGUIView`` is a subclass of, which is one of AppKit on a Mac.
public typealias _PlatformView = UIView

// What the view needs of UIKit, besides the editing of text. The rest of the view doesn't depend on the platform.
extension SVGUIView {
  /// The layer of the view.
  var viewLayer: CALayer { layer }

  /// Whether Reduce Motion is on.
  static var reducesMotion: Bool { UIAccessibility.isReduceMotionEnabled }

  /// Prepares the view when it's created.
  func setUpPlatformView() {
    backgroundColor = .clear
    observeNotifications()
    // A screen of another gamut shows colors outside sRGB in another way, and one of another scale has other pixels.
    registerForTraitChanges([UITraitDisplayGamut.self, UITraitDisplayScale.self]) { (view: SVGUIView, _) in
      view.setNeedsDisplay()
    }
    // The tint that colors the line under the marked characters is another color in another appearance.
    registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
      (view: SVGUIView, _) in
      view.textEditing.map(view.updateMarkColor(of:))
    }
  }

  /// Observes the app moving to the background and back, and changes of Reduce Motion. The notification center
  /// stops sending notifications to the view when it's released.
  private func observeNotifications() {
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(didEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
    center.addObserver(
      self, selector: #selector(willEnterForeground), name: UIApplication.willEnterForegroundNotification, object: nil)
    center.addObserver(
      self, selector: #selector(reduceMotionStatusDidChange),
      name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
  }

  @objc private func didEnterBackground() {
    isInBackground = true
  }

  @objc private func willEnterForeground() {
    isInBackground = false
  }

  @objc private func reduceMotionStatusDidChange() {
    updatePlayback()
  }

  /// Whether the view can't be seen in its window.
  var isOutOfSight: Bool { isHidden }

  /// The number of pixels in a point of the screen of the view, or of the traits of the app for a view that isn't on
  /// a screen, or of the main screen if neither has one.
  var displayScale: CGFloat {
    if traitCollection.displayScale > 0 { return traitCollection.displayScale }
    if UITraitCollection.current.displayScale > 0 { return UITraitCollection.current.displayScale }
    return UIScreen.main.scale
  }

  /// Whether the screen of the view shows colors outside sRGB, or the main screen, for a view that isn't on one.
  var displaysWideGamut: Bool {
    let gamut = traitCollection.displayGamut
    return (gamut == .unspecified ? UIScreen.main.traitCollection.displayGamut : gamut) == .P3
  }

  override public var contentMode: UIView.ContentMode {
    didSet { contentModeDidChange(from: oldValue) }
  }

  override public func layoutSubviews() {
    super.layoutSubviews()
    viewDidLayOut()
  }

  override public func didMoveToWindow() {
    super.didMoveToWindow()
    windowDidChange()
  }

  override public var isHidden: Bool {
    didSet { updatePlayback() }
  }

  override public func setNeedsDisplay() {
    super.setNeedsDisplay()
    markLayerForDisplay()
  }

  override public func setNeedsDisplay(_ rect: CGRect) {
    super.setNeedsDisplay(rect)
    markLayerForDisplay()
  }

  override public func display(_: CALayer) {
    displayLayer()
  }

  /// Renders the current SVG document into an image, as it is at a time of its
  /// animations.
  ///
  /// The image includes every change made to ``document`` so far, even the
  /// ones that the view hasn't rendered yet.
  ///
  /// The image is rendered with the view's current `contentMode`, and the
  /// view's displayed contents do not change. Its width and height in pixels
  /// are those of the rectangle times the scale, which is the scale of the
  /// view's screen by default, or of the main screen for a view that isn't on
  /// one. The image itself has a scale of 1, so its size in
  /// points is its size in pixels.
  ///
  /// A view doesn't have to be on the screen to render: pass the rectangle to
  /// render into. Without one, the view renders into its frame, which is empty
  /// for a view that has no frame, and the method throws
  /// ``SVGRenderingError/zeroSizedRect``.
  ///
  /// The image is in sRGB, as the view shows it. On a screen of a wide gamut,
  /// such as the screen of the view, or the main screen for a view that isn't
  /// on one, a document that paints colors outside sRGB, such as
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
  ///     isn't on one.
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
  ) async throws(SVGRenderingError) -> UIImage {
    UIImage(cgImage: try await snapshot(rect: rect, at: time, scale: scale))
  }
}
#endif
