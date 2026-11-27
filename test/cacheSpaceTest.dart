import 'package:flutter_test/flutter_test.dart';
import 'package:splatoon3record/config/constants.dart';
import 'package:splatoon3record/media/capture/space.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Estimate the cache growth rate of the native recorder', () {
    // Mirrors CaptureRecorder::Bitrate so the space guard predicts the real
    // growth rate; 1440p60 at quality 22 lands at ~2.8 MB/s in the field.
    expect(CacheSpace.BytesPerSecond(2560, 1440, 60, 22), 2792448);
    expect(CacheSpace.BytesPerSecond(1920, 1080, 60, 28), 1150848);
    expect(CacheSpace.BytesPerSecond(320, 240, 30, 99), 750000);
    expect(CacheSpace.BytesPerSecond(7680, 4320, 120, 0), 10000000);
  });
  test('Refuse to start below the shortest sustainable window', () {
    final Rate = CacheSpace.BytesPerSecond(2560, 1440, 60, 22);
    expect(CacheSpace.Minimum(2560, 1440, 60, 22), Rate * (Config.CacheReclaimKeepMs ~/ 1000) + Config.CacheReserveBytes);
    expect(CacheSpace.Full(2560, 1440, 60, 22), Rate * (Config.CacheKeepMs ~/ 1000) + Config.CacheReserveBytes);
    expect(CacheSpace.Minimum(2560, 1440, 60, 22), lessThan(CacheSpace.Full(2560, 1440, 60, 22)));
    expect(CacheSpace.Minimum(2560, 1440, 60, 22), greaterThan(Config.CacheReserveBytes));
    // The 11 MB that were left on the reported machine can never record 1440p60.
    expect(11 * 1024 * 1024, lessThan(CacheSpace.Minimum(2560, 1440, 60, 22)));
  });
  test('Report how long the free space lasts', () {
    expect(CacheSpace.Lasts(2792448, 2560, 1440, 60, 22), const Duration(seconds: 1));
    expect(CacheSpace.Lasts(27924480, 2560, 1440, 60, 22), const Duration(seconds: 10));
    expect(CacheSpace.Lasts(0, 2560, 1440, 60, 22), Duration.zero);
  });
  test('Format byte counts for the status report', () {
    expect(CacheSpace.Text(11 * 1024 * 1024), '11 MB');
    expect(CacheSpace.Text(3251851264), '3.0 GB');
    expect(CacheSpace.Text(2048), '2 KB');
  });
  test('Explain why a full cache volume blocks recording', () {
    const Cache = r'C:\Users\lihao\.splatoon3record\cache';
    final Blocked = CacheSpace.Blocked(11 * 1024 * 1024, 2560, 1440, 60, 22, Cache);
    expect(Blocked, isNotNull);
    // The reported machine had 11 MB left, which is what "0x80070070" meant.
    expect(Blocked, contains('空间不足'));
    expect(Blocked, contains('11 MB'));
    expect(Blocked, contains(Cache));
    expect(CacheSpace.Blocked(CacheSpace.Minimum(2560, 1440, 60, 22), 2560, 1440, 60, 22, Cache), isNull);
    expect(CacheSpace.Blocked(CacheSpace.Full(2560, 1440, 60, 22), 2560, 1440, 60, 22, Cache), isNull);
    expect(CacheSpace.Blocked(0, 1920, 1080, 60, 28, Cache), contains('1.3 GB'));
  });
  test('Stay off when the platform cannot report free space', () async {
    // Test bindings have no capture plugin, which is exactly what an
    // unsupported platform looks like: the guard must not block recording.
    expect(await CacheSpace.Free('.'), isNull);
  });
}
