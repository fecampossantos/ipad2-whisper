#import "VoiceRecorderService.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreAudio/CoreAudioTypes.h>
#import <notify.h>
#import <sys/stat.h>

static NSString *const kPrefsPath = @"/var/mobile/Library/Preferences/org.ipad2whisper.voice.json";
static NSString *const kTempWavPath = @"/tmp/ipadvoice_rec.wav";
static NSString *const kResultTextPath = @"/tmp/ipadvoice_result.txt";

@interface VoiceRecorderService ()
@property (nonatomic, strong) AVAudioRecorder *recorder;
@property (nonatomic, strong) NSTimer *cutoffTimer;
@property (nonatomic, copy) NSString *state;
@property (nonatomic, copy) NSString *lastText;
@property (nonatomic, copy) NSString *lastError;
@property (nonatomic, assign) BOOL pendingInject;
@end

@implementation VoiceRecorderService

+ (instancetype)sharedService {
    static VoiceRecorderService *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[VoiceRecorderService alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _state = @"idle";
        _lastText = @"";
        _lastError = @"";
        _pendingInject = NO;
    }
    return self;
}

- (NSDictionary *)loadConfiguration {
    NSMutableDictionary *defaults = [@{
        @"stt_url": @"http://192.168.1.151:8000/v1/audio/transcriptions",
        @"model": @"Systran/faster-whisper-base",
        @"language": @"auto",
        @"max_record_seconds": @(60)
    } mutableCopy];

    NSData *data = [NSData dataWithContentsOfFile:kPrefsPath];
    if (data) {
        NSDictionary *parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([parsed isKindOfClass:[NSDictionary class]]) {
            [defaults addEntriesFromDictionary:parsed];
        }
    }
    return defaults;
}

- (NSDictionary *)currentStatusDictionary {
    return @{
        @"ok": @YES,
        @"state": self.state ?: @"idle",
        @"last_text": self.lastText ?: @"",
        @"last_error": self.lastError ?: @""
    };
}

- (NSDictionary *)startRecording {
    if ([self.state isEqualToString:@"recording"]) {
        return @{ @"ok": @YES, @"state": @"recording", @"already_recording": @YES };
    }
    if ([self.state isEqualToString:@"transcribing"]) {
        return @{ @"ok": @NO, @"state": @"transcribing", @"error": @"Waiting for previous transcription" };
    }

    NSDictionary *cfg = [self loadConfiguration];
    NSTimeInterval maxSeconds = [cfg[@"max_record_seconds"] doubleValue];
    if (maxSeconds < 2.0 || maxSeconds > 300.0) {
        maxSeconds = 60.0;
    }

    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSError *catErr = nil;
    NSError *actErr = nil;
    BOOL catOk = [session setCategory:AVAudioSessionCategoryRecord error:&catErr];
    [session setMode:AVAudioSessionModeMeasurement error:nil];
    BOOL actOk = [session setActive:YES error:&actErr];
    if (session.isInputGainSettable && session.inputGain < 1.0f) {
        [session setInputGain:1.0f error:nil];
    }
    NSLog(@"[ipadvoiced] audioSession catOk=%d (%@) actOk=%d (%@) perm=%lu inputAvail=%d gain=%.2f settable=%d route=%@ inputs=%@",
          catOk, catErr, actOk, actErr, (unsigned long)session.recordPermission,
          session.isInputAvailable, session.inputGain, session.isInputGainSettable,
          session.currentRoute, session.availableInputs);

    [[NSFileManager defaultManager] removeItemAtPath:kTempWavPath error:nil];

    NSDictionary *audioSettings = @{
        AVFormatIDKey: @(kAudioFormatLinearPCM),
        AVSampleRateKey: @(16000.0),
        AVNumberOfChannelsKey: @(1),
        AVLinearPCMBitDepthKey: @(16),
        AVLinearPCMIsBigEndianKey: @NO,
        AVLinearPCMIsFloatKey: @NO
    };

    NSURL *wavURL = [NSURL fileURLWithPath:kTempWavPath];
    NSError *err = nil;
    self.recorder = [[AVAudioRecorder alloc] initWithURL:wavURL settings:audioSettings error:&err];
    if (!self.recorder || err) {
        [session setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil];
        self.lastError = err.localizedDescription ?: @"Failed to initialize AVAudioRecorder";
        notify_post("org.ipad2whisper.voice.error");
        return @{ @"ok": @NO, @"state": @"idle", @"error": self.lastError };
    }

    [self.recorder prepareToRecord];
    BOOL started = [self.recorder record];
    if (!started) {
        self.recorder = nil;
        [session setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil];
        self.lastError = @"Microphone unavailable";
        notify_post("org.ipad2whisper.voice.error");
        return @{ @"ok": @NO, @"state": @"idle", @"error": self.lastError };
    }

    self.state = @"recording";
    self.lastError = @"";

    [self.cutoffTimer invalidate];
    self.cutoffTimer = [NSTimer scheduledTimerWithTimeInterval:maxSeconds
                                                        target:self
                                                      selector:@selector(handleCutoffTimer:)
                                                      userInfo:nil
                                                       repeats:NO];

    notify_post("org.ipad2whisper.voice.recording_started");
    return @{ @"ok": @YES, @"state": @"recording" };
}

