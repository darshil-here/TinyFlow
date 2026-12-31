#!/usr/bin/env python3
"""Losslessly recompress the PNG representations inside a macOS .icns file.

Usage:
    optimize-icns.py <input.icns|input.iconset> <output.icns>

The script uses only the Python 3 standard library (struct, zlib, subprocess)
so it works on a clean macOS install with Xcode Command Line Tools. Every PNG
chunk in the icon is decoded, re-filtered with a deterministic adaptive
strategy, and re-encoded with zlib level 9. Unnecessary metadata (eXIf, pHYs,
etc.) is stripped while the sRGB chunk and IHDR are preserved. Raw ARGB chunks
(ic04/ic05) and the info plist chunk are copied unchanged.

Before writing the output, every PNG representation is decoded again and
compared pixel-for-pixel against the original. Any mismatch, dimension change,
or missing representation fails the script with a non-zero exit status.
"""

import os
import struct
import subprocess
import sys
import tempfile
import zlib

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
ICNS_MAGIC = b"icns"
PNG_CHUNK_TYPES = {b"ic07", b"ic08", b"ic09", b"ic10", b"ic11", b"ic12", b"ic13", b"ic14"}
RAW_CHUNK_TYPES = {b"ic04", b"ic05"}
EXPECTED_REPS = PNG_CHUNK_TYPES | RAW_CHUNK_TYPES


def fail(message):
    sys.stderr.write("optimize-icns: error: %s\n" % message)
    sys.exit(1)


def png_chunks(data):
    if data[:8] != PNG_SIGNATURE:
        raise ValueError("not a PNG file")
    offset = 8
    chunks = []
    while offset < len(data):
        if offset + 12 > len(data):
            raise ValueError("truncated PNG chunk")
        length = struct.unpack(">I", data[offset:offset + 4])[0]
        ctype = data[offset + 4:offset + 8]
        body = data[offset + 8:offset + 8 + length]
        if len(body) != length or offset + 12 + length > len(data):
            raise ValueError("truncated PNG chunk body")
        crc = struct.unpack(">I", data[offset + 8 + length:offset + 12 + length])[0]
        if (zlib.crc32(ctype + body) & 0xFFFFFFFF) != crc:
            raise ValueError("bad PNG CRC for %r" % ctype)
        chunks.append((ctype, body))
        offset += 12 + length
        if ctype == b"IEND":
            break
    if not chunks or chunks[-1][0] != b"IEND":
        raise ValueError("missing PNG IEND")
    return chunks


def png_make_chunk(ctype, body):
    crc = zlib.crc32(ctype + body) & 0xFFFFFFFF
    return struct.pack(">I", len(body)) + ctype + body + struct.pack(">I", crc)


def decode_png(data):
    chunks = png_chunks(data)
    ihdr = None
    idat = []
    srgb = None
    for ctype, body in chunks:
        if ctype == b"IHDR":
            ihdr = body
        elif ctype == b"IDAT":
            idat.append(body)
        elif ctype == b"sRGB":
            srgb = body
    if ihdr is None or len(ihdr) != 13:
        raise ValueError("missing or invalid IHDR")
    width, height, bit_depth, color_type, compression, filter_method, interlace = struct.unpack(">IIBBBBB", ihdr)
    if bit_depth != 8 or color_type != 6 or compression != 0 or filter_method != 0 or interlace != 0:
        raise ValueError(
            "unsupported PNG format (bit_depth=%d color_type=%d interlace=%d)" %
            (bit_depth, color_type, interlace)
        )
    raw = zlib.decompress(b"".join(idat))
    bpp = 4
    stride = width * bpp
    expected = height * (stride + 1)
    if len(raw) != expected:
        raise ValueError("unexpected decompressed PNG size: %d != %d" % (len(raw), expected))

    pixels = bytearray(height * stride)
    prev = bytes(stride)
    pos = 0
    for y in range(height):
        ftype = raw[pos]
        pos += 1
        line = bytearray(raw[pos:pos + stride])
        pos += stride
        if ftype == 0:
            pass
        elif ftype == 1:
            for i in range(bpp, stride):
                line[i] = (line[i] + line[i - bpp]) & 0xFF
        elif ftype == 2:
            for i in range(stride):
                line[i] = (line[i] + prev[i]) & 0xFF
        elif ftype == 3:
            for i in range(bpp):
                line[i] = (line[i] + (prev[i] >> 1)) & 0xFF
            for i in range(bpp, stride):
                line[i] = (line[i] + ((line[i - bpp] + prev[i]) >> 1)) & 0xFF
        elif ftype == 4:
            for i in range(bpp):
                line[i] = (line[i] + prev[i]) & 0xFF
            for i in range(bpp, stride):
                a = line[i - bpp]
                b = prev[i]
                c = prev[i - bpp]
                p = a + b - c
                pa = abs(p - a)
                pb = abs(p - b)
                pc = abs(p - c)
                if pa <= pb and pa <= pc:
                    predictor = a
                elif pb <= pc:
                    predictor = b
                else:
                    predictor = c
                line[i] = (line[i] + predictor) & 0xFF
        else:
            raise ValueError("unsupported PNG filter type %d" % ftype)
        pixels[y * stride:(y + 1) * stride] = line
        prev = bytes(line)
    return width, height, bytes(pixels), ihdr, srgb


