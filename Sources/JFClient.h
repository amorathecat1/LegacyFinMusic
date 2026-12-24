#import <Foundation/Foundation.h>

typedef void (^JFItemsCompletion)(NSArray *items, BOOL hasMore, NSError *error);

@interface JFClient : NSObject
+ (NSURL *)serverURLFromText:(NSString *)text;
- (instancetype)initWithServer:(NSURL *)server deviceID:(NSString *)deviceID;
- (void)signInAs:(NSString *)username password:(NSString *)password completion:(void (^)(NSError *error))completion;
- (void)loadItemsOfType:(NSString *)type parent:(NSString *)parent offset:(NSUInteger)offset completion:(JFItemsCompletion)completion;
- (NSURL *)streamURLForTrack:(NSDictionary *)track forceMP3:(BOOL)forceMP3;
@end

NSString *JFString(id value);
