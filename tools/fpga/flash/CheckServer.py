#!/usr/bin/env python3
"""Check the requested TCP endpoint before Vivado enters its connection retry."""
import argparse
import socket
import sys
from urllib.parse import urlsplit


def ServerAddress(Url):
    Text = Url.strip()
    if Text.lower().startswith('tcp:'):
        Text = Text[4:]
    # Vivado2023.2会调用自带的Python3.8，不能使用3.9才加入的removeprefix。
    if Text.startswith('//'):
        Text = Text[2:]
    Parsed = urlsplit('tcp://' + Text)
    if not Parsed.hostname or Parsed.port is None or not 1 <= Parsed.port <= 65535:
        raise ValueError('expected hostname:port or TCP:hostname:port')
    if Parsed.username is not None or Parsed.path or Parsed.query or Parsed.fragment:
        raise ValueError('unexpected URL credentials, path, query or fragment')
    return Parsed.hostname, Parsed.port


def Main():
    Parser = argparse.ArgumentParser(description=__doc__)
    Parser.add_argument('server')
    Args = Parser.parse_args()
    try:
        Host, Port = ServerAddress(Args.server)
        with socket.create_connection((Host, Port), timeout=2):
            pass
        print(f'HW_SERVER_TCP_CHECK PASS host={Host} port={Port}')
        return 0
    except (OSError, ValueError) as Error:
        print(f'HW_SERVER_TCP_CHECK ERROR: {Args.server}: {Error}', file=sys.stderr)
        print('Start hw_server first; cs_server is not required. '
              'No Flash operation has started.', file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(Main())
