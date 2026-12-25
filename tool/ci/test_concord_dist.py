import sys
import unittest
import hashlib
import json
import tempfile
from pathlib import Path

sys.path.insert(0,str(Path(__file__).resolve().parent))
from concord_dist import verify, verify_staged_macos_intel, ANDROID, SYSTEM, ARCH


class DistTest(unittest.TestCase):
    def test_every_release_arch_and_rejected_tampering(self):
        for platform, targets in [('android', ANDROID.values())]+[
            (os, [f'{a}-{target}' for a in ARCH.values()]) for os,target in SYSTEM.items()
        ]:
            for target in targets:
                with self.subTest(target=target), tempfile.TemporaryDirectory() as tmp:
                    root = Path(tmp)
                    binary, prefix, suffix = {
                        'android': ('libconcord.so','lib','.so'),
                        'windows': ('concord.exe','','.dll'),
                        'linux': ('concord','lib','.so'),
                        'macos': ('concord','lib','.dylib'),
                    }[platform]
                    meta = {'schema':1,'target':target}
                    for component in ['core','tsnet','easytier']:
                        name = binary if component == 'core' else f'{prefix}concord_{component}{suffix}'
                        data = name.encode()
                        (root/name).write_bytes(data)
                        meta[component] = {'file':name, 'sha256':hashlib.sha256(data).hexdigest(), 'pinned':platform!='android'}
                    manifest = root/'dist.json'
                    manifest.write_text(json.dumps(meta))
                    self.assertEqual(len(verify(root, target)),3)
                    with self.assertRaises(ValueError):
                        verify(root,'wrong')
                    (root/binary).write_bytes(b'corrupt')
                    with self.assertRaises(ValueError):
                        verify(root,target)
                    (root/binary).write_bytes(binary.encode())
                    if platform != 'android':
                        meta['tsnet']['pinned']=False
                        manifest.write_text(json.dumps(meta))
                        with self.assertRaises(ValueError):
                            verify(root,target)

    def test_staged_intel_cache_requires_exact_revision_target_files_and_digests(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source, bundle = root / 'source', root / 'bundle'
            source.mkdir()
            bundle.mkdir()
            revision = 'a' * 40
            manifest = {'revision': revision, 'target': 'x86_64-apple-darwin', 'sha256': {}}
            for name in ['concord', 'libconcord_tsnet.dylib', 'libconcord_easytier.dylib']:
                data = name.encode()
                (bundle / name).write_bytes(data)
                manifest['sha256'][name] = hashlib.sha256(data).hexdigest()
            for name in ['LICENSE', 'THIRD_PARTY_NOTICES.md']:
                (source / name).write_text(name)
                (bundle / name).write_text(name)
            record = bundle / 'manifest.json'
            record.write_text(json.dumps(manifest))
            verify_staged_macos_intel(bundle, revision, source)
            with self.assertRaises(ValueError):
                verify_staged_macos_intel(bundle, 'b' * 40, source)
            for field, invalid in [('target', 'aarch64-apple-darwin'), ('sha256', {})]:
                bad = dict(manifest, **{field: invalid})
                record.write_text(json.dumps(bad))
                with self.assertRaises(ValueError):
                    verify_staged_macos_intel(bundle, revision, source)
            record.write_text(json.dumps(manifest))
            for name in ['concord', 'libconcord_tsnet.dylib', 'libconcord_easytier.dylib', 'LICENSE']:
                file = bundle / name
                original = file.read_bytes()
                file.write_bytes(b'corrupt')
                with self.assertRaises(ValueError):
                    verify_staged_macos_intel(bundle, revision, source)
                file.write_bytes(original)
            extra = bundle / 'extra'
            extra.write_text('unexpected')
            with self.assertRaises(ValueError):
                verify_staged_macos_intel(bundle, revision, source)
            extra.unlink()
            (bundle / 'concord').unlink()
            with self.assertRaises(ValueError):
                verify_staged_macos_intel(bundle, revision, source)


if __name__ == '__main__':
    unittest.main()
