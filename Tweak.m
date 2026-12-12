// DouyinPiP 抖音小窗
// 独立小插件：给抖音加系统画中画 + 自动连播，和其他插件共存注入。
// 悬浮「小窗」按钮点一下进画中画；长按按钮打开设置（自动小窗 / 自动连播）。
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>

static NSString *const kDPAutoPiPKey = @"douyinpip_auto_enabled";
static NSString *const kDPAutoPlayKey = @"douyinpip_autoplay_enabled";

// 只让按钮和设置面板接收触摸，其余区域穿透到抖音界面。
@interface DPWindow : UIWindow
@property (nonatomic, strong) NSMutableArray<UIView *> *touchViews;
@end

@implementation DPWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    for (UIView *view in self.touchViews) {
        if (!view.hidden && CGRectContainsPoint(view.frame, point)) {
            return [super hitTest:point withEvent:event];
        }
    }
    return nil;
}
@end

@interface DPManager : NSObject <AVPictureInPictureControllerDelegate>
@property (nonatomic, strong) DPWindow *window;
@property (nonatomic, strong) UIButton *button;
@property (nonatomic, strong) UILabel *toastLabel;
@property (nonatomic, strong) UIView *settingsDim;
@property (nonatomic, strong) UISwitch *autoPiPSwitch;
@property (nonatomic, strong) UISwitch *autoPlaySwitch;
@property (nonatomic, strong) AVPictureInPictureController *pipController;
@property (nonatomic, assign) BOOL autoPiPEnabled;
@property (nonatomic, assign) BOOL autoPlayEnabled;
@property (nonatomic, strong) NSTimer *autoPlayTimer;
@property (nonatomic, weak) AVPlayerItem *lastAdvancedItem;
@property (nonatomic, assign) NSTimeInterval lastAdvanceToastAt;
@end

@implementation DPManager

+ (instancetype)shared {
    static DPManager *manager;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ manager = [[DPManager alloc] init]; });
    return manager;
}

- (void)setup {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSNumber *savedPiP = [defaults objectForKey:kDPAutoPiPKey];
    NSNumber *savedPlay = [defaults objectForKey:kDPAutoPlayKey];
    self.autoPiPEnabled = savedPiP ? savedPiP.boolValue : YES;
    self.autoPlayEnabled = savedPlay ? savedPlay.boolValue : YES;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(appWillResignActive)
                                                 name:UIApplicationWillResignActiveNotification
                                               object:nil];
    [self installWindow];
    [self updateAutoPlayTimer];
}

- (UIWindowScene *)activeScene {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]] &&
            scene.activationState == UISceneActivationStateForegroundActive) {
            return (UIWindowScene *)scene;
        }
    }
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            return (UIWindowScene *)scene;
        }
    }
    return nil;
}

- (void)installWindow {
    if (self.window) return;
    UIWindowScene *scene = [self activeScene];
    if (!scene) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ [self installWindow]; });
        return;
    }
    CGRect bounds = scene.coordinateSpace.bounds;
    self.window = [[DPWindow alloc] initWithWindowScene:scene];
    self.window.frame = bounds;
    self.window.windowLevel = UIWindowLevelStatusBar + 10;
    self.window.backgroundColor = [UIColor clearColor];
    self.window.touchViews = [NSMutableArray array];

    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.frame = CGRectMake(bounds.size.width - 68, bounds.size.height * 0.62, 56, 36);
    button.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.55];
    button.layer.cornerRadius = 18;
    button.layer.borderWidth = 0.5;
    button.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.35].CGColor;
    [button setTitle:@"小窗" forState:UIControlStateNormal];
    [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    [button addTarget:self action:@selector(buttonTapped) forControlEvents:UIControlEventTouchUpInside];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(buttonPanned:)];
    [button addGestureRecognizer:pan];
    UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(buttonLongPressed:)];
    press.minimumPressDuration = 0.6;
    [button addGestureRecognizer:press];

    [self.window addSubview:button];
    self.button = button;
    [self.window.touchViews addObject:button];
    self.window.hidden = NO;
    [self showToast:@"抖音小窗已启用，长按按钮打开设置"];
}

#pragma mark - 设置面板