def adaptive_filter_row(line, prev, bpp):
    """Return (filter_type, filtered_bytes) using libpng's MSAD heuristic.

    All five filters are evaluated in a single pass over the row.
    """
    n = len(line)
    f0 = bytearray(line)
    f1 = bytearray(n)
    f2 = bytearray(n)
    f3 = bytearray(n)
    f4 = bytearray(n)
    for i in range(bpp):
        v = line[i]
        b = prev[i]
        f1[i] = v
        f2[i] = (v - b) & 0xFF
        f3[i] = (v - (b >> 1)) & 0xFF
        f4[i] = (v - b) & 0xFF
    for i in range(bpp, n):
        v = line[i]
        a = line[i - bpp]
        b = prev[i]
        c = prev[i - bpp]
        f1[i] = (v - a) & 0xFF
        f2[i] = (v - b) & 0xFF
        f3[i] = (v - ((a + b) >> 1)) & 0xFF
        p = a + b - c
        pa = abs(p - a)
        pb = abs(p - b)
        pc = abs(p - c)
        if pa <= pb and pa <= pc:
            predictor = a
        elif pb <= pc:
            predictor = b
        else:
            predictor = c
        f4[i] = (v - predictor) & 0xFF
    best = None
    best_ftype = 0
    best_score = None
    for ftype, filtered in ((0, f0), (1, f1), (2, f2), (3, f3), (4, f4)):
        score = 0
        for x in filtered:
            score += x if x < 128 else 256 - x
        if best_score is None or score < best_score:
            best_score = score
            best = filtered
            best_ftype = ftype
    return best_ftype, best


def encode_png(width, height, pixels, ihdr, srgb):
    bpp = 4
    stride = width * bpp
    raw = bytearray()
    prev = bytes(stride)
    for y in range(height):
        line = pixels[y * stride:(y + 1) * stride]
        ftype, filtered = adaptive_filter_row(line, prev, bpp)
        raw.append(ftype)
        raw.extend(filtered)
        prev = line
    compressed = zlib.compress(bytes(raw), 9)
    out = bytearray(PNG_SIGNATURE)
    out.extend(png_make_chunk(b"IHDR", ihdr))
    if srgb is not None:
        out.extend(png_make_chunk(b"sRGB", srgb))
    out.extend(png_make_chunk(b"IDAT", compressed))
    out.extend(png_make_chunk(b"IEND", b""))
    return bytes(out)


def optimize_png(original, label):
    width, height, pixels, ihdr, srgb = decode_png(original)
    optimized = encode_png(width, height, pixels, ihdr, srgb)

    # Internal verification: the new PNG must decode to the exact same RGBA
    # pixels, dimensions, and header/sRGB chunks as the original.
    new_width, new_height, new_pixels, new_ihdr, new_srgb = decode_png(optimized)
    if (new_width, new_height) != (width, height):
        fail("%s: dimensions changed from %dx%d to %dx%d" %
             (label, width, height, new_width, new_height))
    if new_ihdr != ihdr:
        fail("%s: IHDR changed during optimization" % label)
    if new_srgb != srgb:
        fail("%s: sRGB chunk changed during optimization" % label)
    if new_pixels != pixels:
        fail("%s: decoded RGBA pixels changed during optimization" % label)
    return optimized


