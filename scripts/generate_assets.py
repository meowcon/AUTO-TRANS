#!/usr/bin/env python3
"""
Generate JP2ViLiveSub Xcode asset catalog files (AppIcon 1024x1024 opaque RGB PNG,
AccentColor colorset, and Assets.xcassets Contents.json) using Python stdlib only.
"""

from __future__ import annotations

import json
import math
import os
import struct
import zlib
from pathlib import Path


def make_png_chunk(chunk_type: bytes, data: bytes) -> bytes:
    crc = zlib.crc32(chunk_type + data) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + chunk_type + data + struct.pack(">I", crc)


def encode_rgb_png(width: int, height: int, rgb_bytes: bytearray) -> bytes:
    """Encode an opaque 24-bit RGB (color type 2) PNG with no alpha channel."""
    stride = width * 3
    raw = bytearray((stride + 1) * height)
    for y in range(height):
        dst_row = y * (stride + 1)
        src_row = y * stride
        raw[dst_row] = 0  # Filter type 0 (None)
        raw[dst_row + 1 : dst_row + 1 + stride] = rgb_bytes[src_row : src_row + stride]

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    idat = zlib.compress(bytes(raw), level=6)
    return (
        b"\x89PNG\r\n\x1a\n"
        + make_png_chunk(b"IHDR", ihdr)
        + make_png_chunk(b"IDAT", idat)
        + make_png_chunk(b"IEND", b"")
    )


def blend_pixel(
    buf: bytearray,
    width: int,
    x: int,
    y: int,
    r: float,
    g: float,
    b: float,
    alpha: float,
) -> None:
    if alpha <= 0.0:
        return
    if alpha > 1.0:
        alpha = 1.0
    idx = (y * width + x) * 3
    inv = 1.0 - alpha
    buf[idx] = max(0, min(255, int(buf[idx] * inv + r * alpha + 0.5)))
    buf[idx + 1] = max(0, min(255, int(buf[idx + 1] * inv + g * alpha + 0.5)))
    buf[idx + 2] = max(0, min(255, int(buf[idx + 2] * inv + b * alpha + 0.5)))


def sdf_rounded_rect(px: float, py: float, cx: float, cy: float, half_w: float, half_h: float, radius: float) -> float:
    dx = abs(px - cx) - (half_w - radius)
    dy = abs(py - cy) - (half_h - radius)
    qx = max(dx, 0.0)
    qy = max(dy, 0.0)
    outside = math.hypot(qx, qy)
    inside = min(max(dx, dy), 0.0)
    return outside + inside - radius


