#import <Foundation/Foundation.h>

@interface LocalHttpServer : NSObject

- (BOOL)startOnLoopbackPort:(uint16_t)port;

@end
