"""Builds a genuinely structured Mach-O code signature for tests, independent of rootless_tools.

The layout follows Apple's cs_blobs.h: an embedded-signature SuperBlob holding a CodeDirectory
(page hashes plus a special slot that hashes the entitlements) and an entitlements blob.
"""
import hashlib
import struct

LC_CODE_SIGNATURE = 0x1D
PAGE_LOG = 12


def _blob(magic: int, payload: bytes) -> bytes:
    return struct.pack(">II", magic, len(payload) + 8) + payload


def strip_signature(data: bytes) -> bytes:
    """Removes a previously added signature (the fixture executables have spare zero space)."""
    ncmds, sizeofcmds = struct.unpack("<II", data[16:24])
    offset = 32
    for index in range(ncmds):
        cmd, size = struct.unpack("<II", data[offset:offset + 8])
        if cmd == LC_CODE_SIGNATURE:
            dataoff = struct.unpack("<I", data[offset + 8:offset + 12])[0]
            head = bytearray(data[:dataoff])
            head[offset:offset + size] = b"\0" * size
            head[16:24] = struct.pack("<II", ncmds - 1, sizeofcmds - size)
            return bytes(head)
        offset += size
    return data


def sign(data: bytes, entitlements_xml: bytes, identifier: str = "art.shipit.MandarinTutor") -> bytes:
    data = bytearray(strip_signature(data))
    ncmds, sizeofcmds = struct.unpack("<II", data[16:24])
    while len(data) % 16:
        data.append(0)
    code_limit = len(data)
    # The load command and header live inside the hashed pages, so write them before hashing.
    command_at = 32 + sizeofcmds
    data[command_at:command_at + 16] = b"\0" * 16  # placeholder; real size filled in below
    ent_blob = _blob(0xFADE7171, entitlements_xml)
    ident = identifier.encode() + b"\0"
    special = 5
    header_size = 48
    hash_offset = header_size + len(ident) + special * 32
    page = 1 << PAGE_LOG
    page_count = -(-code_limit // page)

    # Size of the finished signature is known without hashing, so the command can be written first.
    directory_len = hash_offset + page_count * 32
    superblob_len = 12 + 16 + directory_len + len(ent_blob)
    data[command_at:command_at + 16] = struct.pack("<IIII", LC_CODE_SIGNATURE, 16, code_limit, superblob_len)
    data[16:24] = struct.pack("<II", ncmds + 1, sizeofcmds + 16)

    directory = struct.pack(">IIIIIIIIIBBBBII", 0xFADE0C02, directory_len, 0x20100, 0, hash_offset, header_size,
                            special, page_count, code_limit, 32, 2, 0, PAGE_LOG, 0, 0)
    assert len(directory) == header_size, len(directory)
    directory += ident
    directory += hashlib.sha256(ent_blob).digest() + b"\0" * 32 * (special - 1)  # slots -5 .. -1
    for start in range(0, code_limit, page):
        directory += hashlib.sha256(bytes(data[start:start + page])).digest()
    assert len(directory) == directory_len

    superblob = struct.pack(">III", 0xFADE0CC0, superblob_len, 2)
    superblob += struct.pack(">II", 0, 28) + struct.pack(">II", 5, 28 + directory_len)
    superblob += directory + ent_blob
    assert len(superblob) == superblob_len
    return bytes(data) + superblob
