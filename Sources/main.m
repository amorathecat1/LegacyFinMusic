/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "JFClient.h"
#import "LFMusicPlayer.h"

static UIColor *Accent(void) {
    return [UIColor colorWithRed:0.37 green:0.88 blue:0.79 alpha:1.0];
}

static UIColor *AccentOnLight(void) {
    return [UIColor colorWithRed:0.00 green:0.39 blue:0.36 alpha:1.0];
}

static UIAlertController *LightDialog(NSString *title, NSString *message, UIAlertControllerStyle style) {
    UIAlertController *dialog = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:style];
    dialog.view.tintColor = AccentOnLight();
    return dialog;
}

static void ShowError(UIViewController *controller, NSString *title, NSString *message) {
    if (!controller.view.window || controller.presentedViewController) return;
    UIAlertController *alert = LightDialog(title, message, UIAlertControllerStyleAlert);
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [controller presentViewController:alert animated:YES completion:nil];
}

static NSString *TrackArtist(NSDictionary *track) {
    NSArray *artists = [track[@"Artists"] isKindOfClass:[NSArray class]] ? track[@"Artists"] : nil;
    NSMutableArray *names = [NSMutableArray array];
    for (id artist in artists) {
        if (JFString(artist).length) [names addObject:artist];
    }
    return names.count ? [names componentsJoinedByString:@", "] : JFString(track[@"AlbumArtist"]);
}

static NSDictionary *TrackArtistItem(NSDictionary *track) {
    for (NSString *key in @[@"ArtistItems", @"AlbumArtists"]) {
        NSArray *artists = [track[key] isKindOfClass:[NSArray class]] ? track[key] : nil;
        for (id artist in artists) {
            if ([artist isKindOfClass:[NSDictionary class]] && JFString(artist[@"Id"]).length) return artist;
        }
    }
    return nil;
}

static NSMutableDictionary *CopyPresentFields(NSDictionary *item, NSArray *keys) {
    NSMutableDictionary *fields = [NSMutableDictionary dictionaryWithCapacity:keys.count];
    for (NSString *key in keys) {
        id value = item[key];
        if (value && value != [NSNull null]) [fields setObject:value forKey:key];
    }
    return fields;
}

static UIColor *Background(void) { return [UIColor colorWithRed:0.05 green:0.08 blue:0.10 alpha:1]; }
static UIColor *Surface(void) { return [UIColor colorWithRed:0.09 green:0.14 blue:0.17 alpha:1]; }
static UIColor *Border(void) { return [UIColor colorWithRed:0.16 green:0.23 blue:0.27 alpha:1]; }
static UIColor *Ink(void) { return [UIColor colorWithRed:0.94 green:0.97 blue:0.97 alpha:1]; }
static UIColor *Muted(void) { return [UIColor colorWithRed:0.61 green:0.70 blue:0.74 alpha:1]; }

static UILabel *Label(CGFloat size, BOOL bold, UIColor *color) {
    UILabel *label = [UILabel new];
    label.font = bold ? [UIFont boldSystemFontOfSize:size] : [UIFont systemFontOfSize:size];
    label.textColor = color;
    return label;
}

static UIButton *Action(NSString *title, id target, SEL action) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:Accent() forState:UIControlStateNormal];
    [button setTitleColor:Muted() forState:UIControlStateDisabled];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

@interface LoginController : UITableViewController <UITextFieldDelegate>
@property (nonatomic, copy) void (^onLogin)(JFClient *client);
@property (nonatomic) BOOL showExpiredNotice;
@end

@implementation LoginController {
    NSArray *_fields;
    UIBarButtonItem *_connect;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Sign In";
    self.tableView.backgroundColor = Background();
    self.tableView.tintColor = Accent();
    self.tableView.separatorColor = Border();
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 136)];
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"Icon-60"]];
    icon.frame = CGRectMake(18, 32, 62, 62);
    icon.layer.cornerRadius = 13;
    icon.clipsToBounds = YES;
    UILabel *brand = Label(26, YES, Ink());
    brand.frame = CGRectMake(94, 32, 214, 31);
    brand.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    brand.text = @"LegacyFinMusic";
    UILabel *sub = Label(14, NO, Muted());
    sub.frame = CGRectMake(95, 70, 215, 22);
    sub.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    sub.text = @"Connect to Jellyfin";
    [header addSubview:icon];
    [header addSubview:brand];
    [header addSubview:sub];
    self.tableView.tableHeaderView = header;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSArray *labels = @[@"Server URL", @"Username", @"Password"];
    NSArray *values = @[[defaults stringForKey:@"Server"] ?: @"", [defaults stringForKey:@"Username"] ?: @"", @""];
    NSMutableArray *fields = [NSMutableArray array];
    for (NSUInteger index = 0; index < labels.count; index++) {
        UITextField *field = [UITextField new];
        field.attributedPlaceholder = [[NSAttributedString alloc] initWithString:labels[index]
            attributes:@{NSForegroundColorAttributeName: Muted()}];
        field.textColor = Ink();
        field.keyboardAppearance = UIKeyboardAppearanceDark;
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

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.showExpiredNotice) {
        self.showExpiredNotice = NO;
        ShowError(self, @"Session expired", @"Sign in again to reconnect to Jellyfin.");
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return _fields.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.backgroundColor = Surface();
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
        UIAlertController *alert = LightDialog(@"Connect over HTTP?",
            @"Your password and session token will travel unencrypted. Continue only on your trusted home network.",
            UIAlertControllerStyleAlert);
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
        if ([client saveSession]) {
            if (self.onLogin) self.onLogin(client);
            return;
        }
        UIAlertController *notice = LightDialog(@"Couldn’t remember this sign-in",
            @"The device’s Keychain is unavailable. You can use Jellyfin now, but you’ll need to sign in again after closing the app.",
            UIAlertControllerStyleAlert);
        [notice addAction:[UIAlertAction actionWithTitle:@"Continue" style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) { if (self.onLogin) self.onLogin(client); }]];
        [self presentViewController:notice animated:YES completion:nil];
    }];
}

