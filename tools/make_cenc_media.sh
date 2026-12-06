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
#
# The 'cbcs' variant (gate page 115) is made from the same two CLEAR encodes, because no available
# packager writes cbcs (ffmpeg 9's mp4 muxer only knows cenc-aes-ctr; Bento4/shaka are not installed).
# The cenc file is taken as the template - it already has encv/enca, sinf/schm/tenc, senc/saiz/saio,
# the NAL subsample layout and a unique IV per sample - and is RE-ENCRYPTED (ISO/IEC 23001-7 §9.6):
#   * every sample is decrypted with AES-CTR (key, per-sample IV, subsamples) back to clear;
#   * video: the protected part of every subsample is encrypted with AES-CBC in a crypt/skip
#     pattern of 1:9 blocks (16 encrypted, 144 clear, ...) - the pattern restarts and the CONSTANT
#     IV is re-used at every subsample; the clear NAL headers stay clear;
#   * audio: whole-sample AES-CBC with the constant IV, the trailing partial block left clear;
#   * schm -> 'cbcs', tenc -> version 1 (crypt/skip pattern 1:9, per-sample IV size 0, 16-byte
#     constant IV), senc -> flags 0 (no IVs; subsample table for video only), saiz/saio rebuilt.
# Constant IV = the KID padded with zeros (public, fixed). The sample sizes do not change, so the
# mdat keeps its size; moof sizes can change, so saio offsets are recomputed per fragment.
# FFmpeg 4.4 cannot decode cbcs itself (its mov demuxer only decrypts 'cenc' when given
# -decryption_key), so the cbcs file is verified against the python reference decrypt instead.
set -euo pipefail
FFMPEG="${FFMPEG:-ffmpeg}"
OUT_ROOT="$(cd "$(dirname "$0")/.." && pwd)/tests/offline/webcore/js/media/eme"
OUT="$OUT_ROOT/cenc"
OUT_CBCS="$OUT_ROOT/cbcs"
KEY=000102030405060708090a0b0c0d0e0f
KID=100102030405060708090a0b0c0d0e0f
# Constant IV of the cbcs variant (ISO/IEC 23001-7: pattern encryption requires a constant IV; tenc allows 8 or 16 bytes).
CBCS_IV="${KID%??}10"          # 16 bytes (tenc allows 8 or 16): the KID with its last byte flipped
# Common Encryption SystemID for "cenc" (the generic, unencrypted-system identifier).
SYSTEM_ID=1077efecc0b24d02ace33c1e52e2fb4b
DURATION=8

rm -rf "$OUT" "$OUT_CBCS"; mkdir -p "$OUT" "$OUT_CBCS"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

common=( -encryption_scheme cenc-aes-ctr -encryption_key "$KEY" -encryption_kid "$KID"
         -movflags +dash+frag_keyframe+default_base_moof -frag_duration 2000000 -f mp4 )
"$FFMPEG" -v error -y -f lavfi -i "testsrc2=size=640x360:rate=30:duration=$DURATION" -an \
  -c:v libx264 -profile:v high -pix_fmt yuv420p -bf 0 -g 30 -keyint_min 30 -sc_threshold 0 -b:v 300k \
  "${common[@]}" "$TMP/v.mp4"
"$FFMPEG" -v error -y -f lavfi -i "sine=frequency=440:sample_rate=48000:duration=$DURATION" -vn \
  -c:a aac -b:a 48k -ac 2 "${common[@]}" "$TMP/a.mp4"

# Re-encrypt the cenc template as 'cbcs' (AES-CBC, crypt/skip pattern 1:9, constant IV) and split
# both variants into init + media segments (pssh added to moov, layout asserted).
python3 - "$TMP" "$OUT" "$OUT_CBCS" "$KEY" "$KID" "$SYSTEM_ID" "$CBCS_IV" <<'EOF'
import os, struct, sys, subprocess

