import sys
import unittest
import hashlib
import json
import tempfile
from pathlib import Path

sys.path.insert(0,str(Path(__file__).resolve().parent))
from concord_dist import verify, ANDROID, SYSTEM, ARCH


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


if __name__ == '__main__':
    unittest.main()
