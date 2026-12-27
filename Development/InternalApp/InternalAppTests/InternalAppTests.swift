import Foundation
import SVGTestSuite
import Testing
import UIKit

/// The parent of all snapshot test suites.
@Suite
struct SnapshotTests {}

/// An SVG file of the test suite, passed to a parameterized test.
struct SVGFile: Sendable, CustomTestStringConvertible {
  let url: URL

  /// The file name without its extension, used as the name of the reference image.
  var name: String { url.deletingPathExtension().lastPathComponent }

  var testDescription: String { name }

  /// The SVG files under `<root>/<components>` of the test suite, sorted by path, without the files in `images`
  /// folders, which are the images that the tests refer to.
  ///
  /// - Parameter root: `w3c` for the tests from other projects, or `custom` for the ones written for SVGUIView.
  static func all(root: String = "w3c", in components: String...) -> [SVGFile] {
    let root = TestSuite.bundle.bundleURL.appending(component: root).appending(path: components.joined(separator: "/"), directoryHint: .isDirectory)
    guard
      let enumerator = FileManager.default.enumerator(
        at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
    else { return [] }
    return enumerator.compactMap { $0 as? URL }
      .filter { url in
        url.pathExtension == "svg" && !url.pathComponents.contains("images")
          && (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
      }
      .sorted { $0.path < $1.path }
      .map(SVGFile.init(url:))
  }

  /// The SVG files with animations under `<root>/<components>` of the test suite, each with the times to render it
  /// at, sorted by path and time.
  ///
  /// The times come from `animation-times.json` at the top of the test suite, which maps the paths of the files from
  /// the top, such as `w3c/1.1F2/name.svg`, to times in milliseconds. Its tests check the files at those times.
  static func timed(root: String = "w3c", in components: String...) -> [(SVGFile, Duration)] {
    let top = TestSuite.bundle.bundleURL
    guard let data = try? Data(contentsOf: top.appending(component: "animation-times.json")),
      let times = try? JSONDecoder().decode([String: [Int]].self, from: data)
    else { return [] }
    let prefix = ([root] + components).joined(separator: "/") + "/"
    return times.filter { $0.key.hasPrefix(prefix) }
      .sorted { $0.key < $1.key }
      .flatMap { path, milliseconds in
        milliseconds.sorted().map { (SVGFile(url: top.appending(path: path)), Duration.milliseconds($0)) }
      }
  }
}

/// A tap on a link, or on another element, of an SVG file of the test suite.
struct LinkTap: Decodable, Sendable {
  /// The `href` of the link as written, or `nil` for a tap on another element.
  let href: String?
  /// The selector of the element, the first of which is tapped, or `nil` for a tap on a link.
  let selector: String?
  /// The times after the tap to render the file at, in milliseconds.
  let times: [Int]
}

extension SVGFile {
  /// The SVG files under `<root>/<components>` of the test suite whose links or other elements are tapped, sorted by
  /// path, each with the taps in order.
  ///
  /// The taps come from `link-taps.json` at the top of the test suite, which maps the paths of the files from the top
  /// to them.
  static func tapped(root: String = "w3c", in components: String...) -> [(SVGFile, [LinkTap])] {
    let top = TestSuite.bundle.bundleURL
    guard let data = try? Data(contentsOf: top.appending(component: "link-taps.json")),
      let taps = try? JSONDecoder().decode([String: [LinkTap]].self, from: data)
    else { return [] }
    let prefix = ([root] + components).joined(separator: "/") + "/"
    return taps.filter { $0.key.hasPrefix(prefix) }
      .sorted { $0.key < $1.key }
      .map { (SVGFile(url: top.appending(path: $0.key)), $0.value) }
  }
}

/// The device, OS and language that the reference images are recorded with.
///
/// The language matters because it decides the fallback fonts for text, such as the font for Han characters.
/// `InternalApp.xctestplan` sets it.
struct SnapshotEnvironment: Equatable, CustomStringConvertible {
  let device: String
  let osVersion: String
  let language: String

  /// The only environment that the snapshot tests run in.
  static let expected = SnapshotEnvironment(device: "iPhone 17e", osVersion: "27.2", language: "en")

  @MainActor
  static var current: SnapshotEnvironment {
    let version = ProcessInfo.processInfo.operatingSystemVersion
    return SnapshotEnvironment(
      device: UIDevice.current.deviceName,
      osVersion: "\(version.majorVersion).\(version.minorVersion)",
      language: Locale.preferredLanguages.first ?? "unknown")
  }

  /// The name of the directory that holds the reference images, such as `iphone17e_ios27.2`.
  var directoryName: String {
    let device = device.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    return "\(device)_ios\(osVersion)"
  }

  var description: String { "\(device) (iOS \(osVersion), \(language))" }

  /// Fails the current test unless it runs in the ``expected`` environment.
  @MainActor
  static func requireExpected(sourceLocation: SourceLocation = #_sourceLocation) throws {
    let current = current
    try #require(
      current == expected,
      "Snapshot tests must run on \(expected), because the reference images are recorded there, but this is \(current).",
      sourceLocation: sourceLocation)
  }
}

extension UIDevice {
  /// The simulated device's name, such as `iPhone 17e`, or the machine identifier of a real device.
  fileprivate var deviceName: String {
    #if targetEnvironment(simulator)
      return ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "unknown simulator"
    #else
      var systemInfo = utsname()
      uname(&systemInfo)
      let machineMirror = Mirror(reflecting: systemInfo.machine)
      return machineMirror.children.reduce("") { identifier, element in
        guard let value = element.value as? Int8, value != 0 else { return identifier }
        return identifier + String(UnicodeScalar(UInt8(value)))
      }
    #endif
  }
}
