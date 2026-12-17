#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface MusicAirPlayInfo : NSObject
@property (nonatomic, copy) NSString *deviceID;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) BOOL selected;
@property (nonatomic, assign) BOOL available;
@property (nonatomic, copy) NSString *kind;
@end

@interface MusicTrackInfo : NSObject
@property (nonatomic, copy) NSString *trackID;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, copy) NSString *album;
@property (nonatomic, assign) double duration;
@property (nonatomic, assign) NSInteger trackNumber;
@property (nonatomic, assign) BOOL isCurrent;
@end

@interface MusicPlaylistInfo : NSObject
@property (nonatomic, copy) NSString *playlistID;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) NSInteger trackCount;
@property (nonatomic, assign) NSInteger duration;
@end

@interface MusicSnapshot : NSObject
@property (nonatomic, assign) BOOL isRunning;
@property (nonatomic, copy) NSString *playbackState;
@property (nonatomic, assign) NSInteger volume;
@property (nonatomic, assign) double position;
@property (nonatomic, assign) double duration;
@property (nonatomic, assign) BOOL shuffleEnabled;
@property (nonatomic, copy) NSString *repeatMode;
@property (nonatomic, copy, nullable) NSString *trackID;
@property (nonatomic, copy, nullable) NSString *trackName;
@property (nonatomic, copy, nullable) NSString *trackArtist;
@property (nonatomic, copy, nullable) NSString *trackAlbum;
@property (nonatomic, assign) BOOL trackFavorited;
@property (nonatomic, assign) NSInteger trackSampleRate;
@property (nonatomic, assign) NSInteger trackBitRate;
@property (nonatomic, copy, nullable) NSString *currentPlaylistName;
@end

@interface MusicBridgeClient : NSObject

- (MusicSnapshot *)fetchFastSnapshot;
- (NSArray<MusicAirPlayInfo *> *)fetchAirPlayDevices;
- (NSArray<MusicTrackInfo *> *)fetchQueueForCurrentTrackID:(nullable NSString *)trackID;
- (nullable NSData *)currentArtworkJPEGDataForTrackID:(NSString * _Nullable * _Nullable)outTrackID;
- (nullable NSData *)playlistThumbnailJPEGDataForPlaylistID:(NSString *)playlistID;

- (void)playPause;
- (void)nextTrack;
- (void)previousTrack;
- (void)setVolume:(NSInteger)volume;
- (void)seekToPosition:(double)position;
- (void)toggleShuffle;
- (void)cycleRepeat;
- (void)toggleFavorite;
- (void)selectAirPlayDeviceNamed:(NSString *)deviceName;

- (NSArray<MusicPlaylistInfo *> *)fetchPlaylists;
- (NSArray<MusicTrackInfo *> *)fetchAllLibraryTracks;
- (void)playPlaylistWithID:(NSString *)playlistID;
- (void)playTrackWithID:(NSString *)trackID;
- (nullable MusicTrackInfo *)trackInfoForTrackID:(NSString *)trackID;
- (NSArray<MusicTrackInfo *> *)searchLibraryWithQuery:(NSString *)query limit:(NSInteger)limit;

@end

NS_ASSUME_NONNULL_END