@end

static NSString *TimeString(double seconds) {
    NSInteger whole = (NSInteger)MAX(0, seconds);
    return [NSString stringWithFormat:@"%ld:%02ld", (long)(whole / 60), (long)(whole % 60)];
}

static NSString *ItemDuration(NSDictionary *item) {
    id ticks = item[@"RunTimeTicks"];
    return [ticks isKindOfClass:[NSNumber class]] && [ticks doubleValue] > 0
        ? TimeString([ticks doubleValue] / 10000000.0) : @"";
}

@interface LFArtworkView : UIView
- (void)showItem:(NSDictionary *)item client:(JFClient *)client size:(NSUInteger)size;
@end

@implementation LFArtworkView {
    UIImageView *_image;
    UILabel *_placeholder;
    NSURLSessionDataTask *_task;
    NSUInteger _generation;
    NSString *_itemID;
}

- (instancetype)init {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        self.backgroundColor = Border();
        self.clipsToBounds = YES;
        self.layer.cornerRadius = 9;
        _placeholder = Label(20, YES, Muted());
        _placeholder.text = @"♪";
        _placeholder.textAlignment = NSTextAlignmentCenter;
        [self addSubview:_placeholder];
        _image = [UIImageView new];
        _image.contentMode = UIViewContentModeScaleAspectFill;
        [self addSubview:_image];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _image.frame = self.bounds;
    _placeholder.frame = self.bounds;
    _placeholder.font = [UIFont boldSystemFontOfSize:MAX(16, CGRectGetWidth(self.bounds) * 0.30)];
}

- (void)showItem:(NSDictionary *)item client:(JFClient *)client size:(NSUInteger)size {
    NSString *itemID = JFString(item[@"Id"]);
    if ([_itemID isEqualToString:itemID]) return;
    _itemID = [itemID copy];
    ++_generation;
    [_task cancel];
    _task = nil;
    _image.image = nil;
    _placeholder.hidden = NO;
    if (!itemID.length) return;
    NSUInteger generation = _generation;
    __weak LFArtworkView *weakSelf = self;
    _task = [client loadArtworkForItem:item size:size completion:^(UIImage *image) {
        LFArtworkView *view = weakSelf;
        if (!view || view->_generation != generation) return;
        view->_image.image = image;
        view->_placeholder.hidden = image != nil;
    }];
}

- (void)dealloc { [_task cancel]; }
@end

@interface TrackCell : UICollectionViewCell
- (void)configure:(NSDictionary *)item client:(JFClient *)client grid:(BOOL)grid;
@end

@implementation TrackCell {
    LFArtworkView *_art;
    UILabel *_title;
    UILabel *_artist;
    UILabel *_duration;
    BOOL _grid;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.contentView.layer.cornerRadius = 10;
        self.contentView.clipsToBounds = YES;
        _art = [LFArtworkView new];
        _title = Label(16, YES, Ink());
        _artist = Label(13, NO, Muted());
        _duration = Label(13, NO, Muted());
        _duration.textAlignment = NSTextAlignmentRight;
        for (UIView *subview in @[_art, _title, _artist, _duration]) {
            [self.contentView addSubview:subview];
        }
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;
    }
    return self;
}

- (void)configure:(NSDictionary *)item client:(JFClient *)client grid:(BOOL)grid {
    _grid = grid;
    _title.text = JFString(item[@"Name"]) ?: @"Untitled";
    _artist.text = [JFString(item[@"Type"]) isEqualToString:@"MusicArtist"] ? @"Artist" : TrackArtist(item);
    _duration.text = grid ? @"" : ItemDuration(item);
    self.accessibilityLabel = _artist.text.length ? [NSString stringWithFormat:@"%@, %@", _title.text, _artist.text] : _title.text;
    self.accessibilityValue = _duration.text;
    [_art showItem:item client:client size:grid ? 384 : 112];
    [self setHighlighted:NO];
    [self setNeedsLayout];
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.contentView.backgroundColor = highlighted ? Border() : Surface();
}

- (void)prepareForReuse {
    [super prepareForReuse];
    [_art showItem:nil client:nil size:0];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.contentView.bounds);
    if (_grid) {
        _art.frame = CGRectMake(0, 0, w, w);
        _title.frame = CGRectMake(10, w + 6, w - 20, 20);
        _artist.frame = CGRectMake(10, w + 26, w - 20, 17);
        _duration.frame = CGRectZero;
    } else {
        CGFloat tail = _duration.text.length ? 58 : 10;
        _art.frame = CGRectMake(8, 8, 48, 48);
        _title.frame = CGRectMake(68, 10, MAX(0, w - 68 - tail), 21);
        _artist.frame = CGRectMake(68, 33, MAX(0, w - 68 - tail), 17);
        _duration.frame = CGRectMake(w - 54, 18, 42, 28);
    }
}
@end

@interface NowPlayingController : UIViewController
- (instancetype)initWithPlayer:(LFMusicPlayer *)player client:(JFClient *)client;
- (void)updateTrack;
@property (nonatomic, copy) void (^onShowArtist)(NSDictionary *artist);
@end

@implementation NowPlayingController {
    LFMusicPlayer *_player;
    JFClient *_client;
    LFArtworkView *_art;
    UILabel *_titleLabel;
    UIButton *_artist;
    UILabel *_album;
    UILabel *_streamInfo;
    UILabel *_elapsed;
    UILabel *_duration;
    UISlider *_seek;
    UIButton *_previous;
    UIButton *_toggle;
    UIButton *_next;
    UIButton *_shuffle;
    UIButton *_repeat;
    UIButton *_bitrate;
}

