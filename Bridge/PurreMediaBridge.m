#import <AppKit/AppKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

typedef void (*MRRegisterNotificationsFn)(dispatch_queue_t queue);
typedef void (*MRGetNowPlayingInfoFn)(dispatch_queue_t queue, void (^completion)(CFDictionaryRef info));
typedef void (*MRGetIsPlayingFn)(dispatch_queue_t queue, void (^completion)(Boolean isPlaying));
typedef void (*MRGetPIDFn)(dispatch_queue_t queue, void (^completion)(int pid));
typedef Boolean (*MRSendCommandFn)(int command, id userInfo);

enum {
    kPurreMRPlay = 0,
    kPurreMRPause = 1,
    kPurreMRTogglePlayPause = 2,
};

static MRRegisterNotificationsFn sRegisterNotifications = NULL;
static MRGetNowPlayingInfoFn sGetNowPlayingInfo = NULL;
static MRGetIsPlayingFn sGetIsPlaying = NULL;
static MRGetPIDFn sGetPID = NULL;
static MRSendCommandFn sSendCommand = NULL;

static NSString *sNotifInfoDidChange = nil;
static NSString *sNotifIsPlayingDidChange = nil;
static NSString *sNotifAppDidChange = nil;
static NSString *sKeyAppPID = nil;
static NSString *sKeyTitle = nil;
static NSString *sKeyArtist = nil;
static NSString *sKeyAlbum = nil;
static NSString *sKeyDuration = nil;
static NSString *sKeyElapsedTime = nil;
static NSString *sKeyTimestamp = nil;
static NSString *sKeyPlaybackRate = nil;

static pid_t sParentPID = 0;
static dispatch_source_t sParentWatchdog = NULL;
static dispatch_source_t sStdinSource = NULL;
static NSMutableData *sStdinBuffer = nil;
static dispatch_block_t sDebounceBlock = NULL;

static NSString *loadCFStringSymbol(void *handle, const char *symbolName) {
    CFStringRef *ptr = (CFStringRef *)dlsym(handle, symbolName);
    if (ptr == NULL || *ptr == NULL) {
        return nil;
    }
    return (__bridge NSString *)(*ptr);
}

static void emitJSON(NSDictionary *payload) {
    NSError *error = nil;
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&error];
    if (!jsonData) {
        return;
    }
    NSString *jsonString = [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding];
    if (!jsonString) {
        return;
    }
    fprintf(stdout, "%s\n", [jsonString UTF8String]);
    fflush(stdout);
}

static id sanitizedDouble(id rawValue) {
    if (rawValue == nil || rawValue == [NSNull null]) {
        return [NSNull null];
    }
    double val = [rawValue doubleValue];
    if (isnan(val) || isinf(val)) {
        return [NSNull null];
    }
    return @(val);
}

static void emitSnapshot(NSDictionary *info, BOOL isPlaying, int pid) {
    NSString *bundleID = nil;
    if (pid > 0) {
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        bundleID = app.bundleIdentifier;
    }

    if (info == nil || info.count == 0) {
        emitJSON(@{
            @"type": @"snapshot",
            @"active": @NO,
            @"bundleIdentifier": bundleID ?: [NSNull null],
            @"pid": @(pid),
            @"isPlaying": isPlaying ? @YES : @NO,
        });
        return;
    }

    NSString *title = sKeyTitle ? info[sKeyTitle] : nil;
    NSString *artist = sKeyArtist ? info[sKeyArtist] : nil;
    NSString *album = sKeyAlbum ? info[sKeyAlbum] : nil;
    id duration = sKeyDuration ? sanitizedDouble(info[sKeyDuration]) : [NSNull null];
    id elapsed = sKeyElapsedTime ? sanitizedDouble(info[sKeyElapsedTime]) : [NSNull null];
    id rate = sKeyPlaybackRate ? sanitizedDouble(info[sKeyPlaybackRate]) : [NSNull null];

    id timestampEpoch = [NSNull null];
    if (sKeyTimestamp != nil && [info[sKeyTimestamp] isKindOfClass:[NSDate class]]) {
        NSTimeInterval ts = [(NSDate *)info[sKeyTimestamp] timeIntervalSince1970];
        if (!isnan(ts) && !isinf(ts)) {
            timestampEpoch = @(ts);
        }
    }

    // Intentionally omit kMRMediaRemoteNowPlayingInfoArtworkData to keep IPC messages tiny (<300 bytes).
    NSDictionary *payload = @{
        @"type": @"snapshot",
        @"active": (title != nil && [title isKindOfClass:[NSString class]] && title.length > 0) ? @YES : @NO,
        @"bundleIdentifier": bundleID ?: [NSNull null],
        @"pid": @(pid),
        @"isPlaying": isPlaying ? @YES : @NO,
        @"playbackRate": rate,
        @"title": [title isKindOfClass:[NSString class]] ? title : [NSNull null],
        @"artist": [artist isKindOfClass:[NSString class]] ? artist : [NSNull null],
        @"album": [album isKindOfClass:[NSString class]] ? album : [NSNull null],
        @"duration": duration,
        @"elapsedTime": elapsed,
        @"timestamp": timestampEpoch,
    };
    emitJSON(payload);
}

