#!/usr/bin/env python3
"""Validate that a simulator PNG shows real content below the status bar.

The gallery collector used to accept a capture by byte size alone, so a frame
that held only the status bar (the rest still the launch screen) passed as a
valid screenshot. This checker decodes the PNG, skips the status bar, and
measures how much of the remaining frame is dark (text, borders, controls).
A blank or half-rendered frame has almost none; a real screen has plenty.

The status bar is skipped because the clock, battery and signal glyphs are dark
on every capture, blank or not. The fraction is measured over the whole area
below the status bar, not a top band: D01 Welcome keeps its hero below a large
light gap, so a top-only band would reject a valid screen.

Exit codes:
  0  content present
  1  blank / content below the threshold
  2  unreadable (not a PNG, corrupt, or an unsupported PNG variant)
  3  usage error

Output is one tab-separated line:
  status  dark_frac  samples  width  height  status_px  detail
where status is `content`, `blank` or `unreadable`.
"""

import struct
import sys
import zlib

PNG_MAGIC = b"\x89PNG\r\n\x1a\n"

DEFAULT_STATUS_FRAC = 0.07
DEFAULT_MIN_DARK = 0.005
DEFAULT_STEP = 4
DEFAULT_MIN_SAMPLES = 3000
DARK_LUM = 190


class Unreadable(Exception):
    """The file is not a PNG this checker can decode."""


def iter_chunks(data):
    """Yield (type, body) for each PNG chunk; raise on structural damage."""
    if len(data) < 8 or data[:8] != PNG_MAGIC:
        raise Unreadable("not a PNG")
    pos = 8
    saw_ihdr = False
    saw_iend = False
    while pos + 8 <= len(data):
        length = struct.unpack(">I", data[pos:pos + 4])[0]
        ctype = data[pos + 4:pos + 8]
        end = pos + 12 + length
        if end > len(data):
            raise Unreadable("truncated PNG chunk")
        if not saw_ihdr:
            if ctype != b"IHDR" or length != 13:
                raise Unreadable("missing IHDR")
            saw_ihdr = True
        yield ctype, data[pos + 8:pos + 8 + length]
        if ctype == b"IEND":
            saw_iend = True
            break
        pos = end
    if not saw_ihdr:
        raise Unreadable("missing IHDR")
    if not saw_iend:
        raise Unreadable("missing IEND")


def decode(path):
    """Return (width, height, bytes_per_pixel, stride, raw_filtered_bytes)."""
    with open(path, "rb") as fh:
        data = fh.read()
    width = height = depth = color = interlace = 0
    idat = bytearray()
    saw_ihdr = False
    for ctype, body in iter_chunks(data):
        if ctype == b"IHDR":
            if saw_ihdr:
                raise Unreadable("duplicate IHDR")
            if len(body) != 13:
                raise Unreadable("bad IHDR length")
            width, height, depth, color, _comp, _filt, interlace = struct.unpack(
                ">IIBBBBB", body
            )
            saw_ihdr = True
        elif ctype == b"IDAT":
            idat += body
    if width <= 0 or height <= 0:
        raise Unreadable("zero PNG dimensions")
    if depth != 8:
        raise Unreadable(f"unsupported bit depth {depth}")
    if color not in (0, 2, 4, 6):
        raise Unreadable(f"unsupported color type {color}")
    if interlace != 0:
        raise Unreadable("interlaced PNG not supported")
    bpp = {0: 1, 2: 3, 4: 2, 6: 4}[color]
    stride = width * bpp
    try:
        raw = zlib.decompress(bytes(idat))
    except zlib.error as exc:
        raise Unreadable(f"zlib: {exc}") from exc
    if len(raw) < height * (stride + 1):
        raise Unreadable("truncated PNG pixel data")
    return width, height, bpp, stride, raw


def _paeth(a, b, c):
    p = a + b - c
    pa = p - a if p >= a else a - p
    pb = p - b if p >= b else b - p
    pc = p - c if p >= c else c - p
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


