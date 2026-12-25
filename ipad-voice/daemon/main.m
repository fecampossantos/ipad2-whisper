#import <Foundation/Foundation.h>
#import <signal.h>
#import "LocalHttpServer.h"

int main(int argc, char *argv[]) {
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);

        LocalHttpServer *server = [[LocalHttpServer alloc] init];
        if (![server startOnLoopbackPort:8765]) {
            NSLog(@"[ipadvoiced] Failed to bind on 127.0.0.1:8765");
            return 1;
        }

        NSLog(@"[ipadvoiced] Listening on 127.0.0.1:8765");
        [[NSRunLoop mainRunLoop] run];
    }
    return 0;
}
