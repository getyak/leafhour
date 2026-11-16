"""A completed download survives a crash before backend restore/source 402."""
import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location('recovery', Path(__file__).resolve().parents[1] / 'infra/supabase/recover-objects.py')
recovery = importlib.util.module_from_spec(spec)
spec.loader.exec_module(recovery)


class Resume(unittest.TestCase):
    def test_crash_after_cache_publish_and_before_backend(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            data = b'Only a synthetic cached object.'
            row = {'id': 'test-object', 'version': 'version-before-crash', 'bucket_id': 'reader-originals',
                   'name': 'originals/' + 'a'*64, 'metadata': {'size': len(data), 'eTag': hashlib.md5(data).hexdigest()}}
            checkpoints = {'manifestSha256': 'fixture', 'objects': {}}
            path = root / 'object-cache-checkpoints.json'
            recovery.publish_cache(root, row, data, checkpoints, path)
            # Simulate losing all in-memory state. There is no source request.
            restored = json.loads(path.read_text())
            self.assertEqual(recovery.cached_body(root, row, restored), data)
            row['version'] = 'a-new-source-version'
            with self.assertRaises(recovery.RecoveryError):
                recovery.cached_body(root, row, restored)


if __name__ == '__main__':
    unittest.main()
