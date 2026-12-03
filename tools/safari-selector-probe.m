#include <stdio.h>
#include <string.h>
#include <dlfcn.h>
#include <objc/runtime.h>
int main(void){
  dlopen("/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit",RTLD_LAZY|RTLD_GLOBAL);
  dlopen("/System/Library/Frameworks/WebKit.framework/Versions/A/WebKit",RTLD_LAZY|RTLD_GLOBAL);
  char cls[256], m[512];
  while (scanf("%255s %511s", cls, m) == 2) {
    Class c = objc_getClass(cls); if (!c) { printf("NOCLASS %s\n", cls); continue; }
    SEL s = sel_registerName(m+1);
    int ok = m[0]==0x2b ? class_respondsToSelector(object_getClass((id)c), s) : class_respondsToSelector(c, s);
    if (!ok) printf("MISSING %s %s\n", cls, m);
  }
  return 0;
}
