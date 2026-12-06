// 被保护窗口的最小复现。
//
// 目的只有一个：在一个可控窗口上切换四种保护方式，让 capture 去截屏判定。
// 窗口铺满主屏并保持在最上层，保证截屏时不会被别的窗口盖住而误判成"隐身成功"。
//
// 私有 API 的签名在不同 macOS 版本上有过变化，因此全部走 dlsym + 宽松函数指针，
// 拿不到符号或调用失败都只打印结果、不中断，避免把"机制不存在"误报成"程序崩溃"。

#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>
#import <dlfcn.h>

static NSString *const kModeNone = @"none";
static NSString *const kModeSharing = @"sharing";
static NSString *const kModeExclude = @"exclude";
static NSString *const kModeBoth = @"both";
static NSString *const kModeOffscreen = @"offscreen";
static NSString *const kModeExcludeSky = @"exclude-sky";
static NSString *const kModeBothSky = @"both-sky";

typedef int (*MainConnectionIDFn)(void);
typedef int (*NewRegionWithRectFn)(const CGRect *rect, void **outRegion);
typedef void *(*CGRegionCreateWithRectFn)(CGRect rect);
typedef int (*SetWindowCaptureExcludeShapeFn)(unsigned int connectionID, long windowID,
                                              void *region);

// region 的构造有两条路，两者产出的对象都是 CFTypeRef，但实测行为不同，
// 所以两种都实现，由 --mode 选择，一次跑完可以直接对比。
//   kRegionPathCoreGraphics：Chromium 实际使用的写法，CGRegionCreateWithRect(CGRect) 传值、
//   返回 ref。跟 CGSSetWindowCaptureExcludeShape 同属一套命名，优先级最高。
//   kRegionPathSkyLight：CGSNewRegionWithRect(rect*, region**) 输出参数形式，老写法。
// 无论哪条路，rect 都必须用窗口本地坐标（origin 置 0），不是屏幕坐标。
enum { kRegionPathCoreGraphics = 0, kRegionPathSkyLight = 1 };

// 候选符号名：不同系统版本上历史实现位置不同，逐个尝试。
static const char *kSetExcludeShapeSymbols[] = {
    "CGSSetWindowCaptureExcludeShape",
    "SLSSetWindowCaptureExcludeShape",
    NULL,
};

@interface MagentaView : NSView
@end

@implementation MagentaView

- (void)drawRect:(NSRect)dirtyRect
{
    [[NSColor magentaColor] setFill];
    NSRectFill(dirtyRect);

    NSDictionary *attributes = @{
        NSFontAttributeName : [NSFont boldSystemFontOfSize:72],
        NSForegroundColorAttributeName : [NSColor whiteColor],
    };
    NSString *label = @"PROTECTED WINDOW";
    NSSize size = [label sizeWithAttributes:attributes];
    [label drawAtPoint:NSMakePoint((NSWidth(self.bounds) - size.width) / 2,
                                   (NSHeight(self.bounds) - size.height) / 2)
        withAttributes:attributes];
}

@end

static void *openSkyLight(void)
{
    const char *paths[] = {
        "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
        "/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight",
        NULL,
    };
    for (int i = 0; paths[i] != NULL; i++) {
        void *handle = dlopen(paths[i], RTLD_LAZY);
        if (handle != NULL) {
            fprintf(stdout, "[victim] SkyLight loaded from %s\n", paths[i]);
            return handle;
        }
    }
    fprintf(stdout, "[victim] SkyLight dlopen failed: %s\n", dlerror());
    return NULL;
}

