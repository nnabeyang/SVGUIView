import Foundation
import SVGCore

/// How far a view has shown a document: the context with its styles and its animations, the time, and what it has read
/// for the document.
///
/// The document keeps it, so that another view goes on from where a view stopped showing the document. A view that
/// another one takes the document from goes on with a copy, which is the last that it shows.
@MainActor
final class DocumentPresentation {
  /// The context of the document, with the values that the view finds in it.
  var loaded: LoadedDocument
  /// The time of the animations.
  var time = Duration.zero
  /// The URL that the relative URLs of the document are relative to, or `nil` if the document reads no other files.
  let baseURL: URL?
  /// The files that the style sheets of the context were read from, or `nil` before a view shows the document.
  var externalResources: ExternalResources?
  /// The data of the files that the document has read, which the renderings of the document share. The files that
  /// another document refers to by the same URLs can be other files.
  let resourceCache: ExternalResourceCache
  /// The SVG images that the renderings of the document have parsed, which they share.
  let imageDocuments: SVGImageDocuments
  /// The SVG images of the document whose animations change them, which the latest rendering found. The view finds
  /// them by rendering, since the images can be in files that only a rendering reads.
  var animatedImages = AnimatedImages()

  init(loaded: LoadedDocument, baseURL: URL?) {
    self.loaded = loaded
    self.baseURL = baseURL
    resourceCache = ExternalResourceCache()
    imageDocuments = SVGImageDocuments()
  }

  private init(copying other: DocumentPresentation) {
    loaded = other.loaded
    time = other.time
    baseURL = other.baseURL
    externalResources = other.externalResources
    resourceCache = other.resourceCache
    imageDocuments = other.imageDocuments
    animatedImages = other.animatedImages
  }

  /// A copy that the changes of this one don't change, with the same files.
  func copy() -> DocumentPresentation {
    DocumentPresentation(copying: self)
  }
}

/// The context of a document, with the values that a view finds in it to play its animations, which can be made off
/// the main actor.
struct LoadedDocument: Sendable {
  let context: SVGBaseContext
  /// The time in seconds after which the document doesn't change.
  let animationEnd: Double
  /// The elements whose transform or opacity can change.
  let promoted: Set<ElementID>
  /// The elements whose painting changes in other ways.
  let painting: Set<ElementID>

  init(context: SVGBaseContext) {
    self.context = context
    animationEnd = context.animationEnd()
    promoted = context.elementsWithAnimatedCompositing()
    painting = context.elementsWithAnimatedPainting()
  }
}
