#import "MusicBridgeClient.h"
#import "Music.h"
#import <AppKit/AppKit.h>
#import <ImageIO/ImageIO.h>
#import <ScriptingBridge/ScriptingBridge.h>

@implementation MusicAirPlayInfo
@end

@implementation MusicTrackInfo
@end

@implementation MusicPlaylistInfo
@end

@implementation MusicSnapshot
@end

static NSString * const kMusicBundleIdentifier = @"com.apple.Music";

@interface MusicBridgeClient ()
@property (nonatomic, strong, nullable) SBApplication *rawApp;
@end

@implementation MusicBridgeClient

- (nullable MusicApplication *)musicAppLaunchingIfNeeded:(BOOL)launchIfNeeded {
    BOOL isRunning = [NSRunningApplication runningApplicationsWithBundleIdentifier:kMusicBundleIdentifier].count > 0;
    if (!isRunning && !launchIfNeeded) {
        return nil;
    }
    if (!self.rawApp) {
        self.rawApp = [SBApplication applicationWithBundleIdentifier:kMusicBundleIdentifier];
        self.rawApp.timeout = 1.5 * 60.0; // 1.5s AppleEvent timeout
    }
    if (launchIfNeeded && self.rawApp && !self.rawApp.isRunning) {
        [(MusicApplication *)self.rawApp run];
    }
    return (MusicApplication *)self.rawApp;
}

- (NSString *)stripPrefix:(NSString *)value prefix:(NSString *)prefix {
    if ([value hasPrefix:prefix]) {
        return [value substringFromIndex:prefix.length];
    }
    return value;
}

- (NSString *)stringForPlaybackState:(MusicEPlS)state {
    switch (state) {
        case MusicEPlSPlaying:
            return @"playing";
        case MusicEPlSPaused:
            return @"paused";
        case MusicEPlSFastForwarding:
            return @"fastForwarding";
        case MusicEPlSRewinding:
            return @"rewinding";
        case MusicEPlSStopped:
        default:
            return @"stopped";
    }
}

- (NSString *)stringForRepeatMode:(MusicERpt)mode {
    switch (mode) {
        case MusicERptOne:
            return @"one";
        case MusicERptAll:
            return @"all";
        case MusicERptOff:
        default:
            return @"off";
    }
}

- (NSString *)stringForAirPlayKind:(MusicEAPD)kind {
    switch (kind) {
        case MusicEAPDComputer:
            return @"computer";
        case MusicEAPDHomePod:
            return @"homepod";
        case MusicEAPDAppleTV:
            return @"appletv";
        case MusicEAPDAirPortExpress:
            return @"airport";
        case MusicEAPDBluetoothDevice:
            return @"bluetooth";
        case MusicEAPDTV:
            return @"tv";
        case MusicEAPDAirPlayDevice:
            return @"airplay";
        case MusicEAPDUnknown:
        default:
            return @"unknown";
    }
}

- (NSString *)stableTrackIDForTrack:(MusicTrack *)track {
    NSString *pid = track.persistentID;
    if (pid.length > 0 && ![pid isEqualToString:@"0000000000000000"]) {
        return [NSString stringWithFormat:@"music:track:%@", pid];
    }
    NSInteger dbID = track.databaseID;
    if (dbID > 0) {
        return [NSString stringWithFormat:@"music:db:%ld", (long)dbID];
    }
    NSString *fallbackKey = [NSString stringWithFormat:@"%@|%@|%@",
                             track.name ?: @"",
                             track.artist ?: @"",
                             track.album ?: @""];
    return [NSString stringWithFormat:@"music:meta:%lu", (unsigned long)fallbackKey.hash];
}

- (MusicTrackInfo *)trackInfoFromTrack:(MusicTrack *)track currentPersistentID:(nullable NSString *)currentPID {
    MusicTrackInfo *info = [[MusicTrackInfo alloc] init];
    NSString *pid = track.persistentID;
    info.trackID = [self stableTrackIDForTrack:track];
    info.name = track.name ?: @"";
    info.artist = track.artist ?: @"";
    info.album = track.album ?: @"";
    info.duration = track.duration;
    info.trackNumber = track.trackNumber;
    info.isCurrent = (currentPID != nil && pid.length > 0 && [pid isEqualToString:currentPID]);
    return info;
}

