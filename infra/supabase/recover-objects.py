#!/usr/bin/env python3
"""Resume a reviewed Storage manifest without changing restored object rows.

Run on the isolated Singapore host. No subscription/credential management is
performed. A source 402 stops immediately; subsequent runs resume per object.
"""
import argparse
import base64
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import stat
import subprocess
import time
import urllib.error
import urllib.parse
import urllib.request

MAX_BYTES = 8 * 1024 * 1024
OBJECT_NAME = re.compile(r'(?:originals/[a-f0-9]{64}(?:/parts/[a-f0-9]{64})?|uploads/[a-f0-9]{64}/[a-f0-9-]{36})\Z')
VERSION = re.compile(r'[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}\Z', re.I)


class RecoveryError(Exception):
    pass


def require(ok, code):
    if not ok:
        raise RecoveryError(code)


def private_json(path, value):
    part = path.with_name(path.name + '.' + secrets.token_hex(8) + '.new')
    try:
        with part.open('x') as f:
            os.chmod(part, 0o600)
            json.dump(value, f, separators=(',', ':'))
            f.flush()
            os.fsync(f.fileno())
        os.replace(part, path)
    finally:
        part.unlink(missing_ok=True)
    fd = os.open(path.parent, os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def env_file(path):
    require(path.is_file() and not path.is_symlink() and not path.stat().st_mode & 0o077, 'UNSAFE_CREDENTIAL_FILE')
    out = {}
    for line in path.read_text().splitlines():
        if not line or line.startswith('#') or '=' not in line:
            continue
        key, value = line.split('=', 1)
        if len(value) >= 2 and value[0] == value[-1] and value[0] in ('"', "'"):
            value = value[1:-1]
        out[key] = value
    return out


def sql(query):
    p = subprocess.run(['podman', 'exec', '-i', 'leafhour-data-db', 'psql', '-X', '-U', 'postgres', '-d', 'postgres', '-At', '-v', 'ON_ERROR_STOP=1'], input=query, text=True, capture_output=True, timeout=30)
    require(p.returncode == 0, 'CANDIDATE_SQL_FAILED')
    return p.stdout.strip()


def rows():
    return json.loads(sql('select json_agg(to_jsonb(o) order by id::text) from storage.objects o;'))


def metadata(row):
    require(row.get('bucket_id') == 'reader-originals' and OBJECT_NAME.fullmatch(row.get('name', '')), 'UNSUPPORTED_OBJECT_NAME')
    size = int(row['metadata']['size'])
    md5 = row['metadata']['eTag'].strip('"').lower()
    require(0 < size <= MAX_BYTES and re.fullmatch('[a-f0-9]{32}', md5), 'UNSUPPORTED_OBJECT_METADATA')
    return size, md5


def backend_file_absent(row):
    metadata(row)
    require(VERSION.fullmatch(row.get('version', '')), 'UNSUPPORTED_OBJECT_VERSION')
    root = Path('/var/lib/leafhour-data/storage')
    require(root.is_dir() and not root.is_symlink() and root.resolve() == root, 'UNSAFE_BACKEND_ROOT')
    parts = ['leafhour', 'leafhour', 'reader-originals', *row['name'].split('/'), row['version']]
    current = root
    for index, part in enumerate(parts):
        current = current / part
        try:
            mode = current.lstat().st_mode
        except FileNotFoundError:
            return True
        require(not stat.S_ISLNK(mode), 'UNSAFE_BACKEND_PATH')
        require(stat.S_ISREG(mode) if index == len(parts)-1 else stat.S_ISDIR(mode), 'UNSAFE_BACKEND_PATH')
    return False


def cache_entry(row, body):
    size, md5 = metadata(row)
    require(len(body) == size and hashlib.md5(body).hexdigest() == md5, 'CACHE_SOURCE_MISMATCH')
    return {'sha256': hashlib.sha256(body).hexdigest(), 'md5': md5, 'size': size,
            'rowSha256': hashlib.sha256(json.dumps(row, sort_keys=True, separators=(',', ':')).encode()).hexdigest()}


def cached_body(root, row, checkpoints):
    entry = checkpoints['objects'].get(row['id'])
    if entry is None:
        return None
    size, md5 = metadata(row)
    row_sha = hashlib.sha256(json.dumps(row, sort_keys=True, separators=(',', ':')).encode()).hexdigest()
    require(entry.get('rowSha256') == row_sha and entry.get('size') == size and entry.get('md5') == md5
            and re.fullmatch('[a-f0-9]{64}', entry.get('sha256', '')), 'CACHE_CHECKPOINT_MISMATCH')
    cache = root / 'verified-object-bytes'
    require(not cache.is_symlink(), 'UNSAFE_CACHE')
    path = cache / entry['sha256']
    if not path.exists():
        return None
    require(not path.is_symlink() and path.is_file() and path.stat().st_size == size
            and not path.stat().st_mode & 0o077, 'UNSAFE_CACHE')
    body = path.read_bytes()
    require(cache_entry(row, body) == entry, 'CACHE_MISMATCH')
    return body


def publish_cache(root, row, body, checkpoints, checkpoint_path):
    entry = cache_entry(row, body)
    cache = root / 'verified-object-bytes'
    cache.mkdir(mode=0o700, exist_ok=True)
    require(not cache.is_symlink() and not cache.stat().st_mode & 0o077, 'UNSAFE_CACHE')
    # Persist the binding before publishing bytes. A crash before publication
    # causes a normal redownload; a crash afterward can resume without source.
    checkpoints['objects'][row['id']] = entry
    private_json(checkpoint_path, checkpoints)
    destination = cache / entry['sha256']
    if destination.exists():
        require(cached_body(root, row, checkpoints) == body, 'CACHE_MISMATCH')
    else:
        part = cache / (entry['sha256'] + '.' + secrets.token_hex(8) + '.part')
        try:
            with part.open('xb') as f:
                os.chmod(part, 0o600)
                f.write(body)
                f.flush()
                os.fsync(f.fileno())
            os.link(part, destination)
            fd = os.open(cache, os.O_RDONLY)
            try:
                os.fsync(fd)
            finally:
                os.close(fd)
        finally:
            part.unlink(missing_ok=True)


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


OPENER = urllib.request.build_opener(NoRedirect(), urllib.request.ProxyHandler({}))


def read_object(base, key, row):
    size, md5 = metadata(row)
    route = '/storage/v1/object/' + urllib.parse.quote(row['bucket_id'] + '/' + row['name'], safe='/')
    headers = {'apikey': key, 'Accept-Encoding': 'identity', 'User-Agent': 'LeafhourMigration/1.0'}
    if key.startswith('eyJ'):
        headers['Authorization'] = 'Bearer ' + key
    try:
        with OPENER.open(urllib.request.Request(base + route, headers=headers), timeout=45) as r:
            require(r.status == 200, 'OBJECT_RESPONSE_STATUS')
            body = r.read(size + 1)
    except urllib.error.HTTPError as e:
        code = e.code
        e.close()
        return code, None
    require(len(body) == size and hashlib.md5(body).hexdigest() == md5, 'OBJECT_HASH_MISMATCH')
    return 200, body


def recover(args):
    os.umask(0o077)
    require(not args.root.is_symlink() and args.root.is_dir() and not args.root.stat().st_mode & 0o077, 'UNSAFE_OPERATOR_ROOT')
    raw = args.manifest.read_bytes()
    require(hashlib.sha256(raw).hexdigest() == args.manifest_sha256, 'MANIFEST_CHANGED')
    manifest = json.loads(raw)
    expected = manifest['objects']
    count = manifest['objectCount']
    require(782 <= count <= 100000 and len(expected) == count and len({r['id'] for r in expected}) == count, 'UNEXPECTED_MANIFEST')
    for row in expected:
        metadata(row)
    require(rows() == expected, 'TARGET_METADATA_DIFFERS')
    src = env_file(args.source_env)
    source = 'https://' + manifest['sourceProjectRef'] + '.supabase.co'
    require(re.fullmatch('[a-z]{20}', manifest['sourceProjectRef']) and src.get('SUPABASE_URL', '').rstrip('/') == source, 'SOURCE_PROJECT_MISMATCH')
    source_key = src.get('SUPABASE_SECRET_KEY', '')
    require(source_key.startswith(('eyJ', 'sb_secret_')), 'SOURCE_CREDENTIAL_UNAVAILABLE')
    target = env_file(Path('/etc/leafhour-data/storage.env'))['SERVICE_KEY']
    helper = args.helper.read_bytes()
    require(hashlib.sha256(helper).hexdigest() == args.helper_sha256, 'HELPER_CHANGED')
    code = helper.decode()
    needle = 'if (require.main === module) void main();'
    require(code.count(needle) == 1, 'HELPER_ENTRY_CHANGED')
    code = code.replace(needle, 'void main();')
    receipt_path = args.root / 'object-recovery-receipt.json'
    receipt = {'manifestSha256': args.manifest_sha256, 'helperSha256': args.helper_sha256, 'results': [], 'complete': False, 'productionSwitched': False}
    # Every run rechecks the actual API; old receipts never stand in for bytes.
    with (args.root / 'candidate-object-recovery.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        require(rows() == expected, 'TARGET_METADATA_DIFFERS')
        checkpoint_path = args.root / 'object-cache-checkpoints.json'
        if checkpoint_path.exists():
            require(not checkpoint_path.is_symlink(), 'UNSAFE_CHECKPOINT')
            checkpoints = json.loads(checkpoint_path.read_text())
            require(checkpoints['manifestSha256'] == args.manifest_sha256, 'CHECKPOINT_MANIFEST_CHANGED')
        else:
            checkpoints = {'manifestSha256': args.manifest_sha256, 'objects': {}}
        if receipt_path.exists():
            os.link(receipt_path, args.root / ('object-recovery-receipt-' + str(time.time_ns()) + '.json'))
        private_json(receipt_path, receipt)
        for row in expected:
            absent = backend_file_absent(row)
            status, body = (404, None) if absent else read_object('http://127.0.0.1:18430', target, row)
            if absent:
                body = cached_body(args.root, row, checkpoints)
                if body is None:
                    status, body = read_object(source, source_key, row)
                    if status != 200:
                        receipt['stopped'] = {'sourceStatus': status, 'objectId': row['id']}
                        private_json(receipt_path, receipt)
                        require(rows() == expected, 'TARGET_METADATA_CHANGED')
                        print(json.dumps({'verified': len(receipt['results']), 'total': count, 'sourceStatus': status, 'complete': False}))
                        return 20 if status == 402 else 21
                    publish_cache(args.root, row, body, checkpoints, checkpoint_path)
                size, md5 = metadata(row)
                sha = hashlib.sha256(body).hexdigest()
                payload = {'row': row, 'size': size, 'md5': md5, 'sha256': sha, 'sourceBase64': base64.b64encode(body).decode()}
                p = subprocess.run(['podman', 'exec', '-i', 'leafhour-data-storage', 'node', '-e', code], input=json.dumps(payload), text=True, capture_output=True, timeout=60)
                result = json.loads(p.stdout)
                require(p.returncode == 0 and result.get('result') in ('restored', 'already_present'), 'BACKEND_RESTORE_FAILED')
                require(rows() == expected, 'TARGET_METADATA_CHANGED')
                status, body = read_object('http://127.0.0.1:18430', target, row)
            require(status == 200, 'TARGET_OBJECT_UNAVAILABLE')
            receipt['results'].append({'id': row['id'], 'bytes': len(body), 'sha256': hashlib.sha256(body).hexdigest(), 'apiVerified': True})
            private_json(receipt_path, receipt)
        require(rows() == expected, 'TARGET_METADATA_CHANGED')
        receipt['complete'] = True
        private_json(receipt_path, receipt)
        print(json.dumps({'verified': count, 'complete': True, 'productionSwitched': False}))
        return 0


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ('root', 'manifest', 'source-env', 'helper'):
        p.add_argument('--' + name, type=Path, required=True)
    for name in ('manifest-sha256', 'helper-sha256'):
        p.add_argument('--' + name, required=True)
    try:
        return recover(p.parse_args())
    except Exception as e:
        print(json.dumps({'complete': False, 'error': str(e) if isinstance(e, RecoveryError) else 'RECOVERY_FAILED'}))
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
