#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface MacCaptureConfiguration : NSObject
+ (nullable NSString *)configureDevice:(AVCaptureDevice *)device
                                format:(AVCaptureDeviceFormat *)format
                              duration:(CMTime)duration
    NS_SWIFT_NAME(configure(device:format:duration:));
@end

NS_ASSUME_NONNULL_END
