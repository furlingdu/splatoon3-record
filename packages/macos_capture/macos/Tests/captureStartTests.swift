import Foundation
import XCTest
@testable import MacCaptureFormat

final class MacCaptureStartTests: XCTestCase {
  func testNativeRecordingDoesNotRequireAnExternalExecutable() {
    // CaptureBridge.Start sends this shape for ordinary macOS recording.
    // An empty executable must never become a Process launch request.
    let Request = MacCaptureStartRequest.Parse("Start", Arguments: [
      "native": true,
      "exe": "",
      "args": [String](),
      "directory": "/tmp/record cache",
      "quality": 22,
      "segmentSeconds": 90,
      "audio": true,
      "monitor": true,
    ])
    guard case let .Native(Directory, Quality, SegmentSeconds, Audio, Monitor)? = Request else {
      return XCTFail("Ordinary recording must use the native recorder without launching an executable")
    }
    XCTAssertEqual(Directory, "/tmp/record cache")
    XCTAssertEqual(Quality, 22)
    XCTAssertEqual(SegmentSeconds, 90)
    XCTAssertTrue(Audio)
    XCTAssertTrue(Monitor)
  }

  func testExternalEncodingPreservesExecutableAndArguments() {
    let ExpectedArgs = ["-i", "/tmp/source with spaces.mov", "-c:v", "libx265", "/tmp/output.mp4"]
    let Request = MacCaptureStartRequest.Parse("Start", Arguments: [
      "native": false,
      "exe": "/tmp/Tools/ffmpeg",
      "args": ExpectedArgs,
      "directory": "/tmp/cache",
    ])
    guard case let .Process(Exe, Args)? = Request else {
      return XCTFail("External encoding must preserve the executable request")
    }
    XCTAssertEqual(Exe, "/tmp/Tools/ffmpeg")
    XCTAssertEqual(Args, ExpectedArgs)
  }

  func testMissingNativeFlagKeepsTheExternalProcessProtocol() {
    let Request = MacCaptureStartRequest.Parse("Start", Arguments: [
      "exe": "/tmp/ffmpeg",
      "args": ["-version"],
    ])
    guard case let .Process(Exe, Args)? = Request else {
      return XCTFail("Existing Start clients without a native flag must keep process encoding")
    }
    XCTAssertEqual(Exe, "/tmp/ffmpeg")
    XCTAssertEqual(Args, ["-version"])
  }

  func testLegacyStartNativeRemainsCompatible() {
    let Request = MacCaptureStartRequest.Parse("StartNative", Arguments: [
      "native": false,
      "directory": "/tmp/legacy recording",
      "quality": 25,
      "segmentSeconds": 120,
      "audio": true,
      "monitor": false,
    ])
    guard case let .Native(Directory, Quality, SegmentSeconds, Audio, Monitor)? = Request else {
      return XCTFail("The legacy method name must continue to select native recording")
    }
    XCTAssertEqual(Directory, "/tmp/legacy recording")
    XCTAssertEqual(Quality, 25)
    XCTAssertEqual(SegmentSeconds, 120)
    XCTAssertTrue(Audio)
    XCTAssertFalse(Monitor)
  }

  func testNativeDefaultsMatchRecorderDefaults() {
    let Request = MacCaptureStartRequest.Parse("Start", Arguments: ["native": NSNumber(value: true)])
    guard case let .Native(Directory, Quality, SegmentSeconds, Audio, Monitor)? = Request else {
      return XCTFail("Foundation booleans from the method codec must select native recording")
    }
    XCTAssertEqual(Directory, "")
    XCTAssertEqual(Quality, 28)
    XCTAssertEqual(SegmentSeconds, 600)
    XCTAssertFalse(Audio)
    XCTAssertFalse(Monitor)
  }

  func testUnrelatedMethodsAreNotStartRequests() {
    XCTAssertNil(MacCaptureStartRequest.Parse("Prepare", Arguments: ["native": true]))
  }
}
