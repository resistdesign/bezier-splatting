"""Encode and compare the harness's filter-0, RGB8 reference PNGs."""

import argparse
import struct
import zlib
from pathlib import Path

SIGNATURE = b"\x89PNG\r\n\x1a\n"


def chunk(kind, data):
    return (struct.pack(">I", len(data)) + kind + data
            + struct.pack(">I", zlib.crc32(kind + data)))


def save(path, width, height, rgba):
    assert len(rgba) == width * height * 4
    rgb = bytearray(width * height * 3)
    for channel in range(3):
        rgb[channel::3] = rgba[channel::4]
    stride = width * 3
    # GLES and WebGL read back bottom first. Store top first in the PNG.
    rows = b"".join(b"\0" + rgb[y * stride:(y + 1) * stride]
                    for y in reversed(range(height)))
    header = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    path.write_bytes(SIGNATURE + chunk(b"IHDR", header)
                     + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b""))


def load(path):
    data = path.read_bytes()
    assert data.startswith(SIGNATURE), path
    rows = []
    offset = len(SIGNATURE)
    while offset < len(data):
        length, kind = struct.unpack_from(">I4s", data, offset)
        payload = data[offset + 8:offset + 8 + length]
        offset += length + 12
        if kind == b"IHDR":
            width, height, depth, color, *flags = struct.unpack(">IIBBBBB", payload)
            assert (depth, color, flags) == (8, 2, [0, 0, 0]), path
        if kind == b"IDAT":
            rows.append(payload)
    scanlines = zlib.decompress(b"".join(rows))
    stride = 1 + 3 * width
    assert len(scanlines) == stride * height and not any(scanlines[::stride]), path
    rgb = b"".join(scanlines[i + 1:i + stride] for i in range(0, len(scanlines), stride))
    return width, height, rgb


def compare(first, second):
    width, height, first_rgb = load(first)
    other_width, other_height, second_rgb = load(second)
    assert (width, height) == (other_width, other_height), "Different image dimensions"
    errors = [abs(a - b) for a, b in zip(first_rgb, second_rgb)]
    count = width * height
    return (sum(errors) / (3 * count),
            sum(max(errors[i:i + 3]) > 12 for i in range(0, len(errors), 3)) / count)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("actual", type=Path)
    parser.add_argument("reference", type=Path)
    parser.add_argument("--report-only", action="store_true")
    args = parser.parse_args()
    mean, fraction = compare(args.actual, args.reference)
    print(f"{args.actual.name}: RGB mean absolute error {mean:.4f}/255, "
          f"pixels with any channel delta > 12: {fraction:.3%}")
    if not args.report_only and (mean > 1 or fraction > 0.02):
        raise SystemExit("Image exceeds the same-backend tolerance")
