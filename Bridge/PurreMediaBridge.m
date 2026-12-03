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
typedef void (^MRListCompletion)(NSArray *items, CFErrorRef error);
typedef void (*MRGetClientsFn)(dispatch_queue_t queue, MRListCompletion completion);
typedef void (*MRGetActiveClientFn)(id origin, dispatch_queue_t queue, void (^completion)(id client, CFErrorRef error));
typedef void (*MRGetPlayersFn)(id client, id origin, dispatch_queue_t queue, MRListCompletion completion);
typedef CFTypeRef (*MRCreatePathFn)(id origin, id client, id player);
typedef id (*MRGetOriginFn)(void);
typedef id (*MRGetClientFn)(id path);
typedef pid_t (*MRGetClientPIDFn)(id client);
typedef CFStringRef (*MRGetClientBundleIDFn)(id client);
typedef Boolean (*MRIsResolvedFn)(id path);
typedef void (*MRGetInfoFn)(id path, Boolean artwork, dispatch_queue_t queue, void (^completion)(CFDictionaryRef));
typedef void (*MRGetStateFn)(id path, dispatch_queue_t queue, void (^completion)(uint32_t state));
typedef Boolean (*MRSendToPlayerFn)(uint32_t command, CFDictionaryRef options, id path, uint32_t flags,
                                    dispatch_queue_t queue, void (^completion)(uint32_t error, CFArrayRef statuses));
typedef void (*MRSetOverrideEnabledFn)(Boolean enabled);
typedef void (*MRSetOverriddenAppFn)(CFStringRef displayID);

enum {
    kPurreMRPlay = 0,
    kPurreMRPause = 1,
    kPurreMRTogglePlayPause = 2,
    kPurreMRNextTrack = 4,
    kPurreMRPreviousTrack = 5,
};

enum {
    kPurrePlaybackStatePlaying = 1,
    kPurreCommandStatusNotSupported = 404,
};

static MRRegisterNotificationsFn sRegisterNotifications = NULL;
static MRGetClientsFn sGetClients = NULL;
static MRGetActiveClientFn sGetActiveClient = NULL;
static MRGetPlayersFn sGetPlayers = NULL;
static MRCreatePathFn sCreatePath = NULL;
static MRGetOriginFn sGetLocalOrigin = NULL;
static MRGetClientFn sGetClient = NULL;
static MRGetClientPIDFn sGetClientPID = NULL;
static MRGetClientBundleIDFn sGetClientBundleID = NULL;
static MRIsResolvedFn sIsResolved = NULL;
static MRGetInfoFn sGetInfo = NULL;
static MRGetStateFn sGetState = NULL;
static MRSendToPlayerFn sSendToPlayer = NULL;
static MRSetOverrideEnabledFn sSetOverrideEnabled = NULL;
static MRSetOverriddenAppFn sSetOverriddenApp = NULL;

static NSSet<NSString *> *sEnabledBundles = nil;
static NSArray<NSString *> *sWatchedBundlesOrder = nil;
static id sDisplayedPath = nil;
static NSMutableDictionary<NSString *, id> *sCachedPathsByBundle = nil;
static NSUInteger sFetchGeneration = 0;

static NSMutableArray<NSDictionary *> *sPendingCommands = nil;
static BOOL sCommandInFlight = NO;

static NSString *sNotifInfoDidChange = nil;
static NSString *sNotifIsPlayingDidChange = nil;
static NSString *sNotifAppDidChange = nil;
static NSString *sNotifPlayerInfoDidChange = nil;
static NSString *sNotifPlayerStateDidChange = nil;
static NSString *sNotifPlayerIsPlayingDidChange = nil;
static NSString *sKeyAppPID = nil;
static NSString *sKeyTitle = nil;
static NSString *sKeyArtist = nil;
static NSString *sKeyAlbum = nil;
static NSString *sKeyDuration = nil;
static NSString *sKeyElapsedTime = nil;
static NSString *sKeyTimestamp = nil;
static NSString *sKeyPlaybackRate = nil;
static NSString *sKeyStoreIdentifier = nil;
static NSString *sKeySubscriptionIdentifier = nil;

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

