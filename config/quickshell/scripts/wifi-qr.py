#!/usr/bin/env python3
"""Wi-Fi QR encoder for the Internet page.

The shell asks this one-shot helper for the QR matrix of the network it is
connected to and paints that matrix itself, so no image decoder, no extra
package and no file on disk are involved:

    wifi-qr.py encode            # Wi-Fi payload, JSON on stdin
    wifi-qr.py text "<payload>"  # any payload (tests and debugging)

`encode` reads one JSON line from stdin:

    {"ssid": "...", "password": "...", "security": "WPA|WEP|nopass",
     "hidden": false}

and builds the de-facto Wi-Fi format Android and iOS cameras understand:

    WIFI:T:WPA;S:<ssid>;P:<password>;H:true;;

`text` skips that step and encodes its argument as it is.

One line, not a whole stream: the shell writes the request into the helper's
stdin and this reads until the newline, because Quickshell 0.3.2 can write to a
child but cannot close its stdin. The password travels through the pipe instead
of argv or the environment, so it is never visible in `ps`.

Both print one JSON object:

    {"ok": true, "version": 4, "ecc": "M", "mask": 3, "size": 33,
     "matrix": ["1010101...", ...]}

`matrix` holds one string per row with `1` for a dark module and no quiet
zone; the renderer adds the four-module margin. The password is deliberately
never echoed back: the caller already has it, and the answer only has to
carry pixels. Failures print `{"ok": false, "error": "..."}` and exit 1.

The encoder itself is a byte-mode QR implementation (versions 1-40, error
correction L/M/Q/H, automatic mask selection by the standard penalty rules)
written against the ISO/IEC 18004 layout using only the standard library.
"""

import argparse
import json
import sys

# Error correction levels, in the order the capacity tables below use.
ECL_ORDER = {"L": 0, "M": 1, "Q": 2, "H": 3}
# The two bits the format information carries for each level.
ECL_FORMAT_BITS = {"L": 1, "M": 0, "Q": 3, "H": 2}

# Error correction codewords per block, indexed by level then version.
# Index 0 is padding so the version number can be used directly.
ECC_CODEWORDS_PER_BLOCK = (
    (-1, 7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28,
     30, 28, 28, 28, 28, 30, 30, 26, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30,
     30, 30, 30, 30, 30),
    (-1, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28,
     26, 26, 26, 26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28,
     28, 28, 28, 28, 28),
    (-1, 13, 22, 18, 26, 18, 24, 18, 22, 20, 24, 28, 26, 24, 20, 30, 24, 28,
     28, 26, 30, 28, 30, 30, 30, 30, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30,
     30, 30, 30, 30, 30),
    (-1, 17, 28, 22, 16, 22, 28, 26, 26, 24, 28, 24, 28, 22, 24, 24, 30, 28,
     28, 26, 28, 30, 24, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30,
     30, 30, 30, 30, 30),
)

# Number of error correction blocks, indexed by level then version.
NUM_ECC_BLOCKS = (
    (-1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7, 8, 8, 9, 9,
     10, 12, 12, 12, 13, 14, 15, 16, 17, 18, 19, 19, 20, 21, 22, 24, 25),
    (-1, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, 17,
     17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47,
     49),
    (-1, 1, 1, 2, 2, 4, 4, 6, 6, 8, 8, 8, 10, 12, 16, 12, 17, 16, 18, 21, 20,
     23, 23, 25, 27, 29, 34, 34, 35, 38, 40, 43, 45, 48, 51, 53, 56, 59, 62,
     65, 68),
    (-1, 1, 1, 2, 4, 4, 4, 5, 6, 8, 8, 11, 11, 16, 16, 18, 16, 19, 21, 25, 25,
     25, 34, 30, 32, 35, 37, 40, 42, 45, 48, 51, 54, 57, 60, 63, 66, 70, 74,
     77, 81),
)

