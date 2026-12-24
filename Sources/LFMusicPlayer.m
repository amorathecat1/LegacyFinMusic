/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

#import "LFMusicPlayer.h"
#import "JFClient.h"
#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>
#import <math.h>
#import <stdlib.h>

static void *ItemStatusContext = &ItemStatusContext;

static NSArray *ShuffledTracks(NSArray *tracks, NSUInteger fixedIndex) {
    NSMutableArray *order = [tracks mutableCopy];
    NSUInteger first = 0;
    if (fixedIndex != NSNotFound) {
        [order exchangeObjectAtIndex:0 withObjectAtIndex:fixedIndex];
        first = 1;
    }
    for (NSUInteger end = order.count; end > first + 1; --end) {
        NSUInteger other = first + arc4random_uniform((uint32_t)(end - first));
        [order exchangeObjectAtIndex:end - 1 withObjectAtIndex:other];
    }
    return [order copy];
}

@interface LFMusicPlayer ()
@property (nonatomic, strong) JFClient *client;
@property (nonatomic, strong) AVPlayer *player;
@property (nonatomic, copy) NSArray *orderedQueue;
@property (nonatomic, copy) NSArray *queue;
@property (nonatomic, readwrite, getter=isShuffled) BOOL shuffled;
@property (nonatomic, readwrite) LFRepeatMode repeatMode;
@property (nonatomic) NSUInteger index;
@property (nonatomic) BOOL requestedPlayback;
@property (nonatomic) BOOL retrying;
@property (nonatomic, copy) NSString *streamDetails;
@property (nonatomic) BOOL transcoding;
@property (nonatomic) double streamOffset;
@property (nonatomic) BOOL resumeAfterInterruption;
@property (nonatomic, strong) id timer;
@property (nonatomic, copy) NSArray *commandTargets;
@end

@implementation LFMusicPlayer

- (instancetype)initWithClient:(JFClient *)client {
    self = [super init];
    if (self) {
        _client = client;
        _player = [AVPlayer new];
        _queue = @[];
        _orderedQueue = @[];
        __weak LFMusicPlayer *weakSelf = self;
        _timer = [_player addPeriodicTimeObserverForInterval:CMTimeMake(1, 2) queue:dispatch_get_main_queue()
                                                 usingBlock:^(CMTime time) {
            LFMusicPlayer *player = weakSelf;
            if (player.onChange) player.onChange();
        }];
        NSNotificationCenter *notifications = [NSNotificationCenter defaultCenter];
        [notifications addObserver:self selector:@selector(finished:) name:AVPlayerItemDidPlayToEndTimeNotification object:nil];
        [notifications addObserver:self selector:@selector(failed:) name:AVPlayerItemFailedToPlayToEndTimeNotification object:nil];
        [notifications addObserver:self selector:@selector(interruption:) name:AVAudioSessionInterruptionNotification object:nil];
        [notifications addObserver:self selector:@selector(routeChanged:) name:AVAudioSessionRouteChangeNotification object:nil];
        [self configureRemoteCommands];
        [self publish];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_player.currentItem removeObserver:self forKeyPath:@"status" context:ItemStatusContext];
    [_player removeTimeObserver:_timer];
    NSArray *commands = [self remoteCommands];
    for (NSUInteger index = 0; index < _commandTargets.count; index++) {
        [commands[index] removeTarget:_commandTargets[index]];
    }
}

- (NSArray *)remoteCommands {
    MPRemoteCommandCenter *center = [MPRemoteCommandCenter sharedCommandCenter];
    return @[center.playCommand, center.pauseCommand, center.togglePlayPauseCommand,
             center.previousTrackCommand, center.nextTrackCommand];
}