- (void)showSettings {
    if (self.settingsDim) {
        self.settingsDim.hidden = NO;
        return;
    }
    CGRect bounds = self.window.bounds;
    UIView *dim = [[UIView alloc] initWithFrame:bounds];
    dim.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.45];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(hideSettings)];
    [dim addGestureRecognizer:tap];

    CGFloat cardWidth = MIN(bounds.size.width - 60, 300);
    CGFloat cardHeight = 196;
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake((bounds.size.width - cardWidth) / 2,
                                                             (bounds.size.height - cardHeight) / 2,
                                                             cardWidth, cardHeight)];
    card.backgroundColor = [UIColor colorWithWhite:0.13 alpha:0.97];
    card.layer.cornerRadius = 16;
    // 点卡片本身不关闭
    UITapGestureRecognizer *cardTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(ignoreTap)];
    [card addGestureRecognizer:cardTap];
    [dim addSubview:card];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(20, 16, cardWidth - 40, 24)];
    title.text = @"抖音小窗设置";
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    [card addSubview:title];

    self.autoPiPSwitch = [self addRowToCard:card y:56
                                      title:@"切 App 自动小窗"
                                     action:@selector(autoPiPSwitchChanged:)];
    self.autoPlaySwitch = [self addRowToCard:card y:104
                                       title:@"自动连播（播完下一个）"
                                      action:@selector(autoPlaySwitchChanged:)];

    UIButton *done = [UIButton buttonWithType:UIButtonTypeCustom];
    done.frame = CGRectMake(20, cardHeight - 52, cardWidth - 40, 40);
    done.backgroundColor = [UIColor colorWithRed:0.98 green:0.16 blue:0.35 alpha:1.0];
    done.layer.cornerRadius = 10;
    [done setTitle:@"完成" forState:UIControlStateNormal];
    [done setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    done.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
    [done addTarget:self action:@selector(hideSettings) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:done];

    [self.window addSubview:dim];
    [self.window.touchViews addObject:dim];
    self.settingsDim = dim;
    [self refreshSwitches];
}

- (UISwitch *)addRowToCard:(UIView *)card y:(CGFloat)y title:(NSString *)title action:(SEL)action {
    CGFloat cardWidth = card.bounds.size.width;
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(20, y, cardWidth - 100, 32)];
    label.text = title;
    label.textColor = [UIColor whiteColor];
    label.font = [UIFont systemFontOfSize:15];
    [card addSubview:label];
    UISwitch *sw = [[UISwitch alloc] initWithFrame:CGRectMake(cardWidth - 71, y, 51, 32)];
    sw.onTintColor = [UIColor colorWithRed:0.98 green:0.16 blue:0.35 alpha:1.0];
    [sw addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    [card addSubview:sw];
    return sw;
}

- (void)ignoreTap {}

- (void)refreshSwitches {
    self.autoPiPSwitch.on = self.autoPiPEnabled;
    self.autoPlaySwitch.on = self.autoPlayEnabled;
}

- (void)hideSettings {
    self.settingsDim.hidden = YES;
}

- (void)autoPiPSwitchChanged:(UISwitch *)sw {
    self.autoPiPEnabled = sw.isOn;
    [[NSUserDefaults standardUserDefaults] setBool:sw.isOn forKey:kDPAutoPiPKey];
}

- (void)autoPlaySwitchChanged:(UISwitch *)sw {
    self.autoPlayEnabled = sw.isOn;
    [[NSUserDefaults standardUserDefaults] setBool:sw.isOn forKey:kDPAutoPlayKey];
    [self updateAutoPlayTimer];
}

#pragma mark - 找当前播放的 AVPlayerLayer

static void DPCollectPlayerLayers(CALayer *layer, NSMutableArray<AVPlayerLayer *> *out) {
    if ([layer isKindOfClass:[AVPlayerLayer class]]) {
        [out addObject:(AVPlayerLayer *)layer];
    }
    for (CALayer *sub in layer.sublayers) {
        DPCollectPlayerLayers(sub, out);
    }
}

- (NSArray<UIWindow *> *)allWindows {
    NSMutableArray<UIWindow *> *result = [NSMutableArray array];
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            [result addObjectsFromArray:((UIWindowScene *)scene).windows];
        }
    }
    return result;
}