- (instancetype)initWithPlayer:(LFMusicPlayer *)player client:(JFClient *)client {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _player = player;
        _client = client;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Now Playing";
    self.view.backgroundColor = Surface();
    self.view.layer.cornerRadius = 13;
    self.view.clipsToBounds = YES;
    _art = [LFArtworkView new];
    _titleLabel = Label(25, YES, Ink());
    _artist = Action(@"", self, @selector(showArtist));
    _artist.titleLabel.font = [UIFont systemFontOfSize:16];
    _artist.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _album = Label(14, NO, Muted());
    _streamInfo = Label(13, NO, Muted());
    _streamInfo.adjustsFontSizeToFitWidth = YES;
    _streamInfo.minimumScaleFactor = 0.75;
    for (UILabel *label in @[_titleLabel, _album, _streamInfo]) label.textAlignment = NSTextAlignmentCenter;
    _elapsed = Label(12, NO, Muted());
    _duration = Label(12, NO, Muted());
    _duration.textAlignment = NSTextAlignmentRight;
    _seek = [UISlider new];
    _seek.continuous = NO;
    _seek.minimumTrackTintColor = Accent();
    _seek.tintColor = Accent();
    _seek.maximumTrackTintColor = Border();
    _seek.accessibilityLabel = @"Playback position";
    [_seek addTarget:self action:@selector(seek:) forControlEvents:UIControlEventValueChanged];

    _previous = Action(@"‹‹", _player, @selector(previous));
    _previous.accessibilityLabel = @"Previous track";
    _next = Action(@"››", _player, @selector(next));
    _next.accessibilityLabel = @"Next track";
    _toggle = Action(@"Play", _player, @selector(toggle));
    _toggle.backgroundColor = Accent();
    _toggle.layer.cornerRadius = 15;
    [_toggle setTitleColor:Background() forState:UIControlStateNormal];
    _previous.titleLabel.font = _next.titleLabel.font = [UIFont boldSystemFontOfSize:27];
    _shuffle = Action(@"Shuffle Off", _player, @selector(toggleShuffle));
    _repeat = Action(@"Repeat Off", _player, @selector(cycleRepeat));
    _bitrate = Action(@"AAC bitrate", self, @selector(chooseBitrate));
    _bitrate.accessibilityLabel = @"AAC transcoding bitrate";
    _bitrate.backgroundColor = Border();
    for (UIButton *button in @[_shuffle, _repeat, _bitrate]) {
        button.titleLabel.adjustsFontSizeToFitWidth = YES;
        button.titleLabel.minimumScaleFactor = 0.76;
    }
    _shuffle.layer.cornerRadius = _repeat.layer.cornerRadius = _bitrate.layer.cornerRadius = 10;

    for (UIView *view in @[_art, _titleLabel, _artist, _album, _streamInfo, _elapsed, _duration, _seek, _previous, _toggle, _next, _shuffle, _repeat, _bitrate]) {
        [self.view addSubview:view];
    }
    [self updateTrack];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = CGRectGetWidth(self.view.bounds);
    CGFloat h = CGRectGetHeight(self.view.bounds);
    BOOL side = w >= 440 && w > h;
    CGFloat controlWidth = MIN(side ? w * 0.48 - 28 : w - 40, 380);
    CGFloat artSize = MAX(72, MIN(side ? MIN(w * 0.44, h - 20) : MIN(w - 40, h - 251), 460));
    CGFloat artX = side ? (w * 0.5 - artSize) / 2 : (w - artSize) / 2;
    CGFloat artY = side ? (h - artSize) / 2 : MAX(7, (h - artSize - 245) / 2);
    CGFloat x = side ? w * 0.5 + (w * 0.5 - controlWidth) / 2 : (w - controlWidth) / 2;
    CGFloat y = side ? MAX(4, (h - 230) / 2) : artY + artSize + 10;
    _art.frame = CGRectMake(artX, artY, artSize, artSize);
    _titleLabel.frame = CGRectMake(x, y, controlWidth, 30);
    _artist.frame = CGRectMake(x, y + 30, controlWidth, 27);
    _album.frame = CGRectMake(x, y + 54, controlWidth, 19);
    _streamInfo.frame = CGRectMake(x, y + 75, controlWidth, 19);
    _seek.frame = CGRectMake(x, y + 95, controlWidth, 30);
    _elapsed.frame = CGRectMake(x, y + 124, 62, 17);
    _duration.frame = CGRectMake(x + controlWidth - 62, y + 124, 62, 17);
    CGFloat center = x + controlWidth / 2;
    _previous.frame = CGRectMake(center - 107, y + 141, 58, 44);
    _toggle.frame = CGRectMake(center - 44, y + 141, 88, 44);
    _next.frame = CGRectMake(center + 49, y + 141, 58, 44);
    CGFloat modeWidth = MIN(controlWidth, 320);
    CGFloat buttonWidth = (modeWidth - 8) / 3;
    CGFloat modeX = center - modeWidth / 2;
    _shuffle.frame = CGRectMake(modeX, y + 189, buttonWidth, 44);
    _repeat.frame = CGRectMake(modeX + buttonWidth + 4, y + 189, buttonWidth, 44);
    _bitrate.frame = CGRectMake(modeX + 2 * (buttonWidth + 4), y + 189, buttonWidth, 44);
}

- (void)showArtist {
    NSDictionary *artist = TrackArtistItem(_player.track);
    if (artist && self.onShowArtist) self.onShowArtist(artist);
}

- (void)seek:(UISlider *)slider { [_player seekTo:slider.value]; }