def reconstruct_rows(raw, stride, height, bpp, start_row):
    """Yield (row_index, bytes) for every row from start_row, decoded from 0."""
    prev = bytearray(stride)
    pos = 0
    for y in range(height):
        ftype = raw[pos]
        pos += 1
        line = raw[pos:pos + stride]
        pos += stride
        if ftype == 2:
            line = bytes((a + b) & 0xFF for a, b in zip(line, prev))
        elif ftype == 1:
            line = bytearray(line)
            for i in range(bpp, stride):
                line[i] = (line[i] + line[i - bpp]) & 0xFF
        elif ftype == 3:
            line = bytearray(line)
            for i in range(stride):
                left = line[i - bpp] if i >= bpp else 0
                line[i] = (line[i] + ((left + prev[i]) >> 1)) & 0xFF
        elif ftype == 4:
            line = bytearray(line)
            for i in range(stride):
                left = line[i - bpp] if i >= bpp else 0
                ul = prev[i - bpp] if i >= bpp else 0
                line[i] = (line[i] + _paeth(left, prev[i], ul)) & 0xFF
        elif ftype != 0:
            raise Unreadable(f"unknown PNG filter {ftype}")
        prev = line
        if y >= start_row:
            yield y, line


def measure(path, status_frac=DEFAULT_STATUS_FRAC, min_dark=DEFAULT_MIN_DARK,
            step=DEFAULT_STEP, min_samples=DEFAULT_MIN_SAMPLES):
    """Return a dict describing the content below the status bar of `path`."""
    width, height, bpp, stride, raw = decode(path)
    status_px = max(1, int(height * status_frac))
    base = dict(
        width=width,
        height=height,
        status_px=status_px,
        dark_frac=0.0,
        samples=0,
        detail="",
    )
    total = 0
    dark = 0
    for y, line in reconstruct_rows(raw, stride, height, bpp, status_px):
        if (y - status_px) % step:
            continue
        if bpp >= 3:
            for i in range(0, stride, bpp * step):
                r, g, b = line[i], line[i + 1], line[i + 2]
                lum = (r * 299 + g * 587 + b * 114) // 1000
                total += 1
                if lum < DARK_LUM:
                    dark += 1
        else:
            for i in range(0, stride, bpp * step):
                r = line[i]
                lum = (r * 299 + r * 587 + r * 114) // 1000
                total += 1
                if lum < DARK_LUM:
                    dark += 1
    base["samples"] = total
    base["dark_frac"] = dark / total if total else 0.0
    if total < min_samples:
        base["status"] = "blank"
        base["detail"] = f"only {total} sampled px below status bar"
        return base
    if base["dark_frac"] < min_dark:
        base["status"] = "blank"
        base["detail"] = f"dark frac {base['dark_frac']:.4f} < {min_dark}"
        return base
    base["status"] = "content"
    base["detail"] = "content below status bar"
    return base


def main(argv):
    args = list(argv[1:])
    path = None
    status_frac = DEFAULT_STATUS_FRAC
    min_dark = DEFAULT_MIN_DARK
    step = DEFAULT_STEP
    min_samples = DEFAULT_MIN_SAMPLES
    while args:
        arg = args.pop(0)
        if arg == "--status-frac":
            status_frac = float(args.pop(0))
        elif arg == "--min-dark":
            min_dark = float(args.pop(0))
        elif arg == "--step":
            step = int(args.pop(0))
        elif arg == "--min-samples":
            min_samples = int(args.pop(0))
        elif arg.startswith("-"):
            print(f"unknown option: {arg}", file=sys.stderr)
            return 3
        elif path is None:
            path = arg
        else:
            print(f"unexpected argument: {arg}", file=sys.stderr)
            return 3
    if path is None:
        print(
            "usage: screenshot_content_check.py <png> "
            "[--status-frac f] [--min-dark f] [--step n] [--min-samples n]",
            file=sys.stderr,
        )
        return 3
    try:
        result = measure(path, status_frac, min_dark, step, min_samples)
    except Unreadable as exc:
        print(
            "unreadable\t0.0\t0\t0\t0\t0\t{exc}".format(exc=exc)
        )
        return 2
    except OSError as exc:
        print(
            "unreadable\t0.0\t0\t0\t0\t0\t{exc}".format(exc=exc)
        )
        return 2
    print(
        "{status}\t{dark_frac:.4f}\t{samples}\t{width}\t{height}\t{status_px}\t{detail}".format(
            **result
        )
    )
    return 0 if result["status"] == "content" else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
