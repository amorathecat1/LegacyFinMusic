/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

#import "JFClient.h"
#import <UIKit/UIKit.h>
#import <ImageIO/ImageIO.h>
#import <Security/Security.h>

static const NSUInteger JFPageSize = 100;
static const NSUInteger JFShufflePageSize = 300;

static BOOL UsesSmallMemoryBudget(void) {
    return [NSProcessInfo processInfo].physicalMemory <= 512ULL * 1024 * 1024;
}

NSString *JFString(id value) {
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

static NSError *JFError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"LegacyFinMusic.Jellyfin" code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

NSDictionary *JFPrimaryMediaSource(NSDictionary *track) {
    NSArray *sources = [track[@"MediaSources"] isKindOfClass:[NSArray class]] ? track[@"MediaSources"] : nil;
    return [sources.firstObject isKindOfClass:[NSDictionary class]] ? sources.firstObject : nil;
}

NSDictionary *JFAudioStream(NSDictionary *track) {
    NSDictionary *source = JFPrimaryMediaSource(track);
    id rawStreams = source[@"MediaStreams"] ?: track[@"MediaStreams"];
    NSArray *streams = [rawStreams isKindOfClass:[NSArray class]] ? rawStreams : nil;
    NSDictionary *first = nil;
    for (id stream in streams) {
        if (![stream isKindOfClass:[NSDictionary class]] || ![JFString(stream[@"Type"]) isEqualToString:@"Audio"]) continue;
        if ([stream[@"Index"] isEqual:source[@"DefaultAudioStreamIndex"]]) return stream;
        if (!first) first = stream;
    }
    return first;
}

static NSString *DirectStreamDetails(NSDictionary *track, NSDictionary *source, NSString *container) {
    NSDictionary *audio = JFAudioStream(track);
    NSString *codec = JFString(audio[@"Codec"]);
    if (!codec.length) codec = [@[@"aac", @"mp3"] containsObject:container] ? container : nil;
    id bitrate = audio[@"BitRate"];
    if (![bitrate isKindOfClass:[NSNumber class]] || [bitrate integerValue] <= 0) bitrate = source[@"Bitrate"];
    NSMutableArray *fields = [NSMutableArray arrayWithObject:@"Direct play"];
    if (codec.length) [fields addObject:codec.uppercaseString];
    if ([bitrate isKindOfClass:[NSNumber class]] && [bitrate integerValue] > 0) {
        [fields addObject:[NSString stringWithFormat:@"%.0f kbps", [bitrate doubleValue] / 1000.0]];
    }
    return [fields componentsJoinedByString:@"  ·  "];
}

static NSDictionary *SessionKeychainQuery(void) {
    return @{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
             (__bridge id)kSecAttrService: @"org.legacyfin.music.session",
             (__bridge id)kSecAttrAccount: @"current"};
}

@interface JFRedirectPolicy : NSObject <NSURLSessionTaskDelegate>
@end

@implementation JFRedirectPolicy

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
             completionHandler:(void (^)(NSURLRequest *))completionHandler {
    NSURL *original = task.originalRequest.URL;
    NSURL *target = request.URL;
    NSInteger originalPort = original.port ? original.port.integerValue : ([original.scheme.lowercaseString isEqual:@"https"] ? 443 : 80);
    NSInteger targetPort = target.port ? target.port.integerValue : ([target.scheme.lowercaseString isEqual:@"https"] ? 443 : 80);
    BOOL sameOrigin = [original.scheme.lowercaseString isEqual:target.scheme.lowercaseString] &&
                      [original.host.lowercaseString isEqual:target.host.lowercaseString] &&
                      originalPort == targetPort;
    completionHandler(sameOrigin ? request : nil);
}

@end

@interface JFClient ()
@property (nonatomic, copy) NSURL *server;
@property (nonatomic, copy) NSString *deviceID;
@property (nonatomic, copy) NSString *token;
@property (nonatomic, copy) NSString *userID;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSCache *artwork;
@end

@implementation JFClient

+ (NSURL *)serverURLFromText:(NSString *)text {
    NSString *trimmed = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSURLComponents *parts = [NSURLComponents componentsWithString:trimmed];
    NSString *scheme = parts.scheme.lowercaseString;
    if (!parts.host.length || parts.user || parts.password || parts.query || parts.fragment ||
        (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"])) {
        return nil;
    }
    if ([parts.host rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].location != NSNotFound ||
        (parts.port && (parts.port.integerValue < 1 || parts.port.integerValue > 65535))) {
        return nil;
    }
    return parts.URL;
}

+ (NSArray *)transcodeBitrateOptions {
    return @[@96, @128, @160, @192, @256, @320];
}

+ (NSUInteger)transcodeBitrateKbps {
    NSInteger saved = [[NSUserDefaults standardUserDefaults] integerForKey:@"TranscodeBitrateKbps"];
    return [[self transcodeBitrateOptions] containsObject:@(saved)] ? (NSUInteger)saved : 192;
}

+ (void)setTranscodeBitrateKbps:(NSUInteger)bitrate {
    if (![[self transcodeBitrateOptions] containsObject:@(bitrate)]) return;
    [[NSUserDefaults standardUserDefaults] setInteger:(NSInteger)bitrate forKey:@"TranscodeBitrateKbps"];
}

+ (instancetype)restoreSession {
    NSMutableDictionary *query = [SessionKeychainQuery() mutableCopy];
    query[(__bridge id)kSecReturnData] = @YES;
    query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    id data = CFBridgingRelease(result);
    if (status != errSecSuccess || ![data isKindOfClass:[NSData class]]) return nil;

    id decoded = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    NSDictionary *session = [decoded isKindOfClass:[NSDictionary class]] ? decoded : nil;
    NSURL *server = [self serverURLFromText:JFString(session[@"server"])];
    NSString *device = JFString(session[@"device"]);
    NSString *user = JFString(session[@"user"]);
    NSString *token = JFString(session[@"token"]);
    if (!server || !device.length || !user.length || !token.length) return nil;
    JFClient *client = [[self alloc] initWithServer:server deviceID:device];
    client.userID = user;
    client.token = token;
    return client;
}

- (BOOL)saveSession {
    if (!self.server || !self.deviceID.length || !self.userID.length || !self.token.length) return NO;
    NSDictionary *session = @{@"server": self.server.absoluteString, @"device": self.deviceID,
                              @"user": self.userID, @"token": self.token};
    NSData *data = [NSJSONSerialization dataWithJSONObject:session options:0 error:NULL];
    if (!data) return NO;

    NSDictionary *query = SessionKeychainQuery();
    NSMutableDictionary *entry = [query mutableCopy];
    entry[(__bridge id)kSecValueData] = data;
    entry[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    OSStatus status = SecItemAdd((__bridge CFDictionaryRef)entry, NULL);
    if (status == errSecDuplicateItem) {
        NSDictionary *update = @{(__bridge id)kSecValueData: data};
        status = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)update);
    }
    return status == errSecSuccess;
}

+ (BOOL)clearSavedSession {
    OSStatus status = SecItemDelete((__bridge CFDictionaryRef)SessionKeychainQuery());
    return status == errSecSuccess || status == errSecItemNotFound;
}

- (instancetype)initWithServer:(NSURL *)server deviceID:(NSString *)deviceID {
    self = [super init];
    if (self) {
        _server = [server copy];
        _deviceID = [deviceID copy];
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        config.timeoutIntervalForRequest = 20;
        config.HTTPMaximumConnectionsPerHost = 4;
        _artwork = [NSCache new];
        _artwork.totalCostLimit = (UsesSmallMemoryBudget() ? 8 : 18) * 1024 * 1024;
        _artwork.countLimit = 160;
        config.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        _session = [NSURLSession sessionWithConfiguration:config delegate:[JFRedirectPolicy new] delegateQueue:nil];
    }
    return self;
}

- (void)dealloc {
    [_session finishTasksAndInvalidate];
}

- (NSURLComponents *)componentsForPath:(NSString *)path {
    NSURLComponents *parts = [NSURLComponents componentsWithURL:self.server resolvingAgainstBaseURL:NO];
    NSString *prefix = parts.percentEncodedPath ?: @"";
    while ([prefix hasSuffix:@"/"]) {
        prefix = [prefix substringToIndex:prefix.length - 1];
    }
    parts.percentEncodedPath = [prefix stringByAppendingString:path];
    return parts;
}

- (void)authorizeRequest:(NSMutableURLRequest *)request {
    NSString *version = JFString([[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"]);
    NSString *authorization = [NSString stringWithFormat:
        @"MediaBrowser Client=\"LegacyFinMusic\", Device=\"Legacy iOS\", DeviceId=\"%@\", Version=\"%@\"",
        self.deviceID, version ?: @"0"];
    if (self.token.length) {
        authorization = [authorization stringByAppendingFormat:@", Token=\"%@\"", self.token];
    }
    [request setValue:authorization forHTTPHeaderField:@"Authorization"];
}

- (NSURLSessionDataTask *)requestPath:(NSString *)path query:(NSArray *)query body:(NSDictionary *)body
         completion:(void (^)(NSDictionary *, NSError *))completion {
    NSURLComponents *parts = [self componentsForPath:path];
    parts.queryItems = query;
    parts.percentEncodedQuery = [parts.percentEncodedQuery stringByReplacingOccurrencesOfString:@"+" withString:@"%2B"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:parts.URL];
    [self authorizeRequest:request];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    if (body) {
        request.HTTPMethod = @"POST";
        request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:NULL];
        [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    }
    NSString *requestToken = self.token;
    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request
                      completionHandler:^(NSData *data, NSURLResponse *response, NSError *networkError) {
        NSError *error = networkError;
        NSDictionary *result = nil;
        if (!error) {
            NSInteger code = [(NSHTTPURLResponse *)response statusCode];
            if (code == 401 || code == 403) {
                NSString *message = body ? @"Jellyfin rejected the sign-in. Check your username and password."
                                         : @"Jellyfin denied this request. Sign in again to renew your session.";
                error = JFError(code, message);
            } else if (code < 200 || code >= 300) {
                error = JFError(code, [NSString stringWithFormat:@"Jellyfin returned HTTP %ld.", (long)code]);
            } else {
                id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
                if ([json isKindOfClass:[NSDictionary class]]) {
                    result = json;
                } else {
                    error = JFError(0, @"The server returned an unexpected response. Check the Jellyfin address.");
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error.code == 401 && requestToken.length && [self.token isEqualToString:requestToken] && self.onSessionExpired) {
                self.token = nil;
                self.onSessionExpired();
            }
            completion(result, error);
        });
    }];
    [task resume];
    return task;
}

- (void)signInAs:(NSString *)username password:(NSString *)password completion:(void (^)(NSError *))completion {
    [self requestPath:@"/Users/AuthenticateByName" query:nil
                 body:@{@"Username": username, @"Pw": password}
           completion:^(NSDictionary *json, NSError *error) {
        if (error) {
            completion(error);
            return;
        }
        NSDictionary *user = [json[@"User"] isKindOfClass:[NSDictionary class]] ? json[@"User"] : nil;
        NSString *userID = JFString(user[@"Id"]);
        NSString *token = JFString(json[@"AccessToken"]);
        if (!userID.length || !token.length) {
            completion(JFError(0, @"Jellyfin did not return an account and access token."));
            return;
        }
        self.userID = userID;
        self.token = token;
        completion(nil);
    }];
}

- (NSURLSessionDataTask *)loadItemsOfType:(NSString *)type parent:(NSString *)parent artistID:(NSString *)artistID
                              searchTerm:(NSString *)searchTerm offset:(NSUInteger)offset completion:(JFItemsCompletion)completion {
    return [self loadItemsOfType:type parent:parent artistID:artistID searchTerm:searchTerm offset:offset
                          limit:JFPageSize mediaFields:@"MediaSources,MediaStreams" completion:completion];
}

- (NSURLSessionDataTask *)loadArtistsMatching:(NSString *)searchTerm completion:(JFItemsCompletion)completion {
    NSArray *query = @[[NSURLQueryItem queryItemWithName:@"userId" value:self.userID],
                       [NSURLQueryItem queryItemWithName:@"searchTerm" value:searchTerm],
                       [NSURLQueryItem queryItemWithName:@"includeItemTypes" value:@"Audio"],
                       [NSURLQueryItem queryItemWithName:@"enableUserData" value:@"false"],
                       [NSURLQueryItem queryItemWithName:@"enableTotalRecordCount" value:@"false"],
                       [NSURLQueryItem queryItemWithName:@"limit" value:@"12"]];
    return [self loadPageAtPath:@"/Artists" query:query offset:0 limit:12 completion:completion];
}

- (void)loadShuffleItemsForParent:(NSString *)parent artistID:(NSString *)artistID
                           offset:(NSUInteger)offset completion:(JFItemsCompletion)completion {
    NSUInteger limit = UsesSmallMemoryBudget() ? JFPageSize : JFShufflePageSize;
    [self loadItemsOfType:@"Audio" parent:parent artistID:artistID searchTerm:nil offset:offset
                   limit:limit mediaFields:@"MediaSources" completion:completion];
}

- (NSURLSessionDataTask *)loadItemsOfType:(NSString *)type parent:(NSString *)parent artistID:(NSString *)artistID
                              searchTerm:(NSString *)searchTerm offset:(NSUInteger)offset limit:(NSUInteger)limit
                             mediaFields:(NSString *)mediaFields completion:(JFItemsCompletion)completion {
    NSString *sort = parent.length ? @"ParentIndexNumber,IndexNumber,SortName" : @"SortName";
    NSMutableArray *query = [NSMutableArray arrayWithArray:@[
        [NSURLQueryItem queryItemWithName:@"userId" value:self.userID],
        [NSURLQueryItem queryItemWithName:@"recursive" value:@"true"],
        [NSURLQueryItem queryItemWithName:@"includeItemTypes" value:type],
        [NSURLQueryItem queryItemWithName:@"sortBy" value:sort],
        [NSURLQueryItem queryItemWithName:@"sortOrder" value:@"Ascending"],
        [NSURLQueryItem queryItemWithName:@"enableImages" value:@"true"],
        [NSURLQueryItem queryItemWithName:@"enableTotalRecordCount" value:@"true"],
        [NSURLQueryItem queryItemWithName:@"imageTypeLimit" value:@"1"],
        [NSURLQueryItem queryItemWithName:@"enableImageTypes" value:@"Primary"],
        [NSURLQueryItem queryItemWithName:@"enableUserData" value:@"false"],
        [NSURLQueryItem queryItemWithName:@"startIndex" value:[@(offset) stringValue]],
        [NSURLQueryItem queryItemWithName:@"limit" value:[@(limit) stringValue]]
    ]];
    if (parent.length) [query addObject:[NSURLQueryItem queryItemWithName:@"parentId" value:parent]];
    if (artistID.length) [query addObject:[NSURLQueryItem queryItemWithName:@"artistIds" value:artistID]];
    if (searchTerm.length) [query addObject:[NSURLQueryItem queryItemWithName:@"searchTerm" value:searchTerm]];
    if ([type isEqualToString:@"Audio"]) [query addObject:[NSURLQueryItem queryItemWithName:@"fields" value:mediaFields]];
    return [self loadPageAtPath:@"/Items" query:query offset:offset limit:limit completion:completion];
}

- (NSURLSessionDataTask *)loadPageAtPath:(NSString *)path query:(NSArray *)query offset:(NSUInteger)offset
                                  limit:(NSUInteger)limit completion:(JFItemsCompletion)completion {
    return [self requestPath:path query:query body:nil completion:^(NSDictionary *json, NSError *error) {
        if (error) {
            completion(nil, NO, error);
            return;
        }
        id items = json[@"Items"];
        if (![items isKindOfClass:[NSArray class]]) {
            completion(nil, NO, JFError(0, @"Jellyfin did not return a library list."));
            return;
        }
        for (id item in items) {
            if (![item isKindOfClass:[NSDictionary class]] || !JFString(item[@"Id"]).length) {
                completion(nil, NO, JFError(0, @"Jellyfin returned an item without an ID."));
                return;
            }
        }
        NSNumber *total = [json[@"TotalRecordCount"] isKindOfClass:[NSNumber class]] ? json[@"TotalRecordCount"] : nil;
        BOOL more = [items count] && (total ? offset + [items count] < total.unsignedIntegerValue
                                           : [items count] == limit);
        completion(items, more, nil);
    }];
}

- (NSURLSessionDataTask *)loadArtworkForItem:(NSDictionary *)item size:(NSUInteger)size
                                   completion:(void (^)(UIImage *))completion {
    NSDictionary *tags = [item[@"ImageTags"] isKindOfClass:[NSDictionary class]] ? item[@"ImageTags"] : nil;
    NSString *tag = JFString(tags[@"Primary"]);
    NSString *itemID = JFString(item[@"Id"]);
    if (!tag.length && JFString(item[@"AlbumId"]).length) {
        itemID = item[@"AlbumId"];
        tag = JFString(item[@"AlbumPrimaryImageTag"]);
    }
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF-"] invertedSet];
    if (!itemID.length || [itemID rangeOfCharacterFromSet:invalid].location != NSNotFound ||
        (!tag.length && !JFString(item[@"AlbumId"]).length)) {
        completion(nil);
        return nil;
    }

    NSString *key = [NSString stringWithFormat:@"%@:%@:%lu", itemID, tag ?: @"", (unsigned long)size];
    id cached = [self.artwork objectForKey:key];
    if (cached) {
        completion(cached == [NSNull null] ? nil : cached);
        return nil;
    }
    NSURLComponents *parts = [self componentsForPath:[NSString stringWithFormat:@"/Items/%@/Images/Primary", itemID]];
    NSString *side = [@(size) stringValue];
    parts.queryItems = @[[NSURLQueryItem queryItemWithName:@"maxWidth" value:side],
                         [NSURLQueryItem queryItemWithName:@"maxHeight" value:side],
                         [NSURLQueryItem queryItemWithName:@"quality" value:@"85"]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:parts.URL];
    [self authorizeRequest:request];
    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [(NSHTTPURLResponse *)response statusCode];
        if (error.code == NSURLErrorCancelled) return;
        UIImage *image = nil;
        if (status == 200 && data.length && data.length <= 4 * 1024 * 1024) {
            CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
            if (source) {
                NSDictionary *options = @{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
                    (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
                    (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @(size)};
                CGImageRef thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
                if (thumbnail) {
                    image = [UIImage imageWithCGImage:thumbnail];
                    [self.artwork setObject:image forKey:key cost:CGImageGetBytesPerRow(thumbnail) * CGImageGetHeight(thumbnail)];
                    CGImageRelease(thumbnail);
                }
                CFRelease(source);
            }
        } else if (status == 404) {
            [self.artwork setObject:[NSNull null] forKey:key];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(image); });
    }];
    [task resume];
    return task;
}

- (NSURL *)streamURLForTrack:(NSDictionary *)track forceMP3:(BOOL)forceMP3 startingAt:(NSTimeInterval)seconds
                 transcoding:(BOOL *)transcoding details:(NSString **)details {
    if (details) *details = nil;
    if (transcoding) *transcoding = NO;
    NSString *itemID = JFString(track[@"Id"]);
    if (!itemID.length || [itemID rangeOfCharacterFromSet:
        [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF-"] invertedSet]].location != NSNotFound) {
        return nil;
    }

    NSDictionary *source = JFPrimaryMediaSource(track);
    NSString *container = JFString(source[@"Container"]).lowercaseString ?: JFString(track[@"Container"]).lowercaseString;
    BOOL direct = !forceMP3 && [@[@"mp3", @"aac", @"m4a", @"mp4", @"wav", @"aiff", @"aif", @"caf"] containsObject:container ?: @""];
    NSString *path = direct ? [NSString stringWithFormat:@"/Audio/%@/stream.%@", itemID, container]
                            : [NSString stringWithFormat:@"/Audio/%@/main.m3u8", itemID];
    NSURLComponents *parts = [self componentsForPath:path];
    NSMutableArray *query = [NSMutableArray arrayWithArray:@[
        [NSURLQueryItem queryItemWithName:@"static" value:direct ? @"true" : @"false"],
        [NSURLQueryItem queryItemWithName:@"ApiKey" value:self.token]
    ]];
    NSString *sourceID = JFString(source[@"Id"]);
    if (sourceID.length) {
        [query addObject:[NSURLQueryItem queryItemWithName:@"mediaSourceId" value:sourceID]];
    }
    NSUInteger bitrateKbps = [[self class] transcodeBitrateKbps];
    if (!direct) {
        // HLS: a finite playlist, so the player knows where the song ends and can seek.
        [query addObject:[NSURLQueryItem queryItemWithName:@"deviceId" value:self.deviceID]];
        [query addObject:[NSURLQueryItem queryItemWithName:@"segmentContainer" value:@"ts"]];
        [query addObject:[NSURLQueryItem queryItemWithName:@"playSessionId" value:[NSUUID UUID].UUIDString]];
        [query addObject:[NSURLQueryItem queryItemWithName:@"audioCodec" value:@"aac"]];
        [query addObject:[NSURLQueryItem queryItemWithName:@"audioBitRate" value:[@(bitrateKbps * 1000) stringValue]]];
        [query addObject:[NSURLQueryItem queryItemWithName:@"audioChannels" value:@"2"]];
    }
    parts.queryItems = query;
    NSURL *URL = parts.URL;
    if (URL && transcoding) *transcoding = !direct;
    if (URL && details) {
        *details = direct ? DirectStreamDetails(track, source, container) :
            [NSString stringWithFormat:@"Transcoding  ·  AAC  ·  %lu kbps target", (unsigned long)bitrateKbps];
    }
    return URL;
}

@end