- (void)chooseBitrate {
    UIViewController *presenter = self.navigationController.topViewController ?: self;
    if (presenter.presentedViewController) return;
    NSNumber *selected = @([JFClient transcodeBitrateKbps]);
    UIAlertController *picker = LightDialog(@"AAC Bitrate",
        @"Applies when the next transcoded stream starts. Direct play keeps the original quality.",
        UIAlertControllerStyleActionSheet);
    __weak NowPlayingController *weakSelf = self;
    for (NSNumber *rate in [JFClient transcodeBitrateOptions]) {
        NSString *title = [NSString stringWithFormat:@"%@ kbps%@", rate, [rate isEqual:selected] ? @"  ✓" : @""];
        [picker addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) {
                [JFClient setTranscodeBitrateKbps:rate.unsignedIntegerValue];
                [weakSelf updateTrack];
            }]];
    }
    [picker addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    picker.popoverPresentationController.sourceView = _bitrate;
    picker.popoverPresentationController.sourceRect = _bitrate.bounds;
    [presenter presentViewController:picker animated:YES completion:nil];
}

- (void)updateTrack {
    if (!self.isViewLoaded) return;
    NSDictionary *track = _player.track;
    NSString *progress = _player.shufflePreparationStatus;
    _titleLabel.text = track ? (JFString(track[@"Name"]) ?: @"Untitled") :
        (progress.length ? @"Preparing shuffle…" : @"Nothing is playing");
    NSDictionary *artist = TrackArtistItem(track);
    _artist.enabled = artist && self.onShowArtist;
    NSString *artistName = JFString(artist[@"Name"]) ?: TrackArtist(track);
    NSString *artistTitle = _artist.enabled && artistName.length ? [artistName stringByAppendingString:@"  ›"] : artistName;
    [_artist setTitle:artistTitle forState:UIControlStateNormal];
    _artist.accessibilityLabel = artistName;
    _artist.accessibilityHint = _artist.enabled ? @"Opens the artist’s tracks" : nil;
    _album.text = progress ?: JFString(track[@"Album"]);
    _streamInfo.text = _player.playbackDetails;
    NSString *rate = [NSString stringWithFormat:@"%lu kbps", (unsigned long)[JFClient transcodeBitrateKbps]];
    [_bitrate setTitle:rate forState:UIControlStateNormal];
    _bitrate.accessibilityValue = rate;
    [_art showItem:track client:_client size:656];
    [_toggle setTitle:_player.playing ? @"Pause" : @"Play" forState:UIControlStateNormal];
    _toggle.enabled = track != nil;
    _previous.enabled = _player.hasPrevious || (_player.canSeek && _player.elapsed > 3);
    _next.enabled = _player.hasNext;
    _shuffle.enabled = _repeat.enabled = track != nil;
    [_shuffle setTitle:_player.shuffled ? @"Shuffle On" : @"Shuffle Off" forState:UIControlStateNormal];
    NSArray *repeatTitles = @[@"Repeat Off", @"Repeat All", @"Repeat One"];
    [_repeat setTitle:repeatTitles[_player.repeatMode] forState:UIControlStateNormal];
    _shuffle.backgroundColor = _player.shuffled ? Border() : [UIColor clearColor];
    _repeat.backgroundColor = _player.repeatMode != LFRepeatOff ? Border() : [UIColor clearColor];
    _seek.enabled = _player.canSeek;
    if (!_seek.tracking) {
        _seek.maximumValue = MAX(1, _player.duration);
        _seek.value = _player.elapsed;
    }
    _elapsed.text = TimeString(_player.elapsed);
    _duration.text = TimeString(_player.duration);
}
@end

@interface LibraryController : UIViewController <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UITextFieldDelegate>
- (instancetype)initWithClient:(JFClient *)client player:(LFMusicPlayer *)player album:(NSDictionary *)album artist:(NSDictionary *)artist;
- (void)updatePlayer;
@property (nonatomic, copy) void (^onSignOut)(void);
@property (nonatomic, copy) void (^onShowPlayer)(void);
@end

@implementation LibraryController {
    JFClient *_client;
    LFMusicPlayer *_player;
    NSDictionary *_album;
    NSDictionary *_artistGroup;
    NSArray *_artistMatches;
    NSString *_searchTerm;
    UITextField *_searchField;
    UIView *_searchBar;
    CGRect _keyboardFrame;
    NSURLSessionDataTask *_pageTask;
    NSURLSessionDataTask *_artistTask;
    NSMutableArray *_items;
    UICollectionView *_collection;
    UICollectionViewFlowLayout *_layout;
    UISegmentedControl *_categories;
    UIRefreshControl *_refresh;
    UILabel *_heading;
    UILabel *_summary;
    LFArtworkView *_albumArt;
    UIButton *_footer;
    UIView *_mini;
    LFArtworkView *_miniArt;
    UIButton *_miniTitle;
    UIButton *_miniToggle;
    UIButton *_miniNext;
    NowPlayingController *_panel;
    BOOL _hasMore;
    BOOL _loading;
    NSUInteger _requestVersion;
    UIButton *_shuffleAll;
    NSMutableArray *_shuffleTracks;
    NSMutableSet *_shuffleIDs;
    NSUInteger _shuffleVersion;
}

