#!/bin/bash
# CENC ('cenc', AES-CTR) encrypted fMP4 for the EME gate page 114 (ClearKey, offline).
# Video: libx264 High 640x360 30 fps testsrc2; audio: AAC-LC 48 kHz stereo sine; 8 s each, 2 s fragments.
# Key material is fixed and public (the page answers the license request from a JWK built from it):
#   key = 000102030405060708090a0b0c0d0e0f   KID = 100102030405060708090a0b0c0d0e0f
#
# How the media is made (ffmpeg >= 5 with libx264 + aac, python3 stdlib only):
#  1. Each track is muxed ONCE as a single-file fragmented MP4 with ffmpeg's native CENC muxing
#     (-encryption_scheme cenc-aes-ctr -encryption_key -encryption_kid). NOTE: `-f dash` silently
#     IGNORES the -encryption_* options (ffmpeg 9 writes clear samples with no encv/sinf/senc), so the
#     plain mp4 muxer with +dash+frag_keyframe+default_base_moof is used instead; it writes
#     encv/enca (sinf: frma, schm 'cenc', schi/tenc) in the moov and senc+saiz+saio per fragment.
#     Video is encrypted with subsamples (clear = 4-byte NAL length + 1 NAL header byte per NAL,
#     the rest AES-CTR), audio full-sample; the IV is 8 bytes, unique per sample.
#     Video uses NO B-frames (-bf 0) so dts == pts and the first video sample sits at pts 0:
#     with B-frames the video track starts at ~0.13 s, the DOM-level buffered intersection
#     (MediaSource::monitorSourceBuffers hasCurrentTime, fudge 2002/24000 s) then does not
#     contain currentTime 0 and the element never leaves HAVE_METADATA.
#  2. python3 splits the file: ftyp+moov -> <t>-init.mp4 (a version-1 'pssh' box with the ClearKey
#     system ID and the KID is appended to moov - ffmpeg writes none - and the moov size is fixed);
#     each sidx+moof+mdat -> <t>-N.m4s (the trailing mfra is dropped). saio offsets are relative
#     to the moof start (tfhd has neither base-data-offset nor default-base-is-moof), so they stay
#     valid in the segment files untouched.
#  3. Verification: the box layout is asserted and ffmpeg must decode the single-file source cleanly
#     with -decryption_key and FAIL without it (so the samples really are ciphertext).
set -euo pipefail
FFMPEG="${FFMPEG:-ffmpeg}"
OUT="$(cd "$(dirname "$0")/.." && pwd)/tests/offline/webcore/js/media/eme/cenc"
KEY=000102030405060708090a0b0c0d0e0f
KID=100102030405060708090a0b0c0d0e0f
# Common Encryption SystemID for "cenc" (the generic, unencrypted-system identifier).
SYSTEM_ID=1077efecc0b24d02ace33c1e52e2fb4b
DURATION=8

rm -rf "$OUT"; mkdir -p "$OUT"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

common=( -encryption_scheme cenc-aes-ctr -encryption_key "$KEY" -encryption_kid "$KID"
         -movflags +dash+frag_keyframe+default_base_moof -frag_duration 2000000 -f mp4 )
"$FFMPEG" -v error -y -f lavfi -i "testsrc2=size=640x360:rate=30:duration=$DURATION" -an \
  -c:v libx264 -profile:v high -pix_fmt yuv420p -bf 0 -g 30 -keyint_min 30 -sc_threshold 0 -b:v 300k \
  "${common[@]}" "$TMP/v.mp4"
"$FFMPEG" -v error -y -f lavfi -i "sine=frequency=440:sample_rate=48000:duration=$DURATION" -vn \
  -c:a aac -b:a 48k -ac 2 "${common[@]}" "$TMP/a.mp4"

# Split + pssh + layout assertions.
python3 - "$TMP" "$OUT" "$KID" "$SYSTEM_ID" <<'EOF'
import struct, sys, re
src, out, kid, system_id = sys.argv[1], sys.argv[2], bytes.fromhex(sys.argv[3]), bytes.fromhex(sys.argv[4])

def boxes(d, off, end):
    """Top-level boxes of d[off:end] as (type, start, size)."""
    res = []
    while off + 8 <= end:
        size, typ = struct.unpack(">I4s", d[off:off + 8]); hdr = 8
        if size == 1: size = struct.unpack(">Q", d[off + 8:off + 16])[0]; hdr = 16
        if size == 0 or off + size > end: size = end - off
        res.append((typ, off, size)); off += size
    return res