- (void)configureRemoteCommands {
    __weak LFMusicPlayer *weakSelf = self;
    NSArray *actions = @[
        ^(LFMusicPlayer *player) { [player resume]; },
        ^(LFMusicPlayer *player) { [player pause]; },
        ^(LFMusicPlayer *player) { [player toggle]; },
        ^(LFMusicPlayer *player) { [player previous]; },
        ^(LFMusicPlayer *player) { [player next]; }
    ];
    NSArray *commands = [self remoteCommands];
    NSMutableArray *targets = [NSMutableArray array];
    for (NSUInteger index = 0; index < commands.count; index++) {
        void (^action)(LFMusicPlayer *) = actions[index];
        [targets addObject:[commands[index] addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *event) {
            dispatch_async(dispatch_get_main_queue(), ^{
                LFMusicPlayer *player = weakSelf;
                if (player.track) action(player);
            });
            return MPRemoteCommandHandlerStatusSuccess;
        }]];
    }
    self.commandTargets = targets;
}

- (NSDictionary *)track {
    return self.index < self.queue.count ? self.queue[self.index] : nil;
}

- (NSString *)playbackDetails {
    return self.player.currentItem.status == AVPlayerItemStatusReadyToPlay ? self.streamDetails : nil;
}

- (void)setShufflePreparationStatus:(NSString *)status {
    if (_shufflePreparationStatus == status || [_shufflePreparationStatus isEqualToString:status]) return;
    _shufflePreparationStatus = [status copy];
    if (self.onChange) self.onChange();
}

- (BOOL)playing { return self.requestedPlayback; }
- (BOOL)hasPrevious {
    return self.track && (self.index > 0 || (self.repeatMode == LFRepeatAll && self.queue.count > 1));
}

- (BOOL)hasNext {
    return self.track && (self.index + 1 < self.queue.count || self.repeatMode == LFRepeatAll);
}

- (double)elapsed {
    double seconds = CMTimeGetSeconds(self.player.currentTime);
    return self.streamOffset + (isfinite(seconds) && seconds >= 0 ? seconds : 0);
}

- (double)duration {
    id ticks = self.track[@"RunTimeTicks"];
    double trackDuration = [ticks isKindOfClass:[NSNumber class]] ? [ticks doubleValue] / 10000000.0 : 0;
    if (self.transcoding && trackDuration > 0) return trackDuration;
    AVPlayerItem *item = self.player.currentItem;
    double seconds = item ? CMTimeGetSeconds(item.duration) : 0;
    return isfinite(seconds) && seconds > 0 ? self.streamOffset + seconds : trackDuration;
}

- (BOOL)canSeek {
    AVPlayerItem *item = self.player.currentItem;
    return item.status == AVPlayerItemStatusReadyToPlay && self.duration > 0 &&
           (self.transcoding || item.seekableTimeRanges.count > 0);
}

- (void)seekTo:(double)seconds {
    if (!self.canSeek) return;
    if (self.transcoding) {
        double offset = MAX(0, MIN(self.duration - 0.1, seconds));
        // Progressive MP3 can advertise time ranges without accepting byte-range seeks.
        NSString *details = nil;
        NSURL *URL = [self.client streamURLForTrack:self.track forceMP3:YES startingAt:offset
                                      transcoding:NULL details:&details];
        if (!URL) return;
        self.retrying = YES;
        [self replaceItem:URL details:details transcoding:YES offset:offset];
        if (self.requestedPlayback) [self.player play];
        [self publish];
        return;
    }

    AVPlayerItem *item = self.player.currentItem;
    double offset = MAX(0, MIN(self.duration, seconds));
    [self.player seekToTime:CMTimeMakeWithSeconds(offset, 600) completionHandler:^(BOOL finished) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (item != self.player.currentItem) return;
            if (finished && self.requestedPlayback) [self.player play];
            [self publish];
        });
    }];
}

- (void)playTracks:(NSArray *)tracks startingAt:(NSUInteger)index {
    if (index >= tracks.count) return;
    self.orderedQueue = tracks;
    [self reorderQueueKeepingTrack:tracks[index]];
    [self loadTrack:YES];
}