- (MusicSnapshot *)fetchFastSnapshot {
    MusicSnapshot *snapshot = [[MusicSnapshot alloc] init];
    snapshot.playbackState = @"stopped";
    snapshot.repeatMode = @"off";

    MusicApplication *app = [self musicAppLaunchingIfNeeded:NO];
    if (!app) {
        snapshot.isRunning = NO;
        return snapshot;
    }

    @try {
        if (!app.isRunning) {
            snapshot.isRunning = NO;
            return snapshot;
        }
        snapshot.isRunning = YES;
        snapshot.playbackState = [self stringForPlaybackState:app.playerState];
        snapshot.volume = app.soundVolume;
        snapshot.position = app.playerPosition;
        snapshot.shuffleEnabled = app.shuffleEnabled;
        snapshot.repeatMode = [self stringForRepeatMode:app.songRepeat];

        MusicTrack *track = app.currentTrack;
        if (track && [track exists]) {
            snapshot.trackID = [self stableTrackIDForTrack:track];
            snapshot.trackName = track.name ?: @"";
            snapshot.trackArtist = track.artist ?: @"";
            snapshot.trackAlbum = track.album ?: @"";
            snapshot.duration = track.duration;
            snapshot.trackFavorited = track.favorited;
            snapshot.trackSampleRate = track.sampleRate;
            snapshot.trackBitRate = track.bitRate;
        }

        MusicPlaylist *playlist = app.currentPlaylist;
        if (playlist && [playlist exists]) {
            snapshot.currentPlaylistName = playlist.name;
        }
    } @catch (NSException *exception) {
        snapshot.isRunning = NO;
    }

    return snapshot;
}

- (NSArray<MusicAirPlayInfo *> *)fetchAirPlayDevices {
    MusicApplication *app = [self musicAppLaunchingIfNeeded:NO];
    if (!app || !app.isRunning) {
        return @[];
    }

    NSMutableArray<MusicAirPlayInfo *> *deviceList = [NSMutableArray array];
    @try {
        SBElementArray<MusicAirPlayDevice *> *devices = [app AirPlayDevices];
        NSArray<NSNumber *> *supportsAudio = [devices arrayByApplyingSelector:@selector(supportsAudio)];
        NSArray<NSString *> *names = [devices arrayByApplyingSelector:@selector(name)];
        NSArray<NSString *> *pids = [devices arrayByApplyingSelector:@selector(persistentID)];
        NSArray<NSNumber *> *selectedFlags = [devices arrayByApplyingSelector:@selector(selected)];
        NSArray<NSNumber *> *availableFlags = [devices arrayByApplyingSelector:@selector(available)];
        NSArray<NSNumber *> *kinds = [devices arrayByApplyingSelector:@selector(kind)];

        NSUInteger count = names.count;
        for (NSUInteger i = 0; i < count; i++) {
            BOOL audio = (i < supportsAudio.count && [supportsAudio[i] isKindOfClass:[NSNumber class]]) ? supportsAudio[i].boolValue : YES;
            if (!audio) {
                continue;
            }
            MusicAirPlayInfo *item = [[MusicAirPlayInfo alloc] init];
            NSString *pid = (i < pids.count && [pids[i] isKindOfClass:[NSString class]]) ? pids[i] : [NSString stringWithFormat:@"%lu", (unsigned long)i];
            item.deviceID = [NSString stringWithFormat:@"dev_%@", pid];
            item.name = [names[i] isKindOfClass:[NSString class]] ? names[i] : @"Dispositivo";
            item.selected = (i < selectedFlags.count && [selectedFlags[i] isKindOfClass:[NSNumber class]]) ? selectedFlags[i].boolValue : NO;
            item.available = (i < availableFlags.count && [availableFlags[i] isKindOfClass:[NSNumber class]]) ? availableFlags[i].boolValue : YES;
            MusicEAPD kind = (i < kinds.count && [kinds[i] isKindOfClass:[NSNumber class]]) ? (MusicEAPD)kinds[i].unsignedIntValue : MusicEAPDUnknown;
            item.kind = [self stringForAirPlayKind:kind];
            [deviceList addObject:item];
        }
    } @catch (NSException *exception) {}
    return deviceList;
}

