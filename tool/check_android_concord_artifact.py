"""Read-only structural checks for an FIC Concord Android build.

This does not verify a signing identity, install the app, or test VPN traffic.
Run apksigner and Android acceptance separately.
"""

import argparse
import hashlib
import io
import json
import re
import struct
from pathlib import Path
from zipfile import BadZipFile, ZIP_DEFLATED, ZIP_STORED, ZipFile

CONCORD_LIBS = {"libconcord.so", "libconcord_tsnet.so", "libcore_jni.so"}
CONCORD_MOBILE = "Lcom/follow/clash/concord/mobile/Mobile;"
MIHOMO_MOBILE = "Lcom/follow/clash/core/mobile/Mobile;"
ABIS = {
    "arm64-v8a": (2, 183, 16384),
    "armeabi-v7a": (1, 40, 4096),
    "x86_64": (2, 62, 16384),
}


class ArtifactError(ValueError):
    pass


def need(ok, message):
    if not ok:
        raise ArtifactError(message)


def read_elf(stream, size, abi):
    elf_class, machine, minimum = ABIS[abi]
    header_size = 64 if elf_class == 2 else 52
    header = stream.read(header_size)
    need(len(header) == header_size and header[:4] == b"\x7fELF", "not an ELF library")
    need(header[4:7] == bytes((elf_class, 1, 1)), "wrong ELF class or byte order")
    need(struct.unpack_from("<HHI", header, 16) == (3, machine, 1), "wrong library ABI")
    if elf_class == 2:
        offset = struct.unpack_from("<Q", header, 32)[0]
        entry_size, count = struct.unpack_from("<HH", header, 54)
        expected_entry_size = 56
    else:
        offset = struct.unpack_from("<I", header, 28)[0]
        entry_size, count = struct.unpack_from("<HH", header, 42)
        expected_entry_size = 32
    need(
        entry_size == expected_entry_size and 0 < count <= 512
        and header_size <= offset <= size - count * entry_size,
        "invalid ELF program header table",
    )
    stream.seek(offset)
    aligns = []
    for _ in range(count):
        entry = stream.read(entry_size)
        if elf_class == 2:
            kind, _, file_offset, address, _, file_size, memory_size, align = (
                struct.unpack("<IIQQQQQQ", entry)
            )
        else:
            kind, file_offset, address, _, file_size, memory_size, _, align = (
                struct.unpack("<IIIIIIII", entry)
            )
        if kind != 1:  # PT_LOAD
            continue
        need(file_offset <= size - file_size and file_size <= memory_size, "invalid load range")
        need(
            align >= minimum and align & (align - 1) == 0
            and (address - file_offset) % align == 0,
            f"load segment not aligned to {minimum} bytes",
        )
        aligns.append(align)
    need(aligns, "ELF contains no load segments")
    return min(aligns)


def zip_data_offset(stream, info):
    stream.seek(info.header_offset)
    header = stream.read(30)
    need(len(header) == 30 and header[:4] == b"PK\x03\x04", "invalid local ZIP header")
    name_len, extra_len = struct.unpack_from("<HH", header, 26)
    return info.header_offset + 30 + name_len + extra_len


def dex_mobile_classes(dex):
    # Resolve actual class_def descriptors, not arbitrary strings mentioning a class.
    def bounds(offset, count, width):
        need(count == 0 or (112 <= offset <= len(dex) - count * width), "malformed DEX table")

    need(
        len(dex) >= 112 and dex[:4] == b"dex\n"
        and struct.unpack_from("<I", dex, 32)[0] == len(dex)
        and struct.unpack_from("<I", dex, 40)[0] == 0x12345678,
        "unsupported DEX format",
    )
    ns, strings, nt, types = struct.unpack_from("<IIII", dex, 56)
    nc, classes = struct.unpack_from("<II", dex, 96)
    for offset, count, width in [(strings, ns, 4), (types, nt, 4), (classes, nc, 32)]:
        bounds(offset, count, width)
    # First find the two relevant string IDs once. Signed test packages with several
    # DEX files can contain type references without defining the class in that DEX.
    targets = {}
    wanted = {name.encode("ascii"): name for name in (CONCORD_MOBILE, MIHOMO_MOBILE)}
    for i in range(ns):
        at = struct.unpack_from("<I", dex, strings + 4 * i)[0]
        need(112 <= at < len(dex), "malformed DEX string offset")
        for n in range(5):  # Skip the ULEB128 UTF-16 length.
            need(at + n < len(dex), "truncated DEX string")
            if dex[at + n] & 128 == 0:
                start = at + n + 1
                end = dex.find(b"\0", start, min(start + 96, len(dex)))
                if end >= 0:
                    match = wanted.get(dex[start:end])
                    if match:
                        targets[i] = match
                break
        else:
            raise ArtifactError("malformed DEX string length")
    result = []
    for i in range(nc):
        type_id = struct.unpack_from("<I", dex, classes + 32 * i)[0]
        need(type_id < nt, "malformed DEX class type")
        string_id = struct.unpack_from("<I", dex, types + 4 * type_id)[0]
        need(string_id < ns, "malformed DEX descriptor index")
        if string_id in targets:
            result.append(targets[string_id])
    return result


