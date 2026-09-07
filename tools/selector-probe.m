/*
 * selector-probe.m — 10.6 runtime ground-truth probe for the selector-sweep
 * methodology (see tools/SELECTOR-SWEEP.md).
 *
 * Cross-compiled on the build host for x86_64/10.6 against the 10.6 SDK
 * (same SDK the leopard-webkit-build port uses) and run ON A 10.6 TARGET
 * (any 10.6 x86_64 machine or VM). Pure C + the Objective-C runtime — no
 * Foundation/AppKit link dependency, so the probe itself cannot hit the
 * abort class it tests for.
 *
 * Input: lines of "ClassName selector" on stdin (or argv triples).
 *   ClassName  — the ObjC class the code sends to (e.g. NSColor, PDFView).
 *   selector   — with or without trailing colon(s); single-part only
 *                (multi-part selectors: pass "part1:part2:" colons intact).
 *
 * Output per line (machine-readable):
 *   MISSING-CLASS <cls>                     class doesn't exist on 10.6
 *   MISSING-SEL   <cls> <sel>               class exists, answers neither
 *                                           class- nor instance-side
 *   OK-INSTANCE   <cls> <sel>               instance method (rarely what
 *                                           class sends want — see doc)
 *   OK-CLASS      <cls> <sel>               class method present
 *   OK-BOTH / OK-META lines are informational.
 *
 * The verdict that matches "sends to this class" is OK-CLASS for
 * +[Cls sel] and OK-INSTANCE for instance sends.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dlfcn.h>
#include <objc/objc.h>
#include <objc/runtime.h>

/* objc_getClass only sees classes whose defining framework is loaded in
   THIS process. The probe links nothing but libobjc, so force-load the
   framework set (same list as selector-sweep.sh's SYS_FRAMEWORKS). */
static const char *kFrameworks[] = {
    "/System/Library/Frameworks/AppKit.framework/AppKit",
    "/System/Library/Frameworks/Foundation.framework/Foundation",
    "/System/Library/Frameworks/QuartzCore.framework/QuartzCore",
    "/System/Library/Frameworks/CoreData.framework/CoreData",
    "/System/Library/Frameworks/ApplicationServices.framework/Frameworks/CoreText.framework/CoreText",
    "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices",
    "/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices",
    "/System/Library/Frameworks/SecurityInterface.framework/SecurityInterface",
    "/System/Library/Frameworks/Quartz.framework/Frameworks/PDFKit.framework/PDFKit",
    "/System/Library/Frameworks/Quartz.framework/Quartz",
    "/System/Library/Frameworks/ApplicationServices.framework/Frameworks/ImageIO.framework/ImageIO",
    "/System/Library/Frameworks/WebKit.framework/WebKit",
    NULL
};

static void probeLine(const char *className, const char *selName)
{
    Class cls = objc_getClass(className);
    if (!cls) {
        printf("MISSING-CLASS %s\n", className);
        return;
    }
    SEL sel = sel_getUid(selName);
    BOOL classSide = NO, instanceSide = NO;
    /* class_getClassMethod: searches the metaclass chain — what
       +[Cls respondsToSelector:] consults. */
    if (class_getClassMethod(cls, sel))
        classSide = YES;
    /* class_getInstanceMethod searches superclasses — what
       -[obj respondsToSelector:] consults. */
    if (class_getInstanceMethod(cls, sel))
        instanceSide = YES;

    if (classSide && instanceSide)
        printf("OK-BOTH %s %s\n", className, selName);
    else if (classSide)
        printf("OK-CLASS %s %s\n", className, selName);
    else if (instanceSide)
        printf("OK-INSTANCE %s %s\n", className, selName);
    else
        printf("MISSING-SEL %s %s\n", className, selName);
}

int main(int argc, char **argv)
{
    for (int i = 0; kFrameworks[i]; i++) {
        if (!dlopen(kFrameworks[i], RTLD_LAZY | RTLD_LOCAL))
            fprintf(stderr, "probe: dlopen failed: %s: %s\n", kFrameworks[i], dlerror());
    }
    char line[512];
    if (argc > 2) {
        /* argv pairs: probe NSColor labelColor [...] */
        for (int i = 1; i + 1 < argc; i += 2)
            probeLine(argv[i], argv[i + 1]);
        return 0;
    }
    while (fgets(line, sizeof(line), stdin)) {
        char cls[256], sel[256];
        if (line[0] == '#' || line[0] == '\n')
            continue;
        if (sscanf(line, "%255s %255s", cls, sel) == 2)
            probeLine(cls, sel);
        else
            printf("BAD-LINE %s", line);
    }
    return 0;
}
