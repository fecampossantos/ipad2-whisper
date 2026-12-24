#import <Foundation/Foundation.h>
#import <signal.h>
#import "LocalHttpServer.h"

int main(int argc, char *argv[]) {
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);

        LocalHttpServer *server = [[LocalHttpServer alloc] init];
        if (![server startOnLoopbackPort:8765]) {
            NSLog(@"[ipadvoiced] Falha ao iniciar em 127.0.0.1:8765");
            return 1;
        }

        NSLog(@"[ipadvoiced] Escutando em 127.0.0.1:8765");
        [[NSRunLoop mainRunLoop] run];
    }
    return 0;
}
