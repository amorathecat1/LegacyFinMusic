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

static BOOL LFStreamEndedEarly(double position, double duration) {
    double tolerance = fmax(5.0, fmin(12.0, duration * 0.02));
    return duration > tolerance && position < duration - tolerance;
}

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
@property (nonatomic, copy) NSString *streamDetails;
@property (nonatomic) BOOL transcoding;
@property (nonatomic) double streamOffset;
@property (nonatomic) double furthestPosition;
@property (nonatomic) BOOL recoveryAttempted;
@property (nonatomic) BOOL seeking;
@property (nonatomic) NSUInteger seekVersion;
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
            [player updatePlaybackClock];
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

- (double)rawElapsed {
    double seconds = CMTimeGetSeconds(self.player.currentTime);
    return self.streamOffset + (isfinite(seconds) && seconds >= 0 ? seconds : 0);
}

- (double)elapsed {
    double position = self.rawElapsed;
    double duration = self.transcoding ? self.trackDuration : 0;
    return duration > 0 ? MIN(position, duration) : position;
}

- (void)updatePlaybackClock {
    double position = self.rawElapsed;
    if (!self.seeking) self.furthestPosition = MAX(self.furthestPosition, position);
    if (self.transcoding && self.requestedPlayback && self.player.currentItem.status == AVPlayerItemStatusReadyToPlay) {
        double duration = self.trackDuration;
        if (duration > 0 && position >= duration + 5.0) {
            NSLog(@"LegacyFinMusic: MP3 stream exceeded track duration (%.1fs of %.1fs).", position, duration);
            [self finishCurrentTrack];
            return;
        }
    }
    if (self.onChange) self.onChange();
}

- (double)trackDuration {
    id ticks = self.track[@"RunTimeTicks"];
    return [ticks isKindOfClass:[NSNumber class]] ? [ticks doubleValue] / 10000000.0 : 0;
}

- (double)duration {
    double trackDuration = self.trackDuration;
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
        self.recoveryAttempted = NO;
        [self replaceItem:URL details:details transcoding:YES offset:offset];
        if (self.requestedPlayback) [self.player play];
        [self publish];
        return;
    }

    AVPlayerItem *item = self.player.currentItem;
    double offset = MAX(0, MIN(self.duration, seconds));
    self.seeking = YES;
    NSUInteger version = ++self.seekVersion;
    [self.player seekToTime:CMTimeMakeWithSeconds(offset, 600) completionHandler:^(BOOL finished) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (item != self.player.currentItem || version != self.seekVersion) return;
            self.seeking = NO;
            if (!finished) return;
            self.furthestPosition = self.elapsed;
            self.recoveryAttempted = NO;
            if (self.requestedPlayback) [self.player play];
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
    self.recoveryAttempted = NO;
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
    self.furthestPosition = offset;
    self.seeking = NO;
    self.streamDetails = details;
    [self.player.currentItem removeObserver:self forKeyPath:@"status" context:ItemStatusContext];
    AVPlayerItem *item = URL ? [AVPlayerItem playerItemWithURL:URL] : nil;
    [item addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionNew context:ItemStatusContext];
    [self.player replaceCurrentItemWithPlayerItem:item];
}

- (void)resume {
    if (!self.track) return;
    if (!self.player.currentItem || self.player.currentItem.status == AVPlayerItemStatusFailed) {
        double offset = self.furthestPosition;
        if (offset <= 0 || ![self openMP3At:offset]) [self replaceWithTrack];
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
        NSLog(@"LegacyFinMusic: Previous command restarted the current track.");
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
        double position = MAX(self.rawElapsed, self.furthestPosition);
        if (self.transcoding && LFStreamEndedEarly(position, self.trackDuration)) {
            NSLog(@"LegacyFinMusic: MP3 stream ended early at %.1fs of %.1fs.", position, self.trackDuration);
            [self recoverFromFailure:notification.object];
            return;
        }
        [self finishCurrentTrack];
    });
}

- (void)finishCurrentTrack {
    BOOL shouldPlay = self.requestedPlayback;
    if (self.repeatMode == LFRepeatOne) {
        NSLog(@"LegacyFinMusic: repeating completed track (Repeat One).");
        [self loadTrack:shouldPlay];
    } else if (self.hasNext) {
        self.index = (self.index + 1) % self.queue.count;
        [self loadTrack:shouldPlay];
    } else {
        [self stop];
    }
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

- (BOOL)openMP3At:(double)offset {
    if (self.trackDuration > 0) offset = MIN(offset, MAX(0, self.trackDuration - 5.0));
    NSString *details = nil;
    NSURL *URL = [self.client streamURLForTrack:self.track forceMP3:YES startingAt:offset
                                  transcoding:NULL details:&details];
    if (!URL) return NO;
    [self replaceItem:URL details:details transcoding:YES offset:offset];
    return YES;
}

- (void)recoverFromFailure:(AVPlayerItem *)item {
    if (item != self.player.currentItem) return;
    double position = MAX(self.rawElapsed, self.furthestPosition);
    if (!self.recoveryAttempted && (!self.transcoding || position >= 1.0)) {
        self.recoveryAttempted = YES;
        if ([self openMP3At:position]) {
            NSLog(@"LegacyFinMusic: recovering interrupted audio at %.1fs.", self.streamOffset);
            if (self.requestedPlayback) [self.player play];
            [self publish];
            return;
        }
    }
    [self replaceItem:nil details:nil transcoding:NO offset:position];
    [self pause];
    if (self.onError) self.onError(@"The audio stream stopped early. Tap Play to retry or Next to skip.");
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
