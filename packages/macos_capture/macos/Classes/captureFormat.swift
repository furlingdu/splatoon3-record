import CoreMedia
import Foundation

struct MacCaptureFrameRateRange {
  let MinDuration: CMTime
  let MaxDuration: CMTime
}

struct MacCaptureFormatOption {
  let Width: Int
  let Height: Int
  let Ranges: [MacCaptureFrameRateRange]
}

enum MacCaptureFormatSelector {
  static func Pick(_ Formats: [MacCaptureFormatOption], Width: Int, Height: Int, Fps: Int) -> (Index: Int, Duration: CMTime)? {
    let RequestedFps = Double(min(max(1, Fps), Int(CMTimeScale.max)))
    var Best: (Index: Int, Duration: CMTime)?
    var BestSizeDistance = Double.infinity
    var BestRateDistance = Double.infinity
    for (Index, Format) in Formats.enumerated() {
      guard Format.Width > 0, Format.Height > 0,
            let FrameDuration = Duration(Fps, Ranges: Format.Ranges) else { continue }
      let SizeDistance = abs(Double(Format.Width) - Double(Width)) + abs(Double(Format.Height) - Double(Height))
      let RateDistance = abs(1 / CMTimeGetSeconds(FrameDuration) - RequestedFps)
      if SizeDistance < BestSizeDistance || (SizeDistance == BestSizeDistance && RateDistance < BestRateDistance) {
        Best = (Index: Index, Duration: FrameDuration)
        BestSizeDistance = SizeDistance
        BestRateDistance = RateDistance
      }
    }
    return Best
  }

  static func Duration(_ Fps: Int, Ranges: [MacCaptureFrameRateRange]) -> CMTime? {
    let RequestedFps = min(max(1, Fps), Int(CMTimeScale.max))
    // CMTime's timescale is Int32. Larger integer rates are faster than every
    // positive representable duration and therefore clamp to a device boundary.
    let Requested = CMTime(value: 1, timescale: CMTimeScale(clamping: RequestedFps))
    var Best: CMTime?
    var BestDistance = Double.infinity
    for Range in Ranges {
      guard Range.MinDuration.isNumeric, Range.MaxDuration.isNumeric,
            CMTimeCompare(Range.MinDuration, .zero) > 0,
            CMTimeCompare(Range.MaxDuration, .zero) > 0,
            CMTimeCompare(Range.MinDuration, Range.MaxDuration) <= 0 else { continue }
      let Candidate: CMTime
      if CMTimeCompare(Requested, Range.MinDuration) <= 0 {
        Candidate = Range.MinDuration
      } else if CMTimeCompare(Requested, Range.MaxDuration) >= 0 {
        Candidate = Range.MaxDuration
      } else {
        Candidate = Requested
      }
      let Distance = abs(1 / CMTimeGetSeconds(Candidate) - Double(RequestedFps))
      if Distance < BestDistance {
        Best = Candidate
        BestDistance = Distance
      }
    }
    return Best
  }
}
