#import <AppKit/AppKit.h>
#import <objc/runtime.h>

// Tests use real windows. In the test process only:
// 1. Every window stays invisible AND click-through (`ignoresMouseEvents = YES`) so real desktop clicks never hit a test window.
// 2. No window ever becomes key/main or activates the test process (so typing in another app is never stolen).
// 3. No audio/TTS (`AVSpeechSynthesizer`, `NSSound`) ever speaks out loud during tests.
// 4. The general pasteboard is isolated to a private per-process pasteboard.

static void replace(Class owner, SEL name, id block) {
    if (!owner) return;
    Method method = class_getInstanceMethod(owner, name);
    if (method) class_replaceMethod(owner, name, imp_implementationWithBlock(block), method_getTypeEncoding(method));
}

static void quietWindow(NSWindow *window) {
    window.alphaValue = 0;
    window.ignoresMouseEvents = YES;
}

static void hideBefore(SEL name) {
    Method method = class_getInstanceMethod(NSWindow.class, name);
    if (!method) return;
    void (*original)(id, SEL, id) = (void *)method_getImplementation(method);
    replace(NSWindow.class, name, ^(NSWindow *window, id sender) {
        quietWindow(window);
        original(window, name, sender);
    });
}

__attribute__((constructor)) static void quietTestDesk(void) {
    SEL alpha = @selector(setAlphaValue:);
    void (*setAlpha)(id, SEL, CGFloat) = (void *)class_getMethodImplementation(NSWindow.class, alpha);
    replace(NSWindow.class, alpha, ^(NSWindow *window, CGFloat value) { setAlpha(window, alpha, 0); });

    SEL ignoresMouse = @selector(setIgnoresMouseEvents:);
    void (*setIgnoresMouse)(id, SEL, BOOL) = (void *)class_getMethodImplementation(NSWindow.class, ignoresMouse);
    replace(NSWindow.class, ignoresMouse, ^(NSWindow *window, BOOL flag) { setIgnoresMouse(window, ignoresMouse, YES); });

    hideBefore(@selector(orderFront:));
    hideBefore(@selector(orderBack:));
    SEL regardless = @selector(orderFrontRegardless);
    void (*orderFront)(id, SEL) = (void *)class_getMethodImplementation(NSWindow.class, regardless);
    replace(NSWindow.class, regardless, ^(NSWindow *window) {
        quietWindow(window);
        orderFront(window, regardless);
    });

    SEL orderWindowSel = @selector(orderWindow:relativeTo:);
    void (*orderWindowOrig)(id, SEL, NSWindowOrderingMode, NSInteger) =
        (void *)class_getMethodImplementation(NSWindow.class, orderWindowSel);
    replace(NSWindow.class, orderWindowSel, ^(NSWindow *window, NSWindowOrderingMode place, NSInteger otherWin) {
        quietWindow(window);
        orderWindowOrig(window, orderWindowSel, place, otherWin);
    });

    replace(NSWindow.class, @selector(makeKeyAndOrderFront:), ^(NSWindow *window, id sender) { [window orderFront:sender]; });
    replace(NSWindow.class, @selector(makeKey), ^(NSWindow *window) {});
    replace(NSWindow.class, @selector(makeKeyWindow), ^(NSWindow *window) {});
    replace(NSWindow.class, @selector(makeMainWindow), ^(NSWindow *window) {});

    replace(NSApplication.class, @selector(activateIgnoringOtherApps:), ^(NSApplication *app, BOOL flag) {});
    replace(NSApplication.class, @selector(activateWithOptions:), ^(NSApplication *app, NSApplicationActivationOptions opts) {});
    replace(NSApplication.class, @selector(activate), ^(NSApplication *app) {});
    replace(NSApplication.class, @selector(setActivationPolicy:), ^BOOL(NSApplication *app, NSApplicationActivationPolicy policy) { return YES; });

    // Silence audible TTS & system sounds inside test processes without linking AVFoundation into QuietTestDesk.
    Class avSynth = NSClassFromString(@"AVSpeechSynthesizer");
    replace(avSynth, NSSelectorFromString(@"speakUtterance:"), ^(id synth, id utterance) {});
    replace(NSSound.class, @selector(play), ^BOOL(NSSound *sound) { return YES; });

    NSString *board = [@"minibox.tests." stringByAppendingString:NSUUID.UUID.UUIDString];
    replace(object_getClass(NSPasteboard.class), @selector(generalPasteboard), ^NSPasteboard *(Class type) {
        return [NSPasteboard pasteboardWithName:board];
    });
}