- (NSArray<MusicTrackInfo *> *)fetchQueueForCurrentTrackID:(nullable NSString *)trackID {
    MusicApplication *app = [self musicAppLaunchingIfNeeded:NO];
    if (!app || !app.isRunning) {
        return @[];
    }

    NSString *currentPID = trackID ? [self stripPrefix:trackID prefix:@"music:track:"] : nil;
    NSMutableArray<MusicTrackInfo *> *queueList = [NSMutableArray array];

    @try {
        MusicPlaylist *playlist = app.currentPlaylist;
        if (!playlist || ![playlist exists]) {
            return @[];
        }

        MusicESpK specialKind = playlist.specialKind;
        BOOL isHugeLibrary = (specialKind == MusicESpKLibrary || specialKind == MusicESpKMusic);

        if (!isHugeLibrary) {
            SBElementArray<MusicTrack *> *tracks = [playlist tracks];
            NSInteger count = tracks.count;
            if (count == 0) {
                return @[];
            }

            // Bulk KVC fetch for persistentIDs in 1 AppleEvent instead of N!
            NSArray *allPIDs = [tracks arrayByApplyingSelector:@selector(persistentID)];
            NSInteger currentIdx = 0;
            if (currentPID && [allPIDs isKindOfClass:[NSArray class]]) {
                NSUInteger idx = [allPIDs indexOfObject:currentPID];
                if (idx != NSNotFound) {
                    currentIdx = (NSInteger)idx;
                }
            }

            NSInteger startIdx = MAX(0, currentIdx - 3);
            NSInteger endIdx = MIN(count, startIdx + 25);

            // Bulk KVC fetch when playlist is modest size (5 AppleEvents instead of 25 * 7 = 175!)
            if (count <= 300) {
                NSArray *names = [tracks arrayByApplyingSelector:@selector(name)];
                NSArray *artists = [tracks arrayByApplyingSelector:@selector(artist)];
                NSArray *albums = [tracks arrayByApplyingSelector:@selector(album)];
                NSArray *durations = [tracks arrayByApplyingSelector:@selector(duration)];
                NSArray *trackNumbers = [tracks arrayByApplyingSelector:@selector(trackNumber)];

                for (NSInteger i = startIdx; i < endIdx; i++) {
                    NSString *pid = (i < (NSInteger)allPIDs.count && [allPIDs[i] isKindOfClass:[NSString class]]) ? allPIDs[i] : nil;
                    MusicTrackInfo *info = [[MusicTrackInfo alloc] init];
                    info.trackID = pid.length > 0 ? [NSString stringWithFormat:@"music:track:%@", pid] : [NSString stringWithFormat:@"music:idx:%ld", (long)i];
                    info.name = (i < (NSInteger)names.count && [names[i] isKindOfClass:[NSString class]]) ? names[i] : @"";
                    info.artist = (i < (NSInteger)artists.count && [artists[i] isKindOfClass:[NSString class]]) ? artists[i] : @"";
                    info.album = (i < (NSInteger)albums.count && [albums[i] isKindOfClass:[NSString class]]) ? albums[i] : @"";
                    info.duration = (i < (NSInteger)durations.count && [durations[i] isKindOfClass:[NSNumber class]]) ? [durations[i] doubleValue] : 0.0;
                    info.trackNumber = (i < (NSInteger)trackNumbers.count && [trackNumbers[i] isKindOfClass:[NSNumber class]]) ? [trackNumbers[i] integerValue] : 0;
                    info.isCurrent = (currentPID != nil && pid.length > 0 && [pid isEqualToString:currentPID]);
                    [queueList addObject:info];
                }
            } else {
                for (NSInteger i = startIdx; i < endIdx; i++) {
                    [queueList addObject:[self trackInfoFromTrack:tracks[i] currentPersistentID:currentPID]];
                }
            }
        } else {
            NSString *album = app.currentTrack.album;
            if (album.length > 0) {
                id searchResult = [playlist searchFor:album only:MusicESrAAlbums];
                NSArray<MusicTrack *> *matches = [self normalizeTrackSearchResult:searchResult];
                NSInteger limit = MIN(matches.count, 25);
                for (NSInteger i = 0; i < limit; i++) {
                    MusicTrack *candidate = matches[i];
                    if ([candidate.album isEqualToString:album]) {
                        [queueList addObject:[self trackInfoFromTrack:candidate currentPersistentID:currentPID]];
                    }
                }
            }
        }
    } @catch (NSException *exception) {}

    return queueList;
}

- (NSArray<MusicTrack *> *)normalizeTrackSearchResult:(id)result {
    if (!result) {
        return @[];
    }
    if ([result isKindOfClass:[NSArray class]]) {
        return (NSArray<MusicTrack *> *)result;
    }
    Class trackClass = NSClassFromString(@"MusicTrack");
    if ((trackClass && [result isKindOfClass:trackClass]) ||
        ([result isKindOfClass:[SBObject class]] && [result respondsToSelector:@selector(album)])) {
        return @[(MusicTrack *)result];
    }
    return @[];
}

- (nullable NSData *)jpegDataFromRawBytes:(NSData *)rawData {
    return [self jpegDataFromRawBytes:rawData maxPixelSize:720 quality:0.78];
}

- (nullable NSData *)jpegDataFromRawBytes:(NSData *)rawData maxPixelSize:(NSInteger)maxPixelSize quality:(double)quality {
    if (rawData.length < 4) {
        return nil;
    }

    // Hardware-accelerated resize & JPEG encode
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)rawData, NULL);
    if (source) {
        NSDictionary *thumbOpts = @{
            (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
            (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
            (id)kCGImageSourceThumbnailMaxPixelSize: @(maxPixelSize)
        };
        CGImageRef cgThumb = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)thumbOpts);
        CFRelease(source);

        if (cgThumb) {
            NSMutableData *outData = [NSMutableData data];
            CGImageDestinationRef dest = CGImageDestinationCreateWithData(
                (__bridge CFMutableDataRef)outData,
                CFSTR("public.jpeg"),
                1,
                NULL
            );
            if (dest) {
                NSDictionary *encodeOpts = @{
                    (id)kCGImageDestinationLossyCompressionQuality: @(quality)
                };
                CGImageDestinationAddImage(dest, cgThumb, (__bridge CFDictionaryRef)encodeOpts);
                BOOL ok = CGImageDestinationFinalize(dest);
                CFRelease(dest);
                CGImageRelease(cgThumb);
                if (ok && outData.length > 0) {
                    return outData;
                }
            } else {
                CGImageRelease(cgThumb);
            }
        }
    }

    NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:rawData];
    if (rep) {
        NSData *jpeg = [rep representationUsingType:NSBitmapImageFileTypeJPEG
                                         properties:@{NSImageCompressionFactor: @(quality)}];
        if (jpeg.length > 0) {
            return jpeg;
        }
    }
    return rawData;
}