- (instancetype)initWithClient:(JFClient *)client player:(LFMusicPlayer *)player album:(NSDictionary *)album artist:(NSDictionary *)artist {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _client = client;
        _player = player;
        _album = album;
        _artistGroup = artist;
        _items = [NSMutableArray new];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = _album ? @"Album" : (_artistGroup ? @"Artist" : @"LegacyFinMusic");
    self.view.backgroundColor = Background();
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Now Playing"
        style:UIBarButtonItemStylePlain target:self action:@selector(showPlayer)];
    if (self.isLibraryRoot) {
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Sign Out"
            style:UIBarButtonItemStylePlain target:self action:@selector(signOut)];
    }

    _heading = Label(29, YES, Ink());
    _summary = Label(14, NO, Muted());
    [self.view addSubview:_heading];
    [self.view addSubview:_summary];
    _shuffleAll = Action([self shuffleTitle], self, @selector(shuffleAll));
    _shuffleAll.backgroundColor = Surface();
    _shuffleAll.layer.cornerRadius = 10;
    [self.view addSubview:_shuffleAll];
    if (!self.isLibraryRoot) {
        _albumArt = [LFArtworkView new];
        [_albumArt showItem:(_album ?: _artistGroup) client:_client size:384];
        [self.view addSubview:_albumArt];
    } else {
        _categories = [[UISegmentedControl alloc] initWithItems:@[@"Albums", @"Tracks"]];
        _categories.selectedSegmentIndex = 0;
        _categories.tintColor = Accent();
        [_categories setTitleTextAttributes:@{NSForegroundColorAttributeName: Ink(),
            NSFontAttributeName: [UIFont boldSystemFontOfSize:14]} forState:UIControlStateNormal];
        [_categories setTitleTextAttributes:@{NSForegroundColorAttributeName: Background()} forState:UIControlStateSelected];
        [_categories addTarget:self action:@selector(reloadLibrary) forControlEvents:UIControlEventValueChanged];
        [self.view addSubview:_categories];

        _searchBar = [UIView new];
        _searchBar.backgroundColor = Surface();
        _searchBar.layer.cornerRadius = 9;
        _searchField = [UITextField new];
        _searchField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"Search tracks or artists"
            attributes:@{NSForegroundColorAttributeName: Muted()}];
        _searchField.accessibilityLabel = @"Search tracks or artists";
        _searchField.textColor = Ink();
        _searchField.tintColor = Accent();
        _searchField.keyboardAppearance = UIKeyboardAppearanceDark;
        _searchField.autocorrectionType = UITextAutocorrectionTypeNo;
        _searchField.returnKeyType = UIReturnKeySearch;
        _searchField.clearButtonMode = UITextFieldViewModeWhileEditing;
        _searchField.delegate = self;
        [_searchField addTarget:self action:@selector(searchChanged) forControlEvents:UIControlEventEditingChanged];
        [_searchBar addSubview:_searchField];
        [self.view addSubview:_searchBar];
        _keyboardFrame = CGRectNull;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:)
            name:UIKeyboardWillChangeFrameNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:)
            name:UIKeyboardWillHideNotification object:nil];
    }

    _layout = [UICollectionViewFlowLayout new];
    _layout.minimumLineSpacing = 8;
    _layout.minimumInteritemSpacing = 12;
    _collection = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:_layout];
    _collection.backgroundColor = Background();
    _collection.alwaysBounceVertical = YES;
    _collection.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    _collection.dataSource = self;
    _collection.delegate = self;
    [_collection registerClass:[TrackCell class] forCellWithReuseIdentifier:@"Item"];
    _refresh = [UIRefreshControl new];
    _refresh.tintColor = Accent();
    [_refresh addTarget:self action:@selector(reloadLibrary) forControlEvents:UIControlEventValueChanged];
    [_collection addSubview:_refresh];
    [self.view addSubview:_collection];

    _footer = Action(@"Load More", self, @selector(loadPage));
    [self.view addSubview:_footer];
    _mini = [UIView new];
    _mini.backgroundColor = Surface();
    _mini.layer.cornerRadius = 12;
    _miniArt = [LFArtworkView new];
    _miniTitle = Action(@"", self, @selector(showPlayer));
    [_miniTitle setTitleColor:Ink() forState:UIControlStateNormal];
    _miniTitle.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    _miniTitle.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    _miniTitle.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _miniToggle = Action(@"Play", _player, @selector(toggle));
    _miniNext = Action(@"Next", _player, @selector(next));
    for (UIView *view in @[_miniArt, _miniTitle, _miniToggle, _miniNext]) [_mini addSubview:view];
    [self.view addSubview:_mini];
    [self reloadLibrary];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self updatePlayer];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_searchField resignFirstResponder];
    if (self.isMovingFromParentViewController) [self cancelShuffle];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_pageTask cancel];
    [_artistTask cancel];
}

- (BOOL)isLibraryRoot { return !_album && !_artistGroup; }
- (BOOL)showingAlbums { return self.isLibraryRoot && _categories.selectedSegmentIndex == 0; }

- (NSString *)shuffleTitle { return _album ? @"Shuffle Album" : (_artistGroup ? @"Shuffle Artist" : @"Shuffle All"); }

