public import Foundation
import SVGCore

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

extension SVGUIView {
  /// A link of a document that a person tapped: an `a` element with an `href`.
  ///
  /// The document decides what a link says, so check ``url``, such as its
  /// scheme, before you open it.
  public struct Link: Sendable {
    /// The `a` element.
    public let element: SVGDocument.Element
    /// The `href` of the element as it's written, or its `xlink:href` if it
    /// has no `href`.
    public let href: String
    /// The URL of the link, or `nil` if ``href`` isn't a URL.
    ///
    /// A relative URL is relative to the ``SVGUIView/baseURL`` of the view,
    /// and is `nil` if the view has none.
    public let url: URL?
    /// The `target` of the element as it's written, such as `_blank`, or
    /// `nil` if it has none.
    public let target: String?
  }

  /// Does what a tap at a point of the view does: begins and ends the animations that wait for a click there, and then
  /// begins the animation that a link there refers to, or tells the app about the link. An animation that has a time
  /// that it begins at isn't begun again by a link: the timeline moves to that time, as SMIL Animation defines for links.
  ///
  /// The tap is on the frontmost shape at the point, at the time of the tap, and on nothing where there is none, since
  /// the root element is never the target of a pointer event, as SVG 2 defines.
  func tap(at point: CGPoint) async {
    guard holdsDocument, !isEditingText else { return }
    let tapped = document
    let time = displayedTime
    guard let hit = await frontmostHit(at: point) else { return }
    // The view can show other data, or edit a text, since the tap.
    guard document === tapped, holdsDocument, !isEditingText else { return }
    applyDocumentChanges()
    let path = baseContext.document.eventPath(of: hit)
    // A view that shows time zero is a still image, which an animation that begins there would change.
    let animates = configuration.animation != .none && !isHeldByReduceMotion
    if animates { click(path.elements, at: time) }
    guard let link = baseContext.document.link(in: path) else { return }
    if let animation = link.animation {
      guard animates else { return }
      if let begin = baseContext.hyperlinkTime(of: animation, at: time.seconds) {
        seek(to: .seconds(begin))
      } else {
        beginSMILAnimation(animation, at: time)
      }
    } else if let onLinkTap {
      onLinkTap(
        Link(
          element: SVGDocument.Element(document: document, id: link.element), href: link.href,
          url: Self.url(of: link.href, relativeTo: baseURL), target: link.target))
    }
  }

  /// Whether a tap can do something in the document as it is, wherever it is.
  var respondsToTaps: Bool {
    guard holdsDocument, !isEditingText else { return false }
    applyDocumentChanges()
    return baseContext.respondsToClicks || baseContext.document.hasLinks(includingAll: onLinkTap != nil)
  }

  private static func url(of href: String, relativeTo base: URL?) -> URL? {
    let href = href.trimmingCharacters(in: .whitespacesAndNewlines)
    // An empty reference is the document itself.
    if href.isEmpty { return base?.absoluteURL }
    guard let url = URL(string: href, relativeTo: base)?.absoluteURL, url.scheme != nil else { return nil }
    return url
  }
}

#if canImport(UIKit)
/// The recognition of taps on the links of a view, and on the shapes whose clicks begin and end animations.
///
/// Whether a point is on one of them is found off the main actor, after the gesture ends, so the gesture can't keep a tap
/// on it from the other gestures. It leaves every touch to them and to the views, and gets none in a document where a
/// tap does nothing.
@MainActor
final class LinkTapRecognition: NSObject, UIGestureRecognizerDelegate {
  private weak var view: SVGUIView?
  let gesture = UITapGestureRecognizer()

  func attach(to view: SVGUIView) {
    self.view = view
    gesture.addTarget(self, action: #selector(tap(_:)))
    gesture.delegate = self
    gesture.cancelsTouchesInView = false
    gesture.delaysTouchesEnded = false
    view.addGestureRecognizer(gesture)
  }

  @objc private func tap(_ gesture: UITapGestureRecognizer) {
    guard let view else { return }
    let point = gesture.location(in: view)
    Task { [weak view] in await view?.tap(at: point) }
  }

  func gestureRecognizer(_: UIGestureRecognizer, shouldReceive _: UITouch) -> Bool {
    view?.respondsToTaps ?? false
  }

  func gestureRecognizer(
    _: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer
  ) -> Bool {
    true
  }
}
#else
/// The recognition of clicks on the links of a view, and on the shapes whose clicks begin and end animations.
///
/// It leaves every click to the other gestures and to the views too, and gets none in a document where a click does
/// nothing, since whether a point is on a link is found off the main actor, after the gesture ends.
@MainActor
final class LinkTapRecognition: NSObject, NSGestureRecognizerDelegate {
  private weak var view: SVGUIView?
  let gesture = NSClickGestureRecognizer()

  func attach(to view: SVGUIView) {
    self.view = view
    gesture.target = self
    gesture.action = #selector(tap(_:))
    gesture.delegate = self
    gesture.delaysPrimaryMouseButtonEvents = false
    view.addGestureRecognizer(gesture)
  }

  @objc private func tap(_ gesture: NSClickGestureRecognizer) {
    guard let view else { return }
    let point = gesture.location(in: view)
    Task { [weak view] in await view?.tap(at: point) }
  }

  /// Taps where a click ended, between two points of the window, unless the mouse moved farther than in a click.
  func tap(from start: CGPoint, to end: CGPoint) {
    guard let view, view.respondsToTaps, hypot(end.x - start.x, end.y - start.y) <= 4 else { return }
    let point = view.convert(end, from: nil)
    Task { [weak view] in await view?.tap(at: point) }
  }

  func gestureRecognizer(_: NSGestureRecognizer, shouldAttemptToRecognizeWith _: NSEvent) -> Bool {
    view?.respondsToTaps ?? false
  }

  func gestureRecognizer(
    _: NSGestureRecognizer, shouldRecognizeSimultaneouslyWith _: NSGestureRecognizer
  ) -> Bool {
    true
  }
}
#endif
