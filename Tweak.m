#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "frames.h"

// ikun跳舞 desktop pet (TrollFools injection, frames embedded)
// v1.4: fix FaceID white-screen loop + tiny pet.
// - Never create/show pet window during launch/FaceID lock: install only
//   after DidBecomeActive + 1.5s settle, main keyWindow ready; hide on
//   WillResignActive (FaceID prompt resigns active) so we never cover or
//   re-trigger the lock screen. windowLevel Normal+1, never makeKey.
// - Scale <0.6 resets to 1.0, mini never persists, top-edge saved pos reset.
// - One-time migration forces default OFF even if old YES record exists.
// v1.3: registered into wcplugins 插件 list via
// registerControllerWithTitle:version:controller: (like PKC): list shows
// ikun跳舞 + 1.0.0, tapping pushes IkunDanceSettingsViewController whose
// switch binds DancePetEnabled and shows/hides the pet live.
// v1.0.2: ghosting/overlap fix - REMOVED viewWillAppear swizzle and the
// tableFooterView fallback injection entirely (reparenting WeChat footers
// corrupted its page layout -> text ghosting on 我/聊天/插件 pages).
// v1.0.6: no wcplugins -> fallback row injected into WeChat settings page
// (NewSettingViewController) via native WCTableViewManager, tap pushes
// the same secondary page. No footer/reparent, no global VC hook.
// Drag: full-screen, flush to any edge, >=30pt kept on-screen.

static UIWindow *danceWindow = nil;
static UIView *danceContainer = nil;
static UIImageView *danceView = nil;
static BOOL danceMini = NO;
static CGFloat danceScale = 1.0;
static const CGFloat kPad = 20.0;
static const CGFloat kFullW = 150, kFullH = 140;
// Anti-freeze guards: cached enabled state (-1 unknown), install coalescing.
static NSInteger danceLastEnabled = -1;
static BOOL danceInstallScheduled = NO;
static int danceInstallRetries = 0;

@interface DancePetContainerView : UIView
@end
@implementation DancePetContainerView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    CGRect expanded = CGRectInset(self.bounds, -kPad, -kPad);
    if (CGRectContainsPoint(expanded, point)) return self;
    return nil;
}
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(self.bounds, -kPad, -kPad), point);
}
@end

@interface DancePetController : NSObject <UIGestureRecognizerDelegate>
+ (instancetype)shared;
- (void)install;
- (BOOL)petEnabled;
- (void)setPetEnabled:(BOOL)on;
@end

@implementation DancePetController
+ (instancetype)shared {
    static DancePetController *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [DancePetController new]; });
    return s;
}

- (BOOL)petEnabled {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if (![ud objectForKey:@"DancePetEnabled"]) return NO; // default OFF
    return [ud boolForKey:@"DancePetEnabled"];
}
- (void)setPetEnabled:(BOOL)on {
    // Update cache BEFORE writing so the defaults-change notification
    // triggered by this write sees no change and returns immediately.
    danceLastEnabled = on ? 1 : 0;
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:@"DancePetEnabled"];
    // No synchronize: it flushes to disk synchronously and can stall UI.
    if (on) { [self install]; if (danceWindow) danceWindow.hidden = NO; }
    else if (danceWindow) { danceWindow.hidden = YES; }
}

- (CGRect)clampedFrame:(CGRect)f {
    CGSize screen = [UIScreen mainScreen].bounds.size;
    const CGFloat kKeep = 30.0;
    CGFloat minX = -(f.size.width - kKeep), maxX = screen.width - kKeep;
    CGFloat minY = -(f.size.height - kKeep), maxY = screen.height - kKeep;
    if (maxX < minX) maxX = minX;
    if (maxY < minY) maxY = minY;
    f.origin.x = MAX(minX, MIN(f.origin.x, maxX));
    f.origin.y = MAX(minY, MIN(f.origin.y, maxY));
    return f;
}

- (void)savePosition {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setFloat:danceWindow.frame.origin.x forKey:@"DancePetX"];
    [ud setFloat:danceWindow.frame.origin.y forKey:@"DancePetY"];
}

