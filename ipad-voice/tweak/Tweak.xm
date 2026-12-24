#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>

static NSString *const kResultFilePath = @"/tmp/ipadvoice_result.txt";
static NSString *const kToggleEndpoint = @"http://127.0.0.1:8765/toggle?inject=1";
static NSInteger const kMicButtonTag = 9358765;

@interface UIKeyboardImpl : UIView
+ (instancetype)activeInstance;
+ (instancetype)sharedInstance;
- (id)delegate;
- (void)insertText:(NSString *)text;
- (void)addInputString:(NSString *)text;
@end

@interface UIKeyboardLayoutStar : UIView
@end

static void TriggerLocalVoiceToggle(void) {
    NSURL *url = [NSURL URLWithString:kToggleEndpoint];
    if (!url) {
        return;
    }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url
                                                       cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                   timeoutInterval:70.0];
    req.HTTPMethod = @"POST";
    [[[NSURLSession sharedSession] dataTaskWithRequest:req
                                     completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
                                         (void)data;
                                         (void)resp;
                                         (void)err;
                                     }] resume];
}

/* =========================================================================
 * Banner visual (HUD) e integracao Activator no SpringBoard
 * ========================================================================= */
@interface VoiceKeyHudController : NSObject
@property (nonatomic, strong) UIWindow *hudWindow;
@property (nonatomic, strong) UIButton *pillButton;
@property (nonatomic, strong) NSTimer *hideTimer;
+ (instancetype)sharedHud;
- (void)showMessage:(NSString *)text background:(UIColor *)bg autoHideAfter:(NSTimeInterval)seconds;
- (void)hideNow;
@end

@implementation VoiceKeyHudController

+ (instancetype)sharedHud {
    static VoiceKeyHudController *shared = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [[VoiceKeyHudController alloc] init];
    });
    return shared;
}

- (void)ensureWindow {
    if (self.hudWindow) {
        return;
    }
    CGRect screenBounds = [UIScreen mainScreen].bounds;
    CGFloat width = 340.0;
    CGFloat height = 42.0;
    CGRect frame = CGRectMake((screenBounds.size.width - width) / 2.0, 28.0, width, height);

    self.hudWindow = [[UIWindow alloc] initWithFrame:frame];
    self.hudWindow.windowLevel = UIWindowLevelStatusBar + 50.0;
    self.hudWindow.backgroundColor = [UIColor clearColor];
    self.hudWindow.hidden = YES;

    UIViewController *rootVC = [[UIViewController alloc] init];
    rootVC.view.frame = CGRectMake(0, 0, width, height);
    rootVC.view.backgroundColor = [UIColor clearColor];

    self.pillButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.pillButton.frame = rootVC.view.bounds;
    self.pillButton.layer.cornerRadius = 21.0;
    self.pillButton.layer.masksToBounds = YES;
    self.pillButton.titleLabel.font = [UIFont boldSystemFontOfSize:14.0];
    [self.pillButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [self.pillButton addTarget:self action:@selector(handlePillTap) forControlEvents:UIControlEventTouchUpInside];

    [rootVC.view addSubview:self.pillButton];
    self.hudWindow.rootViewController = rootVC;
}

- (void)handlePillTap {
    TriggerLocalVoiceToggle();
}

- (void)showMessage:(NSString *)text background:(UIColor *)bg autoHideAfter:(NSTimeInterval)seconds {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self ensureWindow];
        [self.hideTimer invalidate];
        self.hideTimer = nil;

        CGRect screenBounds = [UIScreen mainScreen].bounds;
        CGFloat width = 340.0;
        self.hudWindow.frame = CGRectMake((screenBounds.size.width - width) / 2.0, 28.0, width, 42.0);

        self.pillButton.backgroundColor = bg;
        [self.pillButton setTitle:text forState:UIControlStateNormal];
        self.hudWindow.hidden = NO;

        if (seconds > 0.0) {
            self.hideTimer = [NSTimer scheduledTimerWithTimeInterval:seconds
                                                              target:self
                                                            selector:@selector(hideNow)
                                                            userInfo:nil
                                                             repeats:NO];
        }
    });
}

