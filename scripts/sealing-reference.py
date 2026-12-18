"""An independent implementation of HQ's sealed-value format, written from docs/privacy/encryption-format.md.

It produced the known answers in SealingTests (Packages/HQKit/Tests/SealingTests/KeyringTests.swift). It uses
pyca/cryptography (OpenSSL) rather than Apple's CryptoKit, so the two implementations share no code.

Run it in a throwaway virtual environment; `make` doesn't need it:

    python3 -m venv <folder> && <folder>/bin/pip install cryptography
    <folder>/bin/python -I scripts/sealing-reference.py > vectors.json
"""
import base64
import hashlib
import json
import struct
import sys

from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF

VERSION = "hq1"
TAGS = {"null": 0x00, "integer": 0x01, "real": 0x02, "text": 0x03, "blob": 0x04}
MARKER = 0x80


# Keys

def hkdf(key: bytes, info: bytes, length: int) -> bytes:
    return HKDF(algorithm=hashes.SHA256(), length=length, salt=None, info=info).derive(key)


def key_id(key: bytes) -> str:
    return hkdf(key, b"HQ key ID v1", 4).hex()


def value_key(key: bytes) -> bytes:
    return hkdf(key, b"HQ sealed values v1", 32)


# Plaintext

def padded_length(n: int) -> int:
    if n <= 64:
        return 64
    e = n.bit_length() - 1        # E = floor(log2 n)
    s = (e.bit_length() - 1) + 1  # S = floor(log2 E) + 1
    step = 1 << (e - s)
    return -(-n // step) * step   # n rounded up to a multiple of 2^(E - S)


def encode(kind: str, value) -> bytes:
    tag = bytes([TAGS[kind]])
    if kind == "integer":
        return tag + struct.pack(">q", value)
    if kind == "real":
        return tag + struct.pack(">d", value)
    if kind == "null":
        payload = b""
    elif kind == "text":
        payload = value.encode("utf-8")
    else:
        payload = bytes.fromhex(value)
    unpadded = tag + payload + bytes([MARKER])
    return unpadded + bytes(padded_length(len(unpadded)) - len(unpadded))


def decode(plaintext: bytes):
    kind = {tag: kind for kind, tag in TAGS.items()}[plaintext[0]]
    if kind in ("integer", "real"):
        assert len(plaintext) == 9
        return kind, struct.unpack(">q" if kind == "integer" else ">d", plaintext[1:])[0]
    marker = len(plaintext.rstrip(b"\x00")) - 1
    assert marker > 0 and plaintext[marker] == MARKER and len(plaintext) == padded_length(marker + 1)
    payload = plaintext[1:marker]
    if kind == "null":
        assert payload == b""
        return kind, None
    return kind, payload.decode("utf-8") if kind == "text" else payload.hex()


# Sealed values

def additional_data(kid: str, table: str, column: str, row: str) -> bytes:
    return b"\x00".join(part.encode() for part in [VERSION, kid, table, column, row.lower()])


def seal(key: bytes, nonce: bytes, kind: str, value, table: str, column: str, row: str) -> str:
    kid = key_id(key)
    box = nonce + AESGCM(value_key(key)).encrypt(nonce, encode(kind, value), additional_data(kid, table, column, row))
    return f"{VERSION}.{kid}.{base64.b64encode(box).decode()}"


def open_sealed(key: bytes, sealed: str, table: str, column: str, row: str):
    version, kid, encoded = sealed.split(".")
    assert version == VERSION and kid == key_id(key)
    box = base64.b64decode(encoded, validate=True)
    plaintext = AESGCM(value_key(key)).decrypt(box[:12], box[12:], additional_data(kid, table, column, row))
    return decode(plaintext)


# Test vectors

def colliding_keys():
    """Two keys with the same key ID, from trying the keys SHA-256("HQ key ID collision " + i) in turn."""
    seen = {}
    for i in range(10_000_000):
        key = hashlib.sha256(b"HQ key ID collision " + struct.pack(">Q", i)).digest()
        kid = key_id(key)
        if kid in seen:
            return seen[kid], key, kid, i + 1
        seen[kid] = key
    raise RuntimeError("no collision found")


def main():
    key = bytes(range(32))
    nonce = bytes(range(0xA0, 0xAC))
    field = ("sealedNotes", "title", "6F9619FF-8B86-D011-B42D-00C04FC964FF")
    cases = [
        ("text", "Hello, HQ"),
        ("text", ""),
        ("text", "Café ☕"),
        ("text", "x" * 62),   # n = 64: the longest text that pads to 64
        ("text", "x" * 63),   # n = 65: the first that pads past 64, to 72
        ("text", "y" * 300),  # n = 302, which pads to 304
        ("integer", 42),
        ("integer", -1),
        ("integer", -(2**63)),
        ("real", 3.25),
        ("real", -0.0),
        ("null", None),
        ("blob", "008000"),
        ("blob", ""),
    ]
    vectors = []
    for kind, value in cases:
        sealed = seal(key, nonce, kind, value, *field)
        opened_kind, opened = open_sealed(key, sealed, *field)
        assert opened_kind == kind and (opened == value or (kind == "real" and str(opened) == str(value)))
        vectors.append({"kind": kind, "value": value, "sealed": sealed, "plaintextLength": len(encode(kind, value))})

    a, b, kid, tries = colliding_keys()
    json.dump({
        "keyID": key_id(key),
        "vectors": vectors,
        "collision": {"keyA": a.hex(), "keyB": b.hex(), "keyID": kid, "tries": tries,
                      "sealedWithB": seal(b, nonce, "text", "From the other key", *field)},
        "paddedLengths": {n: padded_length(n) for n in
                          [0, 1, 2, 5, 63, 64, 65, 72, 73, 100, 127, 128, 129, 255, 256, 300, 1200, 5000,
                           65535, 65536, 65537, 524287, 524288]},
    }, sys.stdout, indent=2, ensure_ascii=False)
    print()


main()
