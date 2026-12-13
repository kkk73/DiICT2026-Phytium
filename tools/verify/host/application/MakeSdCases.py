#!/usr/bin/env python3
"""从正式SD镜像生成前仿卡数据和错误镜像；不写实物卡。"""
import argparse
import importlib.util
from pathlib import Path
import struct
import zlib

Spec = importlib.util.spec_from_file_location('PackSd', Path(__file__).resolve().parents[3]/'application/PackSd.py')
PackSd = importlib.util.module_from_spec(Spec)
Spec.loader.exec_module(PackSd)
Parser = argparse.ArgumentParser(description=__doc__)
Parser.add_argument('image',type=Path)
Arguments = Parser.parse_args()
Original = Arguments.image.read_bytes()
PackSd.Inspect(Original)

def HeaderCrc(Image):
    struct.pack_into('<I',Image,16,0)
    struct.pack_into('<I',Image,16,zlib.crc32(Image[:512]))

def Save(Name,Image):
    Lines = ['@00000000']
    Lines += [Image[Index:Index+32].hex(' ') for Index in range(0,len(Image),32)]
    Arguments.image.with_name(Name+'.hex').write_text('\n'.join(Lines)+'\n')

Save('Card',Original)
Image = bytearray(Original);struct.pack_into('<I',Image,12,1);HeaderCrc(Image);Save('CardSlot',Image)
Image = bytearray(Original);Image[16]^=1;Save('CardHeaderBad',Image)
Image = bytearray(Original);Image[512+200]^=1;Save('CardImageBad',Image)
Image = bytearray(Original);Image[512+4]&=0xfe
Length=struct.unpack_from('<I',Image,52)[0]
struct.pack_into('<I',Image,60,zlib.crc32(Image[512:512+Length]));HeaderCrc(Image);Save('CardEntryBad',Image)
Image = bytearray(Original);struct.pack_into('<I',Image,52,12289);HeaderCrc(Image);Save('CardLocationBad',Image)
print('SD_CASES PASS cards=6')