- (void)hideNow {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.hideTimer invalidate];
        self.hideTimer = nil;
        if (self.hudWindow) {
            self.hudWindow.hidden = YES;
        }
    });
}

@end

@interface VoiceKeyActivatorListener : NSObject
@end

@implementation VoiceKeyActivatorListener

- (void)activator:(id)activator receiveEvent:(id)event {
    TriggerLocalVoiceToggle();
    if ([event respondsToSelector:@selector(setHandled:)]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(event, @selector(setHandled:), YES);
    }
}

- (NSString *)activator:(id)activator requiresLocalizedTitleForListenerName:(NSString *)listenerName {
    return @"Ditado por Voz (Whisper)";
}

- (NSString *)activator:(id)activator requiresLocalizedDescriptionForListenerName:(NSString *)listenerName {
    return @"Inicia ou finaliza o ditado por voz usando o microfone do iPad";
}

@end

/* =========================================================================
 * Callbacks de notificacoes Darwin
 * ========================================================================= */
static void OnRecordingStarted(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    [[VoiceKeyHudController sharedHud] showMessage:@"● Ouvindo... (toque para concluir)"
                                        background:[UIColor colorWithRed:0.78 green:0.16 blue:0.18 alpha:0.95]
                                     autoHideAfter:0.0];
}

static void OnTranscribing(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    [[VoiceKeyHudController sharedHud] showMessage:@"Transcrevendo fala..."
                                        background:[UIColor colorWithRed:0.13 green:0.35 blue:0.78 alpha:0.95]
                                     autoHideAfter:0.0];
}

static void OnIdle(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    [[VoiceKeyHudController sharedHud] hideNow];
}

static void OnError(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    [[VoiceKeyHudController sharedHud] showMessage:@"Falha ao transcrever audio"
                                        background:[UIColor colorWithRed:0.45 green:0.14 blue:0.16 alpha:0.95]
                                     autoHideAfter:2.4];
}

static void OnResultReadySpringBoard(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *text = [NSString stringWithContentsOfFile:kResultFilePath encoding:NSUTF8StringEncoding error:nil];
        if (text.length > 0) {
            [UIPasteboard generalPasteboard].string = text;
        }
        [[VoiceKeyHudController sharedHud] showMessage:@"✓ Ditado pronto (copiado)"
                                            background:[UIColor colorWithRed:0.09 green:0.48 blue:0.34 alpha:0.95]
                                         autoHideAfter:1.8];
    });
}

static void OnResultReadyApp(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIApplication *app = [UIApplication sharedApplication];
        if (!app || app.applicationState != UIApplicationStateActive) {
            return;
        }
        NSString *text = [NSString stringWithContentsOfFile:kResultFilePath encoding:NSUTF8StringEncoding error:nil];
        if (text.length == 0) {
            return;
        }

        Class kbClass = NSClassFromString(@"UIKeyboardImpl");
        if (!kbClass) {
            return;
        }
        UIKeyboardImpl *kb = [kbClass respondsToSelector:@selector(activeInstance)] ? [kbClass activeInstance] : nil;
        if (!kb && [kbClass respondsToSelector:@selector(sharedInstance)]) {
            kb = [kbClass sharedInstance];
        }
        if (!kb || ![kb respondsToSelector:@selector(delegate)] || ![kb delegate]) {
            return;
        }

        NSString *toInsert = [text hasSuffix:@" "] ? text : [text stringByAppendingString:@" "];
        if ([kb respondsToSelector:@selector(insertText:)]) {
            [kb insertText:toInsert];
        } else if ([kb respondsToSelector:@selector(addInputString:)]) {
            [kb addInputString:toInsert];
        }
    });
}

/* =========================================================================
 * Botao de Ditado e toque longo na barra de espaco no teclado do iOS 9
 * ========================================================================= */
