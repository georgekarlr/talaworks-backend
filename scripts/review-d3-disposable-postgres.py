#!/usr/bin/env python3
"""Manual, offline D3 database review. No DSN or existing cluster accepted."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import socket
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
TAIL = tuple((f'docs/sql/hosted-d3-workflow-{name}-candidate.sql', sha) for name, sha in (
    ('recovery-operator-discovery', 'e595316c45b4adedddcb65d98af4280279270b67'),
    ('recovery-assigned-inspection', 'c6ce115433da675b2ff8f463a35cc3ad17ab2885'),
    ('recovery-recheck-projection', '3d33da19a6dd1435639e46a14713ee7d9ddfe81e'),
    ('recovery-removal-projection', 'cd78e08f34cc80e54c77a3869874fc03abc8513d'),
    ('contract-reconciliation', '8778823b3a38f24b23e8d3c853e9dd9b72a8cf5b'),
    ('writer-drain-inventory', 'f12496a1059d88108ec2f11fb8a74d58d64ebf8d'),
    ('writer-completion-evidence', '0da14f49f0778c4220ce0ef4784cabf4726eace1'),
    ('writer-completion-quote', 'd393c5ee97514b7403e378c423d4aa7e20af529c'),
    ('writer-completion-reserve', 'bad7f0d40e848b8a8f100fdfe96847ab710765e9'),
    ('writer-collector-checkpoint', '1e867d17a9ebcbbb81c99a283f814817d0f2d00f'),
))
PROBE = 'tests/sql/d3-closed-writer-review.sql'
MAX_FILE = 2 * 1024 * 1024
MAX_TOTAL = 32 * 1024 * 1024


def require(condition, message):
    if not condition:
        raise ValueError(message)


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, 'Duplicate manifest key')
        result[key] = value
    return result


def blob_sha(data):
    return hashlib.sha1(f'blob {len(data)}\0'.encode() + data).hexdigest()


def read_sql(root, name):
    require(isinstance(name, str) and re.fullmatch(r'(?:docs/sql|supabase/migrations|tests/sql/fixtures)/[A-Za-z0-9_/-]+\.sql', name), 'Invalid SQL path')
    parts = name.split('/')
    require(all(parts) and all(x not in ('.', '..') for x in parts), 'Invalid SQL path components')
    path = root
    for part in parts:
        path = path / part
        require(not path.is_symlink(), 'SQL symlink refused')
    require(path.is_file() and path.stat().st_size <= MAX_FILE, 'SQL missing or too large')
    data = path.read_bytes()
    require(0 < len(data) <= MAX_FILE and b'\0' not in data, 'Invalid SQL bytes')
    data.decode('utf-8')
    return data


def verify_manifest(root, raw, required_tail=TAIL):
    """Return immutable staged bytes, not mutable paths to execute later."""
    require(len(raw) <= 65536, 'Manifest too large')
    manifest = json.loads(raw, object_pairs_hook=unique_object)
    require(isinstance(manifest, dict) and set(manifest) == {'version', 'steps'} and type(manifest['version']) is int and manifest['version'] == 1, 'Invalid manifest')
    steps = manifest['steps']
    require(isinstance(steps, list) and len(required_tail) < len(steps) <= 256, 'Reviewed historical prefix required')
    found, paths, staged, total = [], set(), [], 0
    for step in steps:
        require(isinstance(step, dict) and set(step) == {'path', 'blobSha'}, 'Invalid manifest step')
        name, sha = step['path'], step['blobSha']
        require(isinstance(sha, str) and re.fullmatch(r'[a-f0-9]{40}', sha), 'Invalid Git blob SHA')
        data = read_sql(root, name)
        require(name not in paths and blob_sha(data) == sha, 'Duplicate SQL path or blob mismatch: ' + name)
        paths.add(name)
        found.append((name, sha))
        total += len(data)
        require(total <= MAX_TOTAL, 'Manifest SQL exceeds total byte budget')
        staged.append((name, data))
    require(tuple(found[-len(required_tail):]) == required_tail, 'Reviewed D3 tail missing, reordered, or changed')
    return tuple(staged)


def run_disposable(staged, probe, pg_bin):
    require(sys.platform == 'linux' and os.geteuid() != 0, 'Run as an unprivileged Linux user')
    require({name for _, name in socket.if_nameindex()} == {'lo'}, 'Use an isolated network namespace with loopback only')
    require(pg_bin.is_absolute() and pg_bin.is_dir(), 'Provide an absolute PostgreSQL bin directory')
    for name in ('initdb', 'pg_ctl', 'psql', 'postgres'):
        require((pg_bin / name).is_file() and os.access(pg_bin / name, os.X_OK), 'Missing PostgreSQL binary: ' + name)
    work = Path(tempfile.mkdtemp(prefix='tw-d3-review-', dir='/tmp'))
    data, sock, home = work / 'data', work / 'socket', work / 'home'
    sock.mkdir(mode=0o700)
    home.mkdir(mode=0o700)
    env = {'PATH': str(pg_bin) + ':/usr/bin:/bin', 'HOME': str(home), 'LC_ALL': 'C', 'TZ': 'UTC', 'PGCONNECT_TIMEOUT': '3'}
    def command(name, args, timeout=180, **kwargs):
        return subprocess.run([str(pg_bin / name), *args], env=env, cwd=work, timeout=timeout, check=True, stdin=subprocess.DEVNULL, **kwargs)
    attempted_start = False
    try:
        command('initdb', ['-D', str(data), '--username=postgres', '--auth=trust', '--encoding=UTF8', '--no-locale'])
        # Paths come from mkdtemp under /tmp, not caller-supplied server options.
        options = f"-c listen_addresses='' -c unix_socket_directories={sock} -c unix_socket_permissions=0700 -c port=5432"
        attempted_start = True
        command('pg_ctl', ['-D', str(data), '-l', str(work / 'server.log'), '-o', options, '-w', '-t', '30', 'start'], timeout=40)
        client = ['-X', '-w', '-h', str(sock), '-p', '5432', '-U', 'postgres', '-d', 'postgres', '-v', 'ON_ERROR_STOP=1']
        check = command('psql', client + ['-Atc', "SELECT current_setting('data_directory') || '|' || current_setting('listen_addresses')"], capture_output=True, text=True)
        require(check.stdout.strip() == str(data) + '|', 'Unexpected database endpoint')
        for i, (name, body) in enumerate((*staged, (PROBE, probe)), 1):
            sql = work / f'{i:03}.sql'
            sql.write_bytes(body)
            print(f'[{i}/{len(staged)+1}] {name}', flush=True)
            command('psql', client + ['-f', str(sql)])
        print('PASS: isolated SQL manifest and closed-writer probe. Not release authorization.')
    finally:
        # Stop only the newly created cluster; retain scratch if shutdown fails.
        if attempted_start and (data / 'postmaster.pid').exists():
            try:
                command('pg_ctl', ['-D', str(data), '-m', 'fast', '-w', '-t', '30', 'stop'], timeout=40)
            except (OSError, subprocess.SubprocessError):
                print(f'Local scratch cluster shutdown failed; inspect {work}', file=sys.stderr)
                raise
        require(not (data / 'postmaster.pid').exists(), 'Local cluster may still be running; scratch retained at ' + str(work))
        shutil.rmtree(work)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--print-tail', action='store_true')
    mode.add_argument('--check', action='store_true')
    mode.add_argument('--run', action='store_true')
    parser.add_argument('--manifest', type=Path)
    parser.add_argument('--pg-bin', type=Path)
    args = parser.parse_args()
    if args.print_tail:
        print(json.dumps({'version': 1, 'steps': [{'path': p, 'blobSha': s} for p, s in TAIL]}, indent=2))
        return
    require(args.manifest is not None and args.manifest.is_file() and args.manifest.stat().st_size <= 65536, 'Provide a reviewed ordered manifest')
    staged = verify_manifest(ROOT, args.manifest.read_bytes())
    if args.check:
        print(f'PASS: {len(staged)} SQL blobs match reviewed manifest and pinned tail; dependency/execution not verified.')
        return
    require(args.pg_bin is not None, 'Provide --pg-bin')
    probe = (ROOT / PROBE).read_bytes()
    require(0 < len(probe) <= MAX_FILE and b'\0' not in probe, 'Invalid closed-writer probe')
    run_disposable(staged, probe, args.pg_bin)


if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError, subprocess.SubprocessError) as exc:
        print(f'D3 disposable review failed: {exc}', file=sys.stderr)
        sys.exit(1)
