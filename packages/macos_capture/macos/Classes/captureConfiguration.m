#import "captureConfiguration.h"

@implementation MacCaptureConfiguration
+ (nullable NSString *)configureDevice:(AVCaptureDevice *)device
                                format:(AVCaptureDeviceFormat *)format
                              duration:(CMTime)duration {
  @try {
    device.activeFormat = format;
    BOOL supported = NO;
    if (CMTIME_IS_NUMERIC(duration) && CMTimeCompare(duration, kCMTimeZero) > 0) {
      for (AVFrameRateRange *range in device.activeFormat.videoSupportedFrameRateRanges) {
        if (CMTimeCompare(duration, range.minFrameDuration) >= 0 &&
            CMTimeCompare(duration, range.maxFrameDuration) <= 0) {
          supported = YES;
          break;
        }
      }
    }
    if (!supported) {
      return @"采集设备不支持请求的帧时长";
    }
    // Keep the min/max duration pair ordered while changing a fixed frame rate.
    if (CMTimeCompare(duration, device.activeVideoMaxFrameDuration) > 0) {
      device.activeVideoMaxFrameDuration = duration;
      device.activeVideoMinFrameDuration = duration;
    } else {
      device.activeVideoMinFrameDuration = duration;
      device.activeVideoMaxFrameDuration = duration;
    }
    return nil;
  } @catch (NSException *exception) {
    return [NSString stringWithFormat:@"采集设备拒绝视频配置：%@",
                                     exception.reason ?: exception.name];
  }
}
@end
