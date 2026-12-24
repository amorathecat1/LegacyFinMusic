/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

#import <UIKit/UIKit.h>
#import "JFClient.h"
#import "LFMusicPlayer.h"

static UIColor *Accent(void) {
    return [UIColor colorWithRed:0.09 green:0.41 blue:0.38 alpha:1.0];
}

static void ShowError(UIViewController *controller, NSString *title, NSString *message) {
    if (!controller.view.window || controller.presentedViewController) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [controller presentViewController:alert animated:YES completion:nil];
}

static UILabel *MessageLabel(NSString *message) {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 320, 64)];
    label.text = message;
    label.textAlignment = NSTextAlignmentCenter;
    label.textColor = [UIColor darkGrayColor];
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    label.numberOfLines = 0;
    return label;
}

static NSString *TrackArtist(NSDictionary *track) {
    NSArray *artists = [track[@"Artists"] isKindOfClass:[NSArray class]] ? track[@"Artists"] : nil;
    NSMutableArray *names = [NSMutableArray array];
    for (id artist in artists) {
        if (JFString(artist).length) [names addObject:artist];
    }
    return names.count ? [names componentsJoinedByString:@", "] : JFString(track[@"AlbumArtist"]);
}

@interface LoginController : UITableViewController <UITextFieldDelegate>
@property (nonatomic, copy) void (^onLogin)(JFClient *client);
@end

@implementation LoginController {
    NSArray *_fields;
    UIBarButtonItem *_connect;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Jellyfin Sign In";
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSArray *labels = @[@"Server URL", @"Username", @"Password"];
    NSArray *values = @[[defaults stringForKey:@"Server"] ?: @"", [defaults stringForKey:@"Username"] ?: @"", @""];
    NSMutableArray *fields = [NSMutableArray array];
    for (NSUInteger index = 0; index < labels.count; index++) {
        UITextField *field = [UITextField new];
        field.placeholder = labels[index];
        field.accessibilityLabel = labels[index];
        field.text = values[index];
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
        field.keyboardType = index == 0 ? UIKeyboardTypeURL : UIKeyboardTypeDefault;
        field.secureTextEntry = index == 2;
        field.returnKeyType = index == 2 ? UIReturnKeyGo : UIReturnKeyNext;
        field.delegate = self;
        [fields addObject:field];
    }
    _fields = fields;
    _connect = [[UIBarButtonItem alloc] initWithTitle:@"Sign In" style:UIBarButtonItemStyleDone
                                             target:self action:@selector(connect)];
    self.navigationItem.rightBarButtonItem = _connect;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return _fields.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    UITextField *field = _fields[indexPath.row];
    field.frame = CGRectInset(cell.contentView.bounds, 16, 2);
    field.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [cell.contentView addSubview:field];
    return cell;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return @"Enter the full address, such as https://jellyfin.example.com.";
}

- (BOOL)textFieldShouldReturn:(UITextField *)field {
    NSUInteger index = [_fields indexOfObjectIdenticalTo:field];
    if (index + 1 < _fields.count) [_fields[index + 1] becomeFirstResponder];
    else [self connect];
    return YES;
}

- (void)connect {
    if (!_connect.enabled) return;
    UITextField *server = _fields[0];
    UITextField *username = _fields[1];
    UITextField *password = _fields[2];
    NSURL *URL = [JFClient serverURLFromText:server.text];
    NSString *name = [username.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!URL || !name.length) {
        ShowError(self, @"Check the sign-in details", @"Enter an HTTP or HTTPS Jellyfin address and your username.");
        return;
    }
    [self.view endEditing:YES];
    if ([URL.scheme.lowercaseString isEqual:@"http"]) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Connect over HTTP?"
            message:@"Your password and session token will travel unencrypted. Continue only on your trusted home network."
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"Connect" style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) { [self connectTo:URL username:name password:password.text ?: @""]; }]];
        [self presentViewController:alert animated:YES completion:nil];
    } else {
        [self connectTo:URL username:name password:password.text ?: @""];
    }
}

- (void)connectTo:(NSURL *)URL username:(NSString *)username password:(NSString *)password {
    _connect.enabled = NO;
    _connect.title = @"Signing In…";
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *device = [defaults stringForKey:@"DeviceID"];
    if (!device.length) {
        device = [NSUUID UUID].UUIDString;
        [defaults setObject:device forKey:@"DeviceID"];
    }
    JFClient *client = [[JFClient alloc] initWithServer:URL deviceID:device];
    [client signInAs:username password:password completion:^(NSError *error) {
        self->_connect.enabled = YES;
        self->_connect.title = @"Sign In";
        if (error) {
            ShowError(self, @"Sign-in failed", error.localizedDescription);
            return;
        }
        [defaults setObject:URL.absoluteString forKey:@"Server"];
        [defaults setObject:username forKey:@"Username"];
        [(UITextField *)self->_fields[2] setText:@""];
        if (self.onLogin) self.onLogin(client);
    }];
}