- (nullable NSData *)extractArtworkDataFromTrack:(MusicTrack *)track maxPixelSize:(NSInteger)maxPixelSize quality:(double)quality {
    SBElementArray<MusicArtwork *> *artworks = [track artworks];
    if (artworks.count == 0) {
        return nil;
    }
    MusicArtwork *artwork = artworks.firstObject;

    id raw = artwork.rawData;
    if ([raw isKindOfClass:[NSData class]]) {
        NSData *result = [self jpegDataFromRawBytes:(NSData *)raw maxPixelSize:maxPixelSize quality:quality];
        if (result.length > 0) {
            return result;
        }
    } else if ([raw isKindOfClass:[NSAppleEventDescriptor class]]) {
        NSData *descData = [(NSAppleEventDescriptor *)raw data];
        NSData *result = [self jpegDataFromRawBytes:descData maxPixelSize:maxPixelSize quality:quality];
        if (result.length > 0) {
            return result;
        }
    }

    NSImage *image = artwork.data;
    if ([image isKindOfClass:[NSImage class]]) {
        NSData *tiffData = [image TIFFRepresentation];
        if (tiffData) {
            NSData *result = [self jpegDataFromRawBytes:tiffData maxPixelSize:maxPixelSize quality:quality];
            if (result.length > 0) {
                return result;
            }
        }
    }
    return nil;
}

- (MusicESpK)specialKindFromValue:(id)val {
    if ([val isKindOfClass:[NSNumber class]]) {
        return (MusicESpK)[val unsignedIntValue];
    }
    if ([val isKindOfClass:[NSAppleEventDescriptor class]]) {
        return (MusicESpK)[(NSAppleEventDescriptor *)val enumCodeValue];
    }
    return MusicESpKNone;
}

- (nullable CGImageRef)cgImageFromTrack:(MusicTrack *)track maxPixelSize:(NSInteger)maxPixelSize CF_RETURNS_RETAINED {
    SBElementArray<MusicArtwork *> *artworks = [track artworks];
    if (artworks.count == 0) {
        return NULL;
    }
    MusicArtwork *artwork = artworks.firstObject;
    NSData *rawBytes = nil;

    id raw = artwork.rawData;
    if ([raw isKindOfClass:[NSData class]]) {
        rawBytes = (NSData *)raw;
    } else if ([raw isKindOfClass:[NSAppleEventDescriptor class]]) {
        rawBytes = [(NSAppleEventDescriptor *)raw data];
    } else {
        NSImage *image = artwork.data;
        if ([image isKindOfClass:[NSImage class]]) {
            rawBytes = [image TIFFRepresentation];
        }
    }
    if (rawBytes.length < 4) {
        return NULL;
    }

    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)rawBytes, NULL);
    if (!source) {
        return NULL;
    }
    NSDictionary *thumbOpts = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize: @(maxPixelSize)
    };
    CGImageRef cgImg = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)thumbOpts);
    CFRelease(source);
    return cgImg;
}

- (nullable NSData *)encodeCGImageAsJPEG:(CGImageRef)cgImage quality:(double)quality {
    if (!cgImage) {
        return nil;
    }
    NSMutableData *outData = [NSMutableData data];
    CGImageDestinationRef dest = CGImageDestinationCreateWithData(
        (__bridge CFMutableDataRef)outData,
        CFSTR("public.jpeg"),
        1,
        NULL
    );
    if (!dest) {
        return nil;
    }
    NSDictionary *encodeOpts = @{
        (id)kCGImageDestinationLossyCompressionQuality: @(quality)
    };
    CGImageDestinationAddImage(dest, cgImage, (__bridge CFDictionaryRef)encodeOpts);
    BOOL ok = CGImageDestinationFinalize(dest);
    CFRelease(dest);
    return (ok && outData.length > 0) ? outData : nil;
}