- (void)keyboardChanged:(NSNotification *)notification {
    _keyboardFrame = [notification.name isEqualToString:UIKeyboardWillHideNotification] ? CGRectNull :
        [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    [self.view setNeedsLayout];
}
- (void)showPlayer { if (self.onShowPlayer) self.onShowPlayer(); }
- (void)signOut {
    [self cancelShuffle];
    if (self.onSignOut) self.onSignOut();
}
- (BOOL)usesPanel { return _player.track != nil && CGRectGetWidth(self.view.bounds) >= 900; }

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat width = CGRectGetWidth(self.view.bounds);
    CGFloat height = CGRectGetHeight(self.view.bounds);
    BOOL panel = [self usesPanel];
    CGFloat panelWidth = panel ? MIN(354, floor(width * 0.34)) : 0;
    CGFloat lane = width - (panel ? panelWidth + 12 : 0);
    CGFloat pad = lane >= 600 ? 24 : 14;
    CGFloat usable = lane - 2 * pad;
    BOOL mini = _player.track && !panel;
    BOOL footer = _hasMore || _loading;
    BOOL root = self.isLibraryRoot;
    CGFloat top = root ? 92 : 104;
    if (_searchField.isFirstResponder && !CGRectIsNull(_keyboardFrame) && self.view.window) {
        CGRect windowKeyboard = [self.view.window convertRect:_keyboardFrame fromWindow:nil];
        CGRect keyboard = [self.view convertRect:windowKeyboard fromView:self.view.window];
        if (CGRectIntersectsRect(self.view.bounds, keyboard) && CGRectGetMaxY(keyboard) >= height) {
            height = CGRectGetMinY(keyboard);
        }
    }
    CGFloat bottom = height - (mini ? 68 : 0) - (footer ? 42 : 0) - 4;

    if (panel) [self preparePanel];
    _panel.view.hidden = !panel;
    if (panel) _panel.view.frame = CGRectMake(width - panelWidth - 14, 12, panelWidth, MAX(0, height - 24));
    _albumArt.frame = CGRectMake(pad, 12, 76, 76);
    CGFloat titleX = root ? pad : pad + 90;
    CGFloat buttonWidth = root ? 100 : 112;
    _shuffleAll.frame = CGRectMake(lane - pad - buttonWidth, root ? 0 : 45, buttonWidth, 44);
    CGFloat reserved = root ? buttonWidth + 10 : 0;
    _heading.frame = CGRectMake(titleX, root ? 4 : 12, MAX(0, lane - pad - titleX - reserved), 37);
    CGFloat summaryReserve = root ? 0 : buttonWidth + 8;
    _summary.frame = CGRectMake(titleX, root ? 41 : 58, MAX(0, lane - pad - titleX - summaryReserve), 20);
    _categories.frame = CGRectMake(MAX(pad, lane - pad - 184), 48, MIN(184, usable), 35);
    BOOL compactStatus = _player.shufflePreparationStatus.length ||
        (_searchTerm.length && !_items.count && !_artistMatches.count && !_loading && !_artistTask);
    if (root && width < 420 && compactStatus) {
        _summary.frame = CGRectMake(pad, 42, usable, 18);
        top = 104;
    }
    if (root && width < 420) {
        _categories.frame = CGRectMake(pad, compactStatus ? 63 : 47, usable, 35);
        _summary.hidden = !compactStatus;
    } else {
        _summary.hidden = NO;
        if (root) _summary.frame = CGRectMake(titleX, 55, MAX(0, usable - 196), 20);
    }

    _searchBar.hidden = !root || self.showingAlbums;
    if (_searchBar && !_searchBar.hidden) {
        _searchBar.frame = CGRectMake(pad, top, usable, 42);
        _searchField.frame = CGRectMake(13, 0, MAX(0, usable - 26), 42);
        top += 50;
    }
    CGRect list = CGRectMake(pad, top, usable, MAX(0, bottom - top));
    if (!CGRectEqualToRect(_collection.frame, list)) {
        _collection.frame = list;
        [_layout invalidateLayout];
    }
    _footer.frame = CGRectMake(pad, bottom, usable, 42);
    _footer.hidden = !footer;
    _mini.hidden = !mini;
    _mini.frame = CGRectMake(pad, height - 64, usable, 54);
    _miniArt.frame = CGRectMake(6, 6, 42, 42);
    _miniTitle.frame = CGRectMake(58, 4, MAX(0, usable - 164), 46);
    _miniToggle.frame = CGRectMake(usable - 105, 4, 55, 46);
    _miniNext.frame = CGRectMake(usable - 49, 4, 48, 46);
}

- (void)updatePlayer {
    if (!self.isViewLoaded) return;
    NSDictionary *track = _player.track;
    NSString *progress = _player.shufflePreparationStatus;
    if (progress.length && ![_summary.text isEqualToString:progress]) {
        _summary.text = progress;
        [self.view setNeedsLayout];
    }
    [_miniTitle setTitle:JFString(track[@"Name"]) ?: @"Now Playing" forState:UIControlStateNormal];
    [_miniToggle setTitle:_player.playing ? @"Pause" : @"Play" forState:UIControlStateNormal];
    _miniNext.enabled = _player.hasNext;
    [_miniArt showItem:track client:_client size:112];
    [_panel updateTrack];
    BOOL expectedMiniHidden = !track || [self usesPanel];
    if (_mini.hidden != expectedMiniHidden || (_panel && _panel.view.hidden == [self usesPanel])) {
        [self.view setNeedsLayout];
    }
}

- (void)preparePanel {
    if (_panel) return;
    _panel = [[NowPlayingController alloc] initWithPlayer:_player client:_client];
    __weak LibraryController *weakSelf = self;
    _panel.onShowArtist = ^(NSDictionary *artist) { [weakSelf openAlbum:nil artist:artist]; };
    [self addChildViewController:_panel];
    [self.view addSubview:_panel.view];
    [_panel didMoveToParentViewController:self];
}

- (void)shuffleAll {
    if (_shuffleTracks) {
        [self cancelShuffle];
        return;
    }
    _shuffleTracks = [NSMutableArray new];
    _shuffleIDs = [NSMutableSet new];
    [_shuffleAll setTitle:@"Cancel Shuffle" forState:UIControlStateNormal];
    _player.shufflePreparationStatus = @"Loading tracks…";
    _shuffleAll.accessibilityValue = @"Loading tracks";
    [self loadShufflePage:0 version:++_shuffleVersion];
}

- (void)cancelShuffle {
    if (!_shuffleTracks) return;
    ++_shuffleVersion;
    _shuffleTracks = nil;
    _shuffleIDs = nil;
    [_shuffleAll setTitle:[self shuffleTitle] forState:UIControlStateNormal];
    _shuffleAll.accessibilityValue = nil;
    _player.shufflePreparationStatus = nil;
    _summary.text = [self librarySubtitle];
    [self.view setNeedsLayout];
}