def inspect(path, kind, profile, expected_abis, require_direct_map=False, preserve_sing_box=False):
    need(len(set(expected_abis)) == len(expected_abis), "duplicate expected ABI")
    need(all(abi in ABIS for abi in expected_abis), "unknown expected ABI")
    need(kind == "apk" or profile == "dual", "AAR only supports the isolated Concord profile")
    prefix = "lib" if kind == "apk" else "jni"
    need_legacy = kind == "apk" and profile == "dual"
    need(not preserve_sing_box or need_legacy, "sing-box preservation applies to the FIC APK")
    libraries = CONCORD_LIBS | ({"libclash.so"} if need_legacy else set())
    if preserve_sing_box:
        libraries = libraries | {"libbox.so"}
    if kind == "apk":
        need(profile != "dual" or expected_abis, "specify the APK target ABIs")
    result = {"kind": kind, "profile": profile, "abis": {}, "verify_signature_and_vpn_separately": True}
    with path.open("rb") as raw, ZipFile(raw) as archive:
        entries = archive.infolist()
        names = {item.filename for item in entries}
        need(len(names) == len(entries), "duplicate ZIP entry")
        found_abis = set()
        for filename in names:
            parts = filename.split("/")
            if len(parts) == 3 and parts[0] == prefix and parts[-1] in libraries:
                found_abis.add(parts[1])
        need(found_abis == set(expected_abis), "native libraries do not match expected ABIs")
        for abi in expected_abis:
            result["abis"][abi] = {}
            for name in sorted(libraries):
                entry = f"{prefix}/{abi}/{name}"
                need(entry in names, f"{entry}: missing required library")
                info = archive.getinfo(entry)
                need(0 < info.file_size <= 160 * 1024 * 1024, f"{entry}: unsupported size")
                try:
                    with archive.open(info) as stream:
                        alignment = read_elf(stream, info.file_size, abi)
                    with archive.open(info) as stream:
                        digest = hashlib.file_digest(stream, "sha256").hexdigest()
                except ArtifactError as exc:
                    raise ArtifactError(f"{entry}: {exc}") from exc
                record = {"load_alignment": alignment, "sha256": digest}
                if kind == "apk":
                    need(info.compress_type in (ZIP_STORED, ZIP_DEFLATED), f"{entry}: unsupported compression")
                    if info.compress_type == ZIP_STORED:
                        need(zip_data_offset(raw, info) % ABIS[abi][2] == 0, f"{entry}: unaligned zip payload")
                        record["packaging"] = "direct-map-aligned"
                    else:
                        need(not require_direct_map, f"{entry}: compressed; direct mapping unavailable")
                        record["packaging"] = "compressed; verify platform extraction"
                result["abis"][abi][name] = record
        if kind == "aar":
            need("classes.jar" in names, "AAR missing classes.jar")
            need(archive.getinfo("classes.jar").file_size <= 8 * 1024 * 1024, "unexpected classes.jar size")
            with ZipFile(io.BytesIO(archive.read("classes.jar"))) as classes:
                members = classes.namelist()
                required = CONCORD_MOBILE[1:-1] + ".class"
                old = MIHOMO_MOBILE[1:-1] + ".class"
                need(members.count(required) == 1 and old not in members, "unexpected Concord JNI class namespace")
        else:
            seen = []
            dex_entries = sorted(name for name in names if re.fullmatch(r"classes(?:[2-9]|[1-9][0-9]+)?\.dex", name))
            need(dex_entries, "APK missing classes.dex")
            for entry in dex_entries:
                need(archive.getinfo(entry).file_size <= 64 * 1024 * 1024, f"{entry}: DEX too large")
                seen.extend(dex_mobile_classes(archive.read(entry)))
            if need_legacy:
                need(seen.count(CONCORD_MOBILE) == 1 and seen.count(MIHOMO_MOBILE) == 1, "APK does not define two separate JNI namespaces")
            else:
                need(seen.count(MIHOMO_MOBILE) == 1 and CONCORD_MOBILE not in seen, "upstream fixture JNI namespace mismatch")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("file", type=Path)
    parser.add_argument("--kind", required=True, choices=["apk", "aar"])
    parser.add_argument("--profile", choices=["dual", "upstream-fixture"], default="dual")
    parser.add_argument("--abi", required=True, action="append", choices=ABIS)
    parser.add_argument("--require-direct-map", action="store_true")
    parser.add_argument("--preserve-sing-box", action="store_true", help="also require the existing Android libbox for every ABI")
    args = parser.parse_args()
    try:
        print(json.dumps(inspect(args.file, args.kind, args.profile, args.abi, args.require_direct_map, args.preserve_sing_box), indent=2))
    except (ArtifactError, BadZipFile, OSError, struct.error) as exc:
        parser.exit(1, f"Android Concord artifact rejected: {exc}\n")


if __name__ == "__main__":
    main()
