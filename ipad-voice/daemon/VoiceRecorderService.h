#import <Foundation/Foundation.h>

typedef void (^VoiceServiceCompletion)(NSDictionary *responseDict, NSInteger httpStatus);

@interface VoiceRecorderService : NSObject

+ (instancetype)sharedService;

- (NSDictionary *)currentStatusDictionary;
- (NSDictionary *)startRecording;
- (void)stopAndTranscribeWithInject:(BOOL)shouldInject completion:(VoiceServiceCompletion)completion;
- (void)toggleWithInject:(BOOL)shouldInject completion:(VoiceServiceCompletion)completion;

@end