- (void)prepareShuffledTracks:(NSArray *)tracks startIf:(BOOL (^)(void))startIf {
    if (!tracks.count) return;
    __weak LFMusicPlayer *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSArray *ordered = [tracks copy];
        NSArray *shuffled = ShuffledTracks(ordered, NSNotFound);
        dispatch_async(dispatch_get_main_queue(), ^{
            LFMusicPlayer *player = weakSelf;
            if (!player || !startIf()) return;
            player.orderedQueue = ordered;
            player.queue = shuffled;
            player.shuffled = YES;
            player.index = 0;
            [player loadTrack:YES];
        });
    });
}

- (void)reorderQueueKeepingTrack:(NSDictionary *)track {
    NSUInteger orderedIndex = [self.orderedQueue indexOfObjectIdenticalTo:track];
    if (orderedIndex == NSNotFound) return;
    if (!self.shuffled) {
        self.queue = self.orderedQueue;
        self.index = orderedIndex;
        return;
    }

    self.queue = ShuffledTracks(self.orderedQueue, orderedIndex);
    self.index = 0;
}

- (void)toggleShuffle {
    NSDictionary *track = self.track;
    if (!track) return;
    self.shuffled = !self.shuffled;
    [self reorderQueueKeepingTrack:track];
    [self publish];
}

- (void)cycleRepeat {
    self.repeatMode = (self.repeatMode + 1) % (LFRepeatOne + 1);
    [self publish];
}

- (void)loadTrack:(BOOL)play {
    self.retrying = NO;
    [self replaceWithTrack];
    if (play) [self resume];
    else [self publish];
}

- (void)replaceWithTrack {
    NSString *details = nil;
    BOOL transcoding = NO;
    NSURL *URL = [self.client streamURLForTrack:self.track forceMP3:NO startingAt:0 transcoding:&transcoding details:&details];
    [self replaceItem:URL details:details transcoding:transcoding offset:0];
}

- (void)replaceItem:(NSURL *)URL details:(NSString *)details transcoding:(BOOL)transcoding offset:(double)offset {
    self.transcoding = transcoding;
    self.streamOffset = offset;
    self.streamDetails = details;
    [self.player.currentItem removeObserver:self forKeyPath:@"status" context:ItemStatusContext];
    AVPlayerItem *item = URL ? [AVPlayerItem playerItemWithURL:URL] : nil;
    [item addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionNew context:ItemStatusContext];
    [self.player replaceCurrentItemWithPlayerItem:item];
}

- (void)resume {
    if (!self.track) return;
    if (!self.player.currentItem || self.player.currentItem.status == AVPlayerItemStatusFailed) {
        self.retrying = NO;
        [self replaceWithTrack];
    }
    if (!self.player.currentItem) {
        if (self.onError) self.onError(@"Jellyfin did not provide a playable track ID.");
        return;
    }
    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSError *error = nil;
    if (![session setCategory:AVAudioSessionCategoryPlayback error:&error] ||
        ![session setActive:YES error:&error]) {
        if (self.onError) self.onError(error.localizedDescription);
        return;
    }
    self.requestedPlayback = YES;
    [self.player play];
    [self publish];
}

- (void)pause {
    self.requestedPlayback = NO;
    self.resumeAfterInterruption = NO;
    [self.player pause];
    [self publish];
}

- (void)toggle {
    if (self.playing) [self pause];
    else [self resume];
}

- (void)previous {
    if (self.elapsed > 3 && self.canSeek) {
        [self seekTo:0];
    } else if (self.hasPrevious) {
        self.index = self.index > 0 ? self.index - 1 : self.queue.count - 1;
        [self loadTrack:self.playing];
    }
}

- (void)next {
    if (self.hasNext) {
        self.index = (self.index + 1) % self.queue.count;
        [self loadTrack:self.playing];
    }
}

- (void)stop {
    [self.player pause];
    self.requestedPlayback = NO;
    self.resumeAfterInterruption = NO;
    self.queue = @[];
    self.orderedQueue = @[];
    self.index = 0;
    [self replaceItem:nil details:nil transcoding:NO offset:0];
    [[AVAudioSession sharedInstance] setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:NULL];
    [self publish];
}