# Mask patterns, (x, y) = (column, row).
MASKS = (
    lambda x, y: (x + y) % 2 == 0,
    lambda x, y: y % 2 == 0,
    lambda x, y: x % 3 == 0,
    lambda x, y: (x + y) % 3 == 0,
    lambda x, y: (x // 3 + y // 2) % 2 == 0,
    lambda x, y: x * y % 2 + x * y % 3 == 0,
    lambda x, y: (x * y % 2 + x * y % 3) % 2 == 0,
    lambda x, y: ((x + y) % 2 + x * y % 3) % 2 == 0,
)


def fail(message):
    print(json.dumps({"ok": False, "error": message}, ensure_ascii=True))
    return 1


def wifi_payload(ssid, password, security="WPA", hidden=False):
    """Build the `WIFI:` payload; backslash-escape the reserved characters."""
    def escape(value):
        out = []
        for ch in value:
            if ch in '\\;,:"':
                out.append("\\")
            out.append(ch)
        return "".join(out)

    parts = ["WIFI:", "T:", security, ";", "S:", escape(ssid), ";"]
    if security != "nopass" and password:
        parts += ["P:", escape(password), ";"]
    if hidden:
        parts += ["H:true;"]
    parts.append(";")
    return "".join(parts)


def num_raw_data_modules(version):
    """Modules available for data + ECC, i.e. without function patterns."""
    result = (16 * version + 128) * version + 64
    if version >= 2:
        align = version // 7 + 2
        result -= (25 * align - 10) * align - 55
        if version >= 7:
            result -= 36
    return result


def num_data_codewords(version, ecl):
    level = ECL_ORDER[ecl]
    return (num_raw_data_modules(version) // 8
            - ECC_CODEWORDS_PER_BLOCK[level][version]
            * NUM_ECC_BLOCKS[level][version])


def alignment_positions(version):
    if version == 1:
        return []
    count = version // 7 + 2
    step = 26 if version == 32 else (version * 4 + count * 2 + 1) // (count * 2 - 2) * 2
    pos = version * 4 + 10  # size - 7
    result = [6]
    while len(result) < count:
        result.insert(1, pos)
        pos -= step
    return result


def int_bits(value, length):
    return [(value >> i) & 1 == 1 for i in reversed(range(length))]


# ── Reed-Solomon over GF(256), primitive polynomial 0x11D ────────────────────
def rs_multiply(x, y):
    z = 0
    for i in reversed(range(8)):
        z = (z << 1) ^ ((z >> 7) * 0x11D)
        z ^= ((y >> i) & 1) * x
    return z & 0xFF


def rs_divisor(degree):
    result = bytearray([0] * (degree - 1) + [1])
    root = 1
    for _ in range(degree):
        for j in range(degree):
            result[j] = rs_multiply(result[j], root)
            if j + 1 < degree:
                result[j] ^= result[j + 1]
        root = rs_multiply(root, 0x02)
    return result


def rs_remainder(data, divisor):
    result = bytearray(len(divisor))
    for byte in data:
        factor = byte ^ result[0]
        del result[0]
        result.append(0)
        for i, coefficient in enumerate(divisor):
            result[i] ^= rs_multiply(coefficient, factor)
    return result


class QrCode:
    """One QR symbol: function patterns, codewords, masking and penalties."""

    def __init__(self, version, ecl):
        self.version = version
        self.ecl = ecl
        self.size = version * 4 + 17
        self.modules = [[False] * self.size for _ in range(self.size)]
        self.is_function = [[False] * self.size for _ in range(self.size)]
        self._draw_function_patterns()

    # ── module helpers ──────────────────────────────────────────────────────
    def set_function(self, x, y, dark):
        self.modules[y][x] = dark
        self.is_function[y][x] = True

    def set_module(self, x, y, dark):
        self.modules[y][x] = dark

    def _draw_function_patterns(self):
        size = self.size
        for i in range(size):
            self.set_function(6, i, i % 2 == 0)
            self.set_function(i, 6, i % 2 == 0)
        # Finder patterns plus their separators: dark for distance 0, 1, 3.
        for cx, cy in ((3, 3), (size - 4, 3), (3, size - 4)):
            for dy in range(-4, 5):
                for dx in range(-4, 5):
                    x, y = cx + dx, cy + dy
                    if 0 <= x < size and 0 <= y < size:
                        distance = max(abs(dx), abs(dy))
                        self.set_function(x, y, distance not in (2, 4))
        # Alignment patterns, skipping the three finder corners.
        positions = alignment_positions(self.version)
        last = len(positions) - 1
        for i, px in enumerate(positions):
            for j, py in enumerate(positions):
                if (i, j) in ((0, 0), (0, last), (last, 0)):
                    continue
                for dy in range(-2, 3):
                    for dx in range(-2, 3):
                        self.set_function(px + dx, py + dy,
                                          max(abs(dx), abs(dy)) != 1)
        # Reserve the format areas with a dummy value; the real bits follow
        # once the mask is known.
        self._draw_format_bits(0)
        self._draw_version()

    def _draw_format_bits(self, mask):
        data = ECL_FORMAT_BITS[self.ecl] << 3 | mask
        rem = data
        for _ in range(10):
            rem = (rem << 1) ^ ((rem >> 9) * 0x537)
        bits = (data << 10 | rem) ^ 0x5412

        def bit(i):
            return (bits >> i) & 1 == 1

        for i in range(6):
            self.set_function(8, i, bit(i))
        self.set_function(8, 7, bit(6))
        self.set_function(8, 8, bit(7))
        self.set_function(7, 8, bit(8))
        for i in range(9, 15):
            self.set_function(14 - i, 8, bit(i))
        for i in range(8):
            self.set_function(self.size - 1 - i, 8, bit(i))
        for i in range(8, 15):
            self.set_function(8, self.size - 15 + i, bit(i))
        self.set_function(8, self.size - 8, True)

    def _draw_version(self):
        if self.version < 7:
            return
        rem = self.version
        for _ in range(12):
            rem = (rem << 1) ^ ((rem >> 11) * 0x1F25)
        bits = self.version << 12 | rem
        for i in range(18):
            dark = (bits >> i) & 1 == 1
            a = self.size - 11 + i % 3
            b = i // 3
            self.set_function(a, b, dark)
            self.set_function(b, a, dark)

    def _draw_codewords(self, codewords):
        size = self.size
        i = 0
        total_bits = len(codewords) * 8
        right = size - 1
        while right >= 1:
            if right == 6:
                right = 5
            for vert in range(size):
                for j in range(2):
                    x = right - j
                    upward = ((right + 1) & 2) == 0
                    y = (size - 1 - vert) if upward else vert
                    if not self.is_function[y][x] and i < total_bits:
                        byte = codewords[i >> 3]
                        dark = (byte >> (7 - (i & 7))) & 1 == 1
                        self.set_module(x, y, dark)
                        i += 1
            right -= 2

    def _apply_mask(self, mask):
        pattern = MASKS[mask]
        for y in range(self.size):
            for x in range(self.size):
                if not self.is_function[y][x] and pattern(x, y):
                    self.modules[y][x] = not self.modules[y][x]

    def _penalty(self):
        size = self.size
        result = 0
        # Runs of five or more identical modules in a row or column.
        for y in range(size):
            run_color = False
            run = 0
            for x in range(size):
                if self.modules[y][x] == run_color:
                    run += 1
                    if run == 5:
                        result += 3
                    elif run > 5:
                        result += 1
                else:
                    run_color = self.modules[y][x]
                    run = 1
        for x in range(size):
            run_color = False
            run = 0
            for y in range(size):
                if self.modules[y][x] == run_color:
                    run += 1
                    if run == 5:
                        result += 3
                    elif run > 5:
                        result += 1
                else:
                    run_color = self.modules[y][x]
                    run = 1
        # 2×2 blocks of one colour.
        for y in range(size - 1):
            for x in range(size - 1):
                color = self.modules[y][x]
                if (color == self.modules[y][x + 1]
                        == self.modules[y + 1][x] == self.modules[y + 1][x + 1]):
                    result += 3
        # Finder-like 1:1:3:1:1 patterns.
        for y in range(size):
            for x in range(size - 6):
                if (self.modules[y][x] and not self.modules[y][x + 1]
                        and self.modules[y][x + 2] and self.modules[y][x + 3]
                        and self.modules[y][x + 4] and not self.modules[y][x + 5]
                        and self.modules[y][x + 6]):
                    result += 40
        for x in range(size):
            for y in range(size - 6):
                if (self.modules[y][x] and not self.modules[y + 1][x]
                        and self.modules[y + 2][x] and self.modules[y + 3][x]
                        and self.modules[y + 4][x] and not self.modules[y + 5][x]
                        and self.modules[y + 6][x]):
                    result += 40
        # Dark/light balance.
        dark = sum(row.count(True) for row in self.modules)
        total = size * size
        k = (abs(dark * 20 - total * 10) + total - 1) // total - 1
        return result + k * 10

    def _add_ecc_and_interleave(self, data):
        level = ECL_ORDER[self.ecl]
        blocks_count = NUM_ECC_BLOCKS[level][self.version]
        ecc_len = ECC_CODEWORDS_PER_BLOCK[level][self.version]
        raw_codewords = num_raw_data_modules(self.version) // 8
        short_blocks = blocks_count - raw_codewords % blocks_count
        short_len = raw_codewords // blocks_count

        divisor = rs_divisor(ecc_len)
        blocks = []
        offset = 0
        for i in range(blocks_count):
            length = short_len - ecc_len + (0 if i < short_blocks else 1)
            chunk = bytearray(data[offset:offset + length])
            offset += length
            ecc = rs_remainder(chunk, divisor)
            if i < short_blocks:
                chunk.append(0)  # padding, skipped while interleaving
            blocks.append((chunk, ecc))

        result = bytearray()
        for i in range(len(blocks[0][0])):
            for j, (chunk, _) in enumerate(blocks):
                if i != short_len - ecc_len or j >= short_blocks:
                    result.append(chunk[i])
        for i in range(ecc_len):
            for _, ecc in blocks:
                result.append(ecc[i])
        return result

    def _encode_bits(self, bits):
        capacity = num_data_codewords(self.version, self.ecl) * 8
        bits = bits + [False] * min(4, capacity - len(bits))
        bits += [False] * ((8 - len(bits) % 8) % 8)
        pad = 0xEC
        while len(bits) < capacity:
            bits += int_bits(pad, 8)
            pad ^= 0xEC ^ 0x11
        data = bytearray()
        for i in range(0, len(bits), 8):
            value = 0
            for bit in bits[i:i + 8]:
                value = (value << 1) | (1 if bit else 0)
            data.append(value)
        return data

    def encode(self, payload, mask=None):
        data = payload.encode("utf-8")
        bits = int_bits(0b0100, 4)  # byte mode
        bits += int_bits(len(data), 8 if self.version <= 9 else 16)
        for byte in data:
            bits += int_bits(byte, 8)
        codewords = self._add_ecc_and_interleave(self._encode_bits(bits))
        self._draw_codewords(codewords)

        if mask is None:
            best = 0
            best_penalty = None
            for candidate in range(8):
                self._apply_mask(candidate)
                self._draw_format_bits(candidate)
                penalty = self._penalty()
                if best_penalty is None or penalty < best_penalty:
                    best, best_penalty = candidate, penalty
                self._apply_mask(candidate)
            mask = best
        self._apply_mask(mask)
        self._draw_format_bits(mask)
        return mask


def choose_version(payload, ecl):
    data_len = len(payload.encode("utf-8"))
    for version in range(1, 41):
        count_bits = 8 if version <= 9 else 16
        needed = 4 + count_bits + data_len * 8
        if needed <= num_data_codewords(version, ecl) * 8:
            return version
    raise ValueError(f"payload too long for a QR code ({data_len} bytes)")


def render(payload, ecl="M", mask=None):
    version = choose_version(payload, ecl)
    code = QrCode(version, ecl)
    chosen = code.encode(payload, mask)
    return {
        "ok": True,
        "version": version,
        "ecc": ecl,
        "mask": chosen,
        "size": code.size,
        "matrix": ["".join("1" if dark else "0" for dark in row)
                   for row in code.modules],
    }


def main(argv):
    parser = argparse.ArgumentParser(
        description="Encode a Wi-Fi join payload as a QR matrix (JSON).")
    sub = parser.add_subparsers(dest="command", required=True)

    encode = sub.add_parser("encode", help="Wi-Fi payload as JSON on stdin")
    encode.add_argument("--ecc", default="M", choices=sorted(ECL_ORDER))
    encode.add_argument("--mask", default="auto", choices=["auto"] + [str(i) for i in range(8)])

    text = sub.add_parser("text", help="encode a raw payload")
    text.add_argument("payload")
    text.add_argument("--ecc", default="M", choices=sorted(ECL_ORDER))
    text.add_argument("--mask", default="auto", choices=["auto"] + [str(i) for i in range(8)])

    args = parser.parse_args(argv)
    mask = None if args.mask == "auto" else int(args.mask)

    if args.command == "text":
        payload = args.payload
    else:
        try:
            request = json.loads(sys.stdin.buffer.readline().decode("utf-8"))
        except (ValueError, UnicodeDecodeError) as exc:
            return fail(f"invalid request: {exc}")
        if not isinstance(request, dict):
            return fail("request must be a JSON object")
        ssid = request.get("ssid")
        if not isinstance(ssid, str) or not ssid:
            return fail("ssid is required")
        password = request.get("password") or ""
        security = request.get("security") or "WPA"
        if security not in ("WPA", "WEP", "nopass"):
            return fail(f"unsupported security type: {security}")
        if security != "nopass" and not password:
            return fail("a password is required for this network")
        payload = wifi_payload(ssid, password, security, bool(request.get("hidden")))

    try:
        result = render(payload, args.ecc, mask)
    except ValueError as exc:
        return fail(str(exc))
    print(json.dumps(result, ensure_ascii=True))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
