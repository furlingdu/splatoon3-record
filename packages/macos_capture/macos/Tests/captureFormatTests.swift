import CoreMedia
import XCTest
@testable import MacCaptureFormat

final class MacCaptureFormatTests: XCTestCase {
  private func Fixed(_ Duration: CMTime) -> MacCaptureFrameRateRange {
    return MacCaptureFrameRateRange(MinDuration: Duration, MaxDuration: Duration)
  }

  private func AssertExact(_ Actual: CMTime?, _ Expected: CMTime, file: StaticString = #filePath, line: UInt = #line) {
    guard let Actual = Actual else {
      XCTFail("Expected a supported duration", file: file, line: line)
      return
    }
    XCTAssertEqual(Actual.value, Expected.value, file: file, line: line)
    XCTAssertEqual(Actual.timescale, Expected.timescale, file: file, line: line)
    XCTAssertEqual(CMTimeCompare(Actual, Expected), 0, file: file, line: line)
  }

  func testFractionalFixedRatesPreserveDeviceDuration() {
    let Ntsc60 = CMTime(value: 1001, timescale: 60000)
    let Ntsc120 = CMTime(value: 1001, timescale: 120000)
    AssertExact(MacCaptureFormatSelector.Duration(60, Ranges: [Fixed(Ntsc60)]), Ntsc60)
    AssertExact(MacCaptureFormatSelector.Duration(120, Ranges: [Fixed(Ntsc120)]), Ntsc120)
  }

  func testFixedRateRejectsSlowerRequestedDuration() {
    let Sixty = CMTime(value: 1000, timescale: 60000)
    AssertExact(MacCaptureFormatSelector.Duration(30, Ranges: [Fixed(Sixty)]), Sixty)
  }

  func testIntegerRatesWithinContinuousRange() {
    let Range = MacCaptureFrameRateRange(
      MinDuration: CMTime(value: 1, timescale: 120),
      MaxDuration: CMTime(value: 1, timescale: 24)
    )
    AssertExact(MacCaptureFormatSelector.Duration(30, Ranges: [Range]), CMTime(value: 1, timescale: 30))
    AssertExact(MacCaptureFormatSelector.Duration(60, Ranges: [Range]), CMTime(value: 1, timescale: 60))
  }

  func testBoundaryMatchesKeepOriginalRepresentation() {
    let Range = MacCaptureFrameRateRange(
      MinDuration: CMTime(value: 1000, timescale: 60000),
      MaxDuration: CMTime(value: 1000, timescale: 30000)
    )
    AssertExact(MacCaptureFormatSelector.Duration(60, Ranges: [Range]), Range.MinDuration)
    AssertExact(MacCaptureFormatSelector.Duration(30, Ranges: [Range]), Range.MaxDuration)
  }

  func testAllDiscreteRangesAreConsidered() {
    let TwentyFour = CMTime(value: 1, timescale: 24)
    let Sixty = CMTime(value: 1, timescale: 60)
    let Ranges = [Fixed(TwentyFour), Fixed(Sixty)]
    AssertExact(MacCaptureFormatSelector.Duration(60, Ranges: Ranges), Sixty)
    AssertExact(MacCaptureFormatSelector.Duration(50, Ranges: Ranges), Sixty)
    // Distance must be measured in fps: the nearest duration to 1/40 would
    // incorrectly choose 60 fps instead of the closer 24 fps.
    AssertExact(MacCaptureFormatSelector.Duration(40, Ranges: Ranges), TwentyFour)
    AssertExact(MacCaptureFormatSelector.Duration(30, Ranges: Ranges), TwentyFour)
  }

