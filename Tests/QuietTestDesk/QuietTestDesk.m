#import <AppKit/AppKit.h>
#import <objc/runtime.h>

// Tests use real windows. In the test process only, every window stays invisible, no window takes the keyboard or
// activates the process, and the general pasteboard is a private one.

static void replace(Class owner, SEL name, id block) {
    Method method = class_getInstanceMethod(owner, name);
    if (method) class_replaceMethod(owner, name, imp_implementationWithBlock(block), method_getTypeEncoding(method));
}

static void hideBefore(SEL name) {
    Method method = class_getInstanceMethod(NSWindow.class, name);
    void (*original)(id, SEL, id) = (void *)method_getImplementation(method);
    replace(NSWindow.class, name, ^(NSWindow *window, id sender) {
        window.alphaValue = 0;
        original(window, name, sender);
    });
}

__attribute__((constructor)) static void quietTestDesk(void) {
    SEL alpha = @selector(setAlphaValue:);
    void (*setAlpha)(id, SEL, CGFloat) = (void *)class_getMethodImplementation(NSWindow.class, alpha);
    replace(NSWindow.class, alpha, ^(NSWindow *window, CGFloat value) { setAlpha(window, alpha, 0); });

    hideBefore(@selector(orderFront:));
    hideBefore(@selector(orderBack:));
    SEL regardless = @selector(orderFrontRegardless);
    void (*orderFront)(id, SEL) = (void *)class_getMethodImplementation(NSWindow.class, regardless);
    replace(NSWindow.class, regardless, ^(NSWindow *window) {
        window.alphaValue = 0;
        orderFront(window, regardless);
    });
    replace(NSWindow.class, @selector(makeKeyAndOrderFront:), ^(NSWindow *window, id sender) { [window orderFront:sender]; });
    replace(NSWindow.class, @selector(makeKeyWindow), ^(NSWindow *window) {});

    replace(NSApplication.class, @selector(activateIgnoringOtherApps:), ^(NSApplication *app, BOOL flag) {});
    replace(NSApplication.class, @selector(activate), ^(NSApplication *app) {});
    replace(NSApplication.class, @selector(setActivationPolicy:), ^BOOL(NSApplication *app, NSApplicationActivationPolicy policy) { return YES; });

    NSString *board = [@"minibox.tests." stringByAppendingString:NSUUID.UUID.UUIDString];
    replace(object_getClass(NSPasteboard.class), @selector(generalPasteboard), ^NSPasteboard *(Class type) {
        return [NSPasteboard pasteboardWithName:board];
    });
}
