/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

#import <Foundation/Foundation.h>

typedef void (^JFItemsCompletion)(NSArray *items, BOOL hasMore, NSError *error);

@class UIImage;

@interface JFClient : NSObject
@property (nonatomic, copy) void (^onSessionExpired)(void);
+ (NSArray *)transcodeBitrateOptions;
+ (NSUInteger)transcodeBitrateKbps;
+ (void)setTranscodeBitrateKbps:(NSUInteger)bitrate;
+ (instancetype)restoreSession;
+ (BOOL)clearSavedSession;
- (BOOL)saveSession;
+ (NSURL *)serverURLFromText:(NSString *)text;
- (instancetype)initWithServer:(NSURL *)server deviceID:(NSString *)deviceID;
- (void)signInAs:(NSString *)username password:(NSString *)password completion:(void (^)(NSError *error))completion;
- (void)loadItemsOfType:(NSString *)type parent:(NSString *)parent offset:(NSUInteger)offset completion:(JFItemsCompletion)completion;
- (void)loadShuffleItemsForParent:(NSString *)parent offset:(NSUInteger)offset completion:(JFItemsCompletion)completion;
- (NSURLSessionDataTask *)loadArtworkForItem:(NSDictionary *)item size:(NSUInteger)size completion:(void (^)(UIImage *image))completion;
- (NSURL *)streamURLForTrack:(NSDictionary *)track forceMP3:(BOOL)forceMP3 details:(NSString **)details;
@end

NSString *JFString(id value);
NSDictionary *JFPrimaryMediaSource(NSDictionary *track);
NSDictionary *JFAudioStream(NSDictionary *track);