- (nullable NSData *)playlistThumbnailJPEGDataForPlaylistID:(NSString *)playlistID {
    MusicApplication *app = [self musicAppLaunchingIfNeeded:NO];
    if (!app || !app.isRunning || playlistID.length == 0) {
        return nil;
    }

    NSString *targetPID = [self stripPrefix:playlistID prefix:@"music:playlist:"];
    @try {
        SBElementArray<MusicPlaylist *> *playlists = [app playlists];
        NSArray *pids = [playlists arrayByApplyingSelector:@selector(persistentID)];
        NSUInteger matchIdx = [pids indexOfObject:targetPID];
        if (matchIdx == NSNotFound || matchIdx >= playlists.count) {
            return nil;
        }

        MusicPlaylist *pl = playlists[matchIdx];

        // 1. Check if Apple Music exposes a direct playlist-level artwork first
        @try {
            SBElementArray<MusicArtwork *> *plArts = [pl artworks];
            if (plArts.count > 0) {
                MusicArtwork *art = plArts.firstObject;
                id raw = art.rawData;
                NSData *rawData = [raw isKindOfClass:[NSData class]] ? (NSData *)raw :
                    ([raw isKindOfClass:[NSAppleEventDescriptor class]] ? [(NSAppleEventDescriptor *)raw data] : nil);
                if (rawData.length > 4) {
                    NSData *jpeg = [self jpegDataFromRawBytes:rawData maxPixelSize:160 quality:0.72];
                    if (jpeg.length > 0) {
                        return jpeg;
                    }
                }
            }
        } @catch (NSException *inner) {}

        // 2. Otherwise compose a crisp 160x160 2x2 Apple Music mosaic from up to 4 distinct albums
        SBElementArray<MusicTrack *> *tracks = [pl tracks];
        NSInteger trackCount = (NSInteger)tracks.count;
        if (trackCount == 0) {
            return nil;
        }

        // Bulk-fetch album names in 1 AppleEvent to jump directly to distinct albums
        NSArray *albums = [tracks arrayByApplyingSelector:@selector(album)];
        NSMutableSet<NSString *> *seenAlbums = [NSMutableSet set];
        NSMutableArray<NSNumber *> *candidateIndices = [NSMutableArray array];

        NSInteger scanLimit = MIN(trackCount, 80);
        for (NSInteger i = 0; i < scanLimit && candidateIndices.count < 8; i++) {
            NSString *alb = (i < (NSInteger)albums.count && [albums[i] isKindOfClass:[NSString class]]) ? albums[i] : @"";
            NSString *key = alb.length > 0 ? alb.lowercaseString : [NSString stringWithFormat:@"idx_%ld", (long)i];
            if (![seenAlbums containsObject:key]) {
                [seenAlbums addObject:key];
                [candidateIndices addObject:@(i)];
            }
        }

        CGImageRef tileImages[4] = { NULL, NULL, NULL, NULL };
        NSInteger tileCount = 0;

        for (NSNumber *idxNum in candidateIndices) {
            if (tileCount >= 4) {
                break;
            }
            NSInteger idx = idxNum.integerValue;
            CGImageRef img = [self cgImageFromTrack:tracks[idx] maxPixelSize:96];
            if (img) {
                tileImages[tileCount++] = img;
            }
        }

        if (tileCount == 0) {
            return nil;
        }

        NSData *resultData = nil;
        if (tileCount < 4) {
            // Fewer than 4 distinct covers: encode the primary cover cleanly at 160px
            CGImageRef single = [self cgImageFromTrack:tracks[candidateIndices.firstObject.integerValue] maxPixelSize:160];
            if (single) {
                resultData = [self encodeCGImageAsJPEG:single quality:0.72];
                CGImageRelease(single);
            } else {
                resultData = [self encodeCGImageAsJPEG:tileImages[0] quality:0.72];
            }
        } else {
            // Render crisp 160x160 2x2 grid mosaic (80x80 per tile, aspect-fill cropped)
            const size_t canvasSize = 160;
            const size_t half = 80;
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            CGContextRef ctx = CGBitmapContextCreate(
                NULL,
                canvasSize,
                canvasSize,
                8,
                canvasSize * 4,
                cs,
                (CGBitmapInfo)kCGImageAlphaPremultipliedLast
            );
            CGColorSpaceRelease(cs);

            if (ctx) {
                CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
                CGRect rects[4] = {
                    CGRectMake(0, half, half, half),      // top-left
                    CGRectMake(half, half, half, half),   // top-right
                    CGRectMake(0, 0, half, half),         // bottom-left
                    CGRectMake(half, 0, half, half)       // bottom-right
                };
                for (NSInteger t = 0; t < 4; t++) {
                    CGImageRef tile = tileImages[t];
                    CGFloat iw = (CGFloat)CGImageGetWidth(tile);
                    CGFloat ih = (CGFloat)CGImageGetHeight(tile);
                    CGRect dst = rects[t];
                    CGContextSaveGState(ctx);
                    CGContextClipToRect(ctx, dst);
                    if (iw > 0 && ih > 0) {
                        CGFloat scale = MAX(dst.size.width / iw, dst.size.height / ih);
                        CGFloat drawW = iw * scale;
                        CGFloat drawH = ih * scale;
                        CGRect drawRect = CGRectMake(
                            dst.origin.x + (dst.size.width - drawW) / 2.0,
                            dst.origin.y + (dst.size.height - drawH) / 2.0,
                            drawW,
                            drawH
                        );
                        CGContextDrawImage(ctx, drawRect, tile);
                    }
                    CGContextRestoreGState(ctx);
                }

                CGImageRef composite = CGBitmapContextCreateImage(ctx);
                CGContextRelease(ctx);
                if (composite) {
                    resultData = [self encodeCGImageAsJPEG:composite quality:0.72];
                    CGImageRelease(composite);
                }
            }
        }

        for (NSInteger t = 0; t < tileCount; t++) {
            CGImageRelease(tileImages[t]);
        }
        return resultData;
    } @catch (NSException *exception) {
        return nil;
    }
}

