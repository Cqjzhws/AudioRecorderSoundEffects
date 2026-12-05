#!/usr/bin/env python3
"""Generate an activation code for the SoundEffects inject.

Usage:
    python gen_license.py ABCD-EFGH

The device code is shown in the app's "激活" dialog. Keep SECRET in sync with
shared/SFLicense.m.
"""

import hashlib
import hmac
import sys

SECRET = b"SF-LICENSE-2026-laoWang-9f3a7c1e5b2d4f60"
ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"


def base32(data: bytes, count: int) -> str:
    out = []
    buffer = 0
    bits = 0
    for byte in data:
        buffer = (buffer << 8) | byte
        bits += 8
        while bits >= 5 and len(out) < count:
            bits -= 5
            out.append(ALPHABET[(buffer >> bits) & 31])
        if len(out) >= count:
            break
    if bits > 0 and len(out) < count:
        out.append(ALPHABET[(buffer << (5 - bits)) & 31])
    return "".join(out)


def activation_code(device_code: str) -> str:
    raw = device_code.replace("-", "").replace(" ", "").upper()
    if len(raw) != 8:
        raise SystemExit("device code must look like ABCD-EFGH")
    digest = hmac.new(SECRET, ("activate|" + raw).encode(), hashlib.sha256).digest()
    code = base32(digest, 10)
    return f"{code[:5]}-{code[5:]}"


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print(__doc__)
        raise SystemExit(1)
    print(activation_code(sys.argv[1]))
