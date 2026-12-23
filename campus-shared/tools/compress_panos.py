#!/usr/bin/env python3
"""
Batch-compress raw 360° equirectangular photos into lightweight mobile WebP assets.
Target: 2048x1024 WebP q75 (~120-250 KB/photo) — smooth streaming on ₹10k-₹20k phones.

Usage:
    python3 compress_panos.py <input_dir> [output_dir] [--width 2048] [--quality 75]
"""

import argparse
import sys
from pathlib import Path
from PIL import Image, ImageOps

SUPPORTED_EXTS = {".jpg", ".jpeg", ".png", ".webp", ".tif", ".tiff", ".bmp"}


def compress_one(src: Path, dst: Path, width: int, height: int, quality: int) -> tuple[int, int]:
    old_bytes = src.stat().st_size
    with Image.open(src) as img:
        img = ImageOps.exif_transpose(img).convert("RGB")
        # Preserve 2:1 equirectangular framing by fitting cleanly to target resolution
        if img.width > width or img.height > height:
            img = img.resize((width, height), Image.Resampling.LANCZOS)
        elif img.width * 2 != img.height * 4:
            # Force exact 2:1 aspect only when clearly panorama-like
            ratio = img.width / max(img.height, 1)
            if 1.7 <= ratio <= 2.3:
                img = img.resize((width, height), Image.Resampling.LANCZOS)
        dst.parent.mkdir(parents=True, exist_ok=True)
        # No EXIF passed -> metadata stripped for privacy and smaller file size
        img.save(dst, format="WEBP", quality=quality, method=6)
    return old_bytes, dst.stat().st_size


def main() -> int:
    parser = argparse.ArgumentParser(description="Compress 360° campus photos to WebP.")
    parser.add_argument("input_dir", help="Folder containing raw 360° photos")
    parser.add_argument("output_dir", nargs="?", help="Destination folder (default: ../assets/panos)")
    parser.add_argument("--width", type=int, default=2048, help="Output width in px (height = width/2)")
    parser.add_argument("--quality", type=int, default=75, help="WebP quality 1-100 (default 75)")
    args = parser.parse_args()

    src_root = Path(args.input_dir).resolve()
    if not src_root.is_dir():
        print(f"ERROR: input directory does not exist: {src_root}", file=sys.stderr)
        return 1

    script_dir = Path(__file__).resolve().parent
    dst_root = Path(args.output_dir).resolve() if args.output_dir else (script_dir.parent / "assets" / "panos")
    height = args.width // 2

    files = sorted(p for p in src_root.rglob("*") if p.is_file() and p.suffix.lower() in SUPPORTED_EXTS)
    if not files:
        print(f"No supported images found in {src_root}")
        return 1

    total_old = 0
    total_new = 0
    for src in files:
        rel = src.relative_to(src_root).with_suffix(".webp")
        dst = dst_root / rel
        old_b, new_b = compress_one(src, dst, args.width, height, args.quality)
        total_old += old_b
        total_new += new_b
        pct = 100.0 * (1.0 - new_b / max(old_b, 1))
        print(f"OK  {rel}: {old_b/1024:.0f} KB -> {new_b/1024:.0f} KB ({pct:.0f}% saved)")

    saved_pct = 100.0 * (1.0 - total_new / max(total_old, 1))
    print(f"\nDone: {len(files)} images | {total_old/1024/1024:.2f} MB -> {total_new/1024/1024:.2f} MB ({saved_pct:.0f}% saved)")
    print(f"Output: {dst_root}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