def generate_app_icon_bytes(size: int = 1024) -> bytes:
    """
    Draw a crisp, opaque 1024x1024 iOS app icon:
    - Deep navy-to-indigo gradient background with subtle cyan radial glow
    - Stylized floating Picture-in-Picture subtitle card
    - Glowing cyan/amber waveform bars and bilingual subtitle bars (JP -> VI)
    """
    buf = bytearray(size * size * 3)

    # 1. Background gradient + subtle radial glow
    glow_cx = size * 0.35
    glow_cy = size * 0.25
    glow_radius = size * 0.72

    for y in range(size):
        ty = y / (size - 1)
        row_offset = y * size * 3
        for x in range(size):
            tx = x / (size - 1)
            # Base deep navy (#0B1026) -> rich indigo (#2E277A)
            t = 0.55 * ty + 0.45 * tx
            r = 11.0 + t * 38.0
            g = 16.0 + t * 24.0
            b = 42.0 + t * 92.0

            # Top-left electric cyan-indigo glow
            dist = math.hypot(x - glow_cx, y - glow_cy)
            if dist < glow_radius:
                glow = (1.0 - dist / glow_radius) ** 2.2
                r += glow * 32.0
                g += glow * 64.0
                b += glow * 135.0

            idx = row_offset + x * 3
            buf[idx] = max(0, min(255, int(r)))
            buf[idx + 1] = max(0, min(255, int(g)))
            buf[idx + 2] = max(0, min(255, int(b)))

    # 2. Outer floating glass card (PiP frame representation)
    card_cx, card_cy = size * 0.5, size * 0.51
    card_hw, card_hh, card_rad = size * 0.36, size * 0.25, size * 0.065

    y0 = max(0, int(card_cy - card_hh - 36))
    y1 = min(size, int(card_cy + card_hh + 48))
    x0 = max(0, int(card_cx - card_hw - 36))
    x1 = min(size, int(card_cx + card_hw + 36))

    for y in range(y0, y1):
        for x in range(x0, x1):
            d_shadow = sdf_rounded_rect(x, y, card_cx, card_cy + 18, card_hw + 4, card_hh + 4, card_rad)
            if d_shadow < 28.0:
                sh_alpha = max(0.0, 0.38 * (1.0 - max(0.0, d_shadow) / 28.0))
                blend_pixel(buf, size, x, y, 4.0, 6.0, 18.0, sh_alpha)

            d_card = sdf_rounded_rect(x, y, card_cx, card_cy, card_hw, card_hh, card_rad)
            if d_card <= 1.5:
                edge_alpha = max(0.0, min(1.0, 1.0 - (d_card + 0.5) / 2.0))
                # Glassy dark slate fill (#141C3B -> #1D2954)
                local_t = (y - (card_cy - card_hh)) / (2.0 * card_hh)
                cr = 18.0 + local_t * 14.0
                cg = 26.0 + local_t * 16.0
                cb = 56.0 + local_t * 28.0
                blend_pixel(buf, size, x, y, cr, cg, cb, edge_alpha * 0.96)

                # Subtle luminous top/edge rim stroke
                if -5.0 <= d_card <= 1.0:
                    rim_alpha = max(0.0, 1.0 - abs(d_card + 2.0) / 3.0) * 0.55
                    blend_pixel(buf, size, x, y, 129.0, 140.0, 248.0, rim_alpha)

    # 3. Soundwave bars above the card (live speech capture motif)
    wave_heights = [0.055, 0.095, 0.145, 0.085, 0.125, 0.070, 0.045]
    bar_w = size * 0.014
    bar_gap = size * 0.036
    total_w = (len(wave_heights) - 1) * bar_gap
    wave_start_x = size * 0.5 - total_w * 0.5
    wave_cy = size * 0.205

    for idx_bar, h_frac in enumerate(wave_heights):
        bx = wave_start_x + idx_bar * bar_gap
        bh = size * h_frac * 0.5
        # Cyan (#38BDF8) -> Indigo (#818CF8) gradient across bars
        bt = idx_bar / max(1, len(wave_heights) - 1)
        br = 56.0 + bt * 73.0
        bg = 189.0 - bt * 49.0
        bb = 248.0
        by0 = max(0, int(wave_cy - bh - bar_w - 4))
        by1 = min(size, int(wave_cy + bh + bar_w + 4))
        bx0 = max(0, int(bx - bar_w - 4))
        bx1 = min(size, int(bx + bar_w + 4))
        for y in range(by0, by1):
            for x in range(bx0, bx1):
                d = sdf_rounded_rect(x, y, bx, wave_cy, bar_w, bh, bar_w)
                if d <= 1.5:
                    a = max(0.0, min(1.0, 1.0 - (d + 0.5) / 2.0))
                    blend_pixel(buf, size, x, y, br, bg, bb, a)

    # 4. Live indicator dot & JP/VI subtitle pill bars inside card
    # Live dot (emerald #34D399) at top-left inside card
    dot_cx = card_cx - card_hw + size * 0.075
    dot_cy = card_cy - card_hh + size * 0.068
    dot_r = size * 0.017
    for y in range(int(dot_cy - dot_r - 12), int(dot_cy + dot_r + 12)):
        for x in range(int(dot_cx - dot_r - 12), int(dot_cx + dot_r + 12)):
            dist = math.hypot(x - dot_cx, y - dot_cy)
            if dist <= dot_r + 10.0:
                if dist <= dot_r:
                    blend_pixel(buf, size, x, y, 52.0, 211.0, 153.0, 1.0)
                else:
                    halo = max(0.0, 0.35 * (1.0 - (dist - dot_r) / 10.0))
                    blend_pixel(buf, size, x, y, 52.0, 211.0, 153.0, halo)

    # Top badge bar ("JP -> VI" pill representation)
    badge_cx = dot_cx + size * 0.115
    badge_cy = dot_cy
    badge_hw, badge_hh = size * 0.075, size * 0.018
    for y in range(int(badge_cy - badge_hh - 3), int(badge_cy + badge_hh + 3)):
        for x in range(int(badge_cx - badge_hw - 3), int(badge_cx + badge_hw + 3)):
            d = sdf_rounded_rect(x, y, badge_cx, badge_cy, badge_hw, badge_hh, badge_hh)
            if d <= 1.5:
                a = max(0.0, min(1.0, 1.0 - (d + 0.5) / 2.0)) * 0.90
                blend_pixel(buf, size, x, y, 99.0, 102.0, 241.0, a)

    # Main Vietnamese subtitle bars (bright white #F8FAFC & warm amber #FBBF24 accent)
    sub_bars = [
        # (center_x, center_y, half_w, half_h, (r, g, b), alpha)
        (card_cx, card_cy - size * 0.032, size * 0.26, size * 0.024, (248.0, 250.0, 252.0), 0.96),
        (card_cx - size * 0.04, card_cy + size * 0.045, size * 0.22, size * 0.024, (251.0, 191.0, 36.0), 0.95),
        # Subtle Japanese source caption bar underneath
        (card_cx, card_cy + size * 0.132, size * 0.19, size * 0.014, (148.0, 163.0, 184.0), 0.72),
    ]
    for bcx, bcy, bhw, bhh, (cr, cg, cb), base_a in sub_bars:
        for y in range(int(bcy - bhh - 3), int(bcy + bhh + 3)):
            for x in range(int(bcx - bhw - 3), int(bcx + bhw + 3)):
                d = sdf_rounded_rect(x, y, bcx, bcy, bhw, bhh, bhh)
                if d <= 1.5:
                    a = max(0.0, min(1.0, 1.0 - (d + 0.5) / 2.0)) * base_a
                    blend_pixel(buf, size, x, y, cr, cg, cb, a)

    # 5. Corner PiP mini pop-out badge at bottom right
    pip_cx = size * 0.785
    pip_cy = size * 0.785
    pip_hw, pip_hh, pip_rad = size * 0.095, size * 0.068, size * 0.026
    for y in range(int(pip_cy - pip_hh - 12), int(pip_cy + pip_hh + 12)):
        for x in range(int(pip_cx - pip_hw - 12), int(pip_cx + pip_hw + 12)):
            d = sdf_rounded_rect(x, y, pip_cx, pip_cy, pip_hw, pip_hh, pip_rad)
            if d <= 1.5:
                a = max(0.0, min(1.0, 1.0 - (d + 0.5) / 2.0))
                blend_pixel(buf, size, x, y, 56.0, 189.0, 248.0, a * 0.95)
                if d <= -size * 0.014:
                    inner_a = max(0.0, min(1.0, (-d - size * 0.014) / 2.0))
                    blend_pixel(buf, size, x, y, 15.0, 23.0, 42.0, inner_a * 0.92)

    return encode_rgb_png(size, size, buf)