- (AVPlayerLayer *)bestPlayerLayerPlayingOnly:(BOOL)playingOnly {
    NSMutableArray<AVPlayerLayer *> *layers = [NSMutableArray array];
    for (UIWindow *win in [self allWindows]) {
        if (win == self.window) continue;
        DPCollectPlayerLayers(win.layer, layers);
    }
    CGRect screen = [UIScreen mainScreen].bounds;
    AVPlayerLayer *best = nil;
    CGFloat bestScore = -1;
    for (AVPlayerLayer *layer in layers) {
        AVPlayer *player = layer.player;
        if (!player || !player.currentItem) continue;
        if (playingOnly && player.rate <= 0) continue;
        if (layer.hidden || layer.opacity < 0.05) continue;
        CGRect frame = [layer convertRect:layer.bounds toLayer:nil];
        CGRect visible = CGRectIntersection(frame, screen);
        if (CGRectIsNull(visible) || visible.size.width < 50 || visible.size.height < 50) continue;
        CGFloat area = visible.size.width * visible.size.height;
        CGFloat score = area * (player.rate > 0 ? 10.0 : 1.0);
        if (score > bestScore) {
            bestScore = score;
            best = layer;
        }
    }
    return best;
}

#pragma mark - 画中画

- (void)startPiPWithToast:(BOOL)toast playingOnly:(BOOL)playingOnly {
    if (self.pipController.isPictureInPictureActive) return;
    if (![AVPictureInPictureController isPictureInPictureSupported]) {
        if (toast) [self showToast:@"此设备不支持画中画"];
        return;
    }
    AVPlayerLayer *layer = [self bestPlayerLayerPlayingOnly:playingOnly];
    if (!layer) {
        if (toast) [self showToast:@"没找到正在播放的视频"];
        return;
    }
    if (!self.pipController || self.pipController.playerLayer != layer) {
        self.pipController = [[AVPictureInPictureController alloc] initWithPlayerLayer:layer];
        self.pipController.delegate = self;
        if (@available(iOS 14.2, *)) {
            self.pipController.canStartPictureInPictureAutomaticallyFromInline = NO;
        }
    }
    [self.pipController startPictureInPicture];
}

- (void)pictureInPictureController:(AVPictureInPictureController *)controller
    failedToStartPictureInPictureWithError:(NSError *)error {
    [self showToast:[NSString stringWithFormat:@"小窗启动失败：%@", error.localizedDescription]];
}

- (void)pictureInPictureController:(AVPictureInPictureController *)controller
    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:(void (^)(BOOL))completionHandler {
    completionHandler(YES);
}

#pragma mark - 自动连播

- (void)updateAutoPlayTimer {
    [self.autoPlayTimer invalidate];
    self.autoPlayTimer = nil;
    if (!self.autoPlayEnabled) return;
    self.autoPlayTimer = [NSTimer timerWithTimeInterval:0.5
                                                 target:self
                                               selector:@selector(autoPlayTick)
                                               userInfo:nil
                                                repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.autoPlayTimer forMode:NSRunLoopCommonModes];
}

- (void)autoPlayTick {
    if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;
    if (self.pipController.isPictureInPictureActive) return;
    AVPlayerLayer *layer = [self bestPlayerLayerPlayingOnly:YES];
    AVPlayer *player = layer.player;
    AVPlayerItem *item = player.currentItem;
    if (!item) return;
    CMTime durationTime = item.duration;
    if (!CMTIME_IS_NUMERIC(durationTime)) return; // 直播等无限时长不连播
    NSTimeInterval duration = CMTimeGetSeconds(durationTime);
    NSTimeInterval current = CMTimeGetSeconds(player.currentTime);
    if (duration < 3 || current < 0) return;
    if (current < duration - 2.0) {
        if (self.lastAdvancedItem == item) self.lastAdvancedItem = nil;
        return;
    }
    if (duration - current > 0.7) return;
    if (self.lastAdvancedItem == item) return;
    self.lastAdvancedItem = item;
    [self advanceToNextVideo];
}

static void DPCollectScrollViews(UIView *view, NSMutableArray<UIScrollView *> *out) {
    if ([view isKindOfClass:[UIScrollView class]]) {
        [out addObject:(UIScrollView *)view];
    }
    for (UIView *sub in view.subviews) {
        DPCollectScrollViews(sub, out);
    }
}