  func testFormatSelectionIncludesRequestedFrameRate() {
    let Thirty = CMTime(value: 1, timescale: 30)
    let Ntsc120 = CMTime(value: 1001, timescale: 120000)
    let Formats = [
      MacCaptureFormatOption(Width: 1920, Height: 1080, Ranges: [Fixed(Thirty)]),
      MacCaptureFormatOption(Width: 1920, Height: 1080, Ranges: [Fixed(Ntsc120)]),
    ]
    let Choice = MacCaptureFormatSelector.Pick(Formats, Width: 1920, Height: 1080, Fps: 120)
    XCTAssertEqual(Choice?.Index, 1)
    AssertExact(Choice?.Duration, Ntsc120)
    XCTAssertEqual(MacCaptureFormatSelector.Pick(Formats, Width: 1920, Height: 1080, Fps: 30)?.Index, 0)
  }

  func testResolutionDistanceHasPriorityOverFrameRate() {
    let Formats = [
      MacCaptureFormatOption(Width: 1920, Height: 1080, Ranges: [Fixed(CMTime(value: 1, timescale: 30))]),
      MacCaptureFormatOption(Width: 1280, Height: 720, Ranges: [Fixed(CMTime(value: 1, timescale: 120))]),
    ]
    XCTAssertEqual(MacCaptureFormatSelector.Pick(Formats, Width: 1920, Height: 1080, Fps: 120)?.Index, 0)
  }

  func testInvalidRangesAreIgnored() {
    let Thirty = CMTime(value: 1, timescale: 30)
    let Invalid = [
      MacCaptureFrameRateRange(MinDuration: .invalid, MaxDuration: Thirty),
      MacCaptureFrameRateRange(MinDuration: Thirty, MaxDuration: .indefinite),
      MacCaptureFrameRateRange(MinDuration: .positiveInfinity, MaxDuration: .positiveInfinity),
      MacCaptureFrameRateRange(MinDuration: .zero, MaxDuration: Thirty),
      MacCaptureFrameRateRange(MinDuration: CMTime(value: -1, timescale: 30), MaxDuration: Thirty),
      MacCaptureFrameRateRange(MinDuration: Thirty, MaxDuration: CMTime(value: 1, timescale: 60)),
    ]
    XCTAssertNil(MacCaptureFormatSelector.Duration(30, Ranges: Invalid))
    AssertExact(MacCaptureFormatSelector.Duration(30, Ranges: Invalid + [Fixed(Thirty)]), Thirty)
    XCTAssertNil(MacCaptureFormatSelector.Duration(30, Ranges: []))
    XCTAssertNil(MacCaptureFormatSelector.Pick([], Width: 1920, Height: 1080, Fps: 30))
    XCTAssertNil(MacCaptureFormatSelector.Pick([
      MacCaptureFormatOption(Width: 1920, Height: 1080, Ranges: Invalid),
    ], Width: 1920, Height: 1080, Fps: 30))
  }

  func testOutOfRangeAndNonpositiveRequestsClampToDeviceBoundaries() {
    let Range = MacCaptureFrameRateRange(
      MinDuration: CMTime(value: 1001, timescale: 60000),
      MaxDuration: CMTime(value: 1001, timescale: 24000)
    )
    AssertExact(MacCaptureFormatSelector.Duration(120, Ranges: [Range]), Range.MinDuration)
    AssertExact(MacCaptureFormatSelector.Duration(Int.max, Ranges: [Range]), Range.MinDuration)
    AssertExact(MacCaptureFormatSelector.Duration(10, Ranges: [Range]), Range.MaxDuration)
    AssertExact(MacCaptureFormatSelector.Duration(0, Ranges: [Range]), Range.MaxDuration)
    AssertExact(MacCaptureFormatSelector.Duration(-60, Ranges: [Range]), Range.MaxDuration)
    let Sixty = CMTime(value: 1, timescale: 60)
    let OneTwenty = CMTime(value: 1, timescale: 120)
    AssertExact(MacCaptureFormatSelector.Duration(Int.max, Ranges: [Fixed(Sixty), Fixed(OneTwenty)]), OneTwenty)
  }
}
