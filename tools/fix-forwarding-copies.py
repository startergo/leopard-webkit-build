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
                continue  # already a redirect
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
print("fix-forwarding-copies: %d full-copy forwarding headers turned into redirects" % fixed)
