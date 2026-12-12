"""Read-only port inventory by default. Echo tests require explicit selection."""
import argparse
from pathlib import Path
from generated import soc

# Includes NUL, high-bit, sync, platform header, XON/XOFF and line endings.
PROBE = bytes([0, 255, 128, 127, 165, 85, 202, 3, 17, 19, 10, 13, 1, 254, 90, 170]) + bytes(range(112))


WEB_PROBE = PROBE + bytes(range(128, 256))


def packets(data=PROBE):
    for i in range(0, len(data), 8):
        yield data[i:i+8]


def verify_web(text):
    windows = [bytes.fromhex(line) for line in text.splitlines() if line.strip()]
    if len(windows) != 2 or any(len(w) != 128 for w in windows):
        raise ValueError('save two 128-byte HEX lines after packets 16 and 32')
    for i, (expected, got) in enumerate(zip(WEB_PROBE, b''.join(windows))):
        if expected != got:
            raise ValueError(f'packet {i//8+1} byte {i%8}: {got:02X} != {expected:02X}')


def echo(port):
    for i, chunk in enumerate(packets()):
        if port.write(chunk) != len(chunk):
            raise IOError('short write')
        response = port.read(len(chunk))
        if response != chunk:
            raise IOError(f'packet {i+1}: expected {chunk.hex()}, received {response.hex()}')
    if port.in_waiting:
        raise IOError('unexpected extra bytes')


if __name__ == '__main__':
    p = argparse.ArgumentParser()
    group = p.add_mutually_exclusive_group()
    group.add_argument('--hex', action='store_true', help='web console probe, one line per send')
    group.add_argument('--verify', type=Path, help='check two saved HEX windows')
    group.add_argument('--loop', action='store_true', help='pySerial software loop only')
    group.add_argument('--port', help='explicit raw application UART, lab 1 echo bit only')
    args = p.parse_args()
    if args.hex:
        for chunk in packets(WEB_PROBE):
            print(chunk.hex(' ').upper())
        raise SystemExit
    if args.verify:
        try:
            verify_web(args.verify.read_text('utf-8-sig'))
        except (ValueError, OSError) as e:
            p.error(str(e))
        print('Saved HEX windows: 256/256 bytes matched')
        raise SystemExit
    try:
        import serial
        from serial.tools import list_ports
    except ImportError:
        p.error('Install pyserial with python -m pip install -r requirements.txt')
    if not (args.loop or args.port):
        ports = sorted(list_ports.comports())
        for port in ports:
            print(port.device, port.description)
        print(f'{len(ports)} ports, none opened')
    else:
        try:
            opts = dict(baudrate=soc.UART_BAUD, timeout=soc.TIMEOUT_MS/1000, write_timeout=2)
            with (serial.serial_for_url('loop://', **opts) if args.loop
                  else serial.Serial(args.port, **opts)) as port:
                echo(port)
            print('Software loop' if args.loop else args.port, '128/128 bytes matched')
        except (OSError, ValueError) as e:
            p.error(str(e))
