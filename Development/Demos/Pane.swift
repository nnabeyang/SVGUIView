import SwiftUI

/// A view in the comparison, framed and labeled with the name of its renderer, so that switching shows which
/// one is visible even when they look the same.
struct Pane: ViewModifier {
  let title: String
  /// The size of the view, as a fraction of the space for it. The view is centered in the space.
  let size: Double
  let isVisible: Bool

  func body(content: Content) -> some View {
    GeometryReader { proxy in
      content
        .frame(width: proxy.size.width * size, height: proxy.size.height * size)
        // The views are transparent, so the file is shown on white, as browsers show it, also in dark mode, where
        // the background of the app is black, as the lines and the text of most files are.
        .background(Color.white)
        .border(Color.black, width: 1)
        .overlay(alignment: .topLeading) {
          Text(title)
            .font(.caption.bold())
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.thinMaterial, in: .capsule)
            .padding(4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .opacity(isVisible ? 1 : 0)
  }
}
