#!/usr/bin/env python3
"""用独立构造的数据检查包解码、16-bit 精度和错误检测。"""
import importlib.util
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib

Spec = importlib.util.spec_from_file_location('PacketChecker', Path(__file__).with_name('CheckPackets.py'))
Checker = importlib.util.module_from_spec(Spec)
Spec.loader.exec_module(Checker)


def Payload():
    return b'FIR1' + struct.pack('>IBBH8h', 0xffffffff, 255, 129, 0,
                                -32768, 32767, -1, 0, 1, -12345, 12345, 42)


def Packet():
    Ip = bytearray(struct.pack('>BBHHHBBH4s4s', 0x45, 0, 56, 65535, 0x4000, 64, 17, 0,
                               bytes((192, 168, 0, 4)), bytes((192, 168, 0, 255))))
    Total = sum(struct.unpack('>10H', Ip))
    Total = (Total & 65535) + (Total >> 16)
    Total = (Total & 65535) + (Total >> 16)
    Ip[10:12] = struct.pack('>H', Total ^ 65535)
    Body = bytes.fromhex('ffffffffffff0011223344550800') + Ip + struct.pack('>4H', 8080, 8080, 36, 0) + Payload()
    return b'\x55' * 7 + b'\xd5' + Body + struct.pack('<I', zlib.crc32(Body))


def RepairCrc(Raw):
    Raw[-4:] = struct.pack('<I', zlib.crc32(Raw[8:-4]))
    return Raw


class TestPackets(unittest.TestCase):
    def test_console_decode(self):
        Raw = b'LOG1' + struct.pack('>I', 7) + bytes((3, 0, 0, 0)) + b'Hi\n' + bytes(13)
        self.assertEqual(Checker.DecodeConsole(Raw), (7, b'Hi\n'))
        Full = Raw[:8] + bytes((16, 0, 0, 0)) + b'1234567890abcdef'
        self.assertEqual(Checker.DecodeConsole(Full)[1], b'1234567890abcdef')

    def test_console_format(self):
        Raw = b'LOG1' + struct.pack('>I', 7) + bytes((3, 0, 0, 0)) + b'Hi\n' + bytes(13)
        for Bad in (Raw[:-1], b'BAD!' + Raw[4:], Raw[:8]+bytes((0,))+Raw[9:],
                    Raw[:8]+bytes((17,))+Raw[9:], Raw[:9]+bytes((1,))+Raw[10:], Raw[:-1]+b'X'):
            with self.subTest(Payload=Bad), self.assertRaises(ValueError):
                Checker.DecodeConsole(Bad)

    def test_mixed_console_frame(self):
        Raw = bytearray(Packet())
        Raw[50:78] = b'LOG1' + struct.pack('>I', 1) + bytes((3, 0, 0, 0)) + b'Hi\n' + bytes(13)
        Raw = RepairCrc(Raw)
        self.assertIsNone(Checker.CheckPacket(Raw, AllowConsole=True))
        with self.assertRaises(ValueError):
            Checker.CheckPacket(Raw)

    def test_signed_samples(self):
        Frame, Mask, Saturated, Samples = Checker.DecodePayload(Payload())
        self.assertEqual((Frame, Mask, Saturated), (0xffffffff, 255, 129))
        self.assertEqual(Samples, (-32768, 32767, -1, 0, 1, -12345, 12345, 42))

    def test_payload_format(self):
        for Bad in (Payload()[:-1], b'BAD!' + Payload()[4:], Payload()[:10] + b'\0\1' + Payload()[12:]):
            with self.subTest(Payload=Bad):
                with self.assertRaises(ValueError):
                    Checker.DecodePayload(Bad)

    def test_complete_frame(self):
        self.assertEqual(Checker.CheckPacket(Packet()), Checker.DecodePayload(Payload()))

    def test_crc_failure(self):
        Bad = bytearray(Packet())
        Bad[65] ^= 1
        with self.assertRaisesRegex(ValueError, 'CRC32'):
            Checker.CheckPacket(Bad)

    def test_ip_checksum_failure(self):
        Bad = bytearray(Packet())
        Bad[23] ^= 1
        with self.assertRaisesRegex(ValueError, 'IPv4'):
            Checker.CheckPacket(RepairCrc(Bad))

    def test_udp_header_failure(self):
        Bad = bytearray(Packet())
        Bad[45] ^= 1
        with self.assertRaisesRegex(ValueError, 'UDP'):
            Checker.CheckPacket(RepairCrc(Bad))

    def test_destination_failure(self):
        with self.assertRaisesRegex(ValueError, 'MAC'):
            Checker.CheckPacket(Packet(), DestinationMac='02:00:00:00:00:01')

    def test_golden_mismatch(self):
        with tempfile.TemporaryDirectory() as Directory:
            Capture = Path(Directory) / 'Capture.txt'
            Golden = Path(Directory) / 'Golden.csv'
            Capture.write_text(Packet().hex() + '\n')
            Golden.write_text('4294967295,255,129,-32768,32767,-1,0,1,-12345,12345,43\n')
            Result = subprocess.run([sys.executable, str(Path(__file__).with_name('CheckPackets.py')),
                                     str(Capture), '--golden', str(Golden)], capture_output=True, text=True)
            self.assertEqual(Result.returncode, 1)
            self.assertIn('differs from independent FIR model', Result.stderr)


if __name__ == '__main__':
    unittest.main(verbosity=2)