- (void)loadShufflePage:(NSUInteger)offset version:(NSUInteger)version {
    __weak LibraryController *weakSelf = self;
    [_client loadShuffleItemsForParent:JFString(_album[@"Id"]) artistID:JFString(_artistGroup[@"Id"]) offset:offset
        completion:^(NSArray *items, BOOL hasMore, NSError *error) {
        LibraryController *controller = weakSelf;
        if (!controller || version != controller->_shuffleVersion) return;
        if (error) {
            [controller cancelShuffle];
            ShowError(controller.navigationController.topViewController, @"Couldn’t shuffle", error.localizedDescription);
            return;
        }

        NSArray *keys = @[@"Id", @"Name", @"RunTimeTicks", @"Artists", @"AlbumArtist",
                          @"Album", @"AlbumId", @"AlbumPrimaryImageTag", @"ImageTags", @"Container"];
        NSArray *sourceKeys = @[@"Id", @"Container", @"Bitrate"];
        NSArray *audioKeys = @[@"Type", @"Codec", @"BitRate"];
        for (NSDictionary *item in items) {
            NSString *itemID = [JFString(item[@"Id"]) lowercaseString];
            if (!itemID.length || [controller->_shuffleIDs containsObject:itemID]) continue;
            [controller->_shuffleIDs addObject:itemID];

            // Retain only the metadata playback and Now Playing need for large libraries.
            NSMutableDictionary *track = CopyPresentFields(item, keys);
            NSDictionary *artist = TrackArtistItem(item);
            if (artist) track[@"ArtistItems"] = @[CopyPresentFields(artist, @[@"Id", @"Name"])];
            NSDictionary *source = JFPrimaryMediaSource(item);
            NSDictionary *audio = JFAudioStream(item);
            if (source || audio) {
                NSMutableDictionary *first = CopyPresentFields(source, sourceKeys);
                if (audio) first[@"MediaStreams"] = @[CopyPresentFields(audio, audioKeys)];
                track[@"MediaSources"] = @[first];
            }
            [controller->_shuffleTracks addObject:track];
        }
        NSUInteger count = controller->_shuffleTracks.count;
        if (hasMore && items.count) {
            controller->_player.shufflePreparationStatus = [NSString stringWithFormat:@"Loading tracks… %lu found", (unsigned long)count];
            [controller loadShufflePage:offset + items.count version:version];
            return;
        }

        if (!count) {
            [controller cancelShuffle];
            ShowError(controller.navigationController.topViewController, @"No tracks to shuffle", @"Jellyfin returned no tracks in this library.");
            return;
        }
        controller->_player.shufflePreparationStatus = [NSString stringWithFormat:@"Shuffling %lu tracks…", (unsigned long)count];
        [controller->_player prepareShuffledTracks:controller->_shuffleTracks startIf:^BOOL {
            LibraryController *current = weakSelf;
            if (!current || version != current->_shuffleVersion) return NO;
            [current cancelShuffle];
            return YES;
        }];
    }];
}

- (NSString *)librarySubtitle {
    if (_album) return TrackArtist(_album);
    return _artistGroup ? @"Artist tracks" : (_searchTerm.length ? @"Search results" : @"Jellyfin library");
}

- (void)cancelPageRequests {
    ++_requestVersion;
    [_pageTask cancel];
    [_artistTask cancel];
    _pageTask = _artistTask = nil;
}

- (void)searchChanged {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(reloadLibrary) object:nil];
    [self cancelPageRequests];
    _loading = YES;
    _footer.enabled = NO;
    [_footer setTitle:@"Searching…" forState:UIControlStateNormal];
    [_items removeAllObjects];
    _artistMatches = nil;
    [_collection reloadData];
    [self.view setNeedsLayout];
    NSTimeInterval delay = _searchField.text.length ? 0.35 : 0;
    [self performSelector:@selector(reloadLibrary) withObject:nil afterDelay:delay];
}

- (BOOL)textFieldShouldReturn:(UITextField *)field {
    [field resignFirstResponder];
    if (_loading && !_pageTask) [self reloadLibrary];
    return YES;
}

- (void)reloadLibrary {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(reloadLibrary) object:nil];
    [self cancelPageRequests];
    _hasMore = YES;
    _loading = NO;
    [_items removeAllObjects];
    _artistMatches = nil;
    if (self.showingAlbums) [_searchField resignFirstResponder];
    _searchTerm = self.isLibraryRoot && !self.showingAlbums ?
        [_searchField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : nil;
    NSDictionary *group = _album ?: _artistGroup;
    _heading.text = group ? (JFString(group[@"Name"]) ?: self.title) : (self.showingAlbums ? @"Albums" : @"Tracks");
    _summary.text = _player.shufflePreparationStatus ?: [self librarySubtitle];
    [_collection setContentOffset:CGPointZero];
    [_layout invalidateLayout];
    [_collection reloadData];
    if (_searchTerm.length) [self searchArtistMatches];
    [self loadPage];
}

- (void)searchArtistMatches {
    NSUInteger version = _requestVersion;
    _artistTask = [_client loadArtistsMatching:_searchTerm completion:^(NSArray *artists, BOOL hasMore, NSError *error) {
        if (version != self->_requestVersion) return;
        self->_artistTask = nil;
        self->_artistMatches = artists;
        [self->_collection reloadData];
        [self updateEmptyMessage];
    }];
}

- (void)updateEmptyMessage {
    if (_player.shufflePreparationStatus.length || _loading || _artistTask) return;
    if (!_items.count && !_artistMatches.count) {
        _summary.text = _searchTerm.length ? @"No tracks or artists found" :
            (self.showingAlbums ? @"No albums found" : @"No tracks found");
    } else {
        _summary.text = [self librarySubtitle];
    }
    [self.view setNeedsLayout];
}

- (void)loadPage {
    if (_loading || !_hasMore) return;
    _loading = YES;
    [_footer setTitle:_searchTerm.length ? @"Searching…" : @"Loading…" forState:UIControlStateNormal];
    _footer.enabled = NO;
    [self.view setNeedsLayout];
    NSUInteger version = _requestVersion;
    _pageTask = [_client loadItemsOfType:self.showingAlbums ? @"MusicAlbum" : @"Audio"
        parent:JFString(_album[@"Id"]) artistID:JFString(_artistGroup[@"Id"]) searchTerm:_searchTerm
        offset:_items.count completion:^(NSArray *items, BOOL hasMore, NSError *error) {
        if (version != self->_requestVersion) return;
        self->_pageTask = nil;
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
        [self updateEmptyMessage];
        [self->_collection reloadData];
        [self.view setNeedsLayout];
    }];
}