/// 给窗口设置捕获排除区域。返回 0 表示调用返回成功（不代表真的生效）。
static int applyCaptureExclusion(CGWindowID windowID, NSWindow *window, int regionPath)
{
    void *handle = openSkyLight();
    if (handle == NULL) {
        return -1;
    }

    MainConnectionIDFn mainConnectionID = (MainConnectionIDFn)dlsym(handle, "CGSMainConnectionID");
    if (mainConnectionID == NULL) {
        fprintf(stdout, "[victim] CGSMainConnectionID not found\n");
        return -2;
    }

    // 窗口本地坐标：Chromium 就是这么算的，origin 归零，只取宽高。
    CGRect localRect = CGRectMake(0, 0, NSWidth([window frame]), NSHeight([window frame]));
    void *region = NULL;

    if (regionPath == kRegionPathCoreGraphics) {
        void *cg = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",
                          RTLD_LAZY);
        CGRegionCreateWithRectFn createWithRect =
            cg ? (CGRegionCreateWithRectFn)dlsym(cg, "CGRegionCreateWithRect") : NULL;
        if (createWithRect == NULL) {
            fprintf(stdout, "[victim] CGRegionCreateWithRect not found, fall back to SkyLight\n");
            regionPath = kRegionPathSkyLight;
        } else {
            fprintf(stdout, "[victim] CGRegionCreateWithRect(%gx%g)\n", localRect.size.width,
                    localRect.size.height);
            region = createWithRect(localRect);
        }
    }

    if (regionPath == kRegionPathSkyLight) {
        NewRegionWithRectFn newRegion =
            (NewRegionWithRectFn)dlsym(handle, "CGSNewRegionWithRect");
        if (newRegion == NULL) {
            fprintf(stdout, "[victim] CGSNewRegionWithRect not found\n");
            return -3;
        }
        int regionResult = newRegion(&localRect, &region);
        fprintf(stdout, "[victim] CGSNewRegionWithRect -> %d region=%p\n", regionResult, region);
    }

    if (region == NULL) {
        fprintf(stdout, "[victim] region creation failed\n");
        return -4;
    }

    unsigned int connectionID = (unsigned int)mainConnectionID();
    int applied = -5;
    for (int i = 0; kSetExcludeShapeSymbols[i] != NULL; i++) {
        SetWindowCaptureExcludeShapeFn setShape =
            (SetWindowCaptureExcludeShapeFn)dlsym(handle, kSetExcludeShapeSymbols[i]);
        if (setShape == NULL) {
            fprintf(stdout, "[victim] %s not found\n", kSetExcludeShapeSymbols[i]);
            continue;
        }
        int result = setShape(connectionID, (long)windowID, region);
        fprintf(stdout, "[victim] %s(conn=%u, wnd=%u, region=%p) -> %d\n",
                kSetExcludeShapeSymbols[i], connectionID, (unsigned int)windowID, region, result);
        applied = result;
        if (result == 0) {
            break;
        }
    }

    // 设完之后就释放：WindowServer 会自己 retain，Chromium 的 ScopedCFTypeRef 同理。
    if (region != NULL) {
        CFRelease(region);
    }
    return applied;
}

static NSString *modeFromArguments(int argc, const char *argv[], BOOL *transparent)
{
    NSString *mode = kModeNone;
    for (int i = 1; i < argc; i++) {
        NSString *arg = [NSString stringWithUTF8String:argv[i]];
        if ([arg hasPrefix:@"--mode="]) {
            mode = [arg substringFromIndex:7];
        } else if ([arg isEqualToString:@"--transparent"]) {
            *transparent = YES;
        }
    }
    return mode;
}

int main(int argc, const char *argv[])
{
    @autoreleasepool {
        BOOL transparent = NO;
        NSString *mode = modeFromArguments(argc, argv, &transparent);

        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];

        NSRect frame = [[NSScreen mainScreen] frame];
        NSWindow *window = [[NSWindow alloc]
            initWithContentRect:frame
                      styleMask:NSWindowStyleMaskBorderless
                        backing:NSBackingStoreBuffered
                          defer:NO];
        [window setContentView:[[MagentaView alloc] initWithFrame:frame]];
        [window setOpaque:!transparent];
        [window setBackgroundColor:transparent ? [NSColor clearColor] : [NSColor magentaColor]];
        if (transparent) {
            [window setAlphaValue:0.85];
        }
        [window setLevel:NSScreenSaverWindowLevel];
        [window setCollectionBehavior:NSWindowCollectionBehaviorCanJoinAllSpaces |
                                      NSWindowCollectionBehaviorFullScreenAuxiliary |
                                      NSWindowCollectionBehaviorStationary];
        [window makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];

        CGWindowID windowID = (CGWindowID)[window windowNumber];

        if ([mode isEqualToString:kModeSharing] || [mode isEqualToString:kModeBoth] ||
            [mode isEqualToString:kModeBothSky]) {
            // NSWindowSharingNone 就是 Electron setContentProtection(true) 的底层实现。
            [window setSharingType:NSWindowSharingNone];
            fprintf(stdout, "[victim] setSharingType:NSWindowSharingNone applied\n");
        }

        if ([mode isEqualToString:kModeExclude] || [mode isEqualToString:kModeBoth] ||
            [mode isEqualToString:kModeExcludeSky] || [mode isEqualToString:kModeBothSky]) {
            BOOL viaSkyLight = [mode isEqualToString:kModeExcludeSky] ||
                               [mode isEqualToString:kModeBothSky];
            // 等一帧再设，让窗口先完成首次绘制，避免在还没有合成内容时打标记。
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                applyCaptureExclusion(windowID, window,
                                      viaSkyLight ? kRegionPathSkyLight
                                                  : kRegionPathCoreGraphics);
            });
        }

        if ([mode isEqualToString:kModeOffscreen]) {
            // 移到所有显示器右侧，窗口仍然存在但不在任何 display 的可见区域内。
            CGFloat maxRight = 0;
            for (NSScreen *screen in [NSScreen screens]) {
                maxRight = MAX(maxRight, NSMaxX([screen frame]));
            }
            [window setFrameOrigin:NSMakePoint(maxRight + 2000, frame.origin.y)];
            fprintf(stdout, "[victim] moved offscreen to x=%.0f\n", maxRight + 2000);
        }

        fprintf(stdout, "[victim] mode=%s transparent=%s windowID=%u\n",
                [mode UTF8String], transparent ? "yes" : "no", (uint32_t)windowID);
        fprintf(stdout, "[victim] ready, press Ctrl-C to quit\n");
        fflush(stdout);

        [NSApp run];
    }
    return 0;
}
