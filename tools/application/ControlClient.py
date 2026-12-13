#!/usr/bin/env python3
"""通过UDP文本命令配置App FIR。与GUI共用时，应把本类接入GUI已有socket。"""
import argparse
import csv
from pathlib import Path
import socket
import struct
import time


def EncodeRequest(Sequence, Command):
    if not Command or any(ord(Byte) < 32 or ord(Byte) > 126 for Byte in Command):
        raise ValueError('One printable ASCII command per datagram')
    Payload = f'@{Sequence} {Command}\n'.encode('ascii')
    if len(Payload) > 192:
        raise ValueError('Maximum 192 bytes including request number and LF')
    return Payload


class LogLines:
    def __init__(self):
        self.Sequence = None
        self.Buffer = bytearray()

    def Feed(self, Payload):
        if len(Payload) != 28 or Payload[:4] != b'LOG1':
            return []
        Sequence = struct.unpack_from('!I', Payload, 4)[0]
        Length = Payload[8]
        if not 1 <= Length <= 16 or any(Payload[9:12]) or any(Payload[12 + Length:]):
            return []
        if self.Sequence is not None:
            Distance = (Sequence - self.Sequence) & 0xffffffff
            if Distance == 0 or Distance >= 0x80000000:
                return []
            if Distance != 1:
                self.Buffer.clear()
        self.Sequence = Sequence
        Lines = []
        for Byte in Payload[12:12 + Length]:
            if Byte == 10:
                if self.Buffer:
                    Lines.append(self.Buffer.decode('ascii', errors='replace').rstrip('\r'))
                self.Buffer.clear()
            elif len(self.Buffer) < 511:
                self.Buffer.append(Byte)
            else:
                self.Buffer.clear()
        return Lines


class ControlClient:
    def __init__(self, Target='192.168.0.255', Port=8081, Bind='', Listen=8080,
                 Source='192.168.0.4', Timeout=2.0, Retries=3):
        if Timeout <= 0 or Retries < 1:
            raise ValueError('Timeout and retries must be positive')
        self.Socket = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.Socket.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        self.Socket.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4 * 1024 * 1024)
        try:
            self.Socket.bind((Bind, Listen))
        except OSError:
            self.Socket.close()
            raise
        self.Target = (Target, Port)
        self.Source = Source
        self.Timeout = Timeout
        self.Retries = Retries
        self.Lines = LogLines()
        self.Next = None
        self.Pending = None

    def Close(self):
        self.Socket.close()

    def Exchange(self, Sequence, Command):
        Payload = EncodeRequest(Sequence, Command)
        Prefix = f'@{Sequence} '
        for _ in range(self.Retries):
            self.Socket.sendto(Payload, self.Target)
            Deadline = time.monotonic() + self.Timeout
            while time.monotonic() < Deadline:
                self.Socket.settimeout(max(0.001, Deadline - time.monotonic()))
                try:
                    Data, Peer = self.Socket.recvfrom(2048)
                except socket.timeout:
                    break
                if self.Source and Peer[0] != self.Source:
                    continue
                for Line in self.Lines.Feed(Data):
                    if Line.startswith(Prefix):
                        return Line[len(Prefix):]
        raise TimeoutError('No complete response; execution result unknown. Retry the SAME request, then query status.')

    def Synchronize(self):
        if self.Pending:
            raise RuntimeError('An unresolved request exists; retry it before synchronizing')
        Reply = self.Exchange(0, 'SYST:SEQ?')
        if not Reply.startswith('OK '):
            raise RuntimeError(Reply)
        Last = int(Reply[3:])
        if not 0 <= Last < 2147483647:
            raise RuntimeError('Request numbers exhausted; restart the CPU and begin a new session')
        self.Next = Last + 1

    def Command(self, Command):
        if self.Pending is not None and self.Pending != Command:
            raise RuntimeError('Previous result is unknown; retry the same command first')
        EncodeRequest(1, Command)
        if self.Next is None:
            self.Synchronize()
        if self.Next > 2147483647:
            raise RuntimeError('Request numbers exhausted; restart the CPU')
        EncodeRequest(self.Next, Command)
        self.Pending = Command
        Reply = self.Exchange(self.Next, Command)
        self.Next += 1
        self.Pending = None
        if Reply.startswith('ERR '):
            raise RuntimeError(Reply)
        return Reply

    def LoadCoefficients(self, Channel, Segments, Coefficients):
        Length = sum(Taps for Bit, Taps in enumerate((10, 10, 20, 40, 2)) if Segments & (1 << Bit))
        if not 0 <= Channel < 8 or not 1 <= Segments <= 31 or (Channel >= 4 and Segments & 24):
            raise ValueError('Invalid channel or segment combination')
        if len(Coefficients) != Length or any(not -32768 <= Value <= 32767 for Value in Coefficients):
            raise ValueError(f'Expected {Length} signed Q1.15 integer coefficients')
        self.Command('ACQ:STOP')
        self.Command('CONF:BEGIN')
        self.Command(f'FIR:SEGM {Channel},{Segments}')
        for Offset in range(0, Length, 16):
            Values = ','.join(map(str, Coefficients[Offset:Offset + 16]))
            self.Command(f'FIR:COEF {Channel},{Offset},{Values}')
        Reply = self.Command('CONF:COMMIT')
        for Offset in range(0, Length, 16):
            Count = min(16, Length - Offset)
            Readback = self.Command(f'FIR:COEF? {Channel},{Offset},{Count}')
            Expected = 'OK ' + ','.join(map(str, Coefficients[Offset:Offset + Count]))
            if Readback != Expected:
                raise RuntimeError('Coefficient readback does not match; acquisition remains stopped')
        return Reply


