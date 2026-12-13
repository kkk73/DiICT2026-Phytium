#!/usr/bin/env python3
"""为系统测试生成CRC错误的ROM；输入的正式镜像保持不变。"""
import argparse
from pathlib import Path

Parser = argparse.ArgumentParser(description=__doc__)
Parser.add_argument('source', type=Path)
Parser.add_argument('output', type=Path)
Arguments = Parser.parse_args()
Image = bytearray(Arguments.source.read_bytes())
if len(Image) != 16384 or Arguments.source.resolve() == Arguments.output.resolve():
    Parser.error('expected a 16 KiB ROM and a separate output file')
Image[0xf08] ^= 1
Arguments.output.write_bytes(Image)
