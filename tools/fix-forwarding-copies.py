#!/usr/bin/env python3
"""Turn full-copy forwarding headers back into one-line absolute redirects.

build_610.sh normalizes DerivedSources/ForwardingHeaders/<Fw>/*.h into `#include "<abs source path>"`, but when a
source header changes later, ninja's copy rule re-copies it as a FULL copy. A full copy and the real header are two
different files, so `#pragma once` no longer dedups them -> "redefinition of 'X'" in WebKitLegacy.
Usage: fix-forwarding-copies.py <build-dir> <source-dir>
"""
import os, sys
build, src = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
fixed = 0
touched = 0
for fw in ("WebCore", "JavaScriptCore", "WTF", "PAL"):
    d = os.path.join(build, "DerivedSources", "ForwardingHeaders", fw)
    if not os.path.isdir(d):
        continue
    index = None
    for root, _, files in os.walk(d):
        for name in files:
            p = os.path.join(root, name)
            try:
                data = open(p, "rb").read()
            except OSError:
                continue
            if data.lstrip().startswith(b"#include \"/") and data.count(b"\n") <= 2:
                # Already a redirect. If its target changed since, ninja's copy rule would re-copy it as a full
                # copy on the next build -> keep the redirect newer than its target so ninja treats it as clean.
                target = data.strip()[len(b'#include "'):-1].decode()
                try:
                    if os.path.getmtime(target) >= os.path.getmtime(p):
                        os.utime(p, None); touched += 1
                except OSError:
                    pass
                continue
            if index is None:  # lazily index source headers of this framework by name
                index = {}
                for sroot, _, sfiles in os.walk(os.path.join(src, "Source", fw)):
                    for sn in sfiles:
                        if sn.endswith(".h"):
                            index.setdefault(sn, []).append(os.path.join(sroot, sn))
            cands = [c for c in index.get(name, []) if open(c, "rb").read() == data]
            if len(cands) == 1:
                open(p, "w").write('#include "%s"\n' % cands[0])
                fixed += 1
# Make ninja itself produce redirects: rewrite the CMake "copy <src> <ForwardingHeaders/...h>" custom commands in
# build.ninja into a one-line `#include "<src>"` writer, so a changed source header can never come back as a full copy.
import re
ninja = os.path.join(build, "build.ninja")
rewritten = 0
if os.path.isfile(ninja):
    text = open(ninja).read()
    helper = os.path.join(os.path.dirname(os.path.abspath(__file__)), "write-redirect.sh")
    pat = re.compile(r'^(  COMMAND = )(?:cd \S+ && \S*cmake -E copy|printf \'#include "%s"\\n\') (\S+\.h) (?:> )?(\S+/DerivedSources/ForwardingHeaders/\S+\.h)$', re.M)
    def sub(m):
        global rewritten
        rewritten += 1
        return '%s/bin/sh %s %s %s' % (m.group(1), helper, m.group(2), m.group(3))
    new_text = pat.sub(sub, text)
    if rewritten:
        open(ninja, "w").write(new_text)
print("fix-forwarding-copies: %d full copies -> redirects, %d redirects refreshed, %d ninja copy rules -> redirect writers" % (fixed, touched, rewritten))
