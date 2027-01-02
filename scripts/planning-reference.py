#!/usr/bin/env python3
"""Works out what every device must give alike when the owner plans on several of them, without Atrium's code.

`KeyringTests` and `PlannerStoreTests` hold what this prints. Never take those answers from Atrium itself: a day that was
done would be due again if its ID changed, and only an independent answer shows that it did. It's written from
docs/privacy/encryption-format.md ("Shared codes") and needs nothing but Python.
"""

import base64
import hashlib
import hmac
import uuid

KEY = bytes(range(32))
TASK = "6c62272e-07bb-4142-a2b8-21756295c58d"


def code(key: bytes, text: str) -> bytes:
    return hmac.new(key, text.encode(), hashlib.sha256).digest()


def hkdf(key: bytes, info: str) -> bytes:
    """HKDF-SHA256 with no salt, for 32 bytes, which are its first block."""
    return hmac.new(hmac.new(bytes(32), key, hashlib.sha256).digest(), info.encode() + b"\x01", hashlib.sha256).digest()


def shared_code(key: bytes, text: str) -> bytes:
    return code(hkdf(key, "Atrium shared codes v1"), text)


def made_id(from_code: bytes) -> str:
    digits = bytearray(from_code[:16])
    digits[6] = digits[6] & 0x0F | 0x80
    digits[8] = digits[8] & 0x3F | 0x80
    return str(uuid.UUID(bytes=bytes(digits)))


def day_id(repeated: str, day: str, seed: str) -> str:
    return made_id(code(seed.encode(), f"Atrium day v1 {repeated} {day}"))


def repeating_id(key: bytes, task: str) -> str:
    return made_id(shared_code(key, f"Atrium repeat v1 {task}"))


def seed(key: bytes, repeated: str) -> str:
    return base64.b64encode(shared_code(key, f"Atrium repeat seed v1 {repeated}")).decode()


def worked_out_time(key: bytes, table: str, row: str, column: str, value: str) -> str:
    """The edit time of a value that every device works out. `value` is as SQL writes it, such as '2027-03-04' or NULL."""
    digits = shared_code(key, f"Atrium worked-out value v1 {table} {row} {column} {value}")[:8].hex()
    return f"0000000000000-000000-{digits}"


print("shared code", shared_code(KEY, "Atrium test v1 café").hex())
for day, its_seed in [("2027-03-04", "seed"), ("2027-03-05", "seed"), ("2027-03-04", "")]:
    print("day", TASK, day, its_seed, day_id(TASK, day, its_seed))
print("repeating", repeating_id(KEY, TASK))
print("seed", seed(KEY, TASK))
day = day_id(TASK, "2027-03-04", seed(KEY, TASK))
print("today's", day)
for column, value in [("repeatDay", "'2027-03-04'"), ("plannedFor", "'2027-03-04'"), ("remindBefore", "10"), ("doneAt", "NULL")]:
    print("time", column, value, worked_out_time(KEY, "tasks", day, column, value))