- (NSInteger)collectionView:(UICollectionView *)view numberOfItemsInSection:(NSInteger)section {
    return _artistMatches.count + _items.count;
}

- (CGSize)collectionView:(UICollectionView *)view layout:(UICollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)path {
    CGFloat width = CGRectGetWidth(view.bounds);
    if (!self.showingAlbums) return CGSizeMake(MAX(1, width), 64);
    NSInteger columns = width >= 660 ? 5 : width >= 475 ? 4 : width >= 310 ? 3 : 2;
    CGFloat tile = MAX(1, floor((width - (columns - 1) * _layout.minimumInteritemSpacing) / columns));
    return CGSizeMake(tile, tile + 50);
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)view cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    TrackCell *cell = [view dequeueReusableCellWithReuseIdentifier:@"Item" forIndexPath:indexPath];
    NSUInteger index = indexPath.item;
    NSDictionary *item = index < _artistMatches.count ? _artistMatches[index] : _items[index - _artistMatches.count];
    [cell configure:item client:_client grid:self.showingAlbums];
    return cell;
}

- (void)openAlbum:(NSDictionary *)album artist:(NSDictionary *)artist {
    [self cancelShuffle];
    [_searchField resignFirstResponder];
    LibraryController *group = [[LibraryController alloc] initWithClient:_client player:_player album:album artist:artist];
    group.onShowPlayer = self.onShowPlayer;
    [self.navigationController pushViewController:group animated:YES];
}

- (void)collectionView:(UICollectionView *)view didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    [view deselectItemAtIndexPath:indexPath animated:YES];
    NSUInteger index = indexPath.item;
    if (index < _artistMatches.count) {
        [self openAlbum:nil artist:_artistMatches[index]];
        return;
    }
    index -= _artistMatches.count;
    if (index >= _items.count) return;
    if (self.showingAlbums) {
        [self openAlbum:_items[index] artist:nil];
        return;
    }
    [_searchField resignFirstResponder];
    [self cancelShuffle];
    [_player playTracks:_items startingAt:index];
    [self updatePlayer];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation AppDelegate {
    UINavigationController *_navigation;
    LFMusicPlayer *_player;
    JFClient *_client;
    __weak NowPlayingController *_nowPlaying;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.tintColor = AccentOnLight();
    JFClient *saved = [JFClient restoreSession];
    if (saved) [self openLibrary:saved];
    else [self openLoginWithExpiredNotice:NO];
    [self.window makeKeyAndVisible];
    return YES;
}

- (void)setRootController:(UIViewController *)controller {
    if (_navigation) {
        [_navigation setViewControllers:@[controller] animated:NO];
        return;
    }
    _navigation = [[UINavigationController alloc] initWithRootViewController:controller];
    _navigation.navigationBar.barStyle = UIBarStyleBlack;
    _navigation.navigationBar.barTintColor = Background();
    _navigation.navigationBar.tintColor = Accent();
    _navigation.navigationBar.translucent = NO;
    _navigation.navigationBar.titleTextAttributes = @{NSForegroundColorAttributeName: Ink()};
    self.window.rootViewController = _navigation;
}

- (void)openLoginWithExpiredNotice:(BOOL)expired {
    [_player stop];
    _player = nil;
    _client.onSessionExpired = nil;
    _client = nil;
    LoginController *login = [[LoginController alloc] initWithStyle:UITableViewStyleGrouped];
    login.showExpiredNotice = expired;
    __weak AppDelegate *weakSelf = self;
    login.onLogin = ^(JFClient *client) { [weakSelf openLibrary:client]; };
    [self setRootController:login];
}

- (void)signOut {
    if (![JFClient clearSavedSession]) {
        ShowError(_navigation.topViewController, @"Couldn’t sign out", @"The device’s Keychain couldn’t clear the saved session. Try again.");
        return;
    }
    [self openLoginWithExpiredNotice:NO];
}

- (void)sessionExpired {
    [JFClient clearSavedSession];
    [self openLoginWithExpiredNotice:YES];
}

- (void)openLibrary:(JFClient *)client {
    _client = client;
    _player = [[LFMusicPlayer alloc] initWithClient:client];
    __weak AppDelegate *weakSelf = self;
    _client.onSessionExpired = ^{ [weakSelf sessionExpired]; };
    _player.onChange = ^{ [weakSelf updateTrack]; };
    _player.onError = ^(NSString *error) { [weakSelf showPlaybackError:error]; };

    LibraryController *library = [[LibraryController alloc] initWithClient:client player:_player album:nil artist:nil];
    library.onSignOut = ^{ [weakSelf signOut]; };
    library.onShowPlayer = ^{ [weakSelf showPlayer]; };
    [self setRootController:library];
}

- (void)showPlayer {
    if ([_navigation.topViewController isKindOfClass:[NowPlayingController class]]) return;
    NowPlayingController *controller = [[NowPlayingController alloc] initWithPlayer:_player client:_client];
    __weak AppDelegate *weakSelf = self;
    controller.onShowArtist = ^(NSDictionary *artist) { [weakSelf openArtist:artist]; };
    _nowPlaying = controller;
    [_navigation pushViewController:controller animated:YES];
}

- (void)openArtist:(NSDictionary *)artist {
    LibraryController *library = [[LibraryController alloc] initWithClient:_client player:_player album:nil artist:artist];
    __weak AppDelegate *weakSelf = self;
    library.onShowPlayer = ^{ [weakSelf showPlayer]; };
    [_navigation pushViewController:library animated:YES];
}

- (void)updateTrack {
    [_nowPlaying updateTrack];
    UIViewController *top = _navigation.topViewController;
    if ([top isKindOfClass:[LibraryController class]]) [(LibraryController *)top updatePlayer];
}

- (void)showPlaybackError:(NSString *)error {
    ShowError(_navigation.topViewController, @"Couldn’t play this song", error);
}

@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