- (void)finished:(NSNotification *)notification {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (notification.object != self.player.currentItem) return;
        if (self.repeatMode == LFRepeatOne) {
            [self loadTrack:YES];
        } else if (self.hasNext) {
            self.index = (self.index + 1) % self.queue.count;
            [self loadTrack:YES];
        } else {
            [self stop];
        }
    });
}

- (void)failed:(NSNotification *)notification {
    dispatch_async(dispatch_get_main_queue(), ^{ [self recoverFromFailure:notification.object]; });
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
                        change:(NSDictionary *)change context:(void *)context {
    if (context != ItemStatusContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (object != self.player.currentItem) return;
        if (self.player.currentItem.status == AVPlayerItemStatusFailed) {
            [self recoverFromFailure:object];
        } else {
            [self publish];
        }
    });
}

- (void)recoverFromFailure:(AVPlayerItem *)item {
    if (item != self.player.currentItem) return;
    NSString *details = nil;
    NSURL *fallback = [self.client streamURLForTrack:self.track forceMP3:YES startingAt:0 transcoding:NULL details:&details];
    NSURL *original = [(AVURLAsset *)item.asset URL];
    if (!self.retrying && fallback && ![original isEqual:fallback]) {
        self.retrying = YES;
        [self replaceItem:fallback details:details transcoding:YES offset:0];
        if (self.requestedPlayback) [self.player play];
        [self publish];
        return;
    }
    [self replaceItem:nil details:nil transcoding:NO offset:0];
    [self pause];
    if (self.onError) self.onError(@"Playback failed. Check your Jellyfin connection and the server's audio transcoding permissions, then tap Play to retry.");
}

- (void)interruption:(NSNotification *)notification {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.track) return;
        if ([notification.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] == AVAudioSessionInterruptionTypeBegan) {
            BOOL wasPlaying = self.playing;
            [self pause];
            self.resumeAfterInterruption = wasPlaying;
        } else {
            BOOL shouldResume = self.resumeAfterInterruption &&
                ([notification.userInfo[AVAudioSessionInterruptionOptionKey] unsignedIntegerValue] & AVAudioSessionInterruptionOptionShouldResume);
            self.resumeAfterInterruption = NO;
            if (shouldResume) [self resume];
        }
    });
}

- (void)routeChanged:(NSNotification *)notification {
    NSUInteger reason = [notification.userInfo[AVAudioSessionRouteChangeReasonKey] unsignedIntegerValue];
    if (reason == AVAudioSessionRouteChangeReasonOldDeviceUnavailable) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self pause]; });
    }
}

- (void)publish {
    NSDictionary *track = self.track;
    NSMutableDictionary *info = nil;
    if (track) {
        info = [@{MPMediaItemPropertyTitle: JFString(track[@"Name"]) ?: @"Track",
                  MPNowPlayingInfoPropertyElapsedPlaybackTime: @(self.elapsed),
                  MPNowPlayingInfoPropertyPlaybackRate: @(self.player.rate)} mutableCopy];
        if (self.duration > 0) info[MPMediaItemPropertyPlaybackDuration] = @(self.duration);
        if (JFString(track[@"Album"])) info[MPMediaItemPropertyAlbumTitle] = track[@"Album"];
        if (JFString(track[@"AlbumArtist"])) info[MPMediaItemPropertyArtist] = track[@"AlbumArtist"];
    }
    [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = info;
    MPRemoteCommandCenter *remote = [MPRemoteCommandCenter sharedCommandCenter];
    remote.playCommand.enabled = track != nil && !self.playing;
    remote.pauseCommand.enabled = self.playing;
    remote.togglePlayPauseCommand.enabled = track != nil;
    remote.previousTrackCommand.enabled = track != nil;
    remote.nextTrackCommand.enabled = self.hasNext;
    if (self.onChange) self.onChange();
}

@end
