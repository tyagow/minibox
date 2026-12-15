#import <AppKit/AppKit.h>
#import <objc/runtime.h>

// Tests use real windows. In the test process only:
// 1. Windows stay offscreen. Synthetic events reach them only inside the test process.
// 2. No window ever becomes key/main or activates the test process (so typing in another app is never stolen).
// 3. No audio/TTS (`AVSpeechSynthesizer`, `NSSound`) ever speaks out loud during tests.
// 4. The general pasteboard is isolated to a private per-process pasteboard.

static void replace(Class owner, SEL name, id block) {
    if (!owner) return;
    Method method = class_getInstanceMethod(owner, name);
    if (method) class_replaceMethod(owner, name, imp_implementationWithBlock(block), method_getTypeEncoding(method));
}

__attribute__((constructor)) static void quietTestDesk(void) {
    // Alpha zero and ignoresMouseEvents alone still let a nonactivating NSPanel
    // take WindowServer key focus during synthetic mouse events. Never order it in.
    for (Class type in @[NSWindow.class, NSPanel.class]) {
        replace(type, @selector(orderFront:), ^(NSWindow *window, id sender) {});
        replace(type, @selector(orderBack:), ^(NSWindow *window, id sender) {});
        replace(type, @selector(orderFrontRegardless), ^(NSWindow *window) {});
        replace(type, @selector(orderWindow:relativeTo:), ^(NSWindow *window, NSWindowOrderingMode place, NSInteger other) {});
        replace(type, @selector(makeKeyAndOrderFront:), ^(NSWindow *window, id sender) {});
        replace(type, @selector(makeKeyWindow), ^(NSWindow *window) {});
        replace(type, @selector(makeMainWindow), ^(NSWindow *window) {});
        replace(type, @selector(becomeKeyWindow), ^(NSWindow *window) {});
    }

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
