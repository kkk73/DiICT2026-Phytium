#!/usr/bin/env python3
"""Combine fixed-ROM boot and application images; APP2 manifest carries length/CRC32."""
import argparse
from pathlib import Path
import struct
import zlib

Parser = argparse.ArgumentParser()
Parser.add_argument('--boot', type=Path, required=True)
Parser.add_argument('--app', type=Path, required=True)
Parser.add_argument('--output', type=Path, required=True)
Args = Parser.parse_args()
Boot, App = Args.boot.read_bytes(), Args.app.read_bytes()
if len(Boot) > 0xf00 or not 192 <= len(App) <= 0x3000:
    raise SystemExit('BOOT image exceeds 3840 bytes or APP exceeds 12 KiB')
Image = bytearray(b'\xff' * 16384)
Image[:len(Boot)] = Boot
Image[0xf00:0xf10] = struct.pack('<4I', 0x41505032, len(App), zlib.crc32(App), 1)
Image[0x1000:0x1000+len(App)] = App
Args.output.write_bytes(Image)
print(f'BOOT_IMAGE PASS boot={len(Boot)} app={len(App)} crc32={zlib.crc32(App):08x}')
