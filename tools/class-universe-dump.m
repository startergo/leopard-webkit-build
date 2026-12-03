/*
 * class-universe-dump.m — dump the CLASS-AWARE ObjC universe of a 10.6 machine.
 *
 * The strings-based universe (10.6-runtime-universe.txt) is class-blind: a selector that exists on
 * one class (e.g. -[NSView setUserInterfaceLayoutDirection:]) hides a missing send to another class
 * (-[NSMenu setUserInterfaceLayoutDirection:], which aborted Safari on 10.6). This tool loads the same
 * system frameworks Safari 5.0.5 uses and prints, for every class, its superclass and the methods it
 * implements itself (class methods prefixed "+", instance methods "-"). Inherited methods are found by
 * walking the "C" superclass lines. Output (tools/10.6-class-universe.txt):
 *   C <class> <superclass|->
 *   + <class> <selector>
 *   - <class> <selector>
 *   P <class> <protocol>          (protocols the class adopts)
 * Build and run ON 10.6:  gcc -arch x86_64 -o cud class-universe-dump.m -lobjc && ./cud > out.txt
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dlfcn.h>
#include <objc/runtime.h>

static const char *kFrameworks[] = {
    "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation",
    "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit",
    "/System/Library/Frameworks/QuartzCore.framework/Versions/A/QuartzCore",
    "/System/Library/Frameworks/CoreData.framework/Versions/A/CoreData",
    "/System/Library/Frameworks/SecurityInterface.framework/Versions/A/SecurityInterface",
    "/System/Library/Frameworks/Quartz.framework/Versions/A/Frameworks/PDFKit.framework/Versions/A/PDFKit",
    "/System/Library/Frameworks/Quartz.framework/Versions/A/Quartz",
    "/System/Library/Frameworks/QTKit.framework/Versions/A/QTKit",
    "/System/Library/Frameworks/Carbon.framework/Versions/A/Carbon",
    "/System/Library/Frameworks/CoreServices.framework/Versions/A/CoreServices",
    "/System/Library/Frameworks/ApplicationServices.framework/Versions/A/ApplicationServices",
    "/System/Library/Frameworks/IOSurface.framework/Versions/A/IOSurface",
    "/System/Library/Frameworks/OpenGL.framework/Versions/A/OpenGL",
    "/System/Library/Frameworks/AudioToolbox.framework/Versions/A/AudioToolbox",
    "/System/Library/Frameworks/CoreAudio.framework/Versions/A/CoreAudio",
    "/System/Library/Frameworks/CoreVideo.framework/Versions/A/CoreVideo",
    "/System/Library/Frameworks/Security.framework/Versions/A/Security",
    "/System/Library/Frameworks/SystemConfiguration.framework/Versions/A/SystemConfiguration",
    "/System/Library/Frameworks/Accelerate.framework/Versions/A/Accelerate",
    0
};

static void dumpMethods(Class cls, const char *name, char kind)
{
    unsigned n = 0;
    Method *m = class_copyMethodList(cls, &n);
    for (unsigned i = 0; i < n; i++)
        printf("%c %s %s\n", kind, name, sel_getName(method_getName(m[i])));
    free(m);
}

int main(void)
{
    for (int i = 0; kFrameworks[i]; i++)
        if (!dlopen(kFrameworks[i], RTLD_NOW | RTLD_GLOBAL))
            fprintf(stderr, "warn: %s: %s\n", kFrameworks[i], dlerror());
    int count = objc_getClassList(NULL, 0);
    Class *classes = (Class *)malloc(sizeof(Class) * count);
    count = objc_getClassList(classes, count);
    for (int i = 0; i < count; i++) {
        Class c = classes[i];
        const char *name = class_getName(c);
        Class sup = class_getSuperclass(c);
        printf("C %s %s\n", name, sup ? class_getName(sup) : "-");
        dumpMethods(c, name, '-');
        dumpMethods(object_getClass((id)c), name, '+');
        unsigned np = 0;
        Protocol **ps = class_copyProtocolList(c, &np);
        for (unsigned j = 0; j < np; j++)
            printf("P %s %s\n", name, protocol_getName(ps[j]));
        free(ps);
    }
    free(classes);
    return 0;
}