- (nullable NSData *)currentArtworkJPEGDataForTrackID:(NSString * _Nullable * _Nullable)outTrackID {
    MusicApplication *app = [self musicAppLaunchingIfNeeded:NO];
    if (!app || !app.isRunning) {
        return nil;
    }

    @try {
        MusicTrack *track = app.currentTrack;
        if (!track || ![track exists]) {
            return nil;
        }
        if (outTrackID) {
            *outTrackID = [self stableTrackIDForTrack:track];
        }

        SBElementArray<MusicArtwork *> *artworks = [track artworks];
        if (artworks.count == 0) {
            return nil;
        }
        MusicArtwork *artwork = artworks.firstObject;

        // 1. Try rawData first (faster & works for streaming tracks where NSImage can lag)
        id raw = artwork.rawData;
        if ([raw isKindOfClass:[NSData class]]) {
            NSData *result = [self jpegDataFromRawBytes:(NSData *)raw];
            if (result.length > 0) {
                return result;
            }
        } else if ([raw isKindOfClass:[NSAppleEventDescriptor class]]) {
            NSData *descData = [(NSAppleEventDescriptor *)raw data];
            NSData *result = [self jpegDataFromRawBytes:descData];
            if (result.length > 0) {
                return result;
            }
        }

        // 2. Fallback to NSImage data property
        NSImage *image = artwork.data;
        if ([image isKindOfClass:[NSImage class]]) {
            NSData *tiffData = [image TIFFRepresentation];
            if (tiffData) {
                NSData *result = [self jpegDataFromRawBytes:tiffData];
                if (result.length > 0) {
                    return result;
                }
            }
        }
    } @catch (NSException *exception) {
        return nil;
    }
    return nil;
}

- (void)playPause {
    MusicApplication *app = [self musicAppLaunchingIfNeeded:YES];
    @try {
        [app playpause];
    } @catch (NSException *exception) {}
}

- (void)nextTrack {
    MusicApplication *app = [self musicAppLaunchingIfNeeded:YES];
    @try {
        [app nextTrack];
    } @catch (NSException *exception) {}
}

- (void)previousTrack {
    MusicApplication *app = [self musicAppLaunchingIfNeeded:YES];
    @try {
        [app backTrack];
    } @catch (NSException *exception) {}
}

- (void)setVolume:(NSInteger)volume {
    MusicApplication *app = [self musicAppLaunchingIfNeeded:YES];
    NSInteger clamped = MAX(0, MIN(100, volume));
    @try {
        app.soundVolume = clamped;
    } @catch (NSException *exception) {}
}

- (void)seekToPosition:(double)position {
    MusicApplication *app = [self musicAppLaunchingIfNeeded:YES];
    double clamped = MAX(0.0, position);
    @try {
        app.playerPosition = clamped;
    } @catch (NSException *exception) {}
}

- (void)toggleShuffle {
    MusicApplication *app = [self musicAppLaunchingIfNeeded:YES];
    @try {
        app.shuffleEnabled = !app.shuffleEnabled;
    } @catch (NSException *exception) {}
}

- (void)cycleRepeat {
    MusicApplication *app = [self musicAppLaunchingIfNeeded:YES];
    @try {
        switch (app.songRepeat) {
            case MusicERptOff:
                app.songRepeat = MusicERptAll;
                break;
            case MusicERptAll:
                app.songRepeat = MusicERptOne;
                break;
            case MusicERptOne:
            default:
                app.songRepeat = MusicERptOff;
                break;
        }
    } @catch (NSException *exception) {}
}

- (void)toggleFavorite {
    MusicApplication *app = [self musicAppLaunchingIfNeeded:NO];
    @try {
        MusicTrack *track = app.currentTrack;
        if (track && [track exists]) {
            track.favorited = !track.favorited;
        }
    } @catch (NSException *exception) {}
}

- (void)selectAirPlayDeviceNamed:(NSString *)deviceName {
    MusicApplication *app = [self musicAppLaunchingIfNeeded:YES];
    @try {
        NSArray<MusicAirPlayDevice *> *devices = (NSArray<MusicAirPlayDevice *> *)[app AirPlayDevices];
        for (MusicAirPlayDevice *dev in devices) {
            if ([dev.name isEqualToString:deviceName]) {
                app.currentAirPlayDevices = @[dev];
                return;
            }
        }
    } @catch (NSException *exception) {
        @try {
            NSArray<MusicAirPlayDevice *> *devices = (NSArray<MusicAirPlayDevice *> *)[app AirPlayDevices];
            for (MusicAirPlayDevice *dev in devices) {
                if ([dev.name isEqualToString:deviceName]) {
                    dev.selected = YES;
                    return;
                }
            }
        } @catch (NSException *inner) {}
    }
}