// Apply current scale (+ mini factor) around the window center. Always opaque.
- (void)applySize {
    CGFloat factor = danceScale * (danceMini ? 0.4 : 1.0);
    CGFloat iw = kFullW * factor, ih = kFullH * factor;
    CGRect f = danceWindow.frame;
    CGPoint center = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
    f.size = CGSizeMake(iw + kPad * 2, ih + kPad * 2);
    f.origin = CGPointMake(center.x - f.size.width / 2, center.y - f.size.height / 2);
    danceWindow.frame = [self clampedFrame:f];
    danceContainer.frame = CGRectMake(0, 0, f.size.width, f.size.height);
    danceView.frame = CGRectMake(kPad, kPad, iw, ih);
    danceView.alpha = 1.0;
    danceContainer.alpha = 1.0;
}

- (void)install {
    // Coalesce: defaults notifications / activation can call this in bursts.
    // Without this, each call with no active scene spawned its own 1s retry
    // chain -> unbounded main-queue flood -> UI freeze.
    if (danceInstallScheduled) return;
    danceInstallScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        danceInstallScheduled = NO;
        if (danceWindow) {
            BOOL on = [self petEnabled];
            if (danceWindow.hidden == on) danceWindow.hidden = !on;
            return;
        }
        if (![self petEnabled]) return; // default off: build nothing yet
        if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive)
            return; // launch/FaceID phase: DidBecomeActive will retry
        UIWindowScene *scene = nil;
        for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
            if ([s isKindOfClass:[UIWindowScene class]] &&
                s.activationState == UISceneActivationStateForegroundActive) {
                scene = (UIWindowScene *)s; break;
            }
        }
        if (!scene) {
            if (++danceInstallRetries <= 15) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{ [self install]; });
            }
            return;
        }
        danceInstallRetries = 0;
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        danceMini = NO; // mini state never survives relaunch
        danceScale = [ud floatForKey:@"DancePetScale"];
        if (danceScale < 0.6 || danceScale > 2.5) {
            danceScale = 1.0; // abnormal tiny/huge persisted scale: reset
            [ud setFloat:1.0 forKey:@"DancePetScale"];
        }

        CGSize screen = scene.coordinateSpace.bounds.size;
        CGFloat W = kFullW * danceScale + kPad * 2, H = kFullH * danceScale + kPad * 2;
        CGFloat x = [ud floatForKey:@"DancePetX"];
        CGFloat y = [ud floatForKey:@"DancePetY"];
        if ((x == 0 && y == 0) || x < -(W - 30) || y < 60 ||
            x > screen.width - 30 || y > screen.height - 30) {
            // y<60: saved under status bar / top corner (tiny-pet bug)
            x = 8; y = screen.height - H - 90;
        }
        danceWindow = [[UIWindow alloc] initWithWindowScene:scene];
        danceWindow.frame = [self clampedFrame:CGRectMake(x, y, W, H)];
        danceWindow.windowLevel = UIWindowLevelNormal + 1; // below alerts/lock UI
        danceWindow.backgroundColor = [UIColor clearColor];
        danceWindow.alpha = 1.0;
        // Never makeKeyAndVisible: stealing key window during WeChat's
        // FaceID lock makes it re-present 验证 in a loop (white screen).
        danceWindow.hidden = ![self petEnabled];

        danceContainer = [[DancePetContainerView alloc] initWithFrame:CGRectMake(0, 0, W, H)];
        danceContainer.backgroundColor = [UIColor clearColor];
        danceContainer.alpha = 1.0;
        danceContainer.userInteractionEnabled = YES;
        danceContainer.multipleTouchEnabled = YES;
        [danceWindow addSubview:danceContainer];

        danceView = [[UIImageView alloc] initWithFrame:CGRectMake(kPad, kPad, W - kPad * 2, H - kPad * 2)];
        danceView.contentMode = UIViewContentModeScaleAspectFit;
        danceView.userInteractionEnabled = NO;
        danceView.backgroundColor = [UIColor clearColor];
        danceView.alpha = 1.0;

        [danceContainer addSubview:danceView];
        // Decode 85 frames OFF the main thread; doing it inline froze UI.
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSMutableArray<UIImage *> *frames = [NSMutableArray array];
            for (int i = 0; i < dance_frame_count; i++) {
                @autoreleasepool {
                    NSData *d = [NSData dataWithBytes:dance_frames[i] length:dance_frame_lens[i]];
                    UIImage *img = [UIImage imageWithData:d];
                    if (img) { (void)img.CGImage; [frames addObject:img]; }
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (frames.count > 0 && danceView) {
                    danceView.animationImages = frames;
                    danceView.animationDuration = 7.08;
                    danceView.animationRepeatCount = 0;
                    danceView.image = frames.firstObject;
                    [danceView startAnimating];
                }
            });
        });

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
            initWithTarget:self action:@selector(onPan:)];
        pan.maximumNumberOfTouches = 1;
        pan.delegate = self;
        [danceContainer addGestureRecognizer:pan];

        UIPinchGestureRecognizer *pinch = [[UIPinchGestureRecognizer alloc]
            initWithTarget:self action:@selector(onPinch:)];
        pinch.delegate = self;
        [danceContainer addGestureRecognizer:pinch];

        UITapGestureRecognizer *tap2 = [[UITapGestureRecognizer alloc]
            initWithTarget:self action:@selector(onDoubleTap:)];
        tap2.numberOfTapsRequired = 2;
        tap2.delegate = self;
        [danceContainer addGestureRecognizer:tap2];

        // Fallback on/off if settings injection is unavailable.
        UITapGestureRecognizer *tap3 = [[UITapGestureRecognizer alloc]
            initWithTarget:self action:@selector(onTripleTap:)];
        tap3.numberOfTapsRequired = 3;
        tap3.delegate = self;
        [danceContainer addGestureRecognizer:tap3];
        [tap2 requireGestureRecognizerToFail:tap3];

        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc]
            initWithTarget:self action:@selector(onLongPress:)];
        lp.minimumPressDuration = 0.8;
        lp.delegate = self;
        [danceContainer addGestureRecognizer:lp];
    });
}

