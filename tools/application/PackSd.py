#!/usr/bin/env python3
"""生成或检查App SD启动镜像，仅操作普通文件，不直接写磁盘。"""
import argparse
from pathlib import Path
import struct
import zlib

BlockBytes = 512
SlotBlocks = 256
AppAddress = 0x1000
AppMaxBytes = 0x3000


def ValidateApp(Data):
    if not 192 <= len(Data) <= AppMaxBytes:
        raise ValueError('application must contain 192..12288 bytes')
    Stack, Entry = struct.unpack_from('<II', Data)
    if not 0x20000008 <= Stack <= 0x20003ff0 or Stack & 7:
        raise ValueError('invalid initial stack')
    if not Entry & 1 or not AppAddress+192 <= (Entry & ~1) < AppAddress+len(Data):
        raise ValueError('invalid Thumb reset entry; link applications at 0x1000')


def Pack(Apps, Default=0):
    if not 1 <= len(Apps) <= 4 or not 0 <= Default < len(Apps):
        raise ValueError('expected 1..4 applications and a valid default index')
    Header = bytearray(BlockBytes)
    struct.pack_into('<4sIIII', Header, 0, b'SDM1', 1, len(Apps), Default, 0)
    Image = bytearray(b'\xff' * (BlockBytes + len(Apps)*SlotBlocks*BlockBytes))
    Names = set()
    for Index, (Name, Data) in enumerate(Apps):
        Encoded = Name.encode('ascii')
        if not 1 <= len(Encoded) <= 16 or b'\0' in Encoded or Name in Names:
            raise ValueError('application names must be unique ASCII names of 1..16 bytes')
        Names.add(Name)
        ValidateApp(Data)
        Start = 1 + Index*SlotBlocks
        struct.pack_into('<16sIIII', Header, 32+Index*32, Encoded, Start, len(Data), AppAddress, zlib.crc32(Data))
        Image[Start*BlockBytes:Start*BlockBytes+len(Data)] = Data
    struct.pack_into('<I', Header, 16, zlib.crc32(Header))
    Image[:BlockBytes] = Header
    return bytes(Image)


def Inspect(Image):
    if len(Image) < BlockBytes:
        raise ValueError('truncated header')
    Header = bytearray(Image[:BlockBytes])
    Magic, Version, Count, Default, Crc = struct.unpack_from('<4sIIII', Header)
    struct.pack_into('<I', Header, 16, 0)
    if Magic != b'SDM1' or Version != 1 or not 1 <= Count <= 4 or Default >= Count:
        raise ValueError('invalid SDM1 header')
    if zlib.crc32(Header) != Crc:
        raise ValueError('header CRC32 mismatch')
    if len(Image) != BlockBytes + Count*SlotBlocks*BlockBytes:
        raise ValueError('incorrect image length')
    Results = []
    Names = set()
    for Index in range(Count):
        RawName, Start, Length, Load, Expected = struct.unpack_from('<16sIIII', Header, 32+Index*32)
        Name = RawName.rstrip(b'\0').decode('ascii')
        if not Name or '\0' in Name or Name in Names:
            raise ValueError('invalid application name')
        Names.add(Name)
        if Start != 1+Index*SlotBlocks or Load != AppAddress or not 192 <= Length <= AppMaxBytes:
            raise ValueError('invalid application location/length')
        Data = Image[Start*BlockBytes:Start*BlockBytes+Length]
        if zlib.crc32(Data) != Expected:
            raise ValueError('application CRC32 mismatch')
        ValidateApp(Data)
        Results.append((Index, Name, Start, Length, Expected, Index == Default))
    return Results


def Main():
    Parser = argparse.ArgumentParser(description=__doc__)
    Sub = Parser.add_subparsers(dest='command', required=True)
    Create = Sub.add_parser('create')
    Create.add_argument('--app', action='append', required=True, metavar='NAME=FILE')
    Create.add_argument('--default', type=int, default=0)
    Create.add_argument('--output', type=Path, required=True)
    Check = Sub.add_parser('inspect')
    Check.add_argument('image', type=Path)
    Args = Parser.parse_args()
    try:
        if Args.command == 'create':
            Apps = []
            for Item in Args.app:
                Name, File = Item.split('=', 1)
                Apps.append((Name, Path(File).read_bytes()))
            Image = Pack(Apps, Args.default)
            Inspect(Image)
            Args.output.parent.mkdir(parents=True, exist_ok=True)
            Args.output.write_bytes(Image)
        else:
            Image = Args.image.read_bytes()
        for Index, Name, Start, Length, Crc, Selected in Inspect(Image):
            print(f'SD_APP index={Index} name={Name} block={Start} bytes={Length} crc32={Crc:08x} default={int(Selected)}')
        print(f'SD_IMAGE PASS bytes={len(Image)}')
    except (OSError, ValueError, UnicodeError, struct.error) as Error:
        Parser.exit(1, f'SD_IMAGE ERROR: {Error}\n')


if __name__ == '__main__':
    Main()
