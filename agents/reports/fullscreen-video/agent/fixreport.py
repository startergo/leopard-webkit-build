import io
p = 'agent_report.md'
s = io.open(p, encoding='utf-8').read()
old1_lines = [
    "2. Enable the default first: `",
    "WebKitDirectFullscreenVideo -bool YES` (or ask me for the\n",
    "   default-on fix, see caveats).\n",
]
# Locate step 2 by its first line, then cut to the start of step 3.
i = s.find("2. Enable the default first:")
assert i >= 0, "step2 not found"
j = s.find("3. Redraw rate", i)
assert j > i, "step3 not found"
new1 = ("2. The direct path is ON by default; no preference write is needed. Baseline runs use "
        "`LEOPARD_DIRECT_FULLSCREEN=0`.\n")
s = s[:i] + new1 + s[j:]
# Remove the stale "Default OFF" caveat bullet.
i = s.find("* **Default OFF**")
assert i >= 0, "caveat not found"
j = s.find("\n* ", i + 1)
assert j > i, "next bullet not found"
s = s[:i] + s[j+1:]
io.open(p, 'w', encoding='utf-8').write(s)
print("ok")
