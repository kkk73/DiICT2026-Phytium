#!/usr/bin/env python3
"""检查 GMII 抓取文件的包头、长度、IP 校验和、Ethernet FCS 和八路结果。"""
import argparse
import csv
import ipaddress
from pathlib import Path
import struct
import zlib


def DecodePayload(Payload):
    if len(Payload) != 28 or Payload[:4] != b'FIR1':
        raise ValueError('Expected 28-byte FIR1 payload')
    Frame = int.from_bytes(Payload[4:8], 'big')
    Channels, Saturated = Payload[8:10]
    if Payload[10:12] != b'\0\0':
        raise ValueError('Reserved bytes are nonzero')
    Samples = struct.unpack('>8h', Payload[12:])
    return Frame, Channels, Saturated, Samples


def DecodeConsole(Payload):
    if len(Payload)!=28 or Payload[:4]!=b'LOG1' or not 1<=Payload[8]<=16 or Payload[9:12]!=b'\0\0\0':
        raise ValueError('Invalid LOG1 payload')
    Length=Payload[8]
    if any(Payload[12+Length:]):
        raise ValueError('LOG1 padding must be zero')
    return int.from_bytes(Payload[4:8],'big'),Payload[12:12+Length]


def CheckPacket(Raw, DestinationIp='192.168.0.255', DestinationMac='ff:ff:ff:ff:ff:ff', AllowConsole=False):
    if len(Raw) != 82 or Raw[:8] != b'\x55' * 7 + b'\xd5':
        raise ValueError('Incorrect preamble or frame length')
    Frame = Raw[8:]
    if Frame[:6] != bytes.fromhex(DestinationMac.replace(':', '')) or Frame[6:12] != bytes.fromhex('001122334455'):
        raise ValueError('Incorrect destination/source MAC')
    if int.from_bytes(Frame[-4:], 'little') != zlib.crc32(Frame[:-4]):
        raise ValueError('Ethernet CRC32 mismatch')
    if Frame[12:14] != b'\x08\x00':
        raise ValueError('Expected IPv4 EtherType')
    Ip = Frame[14:34]
    Words = struct.unpack('>10H', Ip)
    Total = sum(Words)
    while Total >> 16:
        Total = (Total & 65535) + (Total >> 16)
    if Total != 65535 or Ip[0] != 0x45 or Ip[9] != 17:
        raise ValueError('Incorrect IPv4 header/checksum')
    if int.from_bytes(Ip[2:4], 'big') != 56:
        raise ValueError('Incorrect IPv4 total length')
    if Ip[12:16] != ipaddress.IPv4Address('192.168.0.4').packed or Ip[16:20] != ipaddress.IPv4Address(DestinationIp).packed:
        raise ValueError('Incorrect source/destination IP')
    SourcePort, DestinationPort, Length, Checksum = struct.unpack('>4H', Frame[34:42])
    if (SourcePort, DestinationPort, Length, Checksum) != (8080, 8080, 36, 0):
        raise ValueError('Incorrect UDP header')
    if AllowConsole and Frame[42:46]==b'LOG1':
        DecodeConsole(Frame[42:-4])
        return None
    return DecodePayload(Frame[42:-4])


def Main():
    Parser = argparse.ArgumentParser(description=__doc__)
    Parser.add_argument('capture', type=Path)
    Parser.add_argument('--golden', type=Path)
    Parser.add_argument('--destination-ip', default='192.168.0.255')
    Parser.add_argument('--destination-mac', default='ff:ff:ff:ff:ff:ff')
    Parser.add_argument('--allow-console',action='store_true')
    Parser.add_argument('--expect-console',type=int)
    Arguments = Parser.parse_args()
    try:
        Packets = [CheckPacket(bytes.fromhex(Line), Arguments.destination_ip, Arguments.destination_mac,Arguments.allow_console)
                   for Line in Arguments.capture.read_text().splitlines() if Line.strip()]
        Logs=Packets.count(None)
        if Arguments.expect_console is not None and Logs!=Arguments.expect_console: raise ValueError('console count mismatch')
        Packets=[Packet for Packet in Packets if Packet is not None]
        if not Packets:
            raise ValueError('No captured packets')
        if Arguments.golden:
            with Arguments.golden.open() as Input:
                Expected = [tuple(map(int, Row)) for Row in csv.reader(Input)]
            if len(Expected) != len(Packets):
                raise ValueError(f'Packet count {len(Packets)} != golden count {len(Expected)}')
            for Index, ((Frame, Channels, Saturated, Samples), Row) in enumerate(zip(Packets, Expected)):
                Actual = (Frame, *Samples) if len(Row) == 9 else (Frame, Channels, Saturated, *Samples)
                if Actual != Row or (len(Row) == 9 and (Channels != 255 or Saturated != 0)):
                    raise ValueError(f'Packet {Index}: output differs from independent FIR model')
        print(f'PACKET_CHECK PASS packets={len(Packets)} console={Logs} IPv4/UDP lengths, IPv4 checksum, zlib Ethernet CRC32, FIR1 payload')
    except (OSError, ValueError, struct.error) as Error:
        Parser.exit(1, f'PACKET_CHECK ERROR: {Error}\n')


if __name__ == '__main__':
    Main()