- (void)handleCutoffTimer:(NSTimer *)timer {
    if ([self.state isEqualToString:@"recording"]) {
        [self stopAndTranscribeWithInject:self.pendingInject completion:nil];
    }
}

- (void)stopAndTranscribeWithInject:(BOOL)shouldInject completion:(VoiceServiceCompletion)completion {
    [self.cutoffTimer invalidate];
    self.cutoffTimer = nil;

    if (![self.state isEqualToString:@"recording"] || !self.recorder) {
        NSDictionary *resp = @{ @"ok": @NO, @"state": self.state ?: @"idle", @"error": @"No active recording" };
        if (completion) {
            completion(resp, 400);
        }
        return;
    }

    [self.recorder stop];
    self.recorder = nil;
    [[AVAudioSession sharedInstance] setActive:NO
                                   withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation
                                         error:nil];

    NSData *wavData = [NSData dataWithContentsOfFile:kTempWavPath];
    if (!wavData || wavData.length < 1024) {
        self.state = @"idle";
        self.lastError = @"Audio too short or empty";
        notify_post("org.ipad2whisper.voice.error");
        NSDictionary *resp = @{ @"ok": @NO, @"state": @"idle", @"error": self.lastError };
        if (completion) {
            completion(resp, 400);
        }
        return;
    }

    if (wavData.length > 44) {
        const int16_t *pcm = (const int16_t *)((const uint8_t *)wavData.bytes + 44);
        NSUInteger count = (wavData.length - 44) / sizeof(int16_t);
        int peak = 0;
        double sumSq = 0.0;
        for (NSUInteger i = 0; i < count; i++) {
            int v = pcm[i] < 0 ? -pcm[i] : pcm[i];
            if (v > peak) peak = v;
            sumSq += (double)v * (double)v;
        }
        double rms = count > 0 ? sqrt(sumSq / (double)count) : 0.0;
        NSLog(@"[ipadvoiced] recorded bytes=%lu samples=%lu peak=%d rms=%.2f",
              (unsigned long)wavData.length, (unsigned long)count, peak, rms);
    }

    self.state = @"transcribing";
    notify_post("org.ipad2whisper.voice.transcribing");

    NSDictionary *cfg = [self loadConfiguration];
    NSString *sttUrlStr = cfg[@"stt_url"] ?: @"http://192.168.1.151:8000/v1/audio/transcriptions";
    NSString *model = cfg[@"model"] ?: @"Systran/faster-whisper-base";
    NSString *language = @"auto";
    if ([cfg[@"language"] isKindOfClass:[NSString class]]) {
        language = [[cfg[@"language"] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    }
    if ([language isEqualToString:@"pt-br"] || [language isEqualToString:@"pt_br"]) {
        language = @"pt";
    }

    NSURL *url = [NSURL URLWithString:sttUrlStr];
    if (!url) {
        self.state = @"idle";
        self.lastError = @"Invalid STT URL";
        notify_post("org.ipad2whisper.voice.error");
        if (completion) {
            completion(@{ @"ok": @NO, @"state": @"idle", @"error": self.lastError }, 500);
        }
        return;
    }

    NSString *boundary = @"iPadVoiceBoundary935";
    NSMutableData *body = [NSMutableData data];
    [self appendFormField:@"model" value:model boundary:boundary toData:body];
    if (language.length > 0 && ![language isEqualToString:@"auto"]) {
        [self appendFormField:@"language" value:language boundary:boundary toData:body];
    }
    [self appendFormField:@"response_format" value:@"json" boundary:boundary toData:body];

    [body appendData:[[NSString stringWithFormat:@"--%@\r\n", boundary] dataUsingEncoding:NSUTF8StringEncoding]];
    [body appendData:[@"Content-Disposition: form-data; name=\"file\"; filename=\"voice.wav\"\r\n" dataUsingEncoding:NSUTF8StringEncoding]];
    [body appendData:[@"Content-Type: audio/wav\r\n\r\n" dataUsingEncoding:NSUTF8StringEncoding]];
    [body appendData:wavData];
    [body appendData:[@"\r\n" dataUsingEncoding:NSUTF8StringEncoding]];
    [body appendData:[[NSString stringWithFormat:@"--%@--\r\n", boundary] dataUsingEncoding:NSUTF8StringEncoding]];

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url
                                                       cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                   timeoutInterval:60.0];
    req.HTTPMethod = @"POST";
    NSString *contentType = [NSString stringWithFormat:@"multipart/form-data; boundary=%@", boundary];
    [req setValue:contentType forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody = body;

    NSURLSessionDataTask *task = [[NSURLSession sharedSession]
        dataTaskWithRequest:req
          completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
              dispatch_async(dispatch_get_main_queue(), ^{
                  self.state = @"idle";
                  NSHTTPURLResponse *httpResp = (NSHTTPURLResponse *)response;

                  if (error || !data || (httpResp && httpResp.statusCode >= 400)) {
                      self.lastError = error ? error.localizedDescription : [NSString stringWithFormat:@"HTTP %ld", (long)httpResp.statusCode];
                      notify_post("org.ipad2whisper.voice.error");
                      if (completion) {
                          completion(@{ @"ok": @NO, @"state": @"idle", @"error": self.lastError }, 502);
                      }
                      return;
                  }

                  NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                  NSString *rawText = [json isKindOfClass:[NSDictionary class]] ? json[@"text"] : nil;
                  if (![rawText isKindOfClass:[NSString class]]) {
                      rawText = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                  }
                  NSString *cleanText = [rawText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";

                  if (cleanText.length == 0) {
                      self.lastError = @"No speech detected";
                      notify_post("org.ipad2whisper.voice.idle");
                      if (completion) {
                          completion(@{ @"ok": @NO, @"state": @"idle", @"error": self.lastError }, 200);
                      }
                      return;
                  }

                  self.lastText = cleanText;
                  self.lastError = @"";
                  [cleanText writeToFile:kResultTextPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
                  chmod([kResultTextPath UTF8String], 0644);

                  if (shouldInject) {
                      notify_post("org.ipad2whisper.voice.result_ready");
                  } else {
                      notify_post("org.ipad2whisper.voice.idle");
                  }

                  if (completion) {
                      completion(@{ @"ok": @YES, @"state": @"idle", @"text": cleanText }, 200);
                  }
              });
          }];
    [task resume];
}

- (void)toggleWithInject:(BOOL)shouldInject completion:(VoiceServiceCompletion)completion {
    if ([self.state isEqualToString:@"recording"]) {
        [self stopAndTranscribeWithInject:shouldInject completion:completion];
    } else if ([self.state isEqualToString:@"idle"]) {
        self.pendingInject = shouldInject;
        NSDictionary *res = [self startRecording];
        NSInteger code = [res[@"ok"] boolValue] ? 200 : 500;
        if (completion) {
            completion(res, code);
        }
    } else {
        if (completion) {
            completion(@{ @"ok": @NO, @"state": self.state ?: @"transcribing", @"error": @"Busy transcribing" }, 409);
        }
    }
}

- (void)appendFormField:(NSString *)name
                  value:(NSString *)value
               boundary:(NSString *)boundary
                 toData:(NSMutableData *)body {
    [body appendData:[[NSString stringWithFormat:@"--%@\r\n", boundary] dataUsingEncoding:NSUTF8StringEncoding]];
    [body appendData:[[NSString stringWithFormat:@"Content-Disposition: form-data; name=\"%@\"\r\n\r\n", name] dataUsingEncoding:NSUTF8StringEncoding]];
    [body appendData:[[NSString stringWithFormat:@"%@\r\n", value] dataUsingEncoding:NSUTF8StringEncoding]];
}

@end
