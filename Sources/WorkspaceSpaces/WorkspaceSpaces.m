#import "WorkspaceSpaces.h"
#import <Foundation/Foundation.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <dispatch/dispatch.h>

// No Dock injection, synthetic input, SIP changes, or hard links to SkyLight.
static void *sky(void) {
    static void *handle;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY | RTLD_LOCAL);
    });
    return handle;
}

static void *symbol(const char *name) {
    void *handle = sky();
    return handle ? dlsym(handle, name) : NULL;
}

static int connection(void) {
    int (*get)(void) = symbol("SLSMainConnectionID");
    return get ? get() : 0;
}

CFArrayRef RFWorkspaceCopyDisplays(void) {
    CFArrayRef (*copy)(int) = symbol("SLSCopyManagedDisplaySpaces");
    int cid = connection();
    return cid && copy ? copy(cid) : NULL;
}

CFArrayRef RFWorkspaceCopyWindowSpaces(uint32_t window) {
    CFArrayRef (*copy)(int, int, CFArrayRef) = symbol("SLSCopySpacesForWindows");
    int cid = connection();
    return cid && copy && window ? copy(cid, 7, (__bridge CFArrayRef)@[@(window)]) : NULL;
}

uint32_t RFWorkspaceWindowID(CFTypeRef accessibilityWindow) {
    int (*get)(CFTypeRef, uint32_t *) = dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow");
    uint32_t result = 0;
    return get && get(accessibilityWindow, &result) == 0 ? result : 0;
}

static Class moveClass(void) {
    if (!sky()) return Nil;
    Class cls = NSClassFromString(@"SLSBridgedMoveWindowsToManagedSpaceOperation");
    return [cls instancesRespondToSelector:sel_registerName("initWithWindows:spaceID:")]
        && [cls instancesRespondToSelector:sel_registerName("performWithWMBridgeDelegate")] ? cls : Nil;
}

bool RFWorkspaceCanMove(void) { return moveClass() != Nil; }

bool RFWorkspaceRequestMove(uint32_t window, uint64_t space) {
    if (!window || !space) return false;
    Class cls = moveClass();
    if (!cls) return false;
    typedef id (*Initializer)(id __attribute__((ns_consumed)), SEL, NSArray *, uint64_t) __attribute__((ns_returns_retained));
    id operation = ((Initializer)objc_msgSend)(
        [cls alloc], sel_registerName("initWithWindows:spaceID:"), @[@(window)], space
    );
    if (!operation) return false;
    ((void (*)(id, SEL))objc_msgSend)(operation, sel_registerName("performWithWMBridgeDelegate"));
    return true; // Caller verifies membership after WindowServer settles.
}