def read_icns(data):
    if len(data) < 8 or data[:4] != ICNS_MAGIC:
        raise ValueError("not an ICNS file")
    declared = struct.unpack(">I", data[4:8])[0]
    if declared != len(data):
        raise ValueError("ICNS length mismatch: header=%d file=%d" % (declared, len(data)))
    chunks = []
    offset = 8
    while offset < len(data):
        if offset + 8 > len(data):
            raise ValueError("truncated ICNS chunk header")
        ctype = data[offset:offset + 4]
        length = struct.unpack(">I", data[offset + 4:offset + 8])[0]
        if length < 8 or offset + length > len(data):
            raise ValueError("invalid ICNS chunk length for %r" % ctype)
        body = data[offset + 8:offset + length]
        chunks.append((ctype, body))
        offset += length
    return chunks


def write_icns(chunks):
    body = bytearray(ICNS_MAGIC + b"\0\0\0\0")
    for ctype, chunk_body in chunks:
        body.extend(ctype)
        body.extend(struct.pack(">I", len(chunk_body) + 8))
        body.extend(chunk_body)
    struct.pack_into(">I", body, 4, len(body))
    return bytes(body)


def load_input(path):
    if os.path.isdir(path):
        tmpdir = tempfile.mkdtemp(prefix="tinyflow-icns-")
        try:
            out = os.path.join(tmpdir, "base.icns")
            subprocess.check_call(["iconutil", "-c", "icns", path, "-o", out])
            with open(out, "rb") as handle:
                return handle.read()
        finally:
            for name in os.listdir(tmpdir):
                os.unlink(os.path.join(tmpdir, name))
            os.rmdir(tmpdir)
    with open(path, "rb") as handle:
        return handle.read()


def main(argv):
    if len(argv) != 3:
        sys.stderr.write("usage: %s <input.icns|input.iconset> <output.icns>\n" % argv[0])
        return 2
    input_path, output_path = argv[1], argv[2]
    try:
        base_data = load_input(input_path)
        chunks = read_icns(base_data)
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        fail("cannot read %s: %s" % (input_path, exc))

    present_reps = {ctype for ctype, _ in chunks}
    missing = sorted(EXPECTED_REPS - present_reps)
    if missing:
        fail("input ICNS is missing representations: %s" %
             ", ".join(m.decode("latin1") for m in missing))

    optimized_chunks = []
    rep_count = 0
    for ctype, chunk_body in chunks:
        if ctype in PNG_CHUNK_TYPES:
            if chunk_body[:8] != PNG_SIGNATURE:
                fail("%s: expected PNG representation" % ctype.decode("latin1"))
            try:
                new_body = optimize_png(chunk_body, ctype.decode("latin1"))
            except (ValueError, zlib.error) as exc:
                fail("%s: %s" % (ctype.decode("latin1"), exc))
            optimized_chunks.append((ctype, new_body))
            rep_count += 1
        else:
            # Raw ARGB reps (ic04/ic05), info plist, and any other chunks are
            # preserved byte-for-byte.
            optimized_chunks.append((ctype, chunk_body))

    output_data = write_icns(optimized_chunks)

    # Final structural verification of the rewritten ICNS container.
    try:
        roundtrip = read_icns(output_data)
    except ValueError as exc:
        fail("generated ICNS failed validation: %s" % exc)
    if [(t, len(b)) for t, b in roundtrip] != [(t, len(b)) for t, b in optimized_chunks]:
        fail("generated ICNS chunk layout mismatch")
    for (old_type, old_body), (new_type, new_body) in zip(chunks, roundtrip):
        if old_type != new_type:
            fail("ICNS chunk order changed at %r" % old_type)
        if old_type in PNG_CHUNK_TYPES:
            if len(new_body) == 0 or new_body[:8] != PNG_SIGNATURE:
                fail("%s: optimized representation is not a PNG" % old_type.decode("latin1"))
        elif old_body != new_body:
            fail("%s: non-PNG chunk changed" % old_type.decode("latin1"))

    try:
        with open(output_path, "wb") as handle:
            handle.write(output_data)
    except OSError as exc:
        fail("cannot write %s: %s" % (output_path, exc))

    sys.stdout.write(
        "optimize-icns: %d PNG reps verified pixel-identical; %d -> %d bytes (%.1f%% smaller)\n" %
        (rep_count, len(base_data), len(output_data),
         100.0 * (len(base_data) - len(output_data)) / len(base_data))
    )
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