static void fetchAndEmit(int hintPID) {
    dispatch_queue_t q = dispatch_get_main_queue();
    sGetNowPlayingInfo(q, ^(CFDictionaryRef rawInfo) {
        @autoreleasepool {
            NSDictionary *copiedInfo = rawInfo ? [(__bridge NSDictionary *)rawInfo copy] : nil;
            sGetIsPlaying(q, ^(Boolean isPlaying) {
                if (hintPID > 0) {
                    emitSnapshot(copiedInfo, isPlaying, hintPID);
                } else {
                    sGetPID(q, ^(int fetchedPID) {
                        @autoreleasepool {
                            emitSnapshot(copiedInfo, isPlaying, fetchedPID);
                        }
                    });
                }
            });
        }
    });
}

static void handleCommandLine(NSString *rawLine) {
    NSString *cmd = [rawLine stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (cmd.length == 0) {
        return;
    }
    if ([cmd isEqualToString:@"toggle"]) {
        if (sSendCommand) sSendCommand(kPurreMRTogglePlayPause, nil);
    } else if ([cmd isEqualToString:@"play"]) {
        if (sSendCommand) sSendCommand(kPurreMRPlay, nil);
    } else if ([cmd isEqualToString:@"pause"]) {
        if (sSendCommand) sSendCommand(kPurreMRPause, nil);
    } else if ([cmd isEqualToString:@"refresh"]) {
        fetchAndEmit(0);
    } else if ([cmd isEqualToString:@"quit"]) {
        _exit(0);
    }
}

static void installStdinReader(void) {
    sStdinBuffer = [[NSMutableData alloc] init];
    int flags = fcntl(STDIN_FILENO, F_GETFL, 0);
    if (flags >= 0) {
        fcntl(STDIN_FILENO, F_SETFL, flags | O_NONBLOCK);
    }

    sStdinSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, STDIN_FILENO, 0, dispatch_get_main_queue());
    if (!sStdinSource) return;

    dispatch_source_set_event_handler(sStdinSource, ^{
        @autoreleasepool {
            char buf[512];
            while (1) {
                ssize_t n = read(STDIN_FILENO, buf, sizeof(buf));
                if (n > 0) {
                    [sStdinBuffer appendBytes:buf length:(NSUInteger)n];
                    continue;
                }
                if (n == 0) {
                    // Parent closed pipe; terminate immediately without leaving an orphan helper.
                    _exit(0);
                }
                if (errno == EAGAIN || errno == EWOULDBLOCK) break;
                if (errno == EINTR) continue;
                _exit(0);
            }

            while (1) {
                const char *bytes = (const char *)[sStdinBuffer bytes];
                NSUInteger len = [sStdinBuffer length];
                NSUInteger nl = 0;
                while (nl < len && bytes[nl] != '\n') nl++;
                if (nl >= len) break;

                NSString *line = [[NSString alloc] initWithBytes:bytes length:nl encoding:NSUTF8StringEncoding];
                [sStdinBuffer replaceBytesInRange:NSMakeRange(0, nl + 1) withBytes:NULL length:0];
                if (line) {
                    handleCommandLine(line);
                }
            }
        }
    });
    dispatch_resume(sStdinSource);
}