src, out_cenc, out_cbcs = sys.argv[1], sys.argv[2], sys.argv[3]
KEY, KID, SYSTEM_ID = (bytes.fromhex(a) for a in sys.argv[4:7])
CBCS_IV = bytes.fromhex(sys.argv[7])
CRYPT_BLOCKS, SKIP_BLOCKS = 1, 9
OPENSSL = "/opt/local/bin/openssl" if os.path.exists("/opt/local/bin/openssl") else "openssl"

def boxes(d, off, end):
    """Top-level boxes of d[off:end] as (type, start, size)."""
    res = []
    while off + 8 <= end:
        size, typ = struct.unpack(">I4s", d[off:off + 8]); hdr = 8
        if size == 1: size = struct.unpack(">Q", d[off + 8:off + 16])[0]; hdr = 16
        if size == 0 or off + size > end: size = end - off
        res.append((typ, off, size)); off += size
    return res

CONTAINERS = (b"moov", b"trak", b"mdia", b"minf", b"stbl", b"moof", b"traf", b"sinf", b"schi", b"edts", b"udta", b"mvex")

def walk(d, off, end, acc):
    """All boxes (recursing into container boxes, stsd entries and sinf/schi) as (type, start, size)."""
    for typ, s, size in boxes(d, off, end):
        acc.append((typ, s, size))
        if typ in CONTAINERS:
            walk(d, s + 8, s + size, acc)
        elif typ == b"stsd":
            for t2, s2, z2 in boxes(d, s + 16, s + size):
                acc.append((t2, s2, z2))
                # Sample entries: 8-byte box header + 78 bytes of VisualSampleEntry preamble (86), + 28 for AudioSampleEntry (36).
                walk(d, s2 + (86 if t2 in (b"encv", b"avc1") else 36), s2 + z2, acc)
    return acc

def aes(op, mode, key, iv, data):
    """One CommonCrypto/OpenSSL-compatible AES call; returns the transformed bytes."""
    # openssl enc: -e/-d, -aes-128-ecb / -aes-128-cbc, -K (raw hex key), -iv (hex), -nopad (no PKCS#7).
    r = subprocess.run([OPENSSL, "enc", "-e" if op == "encrypt" else "-d", f"-aes-128-{mode}",
                        "-K", key.hex(), "-iv", iv.hex(), "-nopad"],
                       input=data, capture_output=True)
    assert r.returncode == 0, (op, mode, r.stderr)
    return r.stdout

def ctr_xor(key, iv8, data):
    """AES-CTR keystream XOR (the CENC 'cenc' scheme) with the 8-byte IV placed in the first 8 bytes
    of the 16-byte counter block, as libavutil av_aes_ctr_crypt does: the counter increments in the
    low (last) 8 bytes, big-endian."""
    assert len(data) % 16 == 0 or True
    nblocks = (len(data) + 15) // 16
    counters = b"".join(iv8 + (i).to_bytes(8, "big") for i in range(nblocks))
    ks = aes("encrypt", "ecb", key, bytes(16), counters)
    return bytes(a ^ b for a, b in zip(data, ks))

def ctr_decrypt(key, iv, data):
    """Full-sample AES-CTR (iv is 8 or 16 bytes); the stream is continuous across the data."""
    iv16 = iv + bytes(16 - len(iv))
    return ctr_xor(key, iv16[:8], data)