def write_json(path: Path, payload: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")


def main() -> None:
    root = Path(__file__).resolve().parent.parent
    assets_dir = root / "JP2ViLiveSub" / "Assets.xcassets"

    # Root Contents.json
    write_json(
        assets_dir / "Contents.json",
        {"info": {"author": "xcode", "version": 1}},
    )

    # AccentColor.colorset
    write_json(
        assets_dir / "AccentColor.colorset" / "Contents.json",
        {
            "colors": [
                {
                    "color": {
                        "color-space": "srgb",
                        "components": {
                            "alpha": "1.000",
                            "blue": "0.898",
                            "green": "0.275",
                            "red": "0.310",
                        },
                    },
                    "idiom": "universal",
                },
                {
                    "appearances": [
                        {"appearance": "luminosity", "value": "dark"}
                    ],
                    "color": {
                        "color-space": "srgb",
                        "components": {
                            "alpha": "1.000",
                            "blue": "0.945",
                            "green": "0.400",
                            "red": "0.388",
                        },
                    },
                    "idiom": "universal",
                },
            ],
            "info": {"author": "xcode", "version": 1},
        },
    )

    # AppIcon.appiconset (iOS universal single-size 1024x1024)
    appicon_dir = assets_dir / "AppIcon.appiconset"
    write_json(
        appicon_dir / "Contents.json",
        {
            "images": [
                {
                    "filename": "AppIcon-1024.png",
                    "idiom": "universal",
                    "platform": "ios",
                    "size": "1024x1024",
                }
            ],
            "info": {"author": "xcode", "version": 1},
        },
    )

    icon_path = appicon_dir / "AppIcon-1024.png"
    png_data = generate_app_icon_bytes(1024)
    icon_path.write_bytes(png_data)
    print(f"Generated opaque 1024x1024 AppIcon at {icon_path} ({len(png_data)} bytes)")


if __name__ == "__main__":
    main()
