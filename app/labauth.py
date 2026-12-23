#!/usr/bin/env python3
"""labauth.py - password hashing (PBKDF2) and one-time codes (TOTP, RFC 6238).
Standard library only. Used by the portal, the admin shell and the tests.

Command line (for tests and the manual):
  python3 labauth.py hash <password>        -> salt and hash
  python3 labauth.py totp <base32-secret>   -> current 6-digit code
  python3 labauth.py selftest               -> check against RFC 6238 test vector
"""
import base64
import hashlib
import hmac
import os
import struct
import sys
import time

ITERATIONS = 100_000          # PBKDF2 rounds: makes each password guess slow


def hash_password(password, salt_hex=None):
    """Return (salt_hex, hash_hex). A new random salt is made if none is given."""
    salt = bytes.fromhex(salt_hex) if salt_hex else os.urandom(16)
    digest = hashlib.pbkdf2_hmac("sha256", password.encode(), salt, ITERATIONS)
    return salt.hex(), digest.hex()


def verify_password(password, salt_hex, hash_hex):
    """True if the password matches. compare_digest = constant time compare."""
    return hmac.compare_digest(hash_password(password, salt_hex)[1], hash_hex)


def totp(secret_b32, at=None, digits=6, step=30, algo=hashlib.sha1):
    """RFC 6238 time-based one-time password."""
    key = base64.b32decode(secret_b32.upper())
    counter = int((time.time() if at is None else at) // step)
    mac = hmac.new(key, struct.pack(">Q", counter), algo).digest()
    offset = mac[-1] & 0x0F                                    # dynamic truncation
    number = struct.unpack(">I", mac[offset:offset + 4])[0] & 0x7FFFFFFF
    return str(number % 10 ** digits).zfill(digits)


def verify_totp(secret_b32, code, window=1):
    """Accept the code of this 30 s step, or one step before/after (clock drift)."""
    now = time.time()
    return any(hmac.compare_digest(totp(secret_b32, now + i * 30), str(code))
               for i in range(-window, window + 1))


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "hash":
        print(*hash_password(sys.argv[2]))
    elif cmd == "totp":
        print(totp(sys.argv[2]))
    elif cmd == "selftest":
        # RFC 6238 appendix B: secret "12345678901234567890", T=59 s, SHA1, 8 digits.
        secret = base64.b32encode(b"12345678901234567890").decode()
        ok = totp(secret, at=59, digits=8) == "94287082"
        salt, h = hash_password("test")
        ok = ok and verify_password("test", salt, h) and not verify_password("Test", salt, h)
        print("selftest", "OK" if ok else "FAILED")
        sys.exit(0 if ok else 1)
    else:
        print(__doc__)