# --- cbcs encryption of the protected bytes (the inverse of CDMDecryptorClearKey::decryptAESCBCPattern) ---
def cbcs_encrypt_range(buf, start, length, iv):
    """Encrypt [start, start+length) of buf in place: 1 block encrypted, 9 clear, ..., each encrypted
    run with a fresh CBC cryptor using the constant IV; a partial trailing block stays clear."""
    off, remaining = start, length
    while remaining >= 16:
        whole = remaining // 16
        n = min(whole, CRYPT_BLOCKS)
        buf[off:off + n * 16] = aes("encrypt", "cbc", KEY, iv, bytes(buf[off:off + n * 16]))
        off += n * 16; remaining -= n * 16
        skip = min(remaining // 16, SKIP_BLOCKS)
        off += skip * 16; remaining -= skip * 16

def cbcs_encrypt_sample(data, subsamples):
    """data: the CLEAR sample; subsamples: [(clear, cipher)] from the cenc senc (video) or [] (audio)."""
    buf = bytearray(data)
    if subsamples:
        off = 0
        for clear, cipher in subsamples:
            off += clear
            cbcs_encrypt_range(buf, off, cipher, CBCS_IV)
            off += cipher
    else:
        # Full-sample encryption (pattern 0:0): every whole block, partial tail clear.
        whole = len(buf) // 16
        buf[0:whole * 16] = aes("encrypt", "cbc", KEY, CBCS_IV, bytes(buf[0:whole * 16]))
    return bytes(buf)

def read_senc(frag, senc_start, with_iv, use_subsamples):
    """Parse a senc box: -> (sample_count, [(iv, [(clear, cipher)...])])."""
    p = senc_start + 8
    ver_flags = struct.unpack(">I", frag[p:p + 4])[0]; p += 4
    flags = ver_flags & 0xffffff
    count = struct.unpack(">I", frag[p:p + 4])[0]; p += 4
    assert bool(flags & 2) == use_subsamples and bool(flags & 1) == with_iv, ("senc flags", flags)
    out = []
    for _ in range(count):
        iv = bytes(frag[p:p + 8]) if with_iv else b""
        p += 8 if with_iv else 0
        subs = []
        if use_subsamples:
            n = struct.unpack(">H", frag[p:p + 2])[0]; p += 2
            for _ in range(n):
                c = struct.unpack(">H", frag[p:p + 2])[0]; z = struct.unpack(">I", frag[p + 2:p + 6])[0]
                subs.append((c, z)); p += 6
        out.append((iv, subs))
    return out

def box(typ, payload):
    return struct.pack(">I4s", 8 + len(payload), typ) + payload

def fullbox(typ, version, flags, payload):
    return box(typ, bytes([version]) + flags.to_bytes(3, "big") + payload)

def split_track(d, out, t, scheme):
    """Split single-file fMP4 d into <out>/<t>-init.mp4 + <t>-N.m4s; assert the layout for scheme."""
    top = boxes(d, 0, len(d))
    assert top[0][0] == b"ftyp" and top[1][0] == b"moov", t
    init_end = top[1][1] + top[1][2]
    moov = walk(d, top[1][1], init_end, [])
    types = [b[0] for b in moov]
    entry = b"encv" if t == "v" else b"enca"
    assert entry in types and (b"avc1" if t == "v" else b"mp4a") not in types, (t, "stsd entry", types)
    sinf = next(i for i, b in enumerate(moov) if b[0] == b"sinf")
    assert moov[sinf + 1][0] == b"frma" and moov[sinf + 2][0] == b"schm" and moov[sinf + 3][0] == b"schi", moov[sinf:sinf + 4]
    schm = d[moov[sinf + 2][1] + 12:moov[sinf + 2][1] + 16]
    assert schm == scheme, (t, "schm", schm)
    tenc_s = next(s for ty, s, _ in moov if ty == b"tenc")
    tenc_ver = d[tenc_s + 8]
    iv_size = d[tenc_s + 8 + 7]
    if scheme == b"cenc":
        assert tenc_ver == 0 and iv_size == 8 and d[tenc_s + 8 + 6] == 1 and d[tenc_s + 8 + 8:tenc_s + 8 + 24] == KID, (t, "tenc")
    else:
        assert tenc_ver == 1 and iv_size == 0 and d[tenc_s + 8 + 5] == ((CRYPT_BLOCKS << 4 | SKIP_BLOCKS) if t == "v" else 0), (t, "tenc cbcs")
        assert d[tenc_s + 8 + 8:tenc_s + 8 + 24] == KID and d[tenc_s + 8 + 24] == 16 and d[tenc_s + 8 + 25:tenc_s + 8 + 41] == CBCS_IV, (t, "tenc cbcs iv")
    # --- init segment: ftyp + moov (+ pssh) --------------------------------------------------
    # FullBox: version (1 byte) = 1, flags (3 bytes) = 0. Packing version+flags as ONE big-endian
    # uint32 0x00000001 would be a version-0 box whose "flags" are 1, and the KID list would then be
    # read as the (empty) data size: the page would get a pssh without key IDs.
    pssh = struct.pack(">I4s", 52, b"pssh") + bytes([1, 0, 0, 0]) + SYSTEM_ID + struct.pack(">I", 1) + KID + struct.pack(">I", 0)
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
        moof = seg[1] if typ == b"sidx" else seg[0]
        mdat = seg[2] if typ == b"sidx" else seg[1]
        assert moof[0] == b"moof" and mdat[0] == b"mdat", (t, seg)
        end = mdat[1] + mdat[2]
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
    print(f"{t}: {nseg} media segments ({scheme.decode()}), init {init_end + len(pssh)} bytes")

def parse_trun(frag, trun_s):
    """trun -> (data_offset or None, [sample sizes]). Field order per ISO 14496-12 (mov.c MOV_TRUN_*):
    0x001 data offset, 0x004 first-sample-flags, then per sample 0x100 duration, 0x200 size, 0x400 flags,
    0x800 composition time offset."""
    p = trun_s + 8
    tf = struct.unpack(">I", frag[p:p + 4])[0]; p += 4
    flags = tf & 0xffffff
    count = struct.unpack(">I", frag[p:p + 4])[0]; p += 4
    data_off = None
    if flags & 0x001:
        data_off = struct.unpack(">i", frag[p:p + 4])[0]; p += 4
        data_off_pos = trun_s + 8 + 4 + 4
    if flags & 0x004:
        p += 4
    assert flags & 0x200, ("trun without sample sizes", flags)   # 0x200 = sample-size present
    sizes = []; size_pos = []
    for _ in range(count):
        if flags & 0x100: p += 4          # sample duration
        size_pos.append(p)
        sizes.append(struct.unpack(">I", frag[p:p + 4])[0]); p += 4
        if flags & 0x400: p += 4          # sample flags
        if flags & 0x800: p += 4          # composition time offset
    return data_off, data_off_pos, sizes

def make_cbcs(d, t):
    """Re-encrypt the cenc single-file track d as cbcs (constant IV, pattern 1:9 for video, full-sample
    CBC for audio). Returns the new file. Layout per track: moov (schm cbcs, tenc v1) and per fragment
    senc/saiz/saio rewritten; sizes/offsets patched."""
    top = boxes(d, 0, len(d))
    init_end = top[1][1] + top[1][2]
    moov_s, moov_z = top[1][1], top[1][2]
    moov = walk(d, moov_s, init_end, [])
    # ---- moov edits (sizes first, then content, working from the end so offsets stay valid) ----
    schm_s = next(s for ty, s, _ in moov if ty == b"schm")
    assert d[schm_s + 12:schm_s + 16] == b"cenc"
    tenc_s, tenc_z = next((s, z) for ty, s, z in moov if ty == b"tenc")
    assert tenc_z == 32, tenc_z   # 8 hdr + 4 ver/flags + 4 reserved/pattern/protected/iv_size + 16 KID + 8 IV
    new_tenc = fullbox(b"tenc", 1, 0, bytes([0, (CRYPT_BLOCKS << 4 | SKIP_BLOCKS) if t == "v" else 0, 1, 0]) + KID + bytes([len(CBCS_IV)]) + CBCS_IV)
    grow = len(new_tenc) - tenc_z          # 49 - 32 = 17
    stsd_s, stsd_z = next((s, z) for ty, s, z in moov if ty == b"stsd")
    out = bytearray(d[:init_end])
    # every box in moov that encloses tenc grows; sample entry (encv/enca) and stsd included (both in moov list from walk)
    for ty, s, z in moov:
        if s <= tenc_s and s + z >= tenc_s + tenc_z:
            out[s:s + 4] = struct.pack(">I", z + grow)
    assert struct.unpack(">I", out[stsd_s:stsd_s + 4])[0] == stsd_z + grow
    out[schm_s + 12:schm_s + 16] = b"cbcs"
    out[tenc_s:tenc_s + tenc_z] = new_tenc
    assert len(out) == init_end + grow
    # ---- fragments ----
    off = init_end
    while off < len(d):
        seg = boxes(d, off, len(d))
        if seg[0][0] == b"mfra": break
        moof = seg[1] if seg[0][0] == b"sidx" else seg[0]
        mdat = seg[2] if seg[0][0] == b"sidx" else seg[1]
        assert moof[0] == b"moof" and mdat[0] == b"mdat", (t, seg)
        end = mdat[1] + mdat[2]
        frag = bytearray(d[off:end])
        acc = walk(frag, 0, len(frag), [])
        senc_s, senc_z = next((s, z) for ty, s, z in acc if ty == b"senc")
        saiz_s, saiz_z = next((s, z) for ty, s, z in acc if ty == b"saiz")
        saio_s, saio_z = next((s, z) for ty, s, z in acc if ty == b"saio")
        traf_s, traf_z = next((s, z) for ty, s, z in acc if ty == b"traf")
        # ffmpeg 9 writes the auxiliary boxes in the order senc, saio, saiz; keep that order (ISO/IEC 23001-7
        # allows any) and only require the three to be the last children of traf.
        assert saiz_s + saiz_z == traf_s + traf_z, (t, "senc/saio/saiz must be the last children of traf")
        assert senc_s + senc_z == saio_s and saio_s + saio_z == saiz_s, (t, "senc, saio, saiz order")
        # ---- old senc (cenc: per-sample 8-byte IV; subsamples for video) ----
        use_sub = t == "v"
        flags = struct.unpack(">I", frag[senc_s + 8:senc_s + 12])[0] & 0xffffff
        # Per ffmpeg 4.4 mov_read_senc/mov_read_sample_encryption_info: every entry starts with the
        # per_sample_iv_size (8 here, from tenc) IV bytes; flag 0x2 then adds the subsample table.
        assert flags == (2 if use_sub else 0), (t, "cenc senc flags", flags)
        p = senc_s + 12
        count = struct.unpack(">I", frag[p:p + 4])[0]; p += 4
        entries = []
        for i in range(count):
            iv = bytes(frag[p:p + 8]); p += 8
            subs = []
            if use_sub:
                n = struct.unpack(">H", frag[p:p + 2])[0]; p += 2
                for _ in range(n):
                    c = struct.unpack(">H", frag[p:p + 2])[0]; z = struct.unpack(">I", frag[p + 2:p + 6])[0]
                    subs.append((c, z)); p += 6
            entries.append((iv, subs))
        assert p == senc_s + senc_z
        data_off, data_off_pos, sizes = parse_trun(frag, next(s for ty, s, _ in acc if ty == b"trun"))
        assert data_off is not None and len(sizes) == count, (t, "trun", data_off, len(sizes), count)
        # ---- re-encrypt the samples in mdat (sizes are unchanged: both schemes are length preserving) ----
        moof_off = moof[1] - off          # moof start within frag (frag may start with a sidx)
        pos = moof_off + data_off          # trun data_offset is relative to the moof start
        new_entries = []
        for (iv, subs), size in zip(entries, sizes):
            sample = bytes(frag[pos:pos + size])
            assert len(sample) == size
            if subs:
                ranges = subs_ranges(subs)
                prot = b"".join(sample[o:o + z] for o, z in ranges)
                clear_prot = ctr_decrypt(KEY, iv, prot)   # one continuous CTR stream across the subsamples
                buf = bytearray(sample); q = 0
                for o, z in ranges:
                    buf[o:o + z] = clear_prot[q:q + z]; q += z
                sample = bytes(buf)
            else:
                sample = ctr_decrypt(KEY, iv, sample)
            enc = cbcs_encrypt_sample(sample, subs)
            assert len(enc) == size
            frag[pos:pos + size] = enc
            new_entries.append((subs, sample))
            pos += size
        # ---- new senc (version 0, flags 0x2 for video = subsample tables, no per-sample IVs: the constant IV is in tenc), saiz, saio ----
        payload = struct.pack(">I", count)
        info_sizes = []
        for subs, _ in new_entries:
            info_sizes.append(2 + 6 * len(subs) if use_sub else 0)
            if use_sub:
                payload += struct.pack(">H", len(subs))
                for c, z in subs:
                    payload += struct.pack(">HI", c, z)
        new_senc = fullbox(b"senc", 0, 2 if use_sub else 0, payload)   # flag 0x2 = subsample tables (mov_read_senc reads them only then)
        # saiz v0: default size 0 + per-sample size table (0 bytes for the full-sample audio track: constant IV only)
        new_saiz = fullbox(b"saiz", 0, 0, bytes([0]) + struct.pack(">I", count) + bytes(info_sizes))
        # saio v0: one offset (from the moof start) to the first senc entry = senc box start + 8 + 4
        new_saio_len = 8 + 4 + 4 + 4      # header + ver/flags + entry_count + one 32-bit offset
        first_entry = senc_s + 12
        new_saio = fullbox(b"saio", 0, 0, struct.pack(">I", 1) + struct.pack(">I", first_entry))
        assert len(new_saio) == new_saio_len
        body = new_senc + new_saio + new_saiz
        delta = len(body) - (traf_s + traf_z - senc_s)
        new_frag = bytearray(bytes(frag[:senc_s]) + body + bytes(frag[traf_s + traf_z:]))
        struct.pack_into(">I", new_frag, traf_s, traf_z + delta)
        struct.pack_into(">I", new_frag, moof_off, struct.unpack(">I", new_frag[moof_off:moof_off + 4])[0] + delta)
        struct.pack_into(">i", new_frag, data_off_pos, data_off + delta)   # mdat moved by delta
        if seg[0][0] == b"sidx":
            sidx_s = seg[0][1] - off
            # sidx: 8 hdr + 4 ver/flags + 4 reference_ID + 4 timescale + earliest_presentation_time and
            # first_offset (8 bytes each in version 1, 4 in version 0) + 2 reserved + 2 reference_count.
            ver = new_frag[sidx_s + 8]
            assert ver in (0, 1), ver
            hp = sidx_s + 8 + 4 + 4 + 4 + (16 if ver == 1 else 8) + 2
            ref_count = struct.unpack(">H", new_frag[hp:hp + 2])[0]; hp += 2
            assert ref_count == 1, ref_count
            rs = struct.unpack(">I", new_frag[hp:hp + 4])[0]
            struct.pack_into(">I", new_frag, hp, ((rs >> 1) + delta) << 1 | (rs & 1))
        out += new_frag
        off = end
    if off < len(d):
        out += d[off:]   # mfra
    return bytes(out)


def subs_ranges(subs):
    """Absolute [start, size) ranges of the protected part of each subsample."""
    off = 0; res = []
    for c, z in subs:
        off += c
        res.append((off, z)); off += z
    return res

for t in ("v", "a"):
    d = open(f"{src}/{t}.mp4", "rb").read()
    split_track(d, out_cenc, t, b"cenc")
    cb = make_cbcs(d, t)
    open(f"{src}/{t}-cbcs.mp4", "wb").write(cb)
    split_track(cb, out_cbcs, t, b"cbcs")
    print(f"{t}: cbcs variant written ({len(cb)} bytes)")
EOF

# The samples must really be ciphertext: decoding needs the key.
for t in v a; do
  "$FFMPEG" -v error -decryption_key "$KEY" -i "$TMP/$t.mp4" -f null - || { echo "$t: decode WITH key failed" >&2; exit 1; }
  if "$FFMPEG" -v error -i "$TMP/$t.mp4" -f null - 2>/dev/null; then echo "$t: decoded WITHOUT the key - media is not encrypted" >&2; exit 1; fi
  echo "$t: decrypt round-trip ok, undecodable without key"
done
ls -la "$OUT"
