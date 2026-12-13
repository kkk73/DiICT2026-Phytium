#!/usr/bin/env python3
"""Independently compare a SPIx1 Intel HEX image with the original .bit payload."""
import argparse
import hashlib
from pathlib import Path
import sys


def BitPayload(File):
    Data = File.read_bytes()
    Cursor = 2 + int.from_bytes(Data[:2], 'big')
    if Data[Cursor:Cursor+2] != b'\x00\x01':
        raise ValueError('Invalid bitstream header')
    Cursor += 2
    Fields = {}
    while Cursor < len(Data):
        Tag = Data[Cursor]
        Cursor += 1
        if Tag not in b'abcde' or Tag in Fields:
            raise ValueError('Unexpected or repeated bitstream header field')
        Width = 4 if Tag == ord('e') else 2
        Length = int.from_bytes(Data[Cursor:Cursor+Width], 'big')
        Cursor += Width
        if Cursor+Length > len(Data):
            raise ValueError('Truncated bitstream')
        Value = Data[Cursor:Cursor+Length]
        Cursor += Length
        Fields[Tag] = Value
        if Tag == ord('e'):
            if Cursor != len(Data) or not Value:
                raise ValueError('Invalid bitstream payload length')
            Part = Fields.get(ord('b'), b'').rstrip(b'\x00').decode('ascii')
            if not Part.startswith('7a100t'):
                raise ValueError('Bitstream targets a different FPGA: ' + Part)
            return Part, Value
    raise ValueError('Missing bitstream payload')


def McsPayload(File):
    Base = 0
    Ended = False
    Data = bytearray()
    with File.open() as Input:
        for LineNumber, Line in enumerate(Input, 1):
            Line = Line.strip()
            if not Line:
                continue
            if Ended or not Line.startswith(':'):
                raise ValueError(f'Invalid Intel HEX line {LineNumber}')
            Record = bytes.fromhex(Line[1:])
            if len(Record) < 5 or len(Record) != Record[0]+5 or sum(Record) & 255:
                raise ValueError(f'Intel HEX length/checksum error at line {LineNumber}')
            Address = int.from_bytes(Record[1:3], 'big')
            Kind = Record[3]
            Value = Record[4:-1]
            if Kind == 0:
                Start = Base+Address
                if Start != len(Data) or Start+len(Value) > 16*1024*1024:
                    raise ValueError('Image must start at zero and be contiguous within 16 MiB')
                Data.extend(Value)
            elif Kind == 4 and len(Value) == 2 and Address == 0:
                Base = int.from_bytes(Value, 'big') << 16
            elif Kind == 1 and not Value and Address == 0:
                Ended = True
            else:
                raise ValueError(f'Unsupported Intel HEX record at line {LineNumber}')
    if not Ended or not Data:
        raise ValueError('Empty or incomplete MCS')
    return Data


def Main():
    Parser = argparse.ArgumentParser(description=__doc__)
    Parser.add_argument('bit', type=Path)
    Parser.add_argument('mcs', type=Path)
    Args = Parser.parse_args()
    try:
        Part, Expected = BitPayload(Args.bit)
        Actual = McsPayload(Args.mcs)
        if Actual != Expected:
            raise ValueError('MCS data differs from the selected bitstream payload')
        print(f'FLASH_IMAGE_CHECK PASS part={Part} bytes={len(Actual)} '
              f'payload_sha256={hashlib.sha256(Actual).hexdigest()}')
        return 0
    except (OSError, ValueError, UnicodeError) as Error:
        print('FLASH_IMAGE_CHECK ERROR: ' + str(Error), file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(Main())