def Main():
    Parser = argparse.ArgumentParser(description=__doc__)
    Parser.add_argument('--target', default='192.168.0.255')
    Parser.add_argument('--source', default='192.168.0.4')
    Parser.add_argument('--port', type=int, default=8081)
    Parser.add_argument('--listen', type=int, default=8080)
    Parser.add_argument('--bind', default='')
    Parser.add_argument('--timeout', type=float, default=2)
    Parser.add_argument('--retries', type=int, default=3)
    Parser.add_argument('--command', action='append', default=[])
    Parser.add_argument('--file', type=Path)
    Parser.add_argument('--coeff', type=Path, help='CSV: one row or column of signed Q1.15 integers, no header')
    Parser.add_argument('--channel', type=int, default=0)
    Parser.add_argument('--segments', type=int, default=31)
    Args = Parser.parse_args()
    Client = None
    try:
        Client = ControlClient(Args.target, Args.port, Args.bind, Args.listen, Args.source, Args.timeout, Args.retries)
        if Args.coeff:
            with Args.coeff.open(newline='') as Stream:
                Values = [int(Value.strip()) for Row in csv.reader(Stream) for Value in Row if Value.strip()]
            print(Client.LoadCoefficients(Args.channel, Args.segments, Values))
        Commands = Args.command
        if Args.file:
            Commands += [Line.strip() for Line in Args.file.read_text().splitlines() if Line.strip() and not Line.lstrip().startswith('#')]
        if Commands:
            for Command in Commands:
                print(Command, '=>', Client.Command(Command))
        elif not Args.coeff:
            print('App UDP console. Input a command; exit to quit. Stop the GUI before binding UDP8080.')
            while True:
                try:
                    Command = input('APP> ').strip()
                except EOFError:
                    break
                if Command.lower() in ('exit', 'quit'):
                    break
                if Command:
                    try:
                        print(Client.Command(Command))
                    except (RuntimeError, TimeoutError, ValueError) as Error:
                        print('ERROR:', Error)
    except (OSError, ValueError, RuntimeError, TimeoutError) as Error:
        Parser.exit(1, f'APP_CONTROL ERROR: {Error}\n')
    finally:
        if Client:
            Client.Close()


if __name__ == '__main__':
    Main()
