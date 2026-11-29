import AppKit
import FlutterMacOS
import XCTest

final class RunnerTests: XCTestCase {
  func testAppLaunchesWithAFlutterWindow() throws {
    let window = try XCTUnwrap(NSApp.windows.first { $0.contentViewController is FlutterViewController })
    XCTAssertEqual(window.title, "OwnNotes")
    XCTAssertEqual(Bundle.main.bundleIdentifier, "com.nkshub.nextcloudnotes")
  }
}
