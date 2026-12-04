import SwiftUI

/// Lists the demonstrations of the document API. Unlike the internal app, the app has no files of the test suite, so
/// it builds without the private assets, such as for the UI tests of typing text on GitHub Actions.
struct ContentView: View {
  var body: some View {
    NavigationStack {
      List {
        DemoLinks()
      }
      .navigationTitle("SVGUIView Demos")
      .demoDestinations()
    }
  }
}

#Preview {
  ContentView()
}