- (NSArray<MusicPlaylistInfo *> *)fetchPlaylists {
    MusicApplication *app = [self musicAppLaunchingIfNeeded:NO];
    if (!app || !app.isRunning) {
        return @[];
    }

    NSMutableArray<MusicPlaylistInfo *> *results = [NSMutableArray array];
    @try {
        SBElementArray<MusicPlaylist *> *playlists = [app playlists];
        NSArray *visibles = [playlists arrayByApplyingSelector:@selector(visible)];
        NSArray *kinds = [playlists arrayByApplyingSelector:@selector(specialKind)];
        NSArray *pids = [playlists arrayByApplyingSelector:@selector(persistentID)];
        NSArray *names = [playlists arrayByApplyingSelector:@selector(name)];
        NSArray *durations = [playlists arrayByApplyingSelector:@selector(duration)];

        NSUInteger count = names.count;
        for (NSUInteger i = 0; i < count; i++) {
            BOOL visible = (i < visibles.count && [visibles[i] isKindOfClass:[NSNumber class]]) ? [visibles[i] boolValue] : YES;
            if (!visible) {
                continue;
            }
            MusicESpK kind = (i < kinds.count) ? [self specialKindFromValue:kinds[i]] : MusicESpKNone;
            if (kind == MusicESpKLibrary || kind == MusicESpKFolder || kind == MusicESpKMusic) {
                continue;
            }

            MusicPlaylistInfo *info = [[MusicPlaylistInfo alloc] init];
            NSString *pid = (i < pids.count && [pids[i] isKindOfClass:[NSString class]]) ? pids[i] : [NSString stringWithFormat:@"%lu", (unsigned long)i];
            info.playlistID = [NSString stringWithFormat:@"music:playlist:%@", pid];
            info.name = [names[i] isKindOfClass:[NSString class]] ? names[i] : @"Playlist";
            info.duration = (i < durations.count && [durations[i] isKindOfClass:[NSNumber class]]) ? [durations[i] integerValue] : 0;

            @try {
                info.trackCount = [playlists[i] tracks].count;
            } @catch (NSException *inner) {
                info.trackCount = 0;
            }
            [results addObject:info];
        }
    } @catch (NSException *exception) {}

    return results;
}

- (NSArray<MusicTrackInfo *> *)fetchAllLibraryTracks {
    MusicApplication *app = [self musicAppLaunchingIfNeeded:NO];
    if (!app || !app.isRunning) {
        return @[];
    }

    NSMutableArray<MusicTrackInfo *> *results = [NSMutableArray array];
    long previousTimeout = self.rawApp.timeout;
    self.rawApp.timeout = 12 * 60; // Allow up to 12s for bulk KVC on large libraries

    @try {
        SBElementArray<MusicPlaylist *> *playlists = [app playlists];
        NSArray *kinds = [playlists arrayByApplyingSelector:@selector(specialKind)];
        MusicPlaylist *library = nil;
        for (NSUInteger i = 0; i < kinds.count; i++) {
            MusicESpK kind = [self specialKindFromValue:kinds[i]];
            if (kind == MusicESpKMusic) {
                library = playlists[i];
                break;
            }
            if (kind == MusicESpKLibrary && !library) {
                library = playlists[i];
            }
        }
        if (!library && playlists.count > 0) {
            library = playlists.firstObject;
        }
        if (!library) {
            self.rawApp.timeout = previousTimeout;
            return @[];
        }

        // Bulk KVC fetch: reads the ENTIRE library in just 6 AppleEvents total instead of N*7!
        SBElementArray<MusicTrack *> *tracks = [library tracks];
        NSArray *pids = [tracks arrayByApplyingSelector:@selector(persistentID)];
        NSArray *names = [tracks arrayByApplyingSelector:@selector(name)];
        NSArray *artists = [tracks arrayByApplyingSelector:@selector(artist)];
        NSArray *albums = [tracks arrayByApplyingSelector:@selector(album)];
        NSArray *durations = [tracks arrayByApplyingSelector:@selector(duration)];
        NSArray *trackNumbers = [tracks arrayByApplyingSelector:@selector(trackNumber)];

        NSUInteger count = MIN(pids.count, names.count);
        results = [NSMutableArray arrayWithCapacity:count];
        for (NSUInteger i = 0; i < count; i++) {
            NSString *pid = [pids[i] isKindOfClass:[NSString class]] ? pids[i] : nil;
            NSString *name = [names[i] isKindOfClass:[NSString class]] ? names[i] : @"";
            if (pid.length == 0 || name.length == 0) {
                continue;
            }
            MusicTrackInfo *info = [[MusicTrackInfo alloc] init];
            info.trackID = [NSString stringWithFormat:@"music:track:%@", pid];
            info.name = name;
            info.artist = (i < artists.count && [artists[i] isKindOfClass:[NSString class]]) ? artists[i] : @"";
            info.album = (i < albums.count && [albums[i] isKindOfClass:[NSString class]]) ? albums[i] : @"";
            info.duration = (i < durations.count && [durations[i] isKindOfClass:[NSNumber class]]) ? [durations[i] doubleValue] : 0.0;
            info.trackNumber = (i < trackNumbers.count && [trackNumbers[i] isKindOfClass:[NSNumber class]]) ? [trackNumbers[i] integerValue] : 0;
            info.isCurrent = NO;
            [results addObject:info];
        }
    } @catch (NSException *exception) {}

    self.rawApp.timeout = previousTimeout;
    return results;
}

