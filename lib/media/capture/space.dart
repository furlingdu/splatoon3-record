import 'dart:io';

import '../../config/constants.dart';
import 'bridge.dart';

/// Space bookkeeping for the rolling cache directory.
///
/// The cache volume is shared with everything else on that disk and the
/// recorder keeps writing until the disk is full: 1440p60 grows by roughly
/// 3 MB/s and the 13 minute window needs about 2 GB. Once the volume reached
/// zero the native writer failed with ERROR_DISK_FULL (0x80070070) in the middle
/// of a match, so the clip that was still being recorded was lost. Everything
/// here exists to see that coming before it happens.
abstract final class CacheSpace {
  /// Free bytes on the volume that holds [Path], null when the platform cannot
  /// answer so the guard stays off instead of blocking recording.
  static Future<int?> Free(String Path) async {
    if (!Platform.isWindows) return null;
    try {
      // GetDiskFreeSpaceExW resolves the volume from an existing path only.
      final Folder = Directory(Path);
      if (!Folder.existsSync()) await Folder.create(recursive: true);
      return await CaptureBridge.FreeSpace(Path);
    } catch (_) {
      return null;
    }
  }

  /// Bytes per second the native recorder targets. Mirrors
  /// `CaptureRecorder::Bitrate` so the guard predicts the real growth rate.
  static int BytesPerSecond(int Width, int Height, int Fps, int Quality) {
    final Pixels = Width.toDouble() * Height;
    var Ratio = 0.20 - Quality * 0.0045;
    if (Ratio < 0.05) Ratio = 0.05;
    if (Ratio > 0.18) Ratio = 0.18;
    var Value = Pixels * Fps * Ratio;
    if (Value < 6000000) Value = 6000000;
    if (Value > 80000000) Value = 80000000;
    return Value ~/ 8;
  }

  /// The least free space that still records: one reclaim window (older
  /// segments are dropped under pressure) plus the reserve. Below this the disk
  /// fills before the window rotates, which is how sessions died mid-match.
  static int Minimum(int Width, int Height, int Fps, int Quality) {
    return BytesPerSecond(Width, Height, Fps, Quality) * (Config.CacheReclaimKeepMs ~/ 1000) + Config.CacheReserveBytes;
  }

  /// The whole rolling window plus the reserve; below this the buffer is
  /// shorter than [Config.CacheKeepMs] but recording still works.
  static int Full(int Width, int Height, int Fps, int Quality) {
    return BytesPerSecond(Width, Height, Fps, Quality) * (Config.CacheKeepMs ~/ 1000) + Config.CacheReserveBytes;
  }

  /// How long [Free] lasts at the estimated rate.
  static Duration Lasts(int Free, int Width, int Height, int Fps, int Quality) {
    final Rate = BytesPerSecond(Width, Height, Fps, Quality);
    if (Rate <= 0) return Duration.zero;
    return Duration(seconds: Free ~/ Rate);
  }

  /// Why recording must not start with [Free] bytes on the volume that holds
  /// [Cache], or null when at least the shortest sustainable window fits.
  static String? Blocked(int Free, int Width, int Height, int Fps, int Quality, String Cache) {
    final Minimum = CacheSpace.Minimum(Width, Height, Fps, Quality);
    if (Free >= Minimum) return null;
    return '缓存分区空间不足：剩余 ${Text(Free)}，录制至少需要 ${Text(Minimum)}。请清理 $Cache 或系统盘后重新开始录制';
  }

  static String Text(int Bytes) {
    if (Bytes >= 1024 * 1024 * 1024) return '${(Bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    if (Bytes >= 1024 * 1024) return '${(Bytes / (1024 * 1024)).toStringAsFixed(0)} MB';
    return '${(Bytes / 1024).toStringAsFixed(0)} KB';
  }
}
