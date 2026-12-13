#!/usr/bin/env python3
"""检查链接后的应用固件，不允许混入 Cortex-M0 无法执行的 ARM 代码。"""
import argparse
from pathlib import Path
import re
import subprocess


def Main():
    Parser = argparse.ArgumentParser(description=__doc__)
    Parser.add_argument('--cross-compile', default='arm-none-eabi-')
    Parser.add_argument('images', nargs='+', type=Path)
    Arguments = Parser.parse_args()
    try:
        for Image in Arguments.images:
            Attributes = subprocess.check_output(
                [Arguments.cross_compile + 'readelf', '-A', str(Image)], text=True)
            Symbols = subprocess.check_output(
                [Arguments.cross_compile + 'readelf', '-sW', str(Image)], text=True)
            if 'Tag_CPU_arch: v6S-M' not in Attributes or 'Tag_ARM_ISA_use: Yes' in Attributes:
                raise ValueError(f'{Image.name}: linked image is not Thumb-only ARMv6-M')
            if re.search(r'\s\$a(?:\.\w+)?\s*$', Symbols, re.MULTILINE):
                raise ValueError(f'{Image.name}: ARM instruction mapping symbol found')
        print(f'APP_FIRMWARE_ISA PASS images={len(Arguments.images)} Thumb-only ARMv6-M')
    except (OSError, ValueError, subprocess.CalledProcessError) as Error:
        Parser.exit(1, f'APP_FIRMWARE_ISA ERROR: {Error}\n')


if __name__ == '__main__':
    Main()
