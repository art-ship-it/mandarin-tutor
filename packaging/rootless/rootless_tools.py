#!/usr/bin/env python3
"""Build, check and describe the rootless Debian package and Sileo repository.

Only the standard library is used so the same file runs on the macOS CI runner and on Linux.

Subcommands
  validate-deb     check a .deb against everything known about rootless app packages
  build-repo       turn a folder of .deb files into a static Sileo/APT repository
  validate-repo    check a repository folder (hashes, sizes, depictions, icons)
  check-upgrade    check a new .deb sorts after every version already published
  fetch-previous   download the .deb files an already published repository lists
"""
from __future__ import annotations

import argparse
import bz2
import datetime as dt
import gzip
import hashlib
import io
import json
import lzma
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import tarfile
import urllib.error
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent

PACKAGE_ID = "art.shipit.mandarintutor"
BUNDLE_ID = "art.shipit.MandarinTutor"
EXECUTABLE = "MandarinTutor"
ARCHITECTURE = "iphoneos-arm64"
APP_DIR = "./var/jb/Applications/MandarinTutor.app"
SCRIPT_SHEBANG = "#!/var/jb/bin/sh"
DEFAULT_BASE_URL = "https://art-ship-it.github.io/mandarin-tutor/"
# Changing these orphans the API keys already saved in the Keychain, so they are pinned.
EXPECTED_ENTITLEMENTS = {
    "application-identifier": BUNDLE_ID,
    "keychain-access-groups": [BUNDLE_ID],
}
REQUIRED_CONTROL = ["Package", "Name", "Version", "Architecture", "Maintainer", "Description", "Depends", "Section"]
CPU_TYPE_ARM64 = 0x0100000C


# --------------------------------------------------------------------------- Debian helpers

def parse_control(text: str) -> dict[str, str]:
    fields: dict[str, str] = {}
    key = None
    for line in text.splitlines():
        if not line.strip():
            break
        if line[0] in " \t" and key:
            fields[key] += "\n" + line
            continue
        name, _, value = line.partition(":")
        key = name.strip()
        fields[key] = value.strip()
    return fields


def parse_stanzas(text: str) -> list[dict[str, str]]:
    return [parse_control(block) for block in re.split(r"\n\s*\n", text.strip()) if block.strip()]


def read_ar(path: Path) -> dict[str, bytes]:
    data = path.read_bytes()
    if data[:8] != b"!<arch>\n":
        raise ValueError("not an ar archive")
    members: dict[str, bytes] = {}
    offset = 8
    while offset + 60 <= len(data):
        header = data[offset:offset + 60]
        name = header[:16].decode().strip().rstrip("/")
        size = int(header[48:58].decode().strip())
        offset += 60
        members[name] = data[offset:offset + size]
        offset += size + (size % 2)
    return members


def open_member(name: str, blob: bytes) -> tarfile.TarFile:
    if name.endswith(".xz"):
        raw = lzma.decompress(blob)
    elif name.endswith(".gz"):
        raw = gzip.decompress(blob)
    elif name.endswith(".bz2"):
        raw = bz2.decompress(blob)
    elif name.endswith(".tar"):
        raw = blob
    else:
        raise ValueError(f"unsupported compression for {name}")
    return tarfile.open(fileobj=io.BytesIO(raw))


class Deb:
    def __init__(self, path: Path):
        self.path = path
        self.members = read_ar(path)
        control_name = next((n for n in self.members if n.startswith("control.tar")), None)
        data_name = next((n for n in self.members if n.startswith("data.tar")), None)
        if not control_name or not data_name:
            raise ValueError("missing control.tar or data.tar member")
        self.control_tar = open_member(control_name, self.members[control_name])
        self.data_tar = open_member(data_name, self.members[data_name])
        self.control_names = {n.lstrip("./"): n for n in self.control_tar.getnames()}
        control_file = self.control_names.get("control")
        if not control_file:
            raise ValueError("no control file")
        self.control = parse_control(self.control_tar.extractfile(control_file).read().decode())

    def control_script(self, name: str) -> tuple[tarfile.TarInfo, str] | None:
        real = self.control_names.get(name)
        if not real:
            return None
        info = self.control_tar.getmember(real)
        return info, self.control_tar.extractfile(real).read().decode()

    def data_member(self, name: str) -> tarfile.TarInfo | None:
        for info in self.data_tar.getmembers():
            if info.name.rstrip("/") == name.rstrip("/"):
                return info
        return None

    def data_bytes(self, name: str) -> bytes:
        return self.data_tar.extractfile(self.data_member(name)).read()


def macho_architectures(blob: bytes) -> list[int]:
    """CPU types of a Mach-O file, thin or universal."""
    if len(blob) < 8:
        return []
    magic = blob[:4]
    if magic == b"\xcf\xfa\xed\xfe":
        return [struct.unpack("<I", blob[4:8])[0]]
    if magic == b"\xca\xfe\xba\xbe":
        count = struct.unpack(">I", blob[4:8])[0]
        return [struct.unpack(">I", blob[8 + 20 * i:12 + 20 * i])[0] for i in range(count)]
    return []


