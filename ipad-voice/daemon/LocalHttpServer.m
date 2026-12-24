#import "LocalHttpServer.h"
#import "VoiceRecorderService.h"
#import <arpa/inet.h>
#import <netinet/in.h>
#import <sys/socket.h>
#import <unistd.h>

@interface LocalHttpServer ()
@property (nonatomic, assign) int serverFd;
@property (nonatomic, strong) dispatch_source_t acceptSource;
@end

@implementation LocalHttpServer

- (BOOL)startOnLoopbackPort:(uint16_t)port {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        return NO;
    }

    int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);

    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        close(fd);
        return NO;
    }

    if (listen(fd, 8) < 0) {
        close(fd);
        return NO;
    }

    self.serverFd = fd;
    self.acceptSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, fd, 0, dispatch_get_main_queue());
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(self.acceptSource, ^{
        [weakSelf acceptPendingClient];
    });
    dispatch_resume(self.acceptSource);
    return YES;
}

- (void)acceptPendingClient {
    struct sockaddr_in clientAddr;
    socklen_t clientLen = sizeof(clientAddr);
    int clientFd = accept(self.serverFd, (struct sockaddr *)&clientAddr, &clientLen);
    if (clientFd < 0) {
        return;
    }

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        char buffer[2048];
        ssize_t n = recv(clientFd, buffer, sizeof(buffer) - 1, 0);
        if (n <= 0) {
            close(clientFd);
            return;
        }
        buffer[n] = '\0';
        NSString *rawReq = [NSString stringWithUTF8String:buffer];
        if (!rawReq) {
            close(clientFd);
            return;
        }
        NSString *firstLine = [[rawReq componentsSeparatedByString:@"\r\n"] firstObject] ?: @"";
        NSArray *tokens = [firstLine componentsSeparatedByString:@" "];
        if (tokens.count < 2) {
            close(clientFd);
            return;
        }
        NSString *method = tokens[0];
        NSString *target = tokens[1];

        dispatch_async(dispatch_get_main_queue(), ^{
            [self routeMethod:method target:target clientFd:clientFd];
        });
    });
}

- (void)routeMethod:(NSString *)method target:(NSString *)target clientFd:(int)clientFd {
    if ([method isEqualToString:@"OPTIONS"]) {
        [self sendEmptyNoContentToFd:clientFd];
        return;
    }

    BOOL shouldInject = ([target rangeOfString:@"inject=1"].location != NSNotFound);
    NSString *path = [[target componentsSeparatedByString:@"?"] firstObject] ?: @"/";
    VoiceRecorderService *svc = [VoiceRecorderService sharedService];

    if ([method isEqualToString:@"GET"] && [path isEqualToString:@"/status"]) {
        [self sendJson:[svc currentStatusDictionary] status:200 toFd:clientFd];
        return;
    }

    if ([method isEqualToString:@"POST"] && [path isEqualToString:@"/start"]) {
        NSDictionary *res = [svc startRecording];
        [self sendJson:res status:([res[@"ok"] boolValue] ? 200 : 500) toFd:clientFd];
        return;
    }

    if ([method isEqualToString:@"POST"] && [path isEqualToString:@"/stop"]) {
        [svc stopAndTranscribeWithInject:shouldInject completion:^(NSDictionary *resp, NSInteger code) {
            [self sendJson:resp status:code toFd:clientFd];
        }];
        return;
    }

    if ([method isEqualToString:@"POST"] && [path isEqualToString:@"/toggle"]) {
        [svc toggleWithInject:shouldInject completion:^(NSDictionary *resp, NSInteger code) {
            [self sendJson:resp status:code toFd:clientFd];
        }];
        return;
    }

    [self sendJson:@{ @"ok": @NO, @"error": @"Not found" } status:404 toFd:clientFd];
}

- (void)sendEmptyNoContentToFd:(int)clientFd {
    NSString *headers =
        @"HTTP/1.1 204 No Content\r\n"
         "Access-Control-Allow-Origin: *\r\n"
         "Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n"
         "Access-Control-Allow-Headers: Content-Type\r\n"
         "Connection: close\r\n\r\n";
    NSData *out = [headers dataUsingEncoding:NSUTF8StringEncoding];
    send(clientFd, out.bytes, out.length, 0);
    close(clientFd);
}

- (void)sendJson:(NSDictionary *)dict status:(NSInteger)status toFd:(int)clientFd {
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:(dict ?: @{}) options:0 error:nil] ?: [NSData data];
    NSString *reason = (status == 200) ? @"OK" : @"Error";
    NSString *header = [NSString stringWithFormat:
        @"HTTP/1.1 %ld %@\r\n"
         "Content-Type: application/json; charset=utf-8\r\n"
         "Content-Length: %lu\r\n"
         "Access-Control-Allow-Origin: *\r\n"
         "Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n"
         "Access-Control-Allow-Headers: Content-Type\r\n"
         "Connection: close\r\n\r\n",
        (long)status, reason, (unsigned long)jsonData.length];

    NSMutableData *packet = [NSMutableData dataWithData:[header dataUsingEncoding:NSUTF8StringEncoding]];
    [packet appendData:jsonData];
    send(clientFd, packet.bytes, packet.length, 0);
    close(clientFd);
}

@end