static NSString *bundleIDForClient(id client, pid_t *outPID) {
    if (!client) {
        if (outPID) *outPID = 0;
        return nil;
    }
    pid_t pid = sGetClientPID(client);
    if (outPID) *outPID = pid;
    if (pid > 0) {
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        if (app.bundleIdentifier.length > 0) {
            return app.bundleIdentifier;
        }
    }
    if (sGetClientBundleID) {
        CFStringRef rawBundle = sGetClientBundleID(client);
        if (rawBundle) {
            return (__bridge NSString *)rawBundle;
        }
    }
    return nil;
}

static NSString *bundleIDForPath(id path, pid_t *outPID) {
    if (!path || !sIsResolved(path)) {
        if (outPID) *outPID = 0;
        return nil;
    }
    id client = sGetClient(path);
    return bundleIDForClient(client, outPID);
}

static void emitSnapshot(NSDictionary *info, BOOL isPlaying, int pid, NSString *bundleID, NSArray<NSString *> *playingBundles) {
    if (bundleID.length == 0 && pid > 0) {
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        bundleID = app.bundleIdentifier;
    }

    NSArray<NSString *> *safePlayingBundles = playingBundles ?: @[];

    if (info == nil || info.count == 0) {
        emitJSON(@{
            @"type": @"snapshot",
            @"active": @NO,
            @"bundleIdentifier": bundleID ?: [NSNull null],
            @"pid": @(pid),
            @"isPlaying": isPlaying ? @YES : @NO,
            @"playingBundles": safePlayingBundles,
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

    id externalTrackID = [NSNull null];
    id rawTrackID = (sKeyStoreIdentifier ? info[sKeyStoreIdentifier] : nil)
        ?: (sKeySubscriptionIdentifier ? info[sKeySubscriptionIdentifier] : nil);
    if ([rawTrackID isKindOfClass:[NSNumber class]]) {
        long long num = [(NSNumber *)rawTrackID longLongValue];
        if (num > 0) {
            externalTrackID = [NSString stringWithFormat:@"%lld", num];
        }
    } else if ([rawTrackID isKindOfClass:[NSString class]] && [(NSString *)rawTrackID length] > 0) {
        externalTrackID = rawTrackID;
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
        @"externalTrackID": externalTrackID,
        @"playingBundles": safePlayingBundles,
    };
    emitJSON(payload);
}

static void fetchAndEmit(int hintPID) {
    if (sEnabledBundles == nil) {
        return;
    }
    NSUInteger generation = ++sFetchGeneration;
    dispatch_queue_t q = dispatch_get_main_queue();
    id origin = sGetLocalOrigin();
    NSSet<NSString *> *watched = [sEnabledBundles copy];
    NSArray<NSString *> *watchedOrder = [sWatchedBundlesOrder copy] ?: @[];

    sGetClients(q, ^(NSArray *clients, CFErrorRef error) {
        if (error || generation != sFetchGeneration) return;

        dispatch_group_t pending = dispatch_group_create();
        NSMutableDictionary<NSString *, id> *latestPaths = [NSMutableDictionary dictionary];
        NSMutableSet<NSString *> *playingBundles = [NSMutableSet set];
        __block id selected = nil;
        __block int bestScore = -1;
        __block BOOL selectedPlaying = NO;

        for (id client in clients) {
            pid_t pid = 0;
            NSString *bundle = bundleIDForClient(client, &pid);
            if (bundle.length == 0 || ![watched containsObject:bundle]) {
                continue;
            }
            NSUInteger idx = [watchedOrder indexOfObject:bundle];
            int priorityRank = (idx != NSNotFound) ? (int)(watchedOrder.count - idx) : 0;

            dispatch_group_enter(pending);
            sGetPlayers(client, origin, q, ^(NSArray *players, CFErrorRef playerErr) {
                if (!playerErr) {
                    for (id player in players) {
                        id path = CFBridgingRelease(sCreatePath(origin, client, player));
                        if (!path || !sIsResolved(path)) continue;

                        dispatch_group_enter(pending);
                        sGetState(path, q, ^(uint32_t state) {
                            BOOL isPlaying = (state == kPurrePlaybackStatePlaying);
                            if (isPlaying) {
                                [playingBundles addObject:bundle];
                            }
                            if (!latestPaths[bundle] || isPlaying) {
                                latestPaths[bundle] = path;
                            }
                            // Any playing source always beats paused sources.
                            // When multiple sources play simultaneously, strictly honor user priority order.
                            // When all watched sources are paused, keep the currently displayed/recently updated source.
                            int score;
                            if (isPlaying) {
                                score = 100000 + priorityRank * 100 + ([path isEqual:sDisplayedPath] ? 1 : 0);
                            } else {
                                score = ([path isEqual:sDisplayedPath] ? 5000 : 0)
                                      + (pid == hintPID ? 1000 : 0)
                                      + priorityRank;
                            }
                            if (score > bestScore) {
                                bestScore = score;
                                selected = path;
                                selectedPlaying = isPlaying;
                            }
                            dispatch_group_leave(pending);
                        });
                    }
                }
                dispatch_group_leave(pending);
            });
        }

        dispatch_group_notify(pending, q, ^{
            if (generation != sFetchGeneration) return;
            sCachedPathsByBundle = latestPaths;
            NSArray<NSString *> *playingList = [[playingBundles allObjects] sortedArrayUsingSelector:@selector(compare:)];

            if (!selected) {
                pid_t prevPID = 0;
                NSString *prevBundle = bundleIDForPath(sDisplayedPath, &prevPID);
                sDisplayedPath = nil;
                emitSnapshot(nil, NO, prevPID, prevBundle, playingList);
                return;
            }

            sGetInfo(selected, false, q, ^(CFDictionaryRef rawInfo) {
                if (generation != sFetchGeneration) return;
                pid_t pid = 0;
                NSString *bundle = bundleIDForPath(selected, &pid);
                if (bundle.length == 0) return;

                sDisplayedPath = selected;
                emitSnapshot((__bridge NSDictionary *)rawInfo, selectedPlaying, pid, bundle, playingList);
            });
        });
    });
}

// MARK: - Targeted Command Queue (Isolated From Chrome / Non-Targeted Players)

static void drainCommandQueue(void);

static void finishCurrentCommand(BOOL didOverride, NSString *previousBundle, pid_t targetPID) {
    dispatch_queue_t q = dispatch_get_main_queue();

    if (didOverride && sSetOverrideEnabled) {
        if (previousBundle.length > 0 && sSetOverriddenApp) {
            sSetOverriddenApp((__bridge CFStringRef)previousBundle);
        }
        sSetOverrideEnabled(false);
    }

    if (targetPID > 0) {
        dispatch_after(
            dispatch_time(DISPATCH_TIME_NOW, (int64_t)(120 * NSEC_PER_MSEC)),
            q,
            ^{ fetchAndEmit(targetPID); }
        );
    }

    // Brief cooldown before next queued command so mediaremoted finishes settling override state.
    dispatch_after(
        dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30 * NSEC_PER_MSEC)),
        q,
        ^{
            sCommandInFlight = NO;
            drainCommandQueue();
        }
    );
}

static void executeVerifiedSendOnTarget(uint32_t command,
                                        NSString *bundleID,
                                        id targetPath,
                                        pid_t targetPID,
                                        BOOL didOverride,
                                        NSString *previousBundle) {
    dispatch_queue_t q = dispatch_get_main_queue();
    id origin = sGetLocalOrigin();

    // Hard safety invariant: verify mediaremoted's elected target matches `bundleID` before sending!
    // This guarantees we NEVER accidentally pause/resume Chrome or another unselected music app.
    sGetActiveClient(origin, q, ^(id activeClient, CFErrorRef err) {
        NSString *activeBundle = err ? nil : bundleIDForClient(activeClient, NULL);
        if (![activeBundle isEqualToString:bundleID]) {
            finishCurrentCommand(didOverride, previousBundle, 0);
            return;
        }

        sSendToPlayer(command, NULL, targetPath, 0, q, ^(uint32_t sendErr, CFArrayRef statuses) {
            NSArray *arr = (__bridge NSArray *)statuses;
            BOOL unsupported = NO;
            for (id status in arr) {
                if ([status respondsToSelector:@selector(intValue)] && [status intValue] == kPurreCommandStatusNotSupported) {
                    unsupported = YES;
                    break;
                }
            }
            if ((sendErr != 0 || unsupported) && command == kPurreMRTogglePlayPause) {
                sGetState(targetPath, q, ^(uint32_t state) {
                    uint32_t explicitCmd = (state == kPurrePlaybackStatePlaying) ? kPurreMRPause : kPurreMRPlay;
                    sSendToPlayer(explicitCmd, NULL, targetPath, 0, q, ^(uint32_t fbErr, CFArrayRef fbStatuses) {
                        (void)fbErr;
                        (void)fbStatuses;
                        finishCurrentCommand(didOverride, previousBundle, targetPID);
                    });
                });
                return;
            }
            finishCurrentCommand(didOverride, previousBundle, targetPID);
        });
    });
}

static void resolveAndExecuteCommand(uint32_t command, NSString *bundleID) {
    if (bundleID.length == 0 || ![sEnabledBundles containsObject:bundleID]) {
        finishCurrentCommand(NO, nil, 0);
        return;
    }

    dispatch_queue_t q = dispatch_get_main_queue();
    id origin = sGetLocalOrigin();

    void (^proceedWithPath)(id, pid_t) = ^(id targetPath, pid_t targetPID) {
        if (!targetPath || !sIsResolved(targetPath)) {
            finishCurrentCommand(NO, nil, 0);
            return;
        }

        // Check who currently owns system NowPlaying. On macOS 26, mediaremoted routes SendCommand
        // to the active NowPlaying client, so when another app (e.g. Chrome) is active, we temporarily
        // override the active NowPlaying application to `bundleID`, send the command, and restore it.
        sGetActiveClient(origin, q, ^(id currentActive, CFErrorRef err) {
            NSString *prevBundle = err ? nil : bundleIDForClient(currentActive, NULL);
            if ([prevBundle isEqualToString:bundleID]) {
                executeVerifiedSendOnTarget(command, bundleID, targetPath, targetPID, NO, nil);
                return;
            }

            if (!sSetOverrideEnabled || !sSetOverriddenApp) {
                // Cannot safely isolate target from active client; abort rather than hitting Chrome.
                finishCurrentCommand(NO, nil, 0);
                return;
            }

            sSetOverrideEnabled(true);
            sSetOverriddenApp((__bridge CFStringRef)bundleID);

            dispatch_after(
                dispatch_time(DISPATCH_TIME_NOW, (int64_t)(35 * NSEC_PER_MSEC)),
                q,
                ^{
                    executeVerifiedSendOnTarget(command, bundleID, targetPath, targetPID, YES, prevBundle);
                }
            );
        });
    };

    // Fast path: reuse live cached path for `bundleID`.
    id cachedPath = nil;
    pid_t cachedPID = 0;
    if (sDisplayedPath) {
        NSString *displayedBundle = bundleIDForPath(sDisplayedPath, &cachedPID);
        if ([displayedBundle isEqualToString:bundleID]) {
            cachedPath = sDisplayedPath;
        }
    }
    if (!cachedPath && sCachedPathsByBundle[bundleID]) {
        id candidate = sCachedPathsByBundle[bundleID];
        NSString *candidateBundle = bundleIDForPath(candidate, &cachedPID);
        if ([candidateBundle isEqualToString:bundleID]) {
            cachedPath = candidate;
        }
    }
    if (cachedPath && cachedPID > 0 && [NSRunningApplication runningApplicationWithProcessIdentifier:cachedPID] != nil) {
        proceedWithPath(cachedPath, cachedPID);
        return;
    }

    // Slow path: resolve fresh MRPlayerPath strictly for `bundleID`.
    sGetClients(q, ^(NSArray *clients, CFErrorRef error) {
        if (error) {
            finishCurrentCommand(NO, nil, 0);
            return;
        }
        for (id client in clients) {
            pid_t pid = 0;
            NSString *b = bundleIDForClient(client, &pid);
            if (![b isEqualToString:bundleID]) continue;
            sGetPlayers(client, origin, q, ^(NSArray *players, CFErrorRef perr) {
                if (perr || players.count == 0) {
                    finishCurrentCommand(NO, nil, 0);
                    return;
                }
                id path = CFBridgingRelease(sCreatePath(origin, client, players.firstObject));
                proceedWithPath(path, pid);
            });
            return;
        }
        finishCurrentCommand(NO, nil, 0);
    });
}

static void drainCommandQueue(void) {
    if (sCommandInFlight || sPendingCommands.count == 0) {
        return;
    }
    NSDictionary *entry = sPendingCommands.firstObject;
    [sPendingCommands removeObjectAtIndex:0];
    sCommandInFlight = YES;

    uint32_t command = [entry[@"command"] unsignedIntValue];
    NSString *bundleID = entry[@"bundleID"];
    resolveAndExecuteCommand(command, bundleID);
}

static void enqueueTargetedCommand(uint32_t command, NSString *bundleID) {
    if (bundleID.length == 0) return;
    if (sPendingCommands.count >= 8) {
        [sPendingCommands removeObjectAtIndex:0];
    }
    [sPendingCommands addObject:@{@"command": @(command), @"bundleID": bundleID}];
    drainCommandQueue();
}

static void handleCommandLine(NSString *rawLine) {
    NSString *cmd = [rawLine stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (cmd.length == 0) {
        return;
    }

    if ([cmd isEqualToString:@"watch"] || [cmd hasPrefix:@"watch "]) {
        NSMutableSet<NSString *> *bundles = [NSMutableSet set];
        NSMutableArray<NSString *> *ordered = [NSMutableArray array];
        if (cmd.length > 6) {
            NSArray<NSString *> *parts = [[cmd substringFromIndex:6] componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            for (NSString *part in parts) {
                if (part.length > 0 && ![bundles containsObject:part]) {
                    [bundles addObject:part];
                    [ordered addObject:part];
                }
            }
        }
        sEnabledBundles = [bundles copy];
        sWatchedBundlesOrder = [ordered copy];
        fetchAndEmit(0);
    } else if ([cmd hasPrefix:@"toggle "]) {
        NSString *bundleID = [[cmd substringFromIndex:@"toggle ".length]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        enqueueTargetedCommand(kPurreMRTogglePlayPause, bundleID);
    } else if ([cmd hasPrefix:@"previous "]) {
        NSString *bundleID = [[cmd substringFromIndex:@"previous ".length]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        enqueueTargetedCommand(kPurreMRPreviousTrack, bundleID);
    } else if ([cmd hasPrefix:@"next "]) {
        NSString *bundleID = [[cmd substringFromIndex:@"next ".length]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        enqueueTargetedCommand(kPurreMRNextTrack, bundleID);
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
    sGetClients = (MRGetClientsFn)dlsym(handle, "MRMediaRemoteGetNowPlayingClients");
    sGetActiveClient = (MRGetActiveClientFn)dlsym(handle, "MRMediaRemoteGetNowPlayingClientForOrigin");
    sGetPlayers = (MRGetPlayersFn)dlsym(handle, "MRMediaRemoteGetPlayersForClient");
    sCreatePath = (MRCreatePathFn)dlsym(handle, "MRNowPlayingPlayerPathCreate");
    sGetLocalOrigin = (MRGetOriginFn)dlsym(handle, "MRMediaRemoteGetLocalOrigin");
    sGetClient = (MRGetClientFn)dlsym(handle, "MRNowPlayingPlayerPathGetClient");
    sGetClientPID = (MRGetClientPIDFn)dlsym(handle, "MRNowPlayingClientGetProcessIdentifier");
    sGetClientBundleID = (MRGetClientBundleIDFn)dlsym(handle, "MRNowPlayingClientGetBundleIdentifier");
    sIsResolved = (MRIsResolvedFn)dlsym(handle, "MRNowPlayingPlayerPathGetIsResolved");
    sGetInfo = (MRGetInfoFn)dlsym(handle, "MRMediaRemoteGetNowPlayingInfoForPlayer");
    sGetState = (MRGetStateFn)dlsym(handle, "MRMediaRemoteGetPlaybackStateForPlayer");
    sSendToPlayer = (MRSendToPlayerFn)dlsym(handle, "MRMediaRemoteSendCommandToPlayer");
    sSetOverrideEnabled = (MRSetOverrideEnabledFn)dlsym(handle, "MRMediaRemoteSetNowPlayingApplicationOverrideEnabled");
    sSetOverriddenApp = (MRSetOverriddenAppFn)dlsym(handle, "MRMediaRemoteSetOverriddenNowPlayingApplication");

    if (!sRegisterNotifications || !sGetClients || !sGetActiveClient || !sGetPlayers || !sCreatePath ||
        !sGetLocalOrigin || !sGetClient || !sGetClientPID || !sIsResolved || !sGetInfo || !sGetState || !sSendToPlayer) {
        fprintf(stderr, "PurreMediaBridge: missing required MediaRemote symbols\n");
        fflush(stderr);
        _exit(3);
    }

    sNotifInfoDidChange = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingInfoDidChangeNotification");
    sNotifIsPlayingDidChange = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification");
    sNotifAppDidChange = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingApplicationDidChangeNotification");
    sNotifPlayerInfoDidChange = loadCFStringSymbol(handle, "kMRMediaRemotePlayerNowPlayingInfoDidChangeNotification");
    sNotifPlayerStateDidChange = loadCFStringSymbol(handle, "kMRMediaRemotePlayerPlaybackStateDidChangeNotification");
    sNotifPlayerIsPlayingDidChange = loadCFStringSymbol(handle, "kMRMediaRemotePlayerIsPlayingDidChangeNotification");

    sKeyAppPID = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingApplicationPIDUserInfoKey");
    sKeyTitle = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingInfoTitle");
    sKeyArtist = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingInfoArtist");
    sKeyAlbum = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingInfoAlbum");
    sKeyDuration = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingInfoDuration");
    sKeyElapsedTime = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingInfoElapsedTime");
    sKeyTimestamp = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingInfoTimestamp");
    sKeyPlaybackRate = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingInfoPlaybackRate");
    sKeyStoreIdentifier = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingInfoiTunesStoreIdentifier");
    sKeySubscriptionIdentifier = loadCFStringSymbol(handle, "kMRMediaRemoteNowPlayingInfoiTunesStoreSubscriptionAdamIdentifier");

    sCachedPathsByBundle = [NSMutableDictionary dictionary];
    sPendingCommands = [NSMutableArray array];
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
        NSArray<NSString *> *notifications = @[
            sNotifInfoDidChange ?: @"",
            sNotifIsPlayingDidChange ?: @"",
            sNotifAppDidChange ?: @"",
            sNotifPlayerInfoDidChange ?: @"",
            sNotifPlayerStateDidChange ?: @"",
            sNotifPlayerIsPlayingDidChange ?: @"",
        ];
        for (NSString *name in notifications) {
            if (name.length > 0) {
                [nc addObserverForName:name object:nil queue:[NSOperationQueue mainQueue] usingBlock:scheduleFetch];
            }
        }

        CFRunLoopRun();
    }
}