// Pinch and pan may recognize together; taps stay exclusive via require-fail.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)b {
    return [a isKindOfClass:[UIPinchGestureRecognizer class]] ||
           [b isKindOfClass:[UIPinchGestureRecognizer class]];
}

- (void)onPan:(UIPanGestureRecognizer *)g {
    CGPoint t = [g translationInView:nil];
    CGRect f = danceWindow.frame;
    f.origin.x += t.x; f.origin.y += t.y;
    danceWindow.frame = [self clampedFrame:f];
    [g setTranslation:CGPointZero inView:nil];
    if (g.state == UIGestureRecognizerStateEnded ||
        g.state == UIGestureRecognizerStateCancelled) {
        [self savePosition];
    }
}

- (void)onPinch:(UIPinchGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateChanged ||
        g.state == UIGestureRecognizerStateEnded) {
        danceScale = MAX(0.6, MIN(2.5, danceScale * g.scale));
        g.scale = 1.0;
        [self applySize];
    }
    if (g.state == UIGestureRecognizerStateEnded ||
        g.state == UIGestureRecognizerStateCancelled) {
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        [ud setFloat:danceScale forKey:@"DancePetScale"];
        [self savePosition];
    }
}

- (void)onDoubleTap:(UITapGestureRecognizer *)g {
    danceMini = !danceMini;
    [UIView animateWithDuration:0.2 animations:^{ [self applySize]; }
                     completion:^(BOOL done) { [self savePosition]; }];
}

- (void)onTripleTap:(UITapGestureRecognizer *)g {
    [self setPetEnabled:![self petEnabled]];
}

- (void)onLongPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    danceWindow.hidden = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       danceWindow.frame = [self clampedFrame:danceWindow.frame];
                       danceWindow.hidden = ![self petEnabled];
                   });
}
@end

// Secondary settings page pushed from wcplugins 插件 list (like PKC etc.):
// list row shows title + version, tapping pushes this controller.
@interface IkunDanceSettingsViewController : UITableViewController
@end
@implementation IkunDanceSettingsViewController
- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"ikun跳舞";
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData]; // refresh switch state
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return s == 0 ? 1 : 1;
}
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 0) return @"全屏拖动贴边 · 二指捏合缩放 · 双击变小 · 长按隐藏 10 秒";
    return @"by Wlop 本插件以及源码全部开源免费使用如果付费就是被骗了";
}
- (UITableViewCell *)tableView:(UITableView *)tv
         cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:@"ikun"];
    if (!cell) cell = [[UITableViewCell alloc]
        initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"ikun"];
    cell.accessoryView = nil;
    cell.detailTextLabel.text = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (ip.section == 0) {
        cell.textLabel.text = @"ikun跳舞";
        UISwitch *sw = [[UISwitch alloc] init];
        sw.on = [[DancePetController shared] petEnabled];
        [sw addTarget:self action:@selector(onSwitch:)
            forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
    } else {
        cell.textLabel.text = @"版本";
        cell.detailTextLabel.text = @"1.0.6";
    }
    return cell;
}
- (void)onSwitch:(UISwitch *)sw {
    [[DancePetController shared] setPetEnabled:sw.isOn];
}
@end