%hook UIKeyboardLayoutStar

- (void)didMoveToWindow {
    %orig;
    if (!self.window) {
        return;
    }

    if (![self viewWithTag:kMicButtonTag]) {
        UIButton *micBtn = [UIButton buttonWithType:UIButtonTypeCustom];
        micBtn.tag = kMicButtonTag;
        micBtn.frame = CGRectMake(self.bounds.size.width - 96.0, 6.0, 88.0, 32.0);
        micBtn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleBottomMargin;
        micBtn.backgroundColor = [UIColor colorWithRed:0.12 green:0.15 blue:0.22 alpha:0.92];
        micBtn.layer.cornerRadius = 10.0;
        micBtn.titleLabel.font = [UIFont boldSystemFontOfSize:13.0];
        [micBtn setTitle:@"🎤 Ditado" forState:UIControlStateNormal];
        [micBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        [micBtn addTarget:self action:@selector(voiceKey9_handleMicButtonTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:micBtn];

        UILongPressGestureRecognizer *spaceHold = [[UILongPressGestureRecognizer alloc]
            initWithTarget:self
                    action:@selector(voiceKey9_handleSpaceLongPress:)];
        spaceHold.minimumPressDuration = 0.6;
        spaceHold.cancelsTouchesInView = NO;
        [self addGestureRecognizer:spaceHold];
    }
}

%new
- (void)voiceKey9_handleMicButtonTap {
    TriggerLocalVoiceToggle();
}

%new
- (void)voiceKey9_handleSpaceLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) {
        return;
    }
    CGPoint pt = [gesture locationInView:self];
    CGSize sz = self.bounds.size;
    BOOL isBottomRow = (pt.y >= sz.height * 0.74);
    BOOL isCenterZone = (pt.x >= sz.width * 0.25 && pt.x <= sz.width * 0.75);
    if (isBottomRow && isCenterZone) {
        TriggerLocalVoiceToggle();
    }
}

%end

%ctor {
    @autoreleasepool {
        NSString *bundleId = [[NSBundle mainBundle] bundleIdentifier] ?: @"";
        CFNotificationCenterRef darwin = CFNotificationCenterGetDarwinNotifyCenter();

        if ([bundleId isEqualToString:@"com.apple.springboard"]) {
            CFNotificationCenterAddObserver(darwin, NULL, OnRecordingStarted, CFSTR("org.ipad2whisper.voice.recording_started"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
            CFNotificationCenterAddObserver(darwin, NULL, OnTranscribing, CFSTR("org.ipad2whisper.voice.transcribing"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
            CFNotificationCenterAddObserver(darwin, NULL, OnIdle, CFSTR("org.ipad2whisper.voice.idle"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
            CFNotificationCenterAddObserver(darwin, NULL, OnError, CFSTR("org.ipad2whisper.voice.error"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
            CFNotificationCenterAddObserver(darwin, NULL, OnResultReadySpringBoard, CFSTR("org.ipad2whisper.voice.result_ready"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);

            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                Class activatorCls = NSClassFromString(@"LAActivator");
                if (activatorCls && [activatorCls respondsToSelector:@selector(sharedInstance)]) {
                    id sharedActivator = ((id (*)(id, SEL))objc_msgSend)(activatorCls, @selector(sharedInstance));
                    static VoiceKeyActivatorListener *listener = nil;
                    listener = [[VoiceKeyActivatorListener alloc] init];
                    SEL regSel = NSSelectorFromString(@"registerListener:forName:");
                    if ([sharedActivator respondsToSelector:regSel]) {
                        ((void (*)(id, SEL, id, NSString *))objc_msgSend)(sharedActivator, regSel, listener, @"org.ipad2whisper.voice.toggle");
                    }
                }
            });
        } else {
            CFNotificationCenterAddObserver(darwin, NULL, OnResultReadyApp, CFSTR("org.ipad2whisper.voice.result_ready"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        }
    }
}