def plist_to_python(value):
    return json.loads(json.dumps(value, default=lambda o: o.decode("latin-1") if isinstance(o, bytes) else str(o)))


def sha256_of(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


# --------------------------------------------------------------------------- code signature

LC_CODE_SIGNATURE = 0x1D
CSMAGIC_EMBEDDED_SIGNATURE = 0xFADE0CC0
CSMAGIC_CODEDIRECTORY = 0xFADE0C02
CSMAGIC_ENTITLEMENTS = 0xFADE7171
CSSLOT_CODEDIRECTORY = 0
CSSLOT_ENTITLEMENTS = 5
HASH_TYPES = {1: "sha1", 2: "sha256", 3: "sha256", 4: "sha384"}


def _der_tlv(data: bytes, pos: int) -> tuple[int, bytes, int]:
    tag = data[pos]
    length = data[pos + 1]
    pos += 2
    if length & 0x80:
        count = length & 0x7F
        length = int.from_bytes(data[pos:pos + count], "big")
        pos += count
    if pos + length > len(data):
        raise ValueError("DER length runs past the end of the blob")
    return tag, data[pos:pos + length], pos + length


def _der_items(content: bytes) -> list[tuple[int, bytes]]:
    items, pos = [], 0
    while pos < len(content):
        tag, body, pos = _der_tlv(content, pos)
        items.append((tag, body))
    return items


def _der_value(tag: int, body: bytes):
    if tag == 0x0C:
        return body.decode("utf-8")
    if tag == 0x01:
        return body != b"\0"
    if tag == 0x02:
        return int.from_bytes(body, "big", signed=True)
    if tag == 0x30:
        return [_der_value(t, b) for t, b in _der_items(body)]
    if tag in (0x31, 0xB0):
        return _der_dict(body)
    raise ValueError(f"unsupported DER tag {tag:#x}")


def _der_dict(body: bytes) -> dict:
    result = {}
    for tag, pair in _der_items(body):
        if tag != 0x30:
            raise ValueError("expected a key/value sequence")
        (key_tag, key), (value_tag, value) = _der_items(pair)
        result[_der_value(key_tag, key)] = _der_value(value_tag, value)
    return result


def decode_der_entitlements(payload: bytes) -> dict:
    """Decodes an embedded DER entitlements blob: Apple's form (APPLICATION 16 { version, dictionary })
    or the plain SET-of-pairs form some ldid builds write."""
    tag, body, end = _der_tlv(payload, 0)
    if end != len(payload):
        raise ValueError("trailing bytes after the DER entitlements")
    if tag == 0x70:
        parts = _der_items(body)
        if len(parts) != 2 or parts[0][0] != 0x02:
            raise ValueError("unexpected DER entitlements layout")
        return _der_value(*parts[1])
    return _der_value(tag, body)



def read_embedded_signature(data: bytes) -> tuple[dict | None, list[str]]:
    """Reads the code signature out of a thin 64-bit Mach-O file without trusting any signing tool.

    Returns (entitlements, problems). The entitlements are only returned when the embedded
    CodeDirectory really covers them: its special slot for entitlements must hash the entitlements
    blob, and every page hash must match the file contents. A binary that merely contains the right
    text somewhere therefore does not pass.
    """
    problems: list[str] = []
    if data[:4] != b"\xcf\xfa\xed\xfe":
        return None, ["not a thin little-endian 64-bit Mach-O file"]
    ncmds, sizeofcmds = struct.unpack("<II", data[16:24])
    offset, signature = 32, None
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack("<II", data[offset:offset + 8])
        if cmd == LC_CODE_SIGNATURE:
            signature = struct.unpack("<II", data[offset + 8:offset + 16])
            break
        if cmdsize < 8:
            return None, ["corrupt load commands"]
        offset += cmdsize
    if signature is None:
        return None, ["no LC_CODE_SIGNATURE load command"]
    sig_off, sig_size = signature
    blob = data[sig_off:sig_off + sig_size]
    if len(blob) < 12 or struct.unpack(">I", blob[:4])[0] != CSMAGIC_EMBEDDED_SIGNATURE:
        return None, ["the signature data is not an embedded signature SuperBlob"]
    count = struct.unpack(">I", blob[8:12])[0]
    slots: dict[int, bytes] = {}
    index = sorted((struct.unpack(">II", blob[12 + 8 * i:20 + 8 * i]) for i in range(count)), key=lambda e: e[1])
    for i, (slot_type, slot_off) in enumerate(index):
        end = index[i + 1][1] if i + 1 < len(index) else len(blob)
        length = struct.unpack(">I", blob[slot_off + 4:slot_off + 8])[0]
        slots.setdefault(slot_type, blob[slot_off:slot_off + min(length, end - slot_off)])
    directory = slots.get(CSSLOT_CODEDIRECTORY)
    entitlement_blob = slots.get(CSSLOT_ENTITLEMENTS)
    if directory is None or struct.unpack(">I", directory[:4])[0] != CSMAGIC_CODEDIRECTORY:
        return None, ["the signature has no CodeDirectory"]
    if entitlement_blob is None or struct.unpack(">I", entitlement_blob[:4])[0] != CSMAGIC_ENTITLEMENTS:
        return None, ["the signature carries no entitlements blob"]
    hash_offset, _ident, special, code_slots, code_limit = struct.unpack(">IIIII", directory[16:36])
    hash_size, hash_type, _platform, page_log = directory[36], directory[37], directory[38], directory[39]
    algorithm = HASH_TYPES.get(hash_type)
    if algorithm is None:
        return None, [f"unknown CodeDirectory hash type {hash_type}"]
    digest = lambda chunk: hashlib.new(algorithm, chunk).digest()[:hash_size]
    if special < CSSLOT_ENTITLEMENTS:
        problems.append("the CodeDirectory has no entitlements slot")
    else:
        start = hash_offset - CSSLOT_ENTITLEMENTS * hash_size
        if directory[start:start + hash_size] != digest(entitlement_blob):
            problems.append("the CodeDirectory does not hash the entitlements blob (they are not sealed by the signature)")
    der_blob = slots.get(7)
    if der_blob is None or struct.unpack(">I", der_blob[:4])[0] != 0xFADE7172:
        problems.append("the signature carries no DER entitlements blob (iOS 15 and later read those)")
    else:
        if special >= 7:
            start = hash_offset - 7 * hash_size
            if directory[start:start + hash_size] != digest(der_blob):
                problems.append("the CodeDirectory does not hash the DER entitlements blob")
        else:
            problems.append("the CodeDirectory has no DER entitlements slot")
        try:
            der_entitlements = plist_to_python(decode_der_entitlements(der_blob[8:]))
        except Exception as error:
            problems.append(f"the DER entitlements cannot be decoded: {error}")
        else:
            try:
                xml_entitlements = plist_to_python(plistlib.loads(entitlement_blob[8:]))
            except Exception:
                xml_entitlements = None  # reported below as an unreadable entitlements blob
            if xml_entitlements is not None and der_entitlements != xml_entitlements:
                problems.append(f"the DER entitlements {der_entitlements} differ from the XML entitlements")
    if code_limit > sig_off:
        problems.append("the CodeDirectory claims to cover more than the file holds")
    page = 1 << page_log if page_log else code_limit or 1
    expected_pages = -(-code_limit // page) if code_limit else 0
    if code_slots != expected_pages:
        problems.append(f"the CodeDirectory lists {code_slots} page hashes, expected {expected_pages}")
    else:
        for number in range(code_slots):
            chunk = data[number * page:min((number + 1) * page, code_limit)]
            recorded = directory[hash_offset + number * hash_size:hash_offset + (number + 1) * hash_size]
            if recorded != digest(chunk):
                problems.append(f"page {number} of the executable does not match its signed hash")
                break
    try:
        entitlements = plistlib.loads(entitlement_blob[8:])
    except Exception as error:
        return None, problems + [f"the entitlements blob is not a property list: {error}"]
    return plist_to_python(entitlements), problems


def describe_signature(data: bytes) -> str:
    """Human-readable list of the blobs in a Mach-O code signature, for diagnosing tool disagreements."""
    lines = []
    if data[:4] != b"\xcf\xfa\xed\xfe":
        return "not a thin 64-bit little-endian Mach-O file"
    ncmds = struct.unpack("<I", data[16:20])[0]
    offset = 32
    for _ in range(ncmds):
        cmd, size = struct.unpack("<II", data[offset:offset + 8])
        if cmd == LC_CODE_SIGNATURE:
            sig_off, sig_size = struct.unpack("<II", data[offset + 8:offset + 16])
            blob = data[sig_off:sig_off + sig_size]
            lines.append(f"LC_CODE_SIGNATURE at {sig_off}, size {sig_size}, file size {len(data)}")
            magic, length, count = struct.unpack(">III", blob[:12])
            lines.append(f"SuperBlob magic {magic:#x} length {length} blobs {count}")
            for i in range(count):
                slot, off = struct.unpack(">II", blob[12 + 8 * i:20 + 8 * i])
                bmagic, blength = struct.unpack(">II", blob[off:off + 8])
                lines.append(f"  slot {slot:#x} at {off}: magic {bmagic:#x} length {blength}")
                if bmagic == CSMAGIC_ENTITLEMENTS:
                    payload = blob[off + 8:off + blength]
                    lines.append(f"    entitlements payload {len(payload)} bytes, ends with {payload[-24:]!r}")
                if bmagic == 0xFADE7172:
                    lines.append(f"    DER entitlements payload: {blob[off + 8:off + blength].hex()}")
                if bmagic == 0xFADE0C01:
                    lines.append(f"    requirements payload: {blob[off + 8:off + blength].hex()}")
                if bmagic == CSMAGIC_CODEDIRECTORY:
                    version, flags = struct.unpack(">II", blob[off + 8:off + 16])
                    lines.append(f"    CodeDirectory version {version:#x} flags {flags:#x} "
                                 f"hashType {blob[off + 37]} pageSizeLog2 {blob[off + 39]}")
            return "\n".join(lines)
        offset += size
    return "no LC_CODE_SIGNATURE"


# --------------------------------------------------------------------------- dpkg version order

def _order(ch: str) -> int:
    if ch == "~":
        return -1
    if ch.isalpha():
        return ord(ch)
    return ord(ch) + 256


def _compare_part(a: str, b: str) -> int:
    """The Debian algorithm for one version component (upstream version or revision)."""
    while a or b:
        letters_a = re.match(r"\D*", a).group()
        letters_b = re.match(r"\D*", b).group()
        a, b = a[len(letters_a):], b[len(letters_b):]
        for index in range(max(len(letters_a), len(letters_b))):
            order_a = _order(letters_a[index]) if index < len(letters_a) else 0
            order_b = _order(letters_b[index]) if index < len(letters_b) else 0
            if order_a != order_b:
                return -1 if order_a < order_b else 1
        digits_a = re.match(r"\d*", a).group()
        digits_b = re.match(r"\d*", b).group()
        a, b = a[len(digits_a):], b[len(digits_b):]
        number_a, number_b = int(digits_a or 0), int(digits_b or 0)
        if number_a != number_b:
            return -1 if number_a < number_b else 1
    return 0


def compare_versions(a: str, b: str) -> int:
    def split(version: str):
        epoch, colon, rest = version.partition(":")
        if not colon:
            epoch, rest = "0", version
        upstream, dash, revision = rest.rpartition("-")
        if not dash:
            upstream, revision = rest, "0"
        return int(epoch), upstream, revision

    epoch_a, upstream_a, revision_a = split(a)
    epoch_b, upstream_b, revision_b = split(b)
    if epoch_a != epoch_b:
        return -1 if epoch_a < epoch_b else 1
    return _compare_part(upstream_a, upstream_b) or _compare_part(revision_a, revision_b)


# --------------------------------------------------------------------------- validate-deb

def run_ldid(ldid: str, *args: str) -> str:
    result = subprocess.run([ldid, *args], capture_output=True)
    return (result.stdout + result.stderr).decode("utf-8", errors="replace")


def validate_deb(path: Path, ldid: str | None = None, require_signature: bool = False,
                 entitlements_file: Path | None = None) -> tuple[list[str], list[str]]:
    errors: list[str] = []
    warnings: list[str] = []
    try:
        deb = Deb(path)
    except Exception as error:  # a broken archive stops everything else
        return [f"not a readable .deb: {error}"], warnings

    member_names = list(deb.members)
    if not (member_names[0] == "debian-binary" and member_names[1].startswith("control.tar")
            and member_names[2].startswith("data.tar")):
        errors.append("ar members must be debian-binary, control.tar.*, data.tar.* in that order")
    if deb.members.get("debian-binary") != b"2.0\n":
        errors.append("debian-binary must contain 2.0")

    control = deb.control
    for field in REQUIRED_CONTROL:
        if not control.get(field):
            errors.append(f"control is missing {field}")
    if control.get("Package") != PACKAGE_ID:
        errors.append(f"Package must be {PACKAGE_ID}")
    if control.get("Architecture") != ARCHITECTURE:
        errors.append(f"Architecture must be {ARCHITECTURE} for a rootless package")
    if not re.fullmatch(r"\d+\.\d+\.\d+-\d+", control.get("Version", "")):
        errors.append("Version must look like 1.0.0-1 (marketing version, dash, build number)")
    if not re.fullmatch(r"\d+", control.get("Installed-Size", "")):
        errors.append("Installed-Size must be a number of KiB")
    if "firmware (>= 17.0)" not in control.get("Depends", ""):
        errors.append("Depends must include firmware (>= 17.0)")

    # Maintainer scripts
    for name in ("preinst", "postinst", "prerm", "postrm"):
        found = deb.control_script(name)
        if not found:
            errors.append(f"missing maintainer script {name}")
            continue
        info, text = found
        if not info.mode & 0o100:
            errors.append(f"{name} is not executable")
        if not text.startswith(SCRIPT_SHEBANG + "\n"):
            errors.append(f"{name} must start with {SCRIPT_SHEBANG}")
        if re.search(r"(^|[;&|\s])(rm|rmdir|unlink)\s", text, re.M):
            errors.append(f"{name} must never delete files: learner data has to survive updates and removal")
        if "/var/mobile" in text or "Containers" in text:
            errors.append(f"{name} must not touch the app's data container")
    post = deb.control_script("postinst")
    if post and "uicache -p" not in post[1]:
        errors.append("postinst must register the app with uicache -p")
    prerm = deb.control_script("prerm")
    if prerm and "uicache -u" not in prerm[1]:
        errors.append("prerm must unregister the app with uicache -u on removal")
    if prerm and not re.search(r"^\s*remove\)", prerm[1], re.M):
        errors.append("prerm must unregister only for 'remove', not during an upgrade")

    # Payload layout
    names = [m.name for m in deb.data_tar.getmembers()]
    outside = [n for n in names if n not in (".", "./") and not (n == "./var" or n == "./var/jb" or n.startswith("./var/jb/"))]
    if outside:
        errors.append(f"files outside /var/jb: {outside[:3]}")
    stray = [n for n in names if n.startswith("./var/jb/") and not n.startswith(APP_DIR) and n.rstrip("/") not in
             ("./var/jb/Applications",)]
    if stray:
        errors.append(f"unexpected files in the payload: {stray[:3]}")
    for member in deb.data_tar.getmembers():
        if member.uid != 0 or member.gid != 0:
            errors.append(f"{member.name} is not owned by root:root")
            break
    for junk in ("embedded.mobileprovision", "/Frameworks", "/PlugIns"):
        if any(junk in n for n in names):
            errors.append(f"payload contains {junk}")
    if any(Path(n).name.startswith("._") or Path(n).name == ".DS_Store" for n in names):
        errors.append("payload contains macOS metadata files")

    info_member = deb.data_member(f"{APP_DIR}/Info.plist")
    exe_member = deb.data_member(f"{APP_DIR}/{EXECUTABLE}")
    if not info_member or not exe_member:
        errors.append("app bundle must contain Info.plist and the MandarinTutor executable")
        return errors, warnings

    info = plistlib.loads(deb.data_bytes(f"{APP_DIR}/Info.plist"))
    if info.get("CFBundleIdentifier") != BUNDLE_ID:
        errors.append(f"CFBundleIdentifier must be {BUNDLE_ID}")
    if info.get("CFBundleExecutable") != EXECUTABLE:
        errors.append("CFBundleExecutable must be MandarinTutor")
    expected_version = f"{info.get('CFBundleShortVersionString')}-{info.get('CFBundleVersion')}"
    if control.get("Version") != expected_version:
        errors.append(f"control Version {control.get('Version')} does not match the app's {expected_version}")
    if info.get("UIDeviceFamily") != [2]:
        errors.append("UIDeviceFamily must be [2] (iPad only)")
    minimum = info.get("MinimumOSVersion", "")
    if not minimum or compare_versions(minimum, "17.0") > 0:
        errors.append(f"MinimumOSVersion {minimum!r} must be 17.0 or lower to run on iPadOS 17.7.11")
    for key in ("NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription"):
        if not info.get(key):
            errors.append(f"Info.plist is missing {key}")
    icon_dict = (info.get("CFBundleIcons~ipad") or info.get("CFBundleIcons") or {}).get("CFBundlePrimaryIcon", {})
    icon_files = icon_dict.get("CFBundleIconFiles", [])
    icon_name = icon_dict.get("CFBundleIconName") or info.get("CFBundleIconName")
    if not icon_files and not icon_name:
        errors.append("Info.plist declares no app icon")
    for icon in icon_files:
        if not any(n.startswith(f"{APP_DIR}/{icon}") for n in names):
            errors.append(f"icon file {icon} is missing from the bundle")
    if icon_name and not icon_files and f"{APP_DIR}/Assets.car" not in names:
        errors.append("the icon lives in an asset catalog but Assets.car is missing")
    if not exe_member.mode & 0o100:
        errors.append("the executable is not marked executable")

    executable = deb.data_bytes(f"{APP_DIR}/{EXECUTABLE}")
    architectures = macho_architectures(executable)
    if CPU_TYPE_ARM64 not in architectures:
        errors.append("the executable is not an arm64 Mach-O file")
    if len(architectures) > 1:
        errors.append("the executable should be a thin arm64 file")

    # Signature and entitlements
    wanted = plistlib.loads((entitlements_file or HERE / "entitlements.plist").read_bytes())
    if plist_to_python(wanted) != EXPECTED_ENTITLEMENTS:
        errors.append("entitlements.plist differs from the pinned Keychain identity")
    if ldid:
        import tempfile
        with tempfile.TemporaryDirectory() as scratch:
            binary = Path(scratch) / EXECUTABLE
            binary.write_bytes(executable)
            shown = run_ldid(ldid, "-e", str(binary))
            start = shown.find("<?xml")
            try:
                reported = plistlib.loads(shown[start:].encode()) if start >= 0 else None
            except Exception:
                reported = None
            if reported is None:
                errors.append("the executable carries no entitlements: it was not signed with ldid "
                              f"(ldid -e printed: {shown.strip()[:300]!r})")
            elif plist_to_python(reported) != EXPECTED_ENTITLEMENTS:
                errors.append(f"ldid reports entitlements {plist_to_python(reported)}, expected {EXPECTED_ENTITLEMENTS}")
            hashes = run_ldid(ldid, "-h", str(binary))
            if "cdhash" not in hashes.lower():
                errors.append("the executable has no code signature hash")
    # Independent of any signing tool: read the signature out of the file itself.
    embedded, problems = read_embedded_signature(executable)
    found = [f"embedded signature: {problem}" for problem in problems]
    if embedded is not None and embedded != EXPECTED_ENTITLEMENTS:
        found.append(f"embedded signature holds entitlements {embedded}, expected {EXPECTED_ENTITLEMENTS}")
    if found:
        # Without a signing tool an unsigned executable is only a warning, unless a signature is required.
        (errors if (ldid or require_signature) else warnings).extend(found)
    elif not ldid:
        warnings.append("ldid was not available: the embedded signature was read directly and its hashes match")
    return errors, warnings


# --------------------------------------------------------------------------- repository

def sileo_depiction(control: dict[str, str]) -> dict:
    version = control["Version"]
    return {
        "minVersion": "0.4",
        "class": "DepictionTabView",
        "tintColor": "#B63D2E",
        "tabs": [
            {
                "tabname": "Details",
                "class": "DepictionStackView",
                "views": [
                    {"class": "DepictionHeaderView", "title": control["Name"], "useMargins": True},
                    {"class": "DepictionMarkdownView", "useSpacing": True, "markdown": (
                        "A native iPad app for learning Mandarin. Each learner has a PIN-protected profile "
                        "with separate homework, vocabulary, progress and tutor memory. It includes an "
                        "offline dictionary, handwriting practice with stroke guides, voice practice, "
                        "printable worksheets, and an AI tutor you connect with your own OpenRouter key.")},
                    {"class": "DepictionMarkdownView", "useSpacing": True, "markdown": (
                        "Learner data stays on the iPad. Updating or removing the package does not delete it.")},
                    {"class": "DepictionSeparatorView"},
                    {"class": "DepictionTableTextView", "title": "Version", "text": version},
                    {"class": "DepictionTableTextView", "title": "Requires",
                     "text": "iPadOS 17 or later, rootless jailbreak"},
                    {"class": "DepictionTableTextView", "title": "Package", "text": control["Package"]},
                ],
            }
        ],
    }


def hash_lines(files: list[Path], algorithm: str) -> str:
    out = []
    for file in files:
        digest = hashlib.new(algorithm, file.read_bytes()).hexdigest()
        out.append(f" {digest} {file.stat().st_size} {file.name}")
    return "\n".join(out)


def build_repo(debs_dir: Path, out_dir: Path, base_url: str, date: dt.datetime | None = None) -> list[str]:
    base_url = base_url.rstrip("/") + "/"
    debs = sorted(debs_dir.glob("*.deb"))
    if not debs:
        raise SystemExit(f"no .deb files in {debs_dir}")
    if out_dir.exists():
        shutil.rmtree(out_dir)
    (out_dir / "debs").mkdir(parents=True)
    (out_dir / "assets").mkdir()
    shutil.copy(HERE / "assets" / "icon.png", out_dir / "assets" / "icon.png")
    shutil.copy(HERE / "assets" / "CydiaIcon.png", out_dir / "CydiaIcon.png")
    (out_dir / ".nojekyll").write_text("")

    stanzas = []
    for deb_path in debs:
        deb = Deb(deb_path)
        control = dict(deb.control)
        destination = out_dir / "debs" / deb_path.name
        shutil.copy(deb_path, destination)
        raw = destination.read_bytes()
        depiction_dir = out_dir / "depictions" / f"{control['Package']}_{control['Version']}"
        depiction_dir.mkdir(parents=True)
        (depiction_dir / "depiction.json").write_text(
            json.dumps(sileo_depiction(control), indent=2, ensure_ascii=False) + "\n")
        control.update({
            "Filename": f"debs/{deb_path.name}",
            "Size": str(len(raw)),
            "MD5sum": hashlib.md5(raw).hexdigest(),
            "SHA1": hashlib.sha1(raw).hexdigest(),
            "SHA256": hashlib.sha256(raw).hexdigest(),
            "Icon": f"{base_url}assets/icon.png",
            "SileoDepiction": f"{base_url}depictions/{depiction_dir.name}/depiction.json",
        })
        stanzas.append(control)
    order = ["Package", "Name", "Version", "Architecture", "Maintainer", "Author", "Installed-Size", "Depends",
             "Filename", "Size", "MD5sum", "SHA1", "SHA256", "Section", "Description", "Icon", "SileoDepiction"]
    stanzas.sort(key=lambda s: (s["Package"], _version_key(s["Version"])), reverse=False)
    blocks = []
    for stanza in stanzas:
        keys = [k for k in order if k in stanza] + [k for k in stanza if k not in order]
        blocks.append("\n".join(f"{k}: {stanza[k]}" for k in keys))
    packages = ("\n\n".join(blocks) + "\n").encode()
    (out_dir / "Packages").write_bytes(packages)
    (out_dir / "Packages.gz").write_bytes(gzip.compress(packages, 9, mtime=0))
    (out_dir / "Packages.bz2").write_bytes(bz2.compress(packages, 9))
    (out_dir / "Packages.xz").write_bytes(lzma.compress(packages, preset=9))

    moment = (date or dt.datetime.now(dt.timezone.utc)).astimezone(dt.timezone.utc)
    index_files = [out_dir / name for name in ("Packages", "Packages.gz", "Packages.bz2", "Packages.xz")]
    release = "\n".join([
        "Origin: Mandarin Tutor",
        "Label: Mandarin Tutor",
        "Suite: stable",
        "Version: 1.0",
        "Codename: ios",
        f"Architectures: {ARCHITECTURE}",
        "Components: main",
        "Description: Mandarin Tutor for iPad (rootless jailbreak)",
        f"Date: {moment.strftime('%a, %d %b %Y %H:%M:%S UTC')}",
        "MD5Sum:", hash_lines(index_files, "md5"),
        "SHA1:", hash_lines(index_files, "sha1"),
        "SHA256:", hash_lines(index_files, "sha256"),
    ]) + "\n"
    (out_dir / "Release").write_text(release)
    (out_dir / "index.html").write_text(index_page(base_url, stanzas))
    return [s["Version"] for s in stanzas]


def _version_key(version: str):
    import functools
    return functools.cmp_to_key(compare_versions)(version)


def index_page(base_url: str, stanzas: list[dict[str, str]]) -> str:
    latest = stanzas[-1]
    return f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Mandarin Tutor repository</title>
<style>body{{font:16px/1.5 -apple-system,system-ui,sans-serif;max-width:40rem;margin:2rem auto;padding:0 1rem}}code{{background:#eee;padding:.1em .3em;border-radius:4px}}</style>
</head><body>
<h1>Mandarin Tutor</h1>
<p>A package repository for Sileo on a rootless jailbreak. Current version: <strong>{latest['Version']}</strong>.</p>
<p>In Sileo, open Sources, tap +, and add <code>{base_url}</code>. Then search for Mandarin Tutor and tap Install.</p>
<p>This is a personal project and is not affiliated with Apple, Sileo or palera1n.</p>
</body></html>
"""


def validate_repo(repo: Path, base_url: str = DEFAULT_BASE_URL, ldid: str | None = None,
                  require_signature: bool = False) -> list[str]:
    errors: list[str] = []
    base_url = base_url.rstrip("/") + "/"
    for required in ("Release", "Packages", "Packages.gz", "Packages.bz2", "Packages.xz", "CydiaIcon.png",
                     "assets/icon.png", ".nojekyll", "index.html"):
        if not (repo / required).is_file():
            errors.append(f"missing {required}")
    if errors:
        return errors
    release = parse_control((repo / "Release").read_text())
    for field in ("Origin", "Label", "Suite", "Codename", "Architectures", "Components", "Date", "SHA256"):
        if field not in release:
            errors.append(f"Release is missing {field}")
    if release.get("Architectures") != ARCHITECTURE:
        errors.append("Release Architectures must be iphoneos-arm64")
    release_text = (repo / "Release").read_text()
    for algorithm, label in (("md5", "MD5Sum:"), ("sha1", "SHA1:"), ("sha256", "SHA256:")):
        section = release_text.split(label, 1)[1] if label in release_text else ""
        for name in ("Packages", "Packages.gz", "Packages.bz2", "Packages.xz"):
            file = repo / name
            digest = hashlib.new(algorithm, file.read_bytes()).hexdigest()
            if f" {digest} {file.stat().st_size} {name}" not in section:
                errors.append(f"Release {label} entry for {name} does not match the file")
    plain = (repo / "Packages").read_bytes()
    if gzip.decompress((repo / "Packages.gz").read_bytes()) != plain:
        errors.append("Packages.gz does not match Packages")
    if bz2.decompress((repo / "Packages.bz2").read_bytes()) != plain:
        errors.append("Packages.bz2 does not match Packages")
    if lzma.decompress((repo / "Packages.xz").read_bytes()) != plain:
        errors.append("Packages.xz does not match Packages")

    stanzas = parse_stanzas(plain.decode())
    if not stanzas:
        errors.append("Packages is empty")
    seen = set()
    for stanza in stanzas:
        label = f"{stanza.get('Package')} {stanza.get('Version')}"
        if label in seen:
            errors.append(f"{label} is listed twice")
        seen.add(label)
        deb_path = repo / stanza.get("Filename", "missing")
        if not deb_path.is_file():
            errors.append(f"{label}: Filename {stanza.get('Filename')} does not exist")
            continue
        raw = deb_path.read_bytes()
        if int(stanza["Size"]) != len(raw):
            errors.append(f"{label}: Size does not match the file")
        for field, algorithm in (("MD5sum", "md5"), ("SHA1", "sha1"), ("SHA256", "sha256")):
            if stanza.get(field) != hashlib.new(algorithm, raw).hexdigest():
                errors.append(f"{label}: {field} does not match the file")
        if not stanza.get("Icon", "").startswith(base_url):
            errors.append(f"{label}: Icon is not under {base_url}")
        depiction_url = stanza.get("SileoDepiction", "")
        if not depiction_url.startswith(base_url):
            errors.append(f"{label}: SileoDepiction is not under {base_url}")
        else:
            depiction = repo / depiction_url[len(base_url):]
            if not depiction.is_file():
                errors.append(f"{label}: depiction file is missing")
            else:
                data = json.loads(depiction.read_text())
                if data.get("class") != "DepictionTabView" or not data.get("tabs"):
                    errors.append(f"{label}: depiction is not a valid native depiction")
        deb_errors, _ = validate_deb(deb_path, ldid=ldid, require_signature=require_signature)
        errors.extend(f"{label}: {e}" for e in deb_errors)
        control = Deb(deb_path).control
        for field in ("Package", "Version", "Architecture", "Depends"):
            if control.get(field) != stanza.get(field):
                errors.append(f"{label}: Packages {field} differs from the .deb control file")
    return errors


def check_upgrade(new_deb: Path, packages_text: str) -> list[str]:
    errors = []
    control = Deb(new_deb).control
    for stanza in parse_stanzas(packages_text):
        if stanza.get("Package") != control["Package"]:
            continue
        order = compare_versions(control["Version"], stanza["Version"])
        if order <= 0:
            errors.append(f"version {control['Version']} does not sort after published {stanza['Version']}; "
                          "Sileo would not offer it as an update")
    return errors


def fetch_previous(base_url: str, dest: Path) -> list[str]:
    base_url = base_url.rstrip("/") + "/"
    dest.mkdir(parents=True, exist_ok=True)
    try:
        with urllib.request.urlopen(base_url + "Packages", timeout=30) as response:
            text = response.read().decode()
    except urllib.error.HTTPError as error:
        if error.code == 404:
            return []
        raise
    fetched = []
    for stanza in parse_stanzas(text):
        name = Path(stanza["Filename"]).name
        with urllib.request.urlopen(base_url + stanza["Filename"], timeout=120) as response:
            raw = response.read()
        if hashlib.sha256(raw).hexdigest() != stanza["SHA256"] or len(raw) != int(stanza["Size"]):
            raise SystemExit(f"{name} does not match the published Packages entry")
        (dest / name).write_bytes(raw)
        fetched.append(name)
    return fetched


# --------------------------------------------------------------------------- command line

def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("validate-deb")
    p.add_argument("deb", type=Path)
    p.add_argument("--ldid")
    p.add_argument("--require-signature", action="store_true")
    p = sub.add_parser("build-repo")
    p.add_argument("--debs", type=Path, required=True)
    p.add_argument("--out", type=Path, required=True)
    p.add_argument("--base-url", default=DEFAULT_BASE_URL)
    p = sub.add_parser("validate-repo")
    p.add_argument("repo", type=Path)
    p.add_argument("--base-url", default=DEFAULT_BASE_URL)
    p.add_argument("--ldid")
    p.add_argument("--require-signature", action="store_true")
    p = sub.add_parser("check-upgrade")
    p.add_argument("--new", type=Path, required=True)
    p.add_argument("--packages", type=Path, required=True)
    p = sub.add_parser("inspect-signature", help="print and check the code signature embedded in an executable")
    p.add_argument("executable", type=Path)
    p = sub.add_parser("dump-signature", help="list the blobs of the embedded signature (diagnostic)")
    p.add_argument("executable", type=Path)
    p = sub.add_parser("compare-entitlements", help="check an entitlements plist (e.g. from codesign) against the pinned set")
    p.add_argument("plist", type=Path)
    p = sub.add_parser("fetch-previous")
    p.add_argument("--base-url", required=True)
    p.add_argument("--dest", type=Path, required=True)
    args = parser.parse_args(argv)

    if args.command == "validate-deb":
        errors, warnings = validate_deb(args.deb, args.ldid, args.require_signature)
        for warning in warnings:
            print(f"warning: {warning}")
        for error in errors:
            print(f"error: {error}")
        print("package is valid" if not errors else f"{len(errors)} problem(s) found")
        return 1 if errors else 0
    if args.command == "build-repo":
        versions = build_repo(args.debs, args.out, args.base_url)
        print(f"repository written to {args.out} with versions {', '.join(versions)}")
        return 0
    if args.command == "validate-repo":
        errors = validate_repo(args.repo, args.base_url, args.ldid, args.require_signature)
        for error in errors:
            print(f"error: {error}")
        print("repository is valid" if not errors else f"{len(errors)} problem(s) found")
        return 1 if errors else 0
    if args.command == "check-upgrade":
        errors = check_upgrade(args.new, args.packages.read_text())
        for error in errors:
            print(f"error: {error}")
        print("version is newer than everything published" if not errors else "not an upgrade")
        return 1 if errors else 0
    if args.command == "inspect-signature":
        data = args.executable.read_bytes()
        entitlements, problems = read_embedded_signature(data)
        print(f"executable: {len(data)} bytes, architectures {[hex(a) for a in macho_architectures(data)]}")
        print(f"embedded entitlements: {entitlements}")
        for problem in problems:
            print(f"error: {problem}")
        if entitlements is None:
            print("error: no readable embedded signature")
            return 1
        if entitlements != EXPECTED_ENTITLEMENTS:
            print(f"error: expected {EXPECTED_ENTITLEMENTS}")
            return 1
        if problems:
            return 1
        print("the executable's signature seals exactly the pinned entitlements")
        return 0
    if args.command == "dump-signature":
        print(describe_signature(args.executable.read_bytes()))
        return 0
    if args.command == "compare-entitlements":
        raw = args.plist.read_bytes()
        start = raw.find(b"<?xml")
        if start < 0:
            print(f"error: no entitlements plist in {args.plist} ({raw[:200]!r})")
            return 1
        found = plist_to_python(plistlib.loads(raw[start:]))
        print(f"entitlements read by codesign: {found}")
        if found != EXPECTED_ENTITLEMENTS:
            print(f"error: expected {EXPECTED_ENTITLEMENTS}")
            return 1
        print("codesign agrees with the pinned entitlements")
        return 0
    if args.command == "fetch-previous":
        fetched = fetch_previous(args.base_url, args.dest)
        print(f"fetched {len(fetched)} published package(s): {', '.join(fetched) or 'none'}")
        return 0
    return 2


if __name__ == "__main__":
    sys.exit(main())