- (void)playPlaylistWithID:(NSString *)playlistID {
    MusicApplication *app = [self musicAppLaunchingIfNeeded:YES];
    NSString *targetPID = [self stripPrefix:playlistID prefix:@"music:playlist:"];
    @try {
        NSArray<MusicPlaylist *> *playlists = (NSArray<MusicPlaylist *> *)[app playlists];
        for (MusicPlaylist *pl in playlists) {
            NSString *pid = pl.persistentID ?: [NSString stringWithFormat:@"%ld", (long)[pl id]];
            if ([pid isEqualToString:targetPID]) {
                [pl playOnce:NO];
                return;
            }
        }
    } @catch (NSException *exception) {}
}

- (nullable MusicTrack *)findTrackWithPersistentID:(NSString *)targetPID inApp:(MusicApplication *)app {
    if (targetPID.length == 0) {
        return nil;
    }
    NSPredicate *predicate = [NSPredicate predicateWithFormat:@"persistentID == %@", targetPID];

    // 1. Check current playlist first
    @try {
        MusicPlaylist *current = app.currentPlaylist;
        if (current && [current exists]) {
            NSArray *matches = [[current tracks] filteredArrayUsingPredicate:predicate];
            MusicTrack *candidate = matches.firstObject;
            if (candidate && [candidate exists] && [candidate.persistentID isEqualToString:targetPID]) {
                return candidate;
            }
        }
    } @catch (NSException *exception) {}

    // 2. Check main Music / Library playlists using native AppleEvent `whose` predicate
    @try {
        NSArray<MusicPlaylist *> *playlists = (NSArray<MusicPlaylist *> *)[app playlists];
        for (MusicPlaylist *pl in playlists) {
            if (pl.specialKind == MusicESpKMusic || pl.specialKind == MusicESpKLibrary) {
                NSArray *matches = [[pl tracks] filteredArrayUsingPredicate:predicate];
                MusicTrack *candidate = matches.firstObject;
                if (candidate && [candidate exists] && [candidate.persistentID isEqualToString:targetPID]) {
                    return candidate;
                }
            }
        }
    } @catch (NSException *exception) {}

    return nil;
}

- (void)playTrackWithID:(NSString *)trackID {
    MusicApplication *app = [self musicAppLaunchingIfNeeded:YES];
    NSString *targetPID = [self stripPrefix:trackID prefix:@"music:track:"];
    @try {
        MusicTrack *track = [self findTrackWithPersistentID:targetPID inApp:app];
        if (track) {
            [track playOnce:NO];
        }
    } @catch (NSException *exception) {}
}

- (NSArray<MusicTrackInfo *> *)searchLibraryWithQuery:(NSString *)query limit:(NSInteger)limit {
    MusicApplication *app = [self musicAppLaunchingIfNeeded:NO];
    if (!app || !app.isRunning || query.length == 0) {
        return @[];
    }
    NSMutableArray<MusicTrackInfo *> *results = [NSMutableArray array];
    @try {
        NSString *currentPID = app.currentTrack.persistentID;
        NSArray<MusicPlaylist *> *playlists = (NSArray<MusicPlaylist *> *)[app playlists];
        MusicPlaylist *library = nil;
        for (MusicPlaylist *pl in playlists) {
            if (pl.specialKind == MusicESpKMusic) {
                library = pl;
                break;
            }
            if (pl.specialKind == MusicESpKLibrary && !library) {
                library = pl;
            }
        }
        if (!library) {
            library = playlists.firstObject;
        }
        if (library) {
            id rawResult = [library searchFor:query only:MusicESrAAll];
            NSArray<MusicTrack *> *matches = [self normalizeTrackSearchResult:rawResult];
            NSInteger count = MIN(matches.count, MAX(1, limit));
            for (NSInteger i = 0; i < count; i++) {
                [results addObject:[self trackInfoFromTrack:matches[i] currentPersistentID:currentPID]];
            }
        }
    } @catch (NSException *exception) {}
    return results;
}

- (nullable MusicTrackInfo *)trackInfoForTrackID:(NSString *)trackID {
    MusicApplication *app = [self musicAppLaunchingIfNeeded:NO];
    if (!app || !app.isRunning) {
        return nil;
    }
    NSString *targetPID = [self stripPrefix:trackID prefix:@"music:track:"];
    @try {
        NSString *currentPID = app.currentTrack.persistentID;
        MusicTrack *track = [self findTrackWithPersistentID:targetPID inApp:app];
        if (track) {
            return [self trackInfoFromTrack:track currentPersistentID:currentPID];
        }
    } @catch (NSException *exception) {}
    return nil;
}

@end
