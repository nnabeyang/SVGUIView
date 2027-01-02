import SVGUIView
import SVGView
import SwiftUI

/// The demonstration of tapping the links and the animations of a document, as an app opens the links.
struct LinkDemo: Hashable {}

/// Shows a document with links and an animation that waits for a click in a list that scrolls: alone, and with a tap
/// gesture of the app. The counts under each of them tell what a tap does, which the UI tests read.
/// A button with a document as its label counts its taps too.
struct LinkDemoView: View {
  @State private var taps = [String: Int]()
  @State private var last = "None"

  var body: some View {
    List {
      Section("Links and an animation") {
        document("Alone")
        Text("Links: \(taps["Alone", default: 0])")
          .accessibilityIdentifier("Alone Links")
        Text(last)
          .font(.footnote.monospaced())
          .accessibilityIdentifier("Last Link")
      }
      Section("With a tap gesture") {
        document("Gesture")
          .onTapGesture { taps["Gesture View", default: 0] += 1 }
        counts("Gesture")
      }
      Section("In a button") {
        Button {
          taps["Button", default: 0] += 1
        } label: {
          SVGView(data: Data(Self.icon.utf8))
            .frame(height: 60)
        }
        .accessibilityIdentifier("Image Button")
        Text("Button: \(taps["Button", default: 0])")
          .accessibilityIdentifier("Button Taps")
      }
      Section("To scroll") {
        ForEach(0..<20) { Text("Row \($0)") }
      }
    }
    .navigationTitle("Links")
    .inlineNavigationTitle()
  }

  /// The document with an action that counts the taps on its links under a name.
  private func document(_ name: String) -> some View {
    SVGView(data: Data(Self.svg.utf8))
      .onSVGLinkTap { link in
        taps[name, default: 0] += 1
        last = link.url?.absoluteString ?? link.href
      }
      .frame(height: 120)
      .accessibilityElement()
      .accessibilityIdentifier("\(name) Document")
  }

  private func counts(_ name: String) -> some View {
    VStack(alignment: .leading) {
      Text("Links: \(taps[name, default: 0])")
        .accessibilityIdentifier("\(name) Links")
      Text("View: \(taps["\(name) View", default: 0])")
        .accessibilityIdentifier("\(name) View")
    }
  }

  /// A document without links, as the image of a button.
  private static let icon = """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 60 60">
      <circle cx="30" cy="30" r="26" fill="royalblue"/>
      <path d="M30 16v28M16 30h28" stroke="white" stroke-width="6" stroke-linecap="round"/>
    </svg>
    """

  /// A document whose left third is a link to a page, whose middle is a circle that bounces with a tap and gets an
  /// outline until the next one, and is no link, and whose right third fades in the circle.
  private static let svg = ##"""
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 300 100" font-family="sans-serif" font-size="16">
      <rect width="300" height="100" fill="#eee"/>
      <circle cx="150" cy="50" r="35" fill="seagreen" fill-opacity="0.1" stroke-width="4">
        <animate id="fade" attributeName="fill-opacity" from="0.1" to="1" begin="indefinite" dur="1s" fill="freeze"/>
        <animate attributeName="r" values="35;45;30;35" begin="click" dur="0.6s"/>
        <set attributeName="stroke" to="darkorange" begin="click" end="click" restart="whenNotActive"/>
      </circle>
      <a href="https://example.com/page">
        <rect x="5" y="5" width="90" height="90" rx="10" fill="royalblue"/>
        <text x="50" y="56" text-anchor="middle" fill="white">Page</text>
      </a>
      <a href="#fade">
        <rect x="205" y="5" width="90" height="90" rx="10" fill="seagreen"/>
        <text x="250" y="56" text-anchor="middle" fill="white">Fade in</text>
      </a>
    </svg>
    """##
}

#Preview {
  NavigationStack {
    LinkDemoView()
  }
}
