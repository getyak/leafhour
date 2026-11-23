#!/usr/bin/env python3
"""Read-only final cutover gate. Never freezes, deploys or changes a service."""
import argparse
import datetime
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import sys

spec = importlib.util.spec_from_file_location('recovery', Path(__file__).with_name('recover-objects.py'))
recovery = importlib.util.module_from_spec(spec)
spec.loader.exec_module(recovery)


def final_delta_valid(receipt, manifest_sha, project_ref, now):
    try:
        captured = datetime.datetime.fromisoformat(receipt['capturedAt']).timestamp()
        return (0 <= now - captured <= 300 and receipt['sourceProjectRef'] == project_ref
                and receipt['sourceWritesFrozen'] is True
                and receipt['sourceQueuesDrained'] is True and receipt['pgNetPending'] == 0
                and receipt['uncertainProviderJobs'] == 0
                and receipt['sourceStorageManifestSha256'] == manifest_sha
                and re.fullmatch('[a-f0-9]{64}', receipt['sourceTableManifestSha256']) is not None
                and receipt['sourceTableManifestSha256'] == receipt['targetTableManifestSha256'])
    except (KeyError, ValueError, TypeError):
        return False


def acceptance_valid(receipt, expected_commit, now):
    try:
        captured = datetime.datetime.fromisoformat(receipt['capturedAt']).timestamp()
        needed = ('webPassword', 'webOtp', 'webAppleOriginalIdentity', 'webGoogleOriginalIdentity',
                  'nativePassword', 'nativeRelaunch', 'migratedSessionRefresh', 'signedDownloads',
                  'signedUpload', 'publicBoundary', 'dataIntegrity')
        return (re.fullmatch('[a-f0-9]{40}', expected_commit) is not None
                and receipt['sourceCommit'] == expected_commit and 0 <= now-captured <= 86400
                and all(receipt['checks'].get(key) is True for key in needed))
    except (KeyError, ValueError, TypeError):
        return False


def run(args):
    raw = args.manifest.read_bytes()
    recovery.require(hashlib.sha256(raw).hexdigest() == args.manifest_sha256, 'MANIFEST_CHANGED')
    manifest = json.loads(raw)
    expected = manifest['objects']
    count = manifest['objectCount']
    recovery.require(count >= 782 and len(expected) == count, 'UNEXPECTED_MANIFEST')
    target = recovery.env_file(Path('/etc/leafhour-data/storage.env'))['SERVICE_KEY']
    metadata_equal = recovery.rows() == expected
    found = 0
    missing = 0
    unavailable = 0
    total_bytes = 0
    for row in expected:
        absent = recovery.backend_file_absent(row)
        status, body = ((404, None) if absent
                        else recovery.read_object('http://127.0.0.1:18430', target, row))
        if status == 200:
            found += 1
            total_bytes += len(body)
        elif absent:
            missing += 1
        else:
            unavailable += 1
    final = json.loads(args.final_delta_receipt.read_text()) if args.final_delta_receipt else {}
    now = datetime.datetime.now(datetime.timezone.utc).timestamp()
    delta_ok = final_delta_valid(final, args.manifest_sha256, manifest['sourceProjectRef'], now)
    accepted = json.loads(args.acceptance_receipt.read_text()) if args.acceptance_receipt else {}
    acceptance_ok = acceptance_valid(accepted, args.source_commit, now)
    # Recheck after all byte reads: a changing metadata set invalidates the gate.
    metadata_equal = metadata_equal and recovery.rows() == expected
    result = {'readOnly': True, 'objectsVerified': found, 'objectsMissing': missing,
              'objectsUnavailable': unavailable, 'expectedObjects': count,
              'verifiedBytes': total_bytes, 'metadataUnchanged': metadata_equal,
              'freshFrozenDeltaVerified': delta_ok,
              'independentAcceptanceVerified': acceptance_ok,
              'activationAllowed': found == count and metadata_equal and delta_ok and acceptance_ok}
    print(json.dumps(result))
    return 0 if result['activationAllowed'] else 2


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--manifest', type=Path, required=True)
    p.add_argument('--manifest-sha256', required=True)
    p.add_argument('--source-commit', required=True)
    p.add_argument('--final-delta-receipt', type=Path)
    p.add_argument('--acceptance-receipt', type=Path)
    try:
        return run(p.parse_args())
    except Exception as e:
        print(json.dumps({'readOnly': True, 'activationAllowed': False,
                          'error': str(e) if isinstance(e, recovery.RecoveryError) else 'PREFLIGHT_FAILED'}))
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
