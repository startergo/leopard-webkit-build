// [leopard] ObjC class stubs for 10.7+/10.9+ classes absent on 10.6 that WebCore references.
// Soft-referenced behind OS-version guards; empty stubs satisfy the _OBJC_CLASS_ link refs.
// Compiled with -fno-objc-arc; no heavy headers (avoids Foundation->Security SecKeychain issue).
#include <objc/runtime.h>
@protocol NSObject
@end
__attribute__((objc_root_class))
@interface _LeopardStubBase { Class isa; }
@end
// Any message to a stub class (e.g. +[NSAppearance currentAppearance] from a path that was not
// guarded) answers nil instead of aborting with "unrecognized selector": the stub has no real
// behaviour to offer, and nil is what every caller already handles on 10.6.
static id _leopardStubNil(id self, SEL _cmd, ...) { (void)self; (void)_cmd; return (id)0; }
@implementation _LeopardStubBase
+ (void)initialize { }
+ (BOOL)resolveClassMethod:(SEL)sel { return class_addMethod(object_getClass((id)self), sel, (IMP)_leopardStubNil, "@@:"); }
+ (BOOL)resolveInstanceMethod:(SEL)sel { return class_addMethod((Class)self, sel, (IMP)_leopardStubNil, "@@:"); }
@end

@interface NSAppearance : _LeopardStubBase
@end
@implementation NSAppearance
@end

