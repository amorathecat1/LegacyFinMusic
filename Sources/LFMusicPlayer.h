#import <Foundation/Foundation.h>

@class JFClient;

@interface LFMusicPlayer : NSObject
@property (nonatomic, copy) void (^onChange)(void);
@property (nonatomic, copy) void (^onError)(NSString *message);
@property (nonatomic, readonly) NSDictionary *track;
@property (nonatomic, readonly) BOOL playing;
@property (nonatomic, readonly) BOOL hasPrevious;
@property (nonatomic, readonly) BOOL hasNext;
@property (nonatomic, readonly) double elapsed;
@property (nonatomic, readonly) double duration;
@property (nonatomic, readonly) BOOL canSeek;

- (instancetype)initWithClient:(JFClient *)client;
- (void)playTracks:(NSArray *)tracks startingAt:(NSUInteger)index;
- (void)toggle;
- (void)previous;
- (void)next;
- (void)seekTo:(double)seconds;
- (void)stop;
@end
