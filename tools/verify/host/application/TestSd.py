#!/usr/bin/env python3
"""检查写卡镜像格式、应用选择和损坏数据拒绝。"""
import importlib.util
from pathlib import Path
import struct
import unittest
import zlib

Spec = importlib.util.spec_from_file_location('SdImage', Path(__file__).resolve().parents[3] / 'application/PackSd.py')
Sd = importlib.util.module_from_spec(Spec)
Spec.loader.exec_module(Sd)


def App(Length=512):
    Data = bytearray(Length)
    struct.pack_into('<II', Data, 0, 0x20003ff0, 0x10c1)
    return bytes(Data)


def RepairHeader(Image):
    struct.pack_into('<I', Image, 16, 0)
    struct.pack_into('<I', Image, 16, zlib.crc32(Image[:512]))
    return Image


class TestSd(unittest.TestCase):
    def test_four_apps(self):
        Image = Sd.Pack([(str(Index), App(512+Index)) for Index in range(4)], 3)
        Rows = Sd.Inspect(Image)
        self.assertEqual(len(Rows), 4)
        self.assertEqual([Row[2] for Row in Rows], [1, 257, 513, 769])
        self.assertTrue(Rows[3][-1])
        self.assertEqual(Image[512:1024], App())

    def test_size_and_padding(self):
        Image = Sd.Pack([('Full', App(12288)), ('Odd', App(513))])
        self.assertEqual(len(Image), 262656)
        self.assertEqual(Image[512+12288:257*512], b'\xff'*(131072-12288))
        Sd.Inspect(Image)

    def test_count(self):
        for Count in (0, 5):
            with self.assertRaises(ValueError):
                Sd.Pack([(str(Index), App()) for Index in range(Count)])

    def test_default(self):
        for Default in (-1, 1):
            with self.assertRaises(ValueError):
                Sd.Pack([('One', App())], Default)

    def test_names(self):
        for Name in ('', 'x'*17, 'bad\0name', '中文'):
            with self.assertRaises((ValueError, UnicodeError)):
                Sd.Pack([(Name, App())])
        with self.assertRaises(ValueError):
            Sd.Pack([('Same', App()), ('Same', App())])

    def test_stack(self):
        for Stack in (0, 0x20000004, 0x20004000, 0x20000101):
            Data = bytearray(App()); struct.pack_into('<I', Data, 0, Stack)
            with self.assertRaises(ValueError): Sd.Pack([('Bad', Data)])

    def test_entry(self):
        for Entry in (0x10c0, 0x0c1, 0x1201, 0x1001):
            Data = bytearray(App()); struct.pack_into('<I', Data, 4, Entry)
            with self.assertRaises(ValueError): Sd.Pack([('Bad', Data)])

    def test_app_length(self):
        for Length in (191, 12289):
            with self.assertRaises(ValueError): Sd.Pack([('Bad', App(Length))])

    def test_header_crc(self):
        Image = bytearray(Sd.Pack([('One', App())])); Image[12] ^= 1
        with self.assertRaises(ValueError): Sd.Inspect(Image)

    def test_image_crc(self):
        Image = bytearray(Sd.Pack([('One', App())])); Image[712] ^= 1
        with self.assertRaises(ValueError): Sd.Inspect(Image)

    def test_repaired_bad_location(self):
        for Offset, Value in ((48, 2), (52, 12289), (56, 0x20000000)):
            Image = bytearray(Sd.Pack([('One', App())])); struct.pack_into('<I', Image, Offset, Value)
            with self.assertRaises(ValueError): Sd.Inspect(RepairHeader(Image))

    def test_truncation(self):
        Image = Sd.Pack([('One', App())])
        for Data in (Image[:511], Image[:-1], Image+b'\0'):
            with self.assertRaises(ValueError): Sd.Inspect(Data)


if __name__ == '__main__':
    unittest.main(verbosity=2)
