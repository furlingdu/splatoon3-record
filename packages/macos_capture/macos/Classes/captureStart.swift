import Foundation

enum MacCaptureStartRequest {
  case Native(Directory: String, Quality: Int, SegmentSeconds: Int, Audio: Bool, Monitor: Bool)
  case Process(Exe: String, Args: [String])

  static func Parse(_ Method: String, Arguments: [String: Any]) -> MacCaptureStartRequest? {
    guard Method == "Start" || Method == "StartNative" else { return nil }
    if Method == "StartNative" || Arguments["native"] as? Bool == true {
      return .Native(
        Directory: Arguments["directory"] as? String ?? "",
        Quality: Arguments["quality"] as? Int ?? 28,
        SegmentSeconds: Arguments["segmentSeconds"] as? Int ?? 600,
        Audio: Arguments["audio"] as? Bool ?? false,
        Monitor: Arguments["monitor"] as? Bool ?? false
      )
    }
    return .Process(
      Exe: Arguments["exe"] as? String ?? "",
      Args: Arguments["args"] as? [String] ?? []
    )
  }
}