// ---- Fallback when wcplugins is absent: row in WeChat settings page ----
// Exact-class swizzle of NewSettingViewController reloadTableData only
// (NOT UIViewController globally). After original builds its sections we
// append our own section via WeChat's native WCTableViewManager, the same
// mechanism wcplugins uses on MoreViewController. No tableFooterView,
// no reparenting -> no layout ghosting.
static BOOL danceSettingsHooked = NO;
static void (*orig_reloadTableData)(id, SEL) = NULL;
static const void *kIkunSectionKey = &kIkunSectionKey;

static void ikun_openSettings(id self, SEL _cmd) {
    @try {
        IkunDanceSettingsViewController *vc = [IkunDanceSettingsViewController new];
        UINavigationController *nav = [(UIViewController *)self navigationController];
        if (nav) [nav pushViewController:vc animated:YES];
    } @catch (__unused NSException *e) {}
}

static void ikun_reloadTableData(id self, SEL _cmd) {
    if (orig_reloadTableData) orig_reloadTableData(self, _cmd);
    @try {
        id mgr = nil;
        if ([self respondsToSelector:@selector(tableViewManager)])
            mgr = [self performSelector:@selector(tableViewManager)];
        if (!mgr) mgr = [self valueForKey:@"tableViewManager"];
        Class secCls = NSClassFromString(@"WCTableViewSectionManager");
        Class cellCls = NSClassFromString(@"WCTableViewCellManager");
        if (!mgr || !secCls || !cellCls) return;
        // Idempotent: reloadTableData rebuilds sections, but if a build
        // keeps them, don't stack duplicate rows. Track section count.
        NSNumber *last = objc_getAssociatedObject(self, kIkunSectionKey);
        id sections = nil;
        @try { sections = [mgr valueForKey:@"sections"]; } @catch (__unused NSException *e) {}
        NSInteger count = [sections respondsToSelector:@selector(count)] ? [sections count] : -1;
        if (last && count >= 0 && last.integerValue == count) return;
        id section = ((id (*)(id, SEL, id, id))objc_msgSend)(secCls,
            NSSelectorFromString(@"sectionWithHeader:Footer:"), nil, nil);
        SEL cellSel = NSSelectorFromString(@"normalCellForSel:target:title:rightValue:WithDisclosureIndicator:");
        id cell = nil;
        if ([cellCls respondsToSelector:cellSel]) {
            cell = ((id (*)(id, SEL, SEL, id, id, id, BOOL))objc_msgSend)(cellCls, cellSel,
                @selector(ikun_openSettings), self, @"ikun跳舞", @"1.0.6", YES);
        }
        if (!section || !cell) return;
        [section performSelector:@selector(addCell:) withObject:cell];
        [mgr performSelector:@selector(addSection:) withObject:section];
        if (count >= 0)
            objc_setAssociatedObject(self, kIkunSectionKey, @(count + 1),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if ([mgr respondsToSelector:@selector(getTableView)]) {
            UITableView *tv = [mgr performSelector:@selector(getTableView)];
            [tv reloadData];
        }
    } @catch (__unused NSException *e) {}
}

static void DanceInstallSettingsFallback(void) {
    if (danceSettingsHooked) return;
    @try {
        Class cls = NSClassFromString(@"NewSettingViewController");
        if (!cls) cls = NSClassFromString(@"SettingViewController");
        if (!cls) return;
        // Tap handler on the settings VC itself.
        class_addMethod(cls, @selector(ikun_openSettings),
                        (IMP)ikun_openSettings, "v@:");
        Method m = class_getInstanceMethod(cls, @selector(reloadTableData));
        if (!m) return;
        orig_reloadTableData = (void (*)(id, SEL))method_getImplementation(m);
        method_setImplementation(m, (IMP)ikun_reloadTableData);
        danceSettingsHooked = YES;
    } @catch (__unused NSException *e) {}
}

// Register settings page into wcplugins 插件 list (title + version row,
// tap pushes our VC). Retry: load order unknown.
static BOOL danceRegistered = NO;
static BOOL danceRegisterChainStarted = NO;
static void DanceRegisterController(int attempt) {
    if (danceRegistered) return;
    if (attempt == 0) {
        if (danceRegisterChainStarted) return; // one retry chain ever
        danceRegisterChainStarted = YES;
    }
    @try {
        Class mgrCls = NSClassFromString(@"WCPluginsMgr");
        if (mgrCls && [mgrCls respondsToSelector:@selector(sharedInstance)]) {
            id mgr = [mgrCls performSelector:@selector(sharedInstance)];
            SEL reg = NSSelectorFromString(@"registerControllerWithTitle:version:controller:");
            if (mgr && [mgr respondsToSelector:reg]) {
                // Default OFF enforced by one-time migration in ctor.
                // wcplugins expects controller = NSString class name:
                // WCPluginModel._controller is NSString, and
                // pushPluginController: does NSClassFromString(model.controller)
                // then [[cls alloc] init]. Passing a VC instance crashed on tap.
                ((void (*)(id, SEL, id, id, id))objc_msgSend)(mgr, reg,
                    @"ikun跳舞", @"1.0.6",
                    NSStringFromClass([IkunDanceSettingsViewController class]));
                danceRegistered = YES;
                return;
            }
        }
    } @catch (__unused NSException *e) {}
    if (attempt == 3 && !NSClassFromString(@"WCPluginsMgr"))
        DanceInstallSettingsFallback(); // no wcplugins: settings-page row
    if (attempt < 10) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ DanceRegisterController(attempt + 1); });
    } else if (!danceRegistered) {
        DanceInstallSettingsFallback();
    }
}

