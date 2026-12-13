#!/usr/bin/env python3
"""命令程序的主机验证：解析、配置事务、重复请求、文本收包和丢包重试。"""
import importlib.util
from pathlib import Path
import socket
import struct
import subprocess
import unittest

Root = Path(__file__).resolve().parents[4]
Spec = importlib.util.spec_from_file_location('ControlClient', Root/'tools/application/ControlClient.py')
Control = importlib.util.module_from_spec(Spec)
Spec.loader.exec_module(Control)


def Packet(Sequence, Text):
    Text = Text.encode('ascii')
    return b'LOG1' + struct.pack('!IB3x', Sequence, len(Text)) + Text.ljust(16, b'\0')


class FakeSocket:
    def __init__(self, Items):
        self.Items = list(Items)
        self.Sent = []
    def sendto(self, Data, Peer):
        self.Sent.append((Data, Peer))
    def settimeout(self, Timeout):
        pass
    def recvfrom(self, Size):
        Item = self.Items.pop(0) if self.Items else socket.timeout()
        if isinstance(Item, Exception):
            raise Item
        return Item, ('192.168.0.4', 8080)


def Client(Items):
    Result = Control.ControlClient.__new__(Control.ControlClient)
    Result.Socket = FakeSocket(Items)
    Result.Target = ('192.168.0.255', 8081)
    Result.Source = '192.168.0.4'
    Result.Timeout = .01
    Result.Retries = 2
    Result.Lines = Control.LogLines()
    Result.Next = 1
    Result.Pending = None
    return Result


class ControlTests(unittest.TestCase):
    def test_lines(self):
        Lines = Control.LogLines()
        self.assertEqual(Lines.Feed(Packet(0, '@1 OK ')), [])
        self.assertEqual(Lines.Feed(Packet(1, 'done\n')), ['@1 OK done'])
        self.assertEqual(Lines.Feed(b'FIR1'+bytes(24)), [])

    def test_format(self):
        Lines = Control.LogLines()
        self.assertEqual(Lines.Feed(Packet(0, 'one\n')[:-1]), [])
        Bad = bytearray(Packet(0, 'one\n')); Bad[9] = 1
        self.assertEqual(Lines.Feed(bytes(Bad)), [])
        Bad = bytearray(Packet(0, 'one\n')); Bad[-1] = 1
        self.assertEqual(Lines.Feed(bytes(Bad)), [])

    def test_gap(self):
        Lines = Control.LogLines()
        Lines.Feed(Packet(0, '@1 OK '))
        self.assertEqual(Lines.Feed(Packet(2, 'tail\n')), ['tail'])
        self.assertEqual(Lines.Feed(Packet(3, '@1 OK full\n')), ['@1 OK full'])

    def test_duplicate_and_order(self):
        Lines = Control.LogLines()
        self.assertEqual(Lines.Feed(Packet(7, 'first\n')), ['first'])
        self.assertEqual(Lines.Feed(Packet(7, 'first\n')), [])
        self.assertEqual(Lines.Feed(Packet(6, 'old\n')), [])
        self.assertEqual(Lines.Feed(Packet(8, 'next\n')), ['next'])

    def test_wrap(self):
        Lines = Control.LogLines()
        Lines.Feed(Packet(0xffffffff, 'a'))
        self.assertEqual(Lines.Feed(Packet(0, '\n')), ['a'])

    def test_retry(self):
        Device = Client([socket.timeout(), Packet(10, '@1 OK pass\n')])
        self.assertEqual(Device.Command('*IDN?'), 'OK pass')
        self.assertEqual(len(Device.Socket.Sent), 2)
        self.assertEqual(Device.Socket.Sent[0], Device.Socket.Sent[1])

    def test_unknown_result(self):
        Device = Client([])
        with self.assertRaises(TimeoutError): Device.Command('*RST')
        with self.assertRaises(RuntimeError): Device.Command('ACQ:START')
        self.assertEqual(Device.Next, 1)
        self.assertEqual(Device.Pending, '*RST')

    def test_input_limits(self):
        Device = Client([])
        with self.assertRaises(ValueError): Device.Command('*RST\nACQ:START')
        self.assertEqual(Device.Socket.Sent, [])
        self.assertIsNone(Device.Pending)
        Device.Socket.Items = [Packet(1, '@1 OK valid\n')]
        self.assertEqual(Device.Command('*IDN?'), 'OK valid')
        Device = Client([])
        with self.assertRaises(ValueError): Device.Command('X'*192)
        self.assertEqual(Device.Socket.Sent, [])

    def test_upload(self):
        Device = Client([])
        Calls = []
        def Command(Text):
            Calls.append(Text)
            if Text.startswith('FIR:COEF?'):
                Count = int(Text.rsplit(',', 1)[1])
                return 'OK ' + ','.join(['100']*Count)
            return 'OK'
        Device.Command = Command
        self.assertEqual(Device.LoadCoefficients(0, 1, [100]*10), 'OK')
        self.assertEqual(Calls[:3], ['ACQ:STOP','CONF:BEGIN','FIR:SEGM 0,1'])
        self.assertEqual(Calls[-2:], ['CONF:COMMIT','FIR:COEF? 0,0,10'])
        Calls.clear()
        self.assertEqual(Device.LoadCoefficients(0, 31, [100]*82), 'OK')
        self.assertIn('FIR:COEF 0,80,100,100', Calls)
        self.assertEqual(Calls[-1], 'FIR:COEF? 0,80,2')
        with self.assertRaises(ValueError): Device.LoadCoefficients(0, 31, [100]*81)
        with self.assertRaises(ValueError): Device.LoadCoefficients(4, 8, [0]*40)
        with self.assertRaises(ValueError): Device.LoadCoefficients(0, 1, [32768]*10)

    def test_native_firmware(self):
        Output = Root/'workspace/application/host/TestInstrument'
        Output.parent.mkdir(parents=True, exist_ok=True)
        Sources = [Root/'tools/verify/host/application/TestInstrument.c']
        Sources += [Root/'software/application/console'/Name for Name in ('CommandText.c','FirConfig.c','Instrument.c')]
        subprocess.run(['gcc','-std=c11','-Wall','-Wextra','-Werror','-fsanitize=undefined',
                        '-I'+str(Root/'software/application/console'),'-I'+str(Root/'software/application/drivers'),
                        *map(str,Sources),'-o',str(Output)],check=True,capture_output=True,text=True)
        Result = subprocess.run([str(Output)],check=True,capture_output=True,text=True)
        self.assertIn('PASS INSTRUMENT', Result.stdout)
        self.assertEqual(Result.stderr, '')


if __name__ == '__main__':
    unittest.main(verbosity=2)