static void installParentWatchdog(void) {
    sParentPID = getppid();
    sParentWatchdog = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    if (!sParentWatchdog) return;
    dispatch_source_set_timer(
        sParentWatchdog,
        dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
        2 * NSEC_PER_SEC,
        500 * NSEC_PER_MSEC
    );
    dispatch_source_set_event_handler(sParentWatchdog, ^{
        pid_t currentParent = getppid();
        if (currentParent <= 1 || (sParentPID > 1 && currentParent != sParentPID)) {
            _exit(0);
        }
    });
    dispatch_resume(sParentWatchdog);
}

__attribute__((visibility("default")))
void purre_bridge_bootstrap(void) {
    void *handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
    if (!handle) {
        fprintf(stderr, "PurreMediaBridge: failed to dlopen MediaRemote.framework\n");
        fflush(stderr);
        _exit(2);
    }

    sRegisterNotifications = (MRRegisterNotificationsFn)dlsym(handle, "MRMediaRemoteRegisterForNowPlayingNotifications");
    sGetNowPlayingInfo = (MRGetNowPlayingInfoFn)dlsym(handle, "MRMediaRemoteGetNowPlayingInfo");
    sGetIsPlaying = (MRGetIsPlayingFn)dlsym(handle, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    sGetPID = (MRGetPIDFn)dlsym(handle, "MRMediaRemoteGetNowPlayingApplicationPID");
    sSendCommand = (MRSendCommandFn)dlsym(handle, "MRMediaRemoteSendCommand");

    if (!sRegisterNotifications || !sGetNowPlayingInfo || !sGetIsPlaying || !sGetPID) {
        fprintf(stderr, "PurreMediaBridge: missing required MediaRemote symbols\n");
        fflush(stderr);
        _exit(3);
    }

    sNotifInfoDidChange = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingInfoDidChangeNotification");
    sNotifIsPlayingDidChange = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification");
    sNotifAppDidChange = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingApplicationDidChangeNotification");
    sKeyAppPID = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingApplicationPIDUserInfoKey");
    sKeyTitle = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingInfoTitle");
    sKeyArtist = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingInfoArtist");
    sKeyAlbum = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingInfoAlbum");
    sKeyDuration = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingInfoDuration");
    sKeyElapsedTime = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingInfoElapsedTime");
    sKeyTimestamp = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingInfoTimestamp");
    sKeyPlaybackRate = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingInfoPlaybackRate");
}

__attribute__((visibility("default")))
void purre_bridge_run(void) {
    @autoreleasepool {
        installParentWatchdog();
        installStdinReader();

        sRegisterNotifications(dispatch_get_main_queue());

        void (^scheduleFetch)(NSNotification *) = ^(NSNotification *note) {
            if (sDebounceBlock) {
                dispatch_block_cancel(sDebounceBlock);
            }
            int pid = 0;
            if (sKeyAppPID && note.userInfo[sKeyAppPID] != nil) {
                pid = [note.userInfo[sKeyAppPID] intValue];
            }
            sDebounceBlock = dispatch_block_create(0, ^{
                fetchAndEmit(pid);
            });
            dispatch_after(
                dispatch_time(DISPATCH_TIME_NOW, (int64_t)(50 * NSEC_PER_MSEC)),
                dispatch_get_main_queue(),
                sDebounceBlock
            );
        };

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        if (sNotifInfoDidChange) {
            [nc addObserverForName:sNotifInfoDidChange object:nil queue:[NSOperationQueue mainQueue] usingBlock:scheduleFetch];
        }
        if (sNotifIsPlayingDidChange) {
            [nc addObserverForName:sNotifIsPlayingDidChange object:nil queue:[NSOperationQueue mainQueue] usingBlock:scheduleFetch];
        }
        if (sNotifAppDidChange) {
            [nc addObserverForName:sNotifAppDidChange object:nil queue:[NSOperationQueue mainQueue] usingBlock:scheduleFetch];
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            fetchAndEmit(0);
        });

        CFRunLoopRun();
    }
}