- (UIScrollView *)feedScrollView {
    NSMutableArray<UIScrollView *> *scrollViews = [NSMutableArray array];
    for (UIWindow *win in [self allWindows]) {
        if (win == self.window) continue;
        DPCollectScrollViews(win, scrollViews);
    }
    CGRect screen = [UIScreen mainScreen].bounds;
    UIScrollView *best = nil;
    CGFloat bestHeight = 0;
    for (UIScrollView *sv in scrollViews) {
        if (!sv.pagingEnabled || sv.hidden || sv.alpha < 0.05) continue;
        if (sv.contentSize.height <= sv.bounds.size.height * 1.5) continue;
        if (sv.bounds.size.height < screen.size.height * 0.6) continue;
        CGRect frame = [sv convertRect:sv.bounds toView:nil];
        if (!CGRectIntersectsRect(frame, screen)) continue;
        if (sv.bounds.size.height > bestHeight) {
            bestHeight = sv.bounds.size.height;
            best = sv;
        }
    }
    return best;
}

- (void)advanceToNextVideo {
    UIScrollView *feed = [self feedScrollView];
    if (!feed) {
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (now - self.lastAdvanceToastAt > 30) {
            self.lastAdvanceToastAt = now;
            [self showToast:@"自动连播：没找到视频列表"];
        }
        return;
    }
    CGFloat pageHeight = feed.bounds.size.height;
    CGFloat currentPage = round(feed.contentOffset.y / pageHeight);
    CGFloat targetY = (currentPage + 1) * pageHeight;
    CGFloat maxY = feed.contentSize.height - pageHeight;
    if (targetY > maxY) targetY = maxY;
    [feed setContentOffset:CGPointMake(feed.contentOffset.x, targetY) animated:YES];
}

#pragma mark - 交互

- (void)buttonTapped {
    if (self.pipController.isPictureInPictureActive) {
        [self.pipController stopPictureInPicture];
    } else {
        [self startPiPWithToast:YES playingOnly:NO];
    }
}

- (void)buttonPanned:(UIPanGestureRecognizer *)pan {
    CGPoint delta = [pan translationInView:self.window];
    CGRect frame = self.button.frame;
    frame.origin.x += delta.x;
    frame.origin.y += delta.y;
    CGRect bounds = self.window.bounds;
    frame.origin.x = MIN(MAX(frame.origin.x, 0), bounds.size.width - frame.size.width);
    frame.origin.y = MIN(MAX(frame.origin.y, 40), bounds.size.height - frame.size.height - 20);
    self.button.frame = frame;
    [pan setTranslation:CGPointZero inView:self.window];
}

- (void)buttonLongPressed:(UILongPressGestureRecognizer *)press {
    if (press.state != UIGestureRecognizerStateBegan) return;
    [self refreshSwitches];
    [self showSettings];
}

- (void)appWillResignActive {
    if (!self.autoPiPEnabled) return;
    [self startPiPWithToast:NO playingOnly:YES];
}

- (void)showToast:(NSString *)text {
    if (!self.window) return;
    if (!self.toastLabel) {
        UILabel *label = [[UILabel alloc] init];
        label.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.75];
        label.textColor = [UIColor whiteColor];
        label.font = [UIFont systemFontOfSize:14];
        label.textAlignment = NSTextAlignmentCenter;
        label.numberOfLines = 0;
        label.layer.cornerRadius = 10;
        label.layer.masksToBounds = YES;
        [self.window addSubview:label];
        self.toastLabel = label;
    }
    self.toastLabel.text = text;
    CGRect bounds = self.window.bounds;
    CGFloat width = MIN(bounds.size.width - 80, 320);
    CGSize size = [text boundingRectWithSize:CGSizeMake(width - 24, 200)
                                     options:NSStringDrawingUsesLineFragmentOrigin
                                  attributes:@{NSFontAttributeName: self.toastLabel.font}
                                     context:nil].size;
    CGFloat height = size.height + 20;
    self.toastLabel.frame = CGRectMake((bounds.size.width - width) / 2,
                                       bounds.size.height - height - 110,
                                       width, height);
    self.toastLabel.alpha = 0;
    [UIView animateWithDuration:0.2 animations:^{ self.toastLabel.alpha = 1; }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:0.3 animations:^{ self.toastLabel.alpha = 0; }];
    });
}

@end

__attribute__((constructor)) static void DPInit(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [[DPManager shared] setup];
    });
}