__attribute__((constructor)) static void pet_ctor(void) {
    // One-time migration: force default OFF once, even if an old build
    // seeded YES. After this, the user's own switch choice is respected.
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if (![ud boolForKey:@"DancePetMigratedV14"]) {
        [ud setBool:YES forKey:@"DancePetMigratedV14"];
        [ud setBool:NO forKey:@"DancePetEnabled"];
        [ud removeObjectForKey:@"DancePetScale"]; // clear tiny-scale record
        [ud removeObjectForKey:@"DancePetX"];
        [ud removeObjectForKey:@"DancePetY"];
    }
    danceMini = NO;
    // Install ONLY after app becomes active AND settles 1.5s, with the
    // main keyWindow ready. Creating/showing our window during launch or
    // WeChat's FaceID 验证 screen re-triggers the lock loop (white screen
    // flashing). FaceID prompt resigns active -> we hide; on return we
    // wait for the lock to fully clear before showing again.
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
        object:nil queue:[NSOperationQueue mainQueue]
        usingBlock:^(NSNotification *n) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;
                BOOL mainReady = NO;
                for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
                    if (![sc isKindOfClass:[UIWindowScene class]]) continue;
                    if (sc.activationState != UISceneActivationStateForegroundActive) continue;
                    for (UIWindow *w in ((UIWindowScene *)sc).windows) {
                        if (w.isKeyWindow && w.rootViewController) { mainReady = YES; break; }
                    }
                }
                if (!mainReady) return; // still on lock/launch: do nothing
                DanceRegisterController(0);
                [[DancePetController shared] install];
                if (danceWindow && [[DancePetController shared] petEnabled])
                    danceWindow.hidden = NO;
            });
        }];
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationWillResignActiveNotification
        object:nil queue:[NSOperationQueue mainQueue]
        usingBlock:^(NSNotification *n) {
            if (danceWindow) danceWindow.hidden = YES; // never cover FaceID
        }];
    // Defaults observer: read-only, cache-compare, bail if unchanged.
    // Also ignore while app is not active (lock screen writes a lot).
    danceLastEnabled = [[DancePetController shared] petEnabled] ? 1 : 0;
    [[NSNotificationCenter defaultCenter] addObserverForName:NSUserDefaultsDidChangeNotification
        object:nil queue:[NSOperationQueue mainQueue]
        usingBlock:^(NSNotification *n) {
            BOOL on = [[DancePetController shared] petEnabled];
            if (danceLastEnabled == (on ? 1 : 0)) return;
            danceLastEnabled = on ? 1 : 0;
            if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;
            if (on) { [[DancePetController shared] install];
                      if (danceWindow) danceWindow.hidden = NO; }
            else if (danceWindow) { danceWindow.hidden = YES; }
        }];
}
