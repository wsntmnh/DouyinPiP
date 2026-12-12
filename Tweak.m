// DouyinPiP 抖音小窗
// 独立小插件：给抖音加系统画中画。悬浮「小窗」按钮手动触发，
// 切 App 时自动小窗（长按按钮开关）。只注入抖音，不改原插件。
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>

static NSString *const kDPAutoKey = @"douyinpip_auto_enabled";

// 只让按钮接收触摸，其余区域穿透到抖音界面。
@interface DPWindow : UIWindow
@property (nonatomic, weak) UIView *touchView;
@end

@implementation DPWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.touchView && CGRectContainsPoint(self.touchView.frame, point)) {
        return [super hitTest:point withEvent:event];
    }
    return nil;
}
@end

@interface DPManager : NSObject <AVPictureInPictureControllerDelegate>
@property (nonatomic, strong) DPWindow *window;
@property (nonatomic, strong) UIButton *button;
@property (nonatomic, strong) UILabel *toastLabel;
@property (nonatomic, strong) AVPictureInPictureController *pipController;
@property (nonatomic, assign) BOOL autoEnabled;
@end

@implementation DPManager

+ (instancetype)shared {
    static DPManager *manager;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ manager = [[DPManager alloc] init]; });
    return manager;
}

- (void)setup {
    NSNumber *saved = [[NSUserDefaults standardUserDefaults] objectForKey:kDPAutoKey];
    self.autoEnabled = saved ? saved.boolValue : YES;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(appWillResignActive)
                                                 name:UIApplicationWillResignActiveNotification
                                               object:nil];
    [self installWindow];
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
    self.window.touchView = button;
    self.window.hidden = NO;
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
    self.autoEnabled = !self.autoEnabled;
    [[NSUserDefaults standardUserDefaults] setBool:self.autoEnabled forKey:kDPAutoKey];
    [self showToast:self.autoEnabled ? @"切 App 自动小窗：开" : @"切 App 自动小窗：关"];
}

- (void)appWillResignActive {
    if (!self.autoEnabled) return;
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