def walk(d, off, end, acc):
    """All boxes (recursing into container boxes, stsd entries and sinf/schi) as (type, start, size)."""
    for typ, s, size in boxes(d, off, end):
        acc.append((typ, s, size))
        if typ in (b"moov", b"trak", b"mdia", b"minf", b"stbl", b"moof", b"traf", b"sinf", b"schi", b"edts", b"udta", b"mvex"):
            walk(d, s + 8, s + size, acc)
        elif typ == b"stsd":
            for t2, s2, z2 in boxes(d, s + 16, s + size):
                acc.append((t2, s2, z2))
                # Sample entries: 8-byte box header + 78 bytes of VisualSampleEntry preamble (86), + 28 for AudioSampleEntry (36).
                walk(d, s2 + (86 if t2 in (b"encv", b"avc1") else 36), s2 + z2, acc)
    return acc

for t in ("v", "a"):
    d = open(f"{src}/{t}.mp4", "rb").read()
    top = boxes(d, 0, len(d))
    assert top[0][0] == b"ftyp" and top[1][0] == b"moov", t
    init_end = top[1][1] + top[1][2]
    # --- verification of the clear structure -----------------------------------------------
    moov = walk(d, top[1][1], init_end, [])
    types = [b[0] for b in moov]
    entry = b"encv" if t == "v" else b"enca"
    assert entry in types and (b"avc1" if t == "v" else b"mp4a") not in types, (t, "stsd entry", types)
    sinf = next(i for i, b in enumerate(moov) if b[0] == b"sinf")
    assert moov[sinf + 1][0] == b"frma" and moov[sinf + 2][0] == b"schm" and moov[sinf + 3][0] == b"schi", moov[sinf:sinf + 4]
    schm = d[moov[sinf + 2][1] + 12:moov[sinf + 2][1] + 16]
    assert schm == b"cenc", (t, "schm", schm)
    assert b"tenc" in types and d[next(s for ty, s, _ in moov if ty == b"tenc") + 15] == 8 and d[next(s for ty, s, _ in moov if ty == b"tenc") + 14] == 1, (t, "tenc protected/iv size")
    # --- init segment: ftyp + moov (+ pssh) --------------------------------------------------
    # FullBox: version (1 byte) = 1, flags (3 bytes) = 0. Packing version+flags as ONE big-endian
    # uint32 0x00000001 would be a version-0 box whose "flags" are 1, and the KID list would then be
    # read as the (empty) data size: the page would get a pssh without key IDs.
    pssh = struct.pack(">I4s", 52, b"pssh") + bytes([1, 0, 0, 0]) + system_id + struct.pack(">I", 1) + kid + struct.pack(">I", 0)
    assert len(pssh) == 52
    moov_start, moov_size = top[1][1], top[1][2]
    init = bytearray(d[:init_end])
    init[moov_start:moov_start + 4] = struct.pack(">I", moov_size + len(pssh))
    init[init_end:init_end] = pssh
    open(f"{out}/{t}-init.mp4", "wb").write(init)
    # --- media segments: each (sidx) + moof + mdat -----------------------------------------
    i = 0; off = init_end; nseg = 0
    while off < len(d):
        seg = boxes(d, off, len(d))
        typ = seg[0][0]
        if typ == b"mfra": break
        assert typ in (b"sidx", b"moof"), (t, "unexpected top-level box", typ)
        end = off + seg[0][2]
        if typ == b"sidx":
            assert seg[1][0] == b"moof", (t, "sidx not followed by moof"); end = off + seg[1][1] + seg[1][2] - off
            end = seg[1][1] + seg[1][2]
        moof = seg[1] if typ == b"sidx" else seg[0]
        assert seg[-1][0] == b"mdat" or (len(seg) > 2 and seg[2][0] == b"mdat"), (t, seg)
        end = (seg[2] if typ == b"sidx" else seg[1])[1] + (seg[2] if typ == b"sidx" else seg[1])[2]
        frag = d[off:end]
        acc = walk(frag, 0, len(frag), [])
        ft = [b[0] for b in acc]
        assert ft.count(b"senc") == 1 and ft.count(b"saiz") == 1 and ft.count(b"saio") == 1, (t, nseg + 1, ft)
        senc = next(s for ty, s, _ in acc if ty == b"senc")
        flags = struct.unpack(">I", frag[senc + 8:senc + 12])[0] & 0xffffff
        assert (flags & 2) == (2 if t == "v" else 0), (t, "senc flags", flags)
        i += 1
        open(f"{out}/{t}-{i}.m4s", "wb").write(frag)
        nseg += 1; off = end
    print(f"{t}: {nseg} media segments, init {init_end + len(pssh)} bytes")
EOF

# The samples must really be ciphertext: decoding needs the key.
for t in v a; do
  "$FFMPEG" -v error -decryption_key "$KEY" -i "$TMP/$t.mp4" -f null - || { echo "$t: decode WITH key failed" >&2; exit 1; }
  if "$FFMPEG" -v error -i "$TMP/$t.mp4" -f null - 2>/dev/null; then echo "$t: decoded WITHOUT the key - media is not encrypted" >&2; exit 1; fi
  echo "$t: decrypt round-trip ok, undecodable without key"
done
ls -la "$OUT"
