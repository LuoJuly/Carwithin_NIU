"""Run with the host-built NavigationJPEG library path (CMake, Python and Pillow)."""
import ctypes as c
from io import BytesIO
from pathlib import Path
import sys

from PIL import Image, JpegImagePlugin


CODECS = {1: "libjpeg-turbo", 2: "sjpeg", 3: "MozJPEG"}
FIXED_QUALITY = 30
MAX_QUALITY = 100
BUFFER_LIMIT = 9216
GUARD = 16
GUARD_BYTE = 0xA5


def parse_baseline_sof0(data):
    assert data[:2] == b"\xff\xd8", "missing JPEG SOI"
    pos = 2
    while pos + 1 < len(data):
        assert data[pos] == 0xFF, "invalid JPEG marker position"
        while pos < len(data) and data[pos] == 0xFF:
            pos += 1
        assert pos < len(data), "truncated JPEG marker"
        marker = data[pos]
        pos += 1
        if marker == 0xD9:
            break
        if marker in (0xD8, 0x01, 0xD0, 0xD1, 0xD2, 0xD3, 0xD4, 0xD5, 0xD6, 0xD7):
            continue
        assert pos + 2 <= len(data), "truncated JPEG segment"
        length = int.from_bytes(data[pos:pos + 2], "big")
        assert length >= 2 and pos + length <= len(data), "invalid JPEG segment length"
        if marker == 0xDA:
            break
        if 0xC0 <= marker <= 0xCF and marker not in (0xC4, 0xC8, 0xCC):
            assert marker == 0xC0, f"expected baseline SOF0, got FF{marker:02X}"
            segment = data[pos + 2:pos + length]
            assert len(segment) >= 6, "truncated SOF0"
            precision = segment[0]
            height = int.from_bytes(segment[1:3], "big")
            width = int.from_bytes(segment[3:5], "big")
            components = segment[5]
            assert len(segment) == 6 + components * 3, "invalid SOF0 component table"
            sampling = [(segment[6 + i * 3 + 1] >> 4, segment[6 + i * 3 + 1] & 0x0F)
                        for i in range(components)]
            return precision, width, height, components, sampling
        pos += length
    raise AssertionError("missing baseline SOF0")


def verify_jpeg(data, width, height):
    precision, sof_width, sof_height, components, sampling = parse_baseline_sof0(data)
    assert precision == 8 and components == 3
    assert (sof_width, sof_height) == (width, height)
    assert sampling == [(2, 2), (1, 1), (1, 1)]
    with Image.open(BytesIO(data)) as decoded:
        decoded.load()
        assert decoded.format == "JPEG" and decoded.mode == "RGB"
        assert decoded.size == (width, height)
        assert JpegImagePlugin.get_sampling(decoded) == 2
        assert not decoded.info.get("progressive")


def call_encoder(encode, rgba, width, height, codec, quality, capacity):
    assert 0 < capacity <= BUFFER_LIMIT
    out = (c.c_ubyte * (capacity + GUARD))()
    c.memset(out, GUARD_BYTE, c.sizeof(out))
    size = encode(rgba, width, height, width * 4, codec, quality, out, capacity)
    assert bytes(out[capacity:]) == bytes([GUARD_BYTE]) * GUARD, "encoder overflowed output buffer"
    if not size:
        return None
    assert 0 < size <= capacity, f"invalid encoded size {size} for capacity {capacity}"
    data = bytes(out[:size])
    verify_jpeg(data, width, height)
    return data


def report(name, codec, mode, data, quality):
    slices = (len(data) + 500) // 501
    print(f"{name:5s} {codec:12s} {mode:5s} bytes={len(data):4d} slices={slices:2d} quality={quality}")


def warn_identical(name, encoded):
    qualities = sorted({quality for _, quality in encoded})
    for quality in qualities:
        frames = {codec: encoded[(codec, quality)] for codec in CODECS
                  if (codec, quality) in encoded}
        groups = {}
        for codec, data in frames.items():
            groups.setdefault(data, []).append(CODECS[codec])
        for labels in groups.values():
            if len(labels) > 1:
                print(f"WARNING: {name} quality={quality} identical JPEG from "
                      f"{'/'.join(labels)}; check for shared encoder")


def main(library):
    encode = c.CDLL(str(Path(library).resolve())).cw_encode_selected_jpeg
    encode.argtypes = [c.c_void_p, c.c_int, c.c_int, c.c_int, c.c_int, c.c_int,
                       c.c_void_p, c.c_int]
    encode.restype = c.c_int
    assets = Path(__file__).resolve().parents[1] / "android/app/src/main/res/drawable-nodpi"
    for name in ("route", "brand", "rgb"):
        with Image.open(assets / f"carwithin_test_{name}.png") as source:
            width, height = source.size
            rgba = source.convert("RGBA").tobytes()
        assert len(rgba) == width * height * 4

        encoded = {}
        for codec, label in CODECS.items():
            assert call_encoder(encode, rgba, width, height, codec, FIXED_QUALITY, 1) is None

            fixed = call_encoder(encode, rgba, width, height, codec, FIXED_QUALITY, BUFFER_LIMIT)
            assert fixed is not None, f"{label} cannot encode {name} at quality {FIXED_QUALITY}"
            encoded[(codec, FIXED_QUALITY)] = fixed
            report(name, label, "fixed", fixed, FIXED_QUALITY)

            low, high, best = 1, MAX_QUALITY, None
            while low <= high:
                quality = (low + high) // 2
                frame = call_encoder(encode, rgba, width, height, codec, quality, BUFFER_LIMIT)
                if frame is None:
                    high = quality - 1
                else:
                    encoded[(codec, quality)] = frame
                    best = (frame, quality)
                    low = quality + 1
            assert best is not None, f"{label} cannot fit {name} at quality 1"
            frame, quality = best
            report(name, label, "best", frame, quality)

        warn_identical(name, encoded)


if __name__ == "__main__":
    main(sys.argv[1])
