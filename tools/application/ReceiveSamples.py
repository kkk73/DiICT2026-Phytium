#!/usr/bin/env python3
"""接收 FPGA FIR1 UDP 数据，写出帧号、通道号、16-bit 结果和饱和标志。"""
import argparse
import csv
import importlib.util
from pathlib import Path
import socket
import sys


def Main():
    Parser = argparse.ArgumentParser(description=__doc__)
    Parser.add_argument('--port', type=int, default=8080)
    Parser.add_argument('--frames', type=int, default=1000)
    Parser.add_argument('--timeout', type=float, default=5)
    Parser.add_argument('--output', type=Path, default=Path('Samples.csv'))
    Arguments = Parser.parse_args()
    Helper = Path(__file__).resolve().parents[1] / 'verify/host/application/CheckPackets.py'
    Spec = importlib.util.spec_from_file_location('PacketDecoder', Helper)
    Decoder = importlib.util.module_from_spec(Spec)
    Spec.loader.exec_module(Decoder)
    Missing = 0
    Previous = None
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as Socket, Arguments.output.open('w', newline='') as Output:
            Socket.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4 * 1024 * 1024)
            Socket.bind(('', Arguments.port))
            Socket.settimeout(Arguments.timeout)
            Writer = csv.writer(Output)
            Writer.writerow(('Frame', 'Channel', 'Sample', 'Saturated'))
            Received = 0
            while Received < Arguments.frames:
                Payload, _ = Socket.recvfrom(2048)
                if Payload[:4] == b'LOG1':
                    Sequence, Text = Decoder.DecodeConsole(Payload)
                    print(Text.decode('utf-8', errors='replace'), end='', file=sys.stderr, flush=True)
                    continue
                Frame, Channels, Saturated, Samples = Decoder.DecodePayload(Payload)
                Received += 1
                if Previous is not None:
                    Distance = (Frame - Previous) & 0xffffffff
                    if Distance == 0 or Distance >= 0x80000000:
                        raise ValueError('Duplicate or out-of-order frame')
                    Missing += Distance - 1
                Previous = Frame
                for Channel, Sample in enumerate(Samples):
                    if Channels & (1 << Channel):
                        Writer.writerow((Frame, Channel, Sample, (Saturated >> Channel) & 1))
        print(f'UDP_RECEIVE frames={Arguments.frames} missing={Missing} output={Arguments.output}')
    except (OSError, ValueError) as Error:
        Parser.exit(1, f'UDP_RECEIVE ERROR: {Error}\n')


if __name__ == '__main__':
    Main()
