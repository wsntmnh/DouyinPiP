// DouyinPiP 抖音小窗
// 独立小插件：给抖音加系统画中画 + 自动连播，和其他插件共存注入。
// 无悬浮按钮：切 App 自动小窗、播完自动连播，双指双击屏幕打开设置。
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <objc/runtime.h>

static NSString *const kDPAutoPiPKey = @"douyinpip_auto_enabled";
static NSString *const kDPAutoPlayKey = @"douyinpip_autoplay_enabled";

// 只让设置面板接收触摸，其余区域穿透到抖音界面。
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

@interface DPManager : NSObject <AVPictureInPictureControllerDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, strong) DPWindow *window;
@property (nonatomic, strong) UILabel *toastLabel;
@property (nonatomic, strong) UIView *settingsDim;
@property (nonatomic, strong) UITapGestureRecognizer *settingsDimTapGesture;
@property (nonatomic, strong) UISwitch *autoPiPSwitch;
@property (nonatomic, strong) UISwitch *autoPlaySwitch;
@property (nonatomic, strong) UILabel *diagnosticLabel;
@property (nonatomic, strong) AVPictureInPictureController *pipController;
@property (nonatomic, assign) BOOL autoPiPEnabled;
@property (nonatomic, assign) BOOL autoPlayEnabled;
@property (nonatomic, strong) NSTimer *autoPlayTimer;
@property (nonatomic, weak) AVPlayerItem *lastAdvancedItem;
@property (nonatomic, assign) NSTimeInterval lastAdvanceToastAt;
@property (nonatomic, assign) NSUInteger toastGeneration;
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
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(windowBecameKey:)
                                                 name:UIWindowDidBecomeKeyNotification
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
    self.window.hidden = NO;

    for (UIWindow *win in [self allWindows]) {
        [self attachSettingsGestureToWindow:win];
    }
    [self showToast:[NSString stringWithFormat:@"抖音小窗已启用，双指双击打开设置\n%@", [self diagnosticText]]];
}

#pragma mark - 双指双击打开设置

static const void *kDPGestureAttachedKey = &kDPGestureAttachedKey;

- (void)windowBecameKey:(NSNotification *)note {
    UIWindow *win = note.object;
    if ([win isKindOfClass:[UIWindow class]]) {
        [self attachSettingsGestureToWindow:win];
    }
}

- (void)attachSettingsGestureToWindow:(UIWindow *)win {
    if (!win || win == self.window) return;
    if (objc_getAssociatedObject(win, kDPGestureAttachedKey)) return;
    objc_setAssociatedObject(win, kDPGestureAttachedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                          action:@selector(settingsGestureFired:)];
    tap.numberOfTouchesRequired = 2;
    tap.numberOfTapsRequired = 2;
    tap.cancelsTouchesInView = NO;
    tap.delegate = self;
    [win addGestureRecognizer:tap];
}

- (void)settingsGestureFired:(UITapGestureRecognizer *)tap {
    if (tap.state != UIGestureRecognizerStateRecognized) return;
    [self refreshSwitches];
    [self showSettings];
}

// 与抖音自身手势同时识别，不挡正常操作。
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

#pragma mark - 设置面板

- (void)showSettings {
    [self refreshSwitches];
    self.diagnosticLabel.text = [self diagnosticText];
    if (self.settingsDim) {
        self.settingsDim.hidden = NO;
        return;
    }
    CGRect bounds = self.window.bounds;
    UIView *dim = [[UIView alloc] initWithFrame:bounds];
    dim.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.45];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(hideSettings)];
    tap.delegate = self;
    self.settingsDimTapGesture = tap;
    [dim addGestureRecognizer:tap];

    CGFloat cardWidth = MIN(bounds.size.width - 60, 300);
    CGFloat cardHeight = 312;
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake((bounds.size.width - cardWidth) / 2,
                                                             (bounds.size.height - cardHeight) / 2,
                                                             cardWidth, cardHeight)];
    card.backgroundColor = [UIColor colorWithWhite:0.13 alpha:0.97];
    card.layer.cornerRadius = 16;
    // 点卡片本身不关闭：靠下面 gestureRecognizer:shouldReceiveTouch:
    // 只让直接点在遮罩上的触摸触发关闭，卡片/开关/按钮上的不触发。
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

    UILabel *diag = [[UILabel alloc] initWithFrame:CGRectMake(20, 148, cardWidth - 40, 52)];
    diag.textColor = [UIColor colorWithWhite:0.75 alpha:1.0];
    diag.font = [UIFont systemFontOfSize:13];
    diag.numberOfLines = 0;
    [card addSubview:diag];
    self.diagnosticLabel = diag;
    diag.text = [self diagnosticText];

    UIButton *test = [UIButton buttonWithType:UIButtonTypeCustom];
    test.frame = CGRectMake(20, 206, cardWidth - 40, 40);
    test.backgroundColor = [UIColor colorWithWhite:0.25 alpha:1.0];
    test.layer.cornerRadius = 10;
    [test setTitle:@"立即小窗测试" forState:UIControlStateNormal];
    [test setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    test.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
    [test addTarget:self action:@selector(testPiPTapped) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:test];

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

// 设置面板的遮罩点按只在直接点中遮罩本身时关闭；
// 点卡片、开关或「完成」按钮时触摸的 view 不是遮罩，不关闭，
// 免得拨开关时面板被误关（1.1.0 的问题，开关状态本身会保存）。
// 注意：双指双击开设置的手势 delegate 也是 self，必须放行，
// 否则它的触摸 view 不是遮罩、会被这里挡掉，设置永远打不开（1.2.0 的问题）。
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
       shouldReceiveTouch:(UITouch *)touch {
    if (gestureRecognizer != self.settingsDimTapGesture) return YES;
    return touch.view == self.settingsDim;
}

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

#pragma mark - 诊断

- (NSString *)diagnosticText {
    NSMutableArray<AVPlayerLayer *> *layers = [NSMutableArray array];
    for (UIWindow *win in [self allWindows]) {
        if (win == self.window) continue;
        DPCollectPlayerLayers(win.layer, layers);
    }
    CGRect screen = [UIScreen mainScreen].bounds;
    NSInteger withItem = 0, playing = 0, visible = 0;
    for (AVPlayerLayer *layer in layers) {
        AVPlayer *player = layer.player;
        if (!player || !player.currentItem) continue;
        withItem++;
        if (player.rate > 0) playing++;
        if (layer.hidden || layer.opacity < 0.05) continue;
        CGRect frame = [layer convertRect:layer.bounds toLayer:nil];
        CGRect inter = CGRectIntersection(frame, screen);
        if (!CGRectIsNull(inter) && inter.size.width >= 50 && inter.size.height >= 50) visible++;
    }
    return [NSString stringWithFormat:@"检测：播放器层 %ld 个，有内容 %ld，播放中 %ld，可见 %ld\n视频列表：%@　画中画支持：%@",
            (long)layers.count, (long)withItem, (long)playing, (long)visible,
            [self feedScrollView] ? @"找到" : @"没找到",
            [AVPictureInPictureController isPictureInPictureSupported] ? @"是" : @"否"];
}

- (void)testPiPTapped {
    [self hideSettings];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self startPiPWithToast:YES playingOnly:NO];
    });
}

#pragma mark - 交互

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
    // 连续弹提示时，旧提示的淡出定时器不能把新提示提前淡掉。
    NSUInteger generation = ++self.toastGeneration;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (generation != self.toastGeneration) return;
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