@end

@interface LibraryController : UITableViewController
- (instancetype)initWithClient:(JFClient *)client player:(LFMusicPlayer *)player album:(NSDictionary *)album;
@property (nonatomic, copy) void (^onSignOut)(void);
@property (nonatomic, copy) void (^onShowPlayer)(void);
@end

@implementation LibraryController {
    JFClient *_client;
    LFMusicPlayer *_player;
    NSDictionary *_album;
    NSMutableArray *_items;
    UIRefreshControl *_refresh;
    UISegmentedControl *_categories;
    UIButton *_footer;
    BOOL _hasMore;
    BOOL _loading;
    NSUInteger _requestVersion;
}

- (instancetype)initWithClient:(JFClient *)client player:(LFMusicPlayer *)player album:(NSDictionary *)album {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _client = client;
        _player = player;
        _album = album;
        _items = [NSMutableArray array];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    if (_album) {
        self.title = JFString(_album[@"Name"]) ?: @"Album";
    } else {
        _categories = [[UISegmentedControl alloc] initWithItems:@[@"Albums", @"Songs"]];
        _categories.selectedSegmentIndex = 0;
        [_categories addTarget:self action:@selector(reloadLibrary) forControlEvents:UIControlEventValueChanged];
        self.navigationItem.titleView = _categories;
    }
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Now Playing"
        style:UIBarButtonItemStylePlain target:self action:@selector(showPlayer)];

    if (!_album) {
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Sign Out"
            style:UIBarButtonItemStylePlain target:self action:@selector(signOut)];
    }

    _refresh = [UIRefreshControl new];
    [_refresh addTarget:self action:@selector(reloadLibrary) forControlEvents:UIControlEventValueChanged];
    self.refreshControl = _refresh;
    _footer = [UIButton buttonWithType:UIButtonTypeSystem];
    _footer.frame = CGRectMake(0, 0, 320, 54);
    [_footer addTarget:self action:@selector(loadPage) forControlEvents:UIControlEventTouchUpInside];
    [self reloadLibrary];
}

- (BOOL)showingAlbums { return !_album && _categories.selectedSegmentIndex == 0; }
- (void)showPlayer { if (self.onShowPlayer) self.onShowPlayer(); }
- (void)signOut { if (self.onSignOut) self.onSignOut(); }

- (void)reloadLibrary {
    ++_requestVersion;
    _hasMore = YES;
    _loading = NO;
    [_items removeAllObjects];
    [self.tableView reloadData];
    [self loadPage];
}

- (void)loadPage {
    if (_loading || !_hasMore) return;
    _loading = YES;
    [_footer setTitle:@"Loading…" forState:UIControlStateNormal];
    _footer.enabled = NO;
    self.tableView.tableFooterView = _footer;
    self.tableView.backgroundView = nil;

    NSUInteger version = _requestVersion;
    NSString *parent = JFString(_album[@"Id"]);
    [_client loadItemsOfType:self.showingAlbums ? @"MusicAlbum" : @"Audio" parent:parent offset:_items.count
                completion:^(NSArray *items, BOOL hasMore, NSError *error) {
        if (version != self->_requestVersion) return;
        self->_loading = NO;
        [self->_refresh endRefreshing];
        self->_footer.enabled = YES;
        if (error) {
            [self->_footer setTitle:@"Retry" forState:UIControlStateNormal];
            ShowError(self, @"Couldn’t load the library", error.localizedDescription);
            return;
        }
        self->_hasMore = hasMore;
        [self->_items addObjectsFromArray:items];
        [self->_footer setTitle:@"Load More" forState:UIControlStateNormal];
        self.tableView.tableFooterView = hasMore ? self->_footer : [UIView new];
        if (!self->_items.count) {
            self.tableView.backgroundView = MessageLabel(self.showingAlbums ? @"No albums found" : @"No songs found");
        }
        [self.tableView reloadData];
    }];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return _items.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Item"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"Item"];
    NSDictionary *item = _items[indexPath.row];
    cell.textLabel.text = JFString(item[@"Name"]) ?: @"Untitled";
    cell.detailTextLabel.text = TrackArtist(item);
    cell.accessoryType = self.showingAlbums ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.showingAlbums) {
        LibraryController *album = [[LibraryController alloc] initWithClient:_client player:_player album:_items[indexPath.row]];
        album.onShowPlayer = self.onShowPlayer;
        [self.navigationController pushViewController:album animated:YES];
        return;
    }
    [_player playTracks:_items startingAt:indexPath.row];
    [self showPlayer];
}

@end

static NSString *TimeString(double seconds) {
    NSInteger whole = (NSInteger)MAX(0, seconds);
    return [NSString stringWithFormat:@"%ld:%02ld", (long)(whole / 60), (long)(whole % 60)];
}

@interface NowPlayingController : UITableViewController
- (instancetype)initWithPlayer:(LFMusicPlayer *)player;
- (void)updateTrack;
@end

