import io
import struct
import tempfile
import unittest
import warnings
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

from check_android_concord_artifact import (
    ABIS, CONCORD_LIBS, CONCORD_MOBILE, MIHOMO_MOBILE, ArtifactError, inspect,
)


def elf(machine=183, alignment=16384):
    value = bytearray(120)
    value[:7] = b"\x7fELF\x02\x01\x01"
    struct.pack_into("<HHI", value, 16, 3, machine, 1)
    struct.pack_into("<Q", value, 32, 64)
    struct.pack_into("<HH", value, 54, 56, 1)
    struct.pack_into("<IIQQQQQQ", value, 64, 1, 4, 0, 0, 0, len(value), len(value), alignment)
    return value


def dex(defined=(0, 1), names=(CONCORD_MOBILE, MIHOMO_MOBILE)):
    strings = 112
    types = strings + 4 * len(names)
    classes = types + 4 * len(names)
    strings_blob = classes + 32 * len(defined)
    value = bytearray(strings_blob)
    value[:8] = b"dex\n039\0"
    struct.pack_into("<I", value, 40, 0x12345678)
    struct.pack_into("<IIII", value, 56, len(names), strings, len(names), types)
    struct.pack_into("<II", value, 96, len(defined), classes)
    for i, name in enumerate(names):
        struct.pack_into("<I", value, strings + 4 * i, len(value))
        struct.pack_into("<I", value, types + 4 * i, i)
        value += bytes((len(name),)) + name.encode("ascii") + b"\0"
    for i, type_id in enumerate(defined):
        struct.pack_into("<I", value, classes + 32 * i, type_id)
    struct.pack_into("<I", value, 32, len(value))
    return value


class ArtifactChecks(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)

    def apk(self, drop=None, mung=None, classes=None, duplicate=False, extra_abi=False):
        target = self.root / "test.apk"
        with ZipFile(target, "w", ZIP_DEFLATED) as archive:
            for name in sorted(CONCORD_LIBS | {"libclash.so"}):
                if name != drop:
                    archive.writestr(
                        f"lib/arm64-v8a/{name}",
                        mung(name) if mung is not None else elf(),
                    )
            archive.writestr("classes.dex", dex() if classes is None else classes)
            if extra_abi:
                archive.writestr("lib/x86_64/libconcord.so", elf(machine=62))
            if duplicate:
                with warnings.catch_warnings():
                    warnings.simplefilter("ignore", UserWarning)
                    archive.writestr("classes.dex", dex())
        return target

    def check_apk(self, path, **options):
        return inspect(path, "apk", "dual", ["arm64-v8a"], **options)

    def test_apk_allows_compressed_elf_but_reports_extraction_required(self):
        checked = self.check_apk(self.apk())
        self.assertTrue(checked["verify_signature_and_vpn_separately"])
        self.assertEqual(ABIS["arm64-v8a"][2], checked["abis"]["arm64-v8a"]["libconcord.so"]["load_alignment"])
        self.assertIn("compressed", checked["abis"]["arm64-v8a"]["libclash.so"]["packaging"])

    def test_strict_direct_mapping_rejects_compressed_lib(self):
        with self.assertRaisesRegex(ArtifactError, "direct mapping unavailable"):
            self.check_apk(self.apk(), require_direct_map=True)

    def test_arm64_4k_elf_rejected(self):
        with self.assertRaisesRegex(ArtifactError, "aligned to 16384"):
            self.check_apk(self.apk(mung=lambda name: elf(alignment=4096) if name == "libconcord.so" else elf()))

    def test_wrong_machine_rejected(self):
        with self.assertRaisesRegex(ArtifactError, "wrong library ABI"):
            self.check_apk(self.apk(mung=lambda name: elf(machine=62) if name == "libconcord.so" else elf()))

    def test_requires_existing_mihomo_binary_and_all_concord_binaries(self):
        for name in CONCORD_LIBS | {"libclash.so"}:
            with self.subTest(name=name), self.assertRaisesRegex(ArtifactError, f"{name}: missing"):
                self.check_apk(self.apk(drop=name))

    def test_checks_sing_box_preservation_when_requested(self):
        with self.assertRaisesRegex(ArtifactError, "libbox.so: missing"):
            self.check_apk(self.apk(), preserve_sing_box=True)

    def test_validates_classes_not_just_dex_references(self):
        with self.assertRaisesRegex(ArtifactError, "two separate JNI namespaces"):
            self.check_apk(self.apk(classes=dex(defined=(0,))))

    def test_duplicate_dex_entries_rejected(self):
        with self.assertRaisesRegex(ArtifactError, "duplicate ZIP"):
            self.check_apk(self.apk(duplicate=True))

    def test_unexpected_abi_rejected(self):
        with self.assertRaisesRegex(ArtifactError, "expected ABIs"):
            self.check_apk(self.apk(extra_abi=True))

    def test_aar_namespace_does_not_shadow_mihomo(self):
        target = self.root / "test.aar"
        for retain_legacy in [False, True]:
            blob = io.BytesIO()
            with ZipFile(blob, "w") as classes:
                classes.writestr(CONCORD_MOBILE[1:-1] + ".class", b"fixture")
                if retain_legacy:
                    classes.writestr(MIHOMO_MOBILE[1:-1] + ".class", b"fixture")
            with ZipFile(target, "w") as aar:
                for name in CONCORD_LIBS:
                    aar.writestr(f"jni/arm64-v8a/{name}", elf())
                aar.writestr("classes.jar", blob.getvalue())
            if retain_legacy:
                with self.assertRaisesRegex(ArtifactError, "class namespace"):
                    inspect(target, "aar", "dual", ["arm64-v8a"])
            else:
                self.assertTrue(inspect(target, "aar", "dual", ["arm64-v8a"])["abis"])


if __name__ == "__main__":
    unittest.main()
