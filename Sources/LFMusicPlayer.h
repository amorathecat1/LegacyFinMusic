/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

#import <Foundation/Foundation.h>

@class JFClient;

typedef NS_ENUM(NSUInteger, LFRepeatMode) {
    LFRepeatOff,
    LFRepeatAll,
    LFRepeatOne
};

@interface LFMusicPlayer : NSObject
@property (nonatomic, copy) void (^onChange)(void);
@property (nonatomic, copy) void (^onError)(NSString *message);
@property (nonatomic, readonly) NSDictionary *track;
@property (nonatomic, readonly) NSString *playbackDetails;
@property (nonatomic, copy) NSString *shufflePreparationStatus;
@property (nonatomic, readonly) BOOL playing;
@property (nonatomic, readonly, getter=isShuffled) BOOL shuffled;
@property (nonatomic, readonly) LFRepeatMode repeatMode;
@property (nonatomic, readonly) BOOL hasPrevious;
@property (nonatomic, readonly) BOOL hasNext;
@property (nonatomic, readonly) double elapsed;
@property (nonatomic, readonly) double duration;
@property (nonatomic, readonly) BOOL canSeek;

- (instancetype)initWithClient:(JFClient *)client;
- (void)playTracks:(NSArray *)tracks startingAt:(NSUInteger)index;
- (void)prepareShuffledTracks:(NSArray *)tracks startIf:(BOOL (^)(void))startIf;
- (void)toggleShuffle;
- (void)cycleRepeat;
- (void)toggle;
- (void)previous;
- (void)next;
- (void)seekTo:(double)seconds;
- (void)stop;
@end