@implementation NowPlayingController {
    LFMusicPlayer *_player;
    UITableViewCell *_details;
    UILabel *_time;
    UISlider *_seek;
    UIBarButtonItem *_previous;
    UIBarButtonItem *_toggle;
    UIBarButtonItem *_next;
}

- (instancetype)initWithPlayer:(LFMusicPlayer *)player {
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) _player = player;
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Now Playing";
    self.tableView.allowsSelection = NO;
    self.tableView.rowHeight = 66;
    _details = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    _details.textLabel.numberOfLines = 2;

    _previous = [[UIBarButtonItem alloc] initWithTitle:@"Previous" style:UIBarButtonItemStylePlain target:_player action:@selector(previous)];
    _toggle = [[UIBarButtonItem alloc] initWithTitle:@"Play" style:UIBarButtonItemStyleDone target:_player action:@selector(toggle)];
    _next = [[UIBarButtonItem alloc] initWithTitle:@"Next" style:UIBarButtonItemStylePlain target:_player action:@selector(next)];
    UIBarButtonItem *left = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:NULL];
    UIBarButtonItem *right = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:NULL];
    UIToolbar *toolbar = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 66, 320, 44)];
    toolbar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    toolbar.items = @[_previous, left, _toggle, right, _next];

    UIView *controls = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 110)];
    _seek = [[UISlider alloc] initWithFrame:CGRectMake(16, 0, 288, 40)];
    _seek.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _seek.accessibilityLabel = @"Playback position";
    _seek.continuous = NO;
    [_seek addTarget:self action:@selector(seek:) forControlEvents:UIControlEventValueChanged];
    _time = MessageLabel(@"");
    _time.frame = CGRectMake(0, 39, 320, 22);
    _time.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [controls addSubview:_seek];
    [controls addSubview:_time];
    [controls addSubview:toolbar];
    self.tableView.tableFooterView = controls;
    [self updateTrack];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 1; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    return _details;
}

- (void)seek:(UISlider *)slider { [_player seekTo:slider.value]; }

- (void)updateTrack {
    if (!self.isViewLoaded) return;
    NSDictionary *track = _player.track;
    _details.textLabel.text = track ? (JFString(track[@"Name"]) ?: @"Untitled") : @"Nothing is playing";
    _details.detailTextLabel.text = TrackArtist(track);
    _toggle.title = _player.playing ? @"Pause" : @"Play";
    _toggle.enabled = track != nil;
    _previous.enabled = _player.hasPrevious || (_player.canSeek && _player.elapsed > 3);
    _next.enabled = _player.hasNext;
    _seek.enabled = _player.canSeek;
    if (!_seek.tracking) {
        _seek.maximumValue = MAX(1, _player.duration);
        _seek.value = _player.elapsed;
    }
    _time.text = track ? [NSString stringWithFormat:@"%@ / %@", TimeString(_player.elapsed), TimeString(_player.duration)] : @"";
}

@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation AppDelegate {
    UINavigationController *_navigation;
    LFMusicPlayer *_player;
    __weak NowPlayingController *_nowPlaying;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.tintColor = Accent();
    [self openLogin];
    [self.window makeKeyAndVisible];
    return YES;
}

- (void)openLogin {
    [_player stop];
    _player = nil;
    LoginController *login = [[LoginController alloc] initWithStyle:UITableViewStyleGrouped];
    __weak AppDelegate *weakSelf = self;
    login.onLogin = ^(JFClient *client) { [weakSelf openLibrary:client]; };
    if (_navigation) {
        [_navigation setViewControllers:@[login] animated:YES];
    } else {
        _navigation = [[UINavigationController alloc] initWithRootViewController:login];
        self.window.rootViewController = _navigation;
    }
}

- (void)openLibrary:(JFClient *)client {
    _player = [[LFMusicPlayer alloc] initWithClient:client];
    __weak AppDelegate *weakSelf = self;
    _player.onChange = ^{ [weakSelf updateTrack]; };
    _player.onError = ^(NSString *error) { [weakSelf showPlaybackError:error]; };

    LibraryController *library = [[LibraryController alloc] initWithClient:client player:_player album:nil];
    library.onSignOut = ^{ [weakSelf openLogin]; };
    library.onShowPlayer = ^{ [weakSelf showPlayer]; };
    [_navigation setViewControllers:@[library] animated:YES];
}

- (void)showPlayer {
    if ([_navigation.topViewController isKindOfClass:[NowPlayingController class]]) return;
    NowPlayingController *controller = [[NowPlayingController alloc] initWithPlayer:_player];
    _nowPlaying = controller;
    [_navigation pushViewController:controller animated:YES];
}

- (void)updateTrack { [_nowPlaying updateTrack]; }

- (void)showPlaybackError:(NSString *)error {
    ShowError(_navigation.topViewController, @"Couldn’t play this song", error);
}

@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
