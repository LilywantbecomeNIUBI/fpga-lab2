"""Application-level UART frames. Lab 1 simply echoes bytes, it does not ACK."""
import struct
from generated import soc as s


def crc8(data):
    value = 0
    for byte in data:
        value ^= byte
        for _ in range(8):
            value = ((value << 1) ^ (s.CRC_POLY if value & 128 else 0)) & 255
    return value


def encode(seq, cmd, word):
    body = struct.pack('<BBBI', s.SYNC, seq, cmd, word)
    return body + bytes([crc8(body)])


def encode_burst(seq, data):
    """Little-endian words, independent header and body CRCs."""
    if not data or len(data) % 4 or len(data) > 4*s.BURST_WORDS:
        raise ValueError('invalid burst length')
    return encode(seq,s.CMD_BURST,len(data)//4) + data + bytes([crc8(data)])


def decode(frame):
    if len(frame) != s.FRAME_BYTES or frame[0] != s.SYNC or crc8(frame[:-1]) != frame[-1]:
        raise ValueError('invalid length, sync or CRC')
    return struct.unpack('<BBI', frame[1:-1])


def transaction(port, seq, cmd, word=0):
    # A timeout retry must use the original sequence number (e.g. START).
    request = encode_burst(seq, word) if cmd == s.CMD_BURST else encode(seq, cmd, word)
    for _ in range(1 + s.RETRIES):
        if port.write(request) != len(request):
            raise IOError('short write')
        try:
            got, result, data = decode(port.read(s.FRAME_BYTES))
        except ValueError:
            continue
        if got != seq:
            continue
        if result == s.CMD_ACK:
            return data
        if result == s.CMD_NAK:
            raise IOError(f'device rejected command, code {data}')
    raise TimeoutError(f'no valid ACK for seq {seq}')
