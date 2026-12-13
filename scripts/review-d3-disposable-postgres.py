#!/usr/bin/env python3
"""Manual, offline D3 database review. No DSN or existing cluster accepted."""
import argparse
from contextlib import contextmanager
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
# Exact historical blobs that have no outer BEGIN/COMMIT. Do not wrap
# self-managed candidates or silently accept edits to these reviewed files.
EXTERNAL_TRANSACTIONS = {
    'tests/sql/auth-fixture.sql': 'd30bef8ed673ae97e0d8d9fff816e4877e356859',
    'docs/sql/hosted-machine-foundation-13d10a.sql': '9932ef5b2338eae21e94fe3336aec488f032bd5e',
    'docs/sql/hosted-machine-guard-hook-13d10b.sql': '9901b196e19ee8575bdaf3a7a37df28394c6e366',
    'docs/sql/hosted-machine-issuer-13d10c.sql': 'ef7faa6e46da09bd344a13d37393c54698cb7edd',
    'docs/sql/hosted-machine-session-boundary-13d10d.sql': 'defe802387271b4af523e2a6fb8da838c3f36a47',
    'docs/sql/hosted-machine-operation-bindings-13d10e.sql': '9a4327a27e03cd3143d1418b25f94e128e3e40b7',
    'docs/sql/hosted-machine-domain-rpcs-13d10f.sql': '6d179825aec7ea80581e948772a2473e046e9c45',
    'docs/sql/hosted-machine-subject-isolation-13d11a.sql': '5c2ac5d7e02caee3cb39d6ccf043a61b205d78d0',
    'docs/sql/hosted-canonical-ledger-13d10g.sql': '50daca549a35e15b17558d11ebfcf6a3c3afb2dc',
    'docs/sql/hosted-canonical-operations-13d10h.sql': '3cff3b99ed9fe71e45cecb30fb0f50d93ec4ced7',
    'docs/sql/hosted-canonical-publication-13d10i.sql': '63b5e636a82b045459ab8fbf3aa3fc62dcba3ba4',
    'docs/sql/hosted-canonical-legacy-retirement-13d10j.sql': '20982186e390a5afb575476674a898367cf28e68',
    'docs/sql/hosted-canonical-retention-inspection-13d10k.sql': '1030259ecc910ee64d81b43d4dab4e255c083377',
    'docs/sql/hosted-canonical-lifecycle-13d10l.sql': 'de269d25a86a5b4e2870cdb47f0d087be413cc60',
    'docs/sql/hosted-user-storage-proof-13d16a.sql': '33c65b2896c5a7278ee445dfc4709b3ffc76e3ea',
    'docs/sql/hosted-user-session-operations-13d16b.sql': '3ffbdb8b10f84066b6dc6d1a045474597c712b94',
    'docs/sql/hosted-user-storage-rpc-13d16c.sql': '1e174267ada6cd9213be86f486896cbd65470ba3',
    'docs/sql/hosted-organization-database-quota-d3-candidate.sql': '33d0bf975f4d4879d975c3833abef92c7a90e7e0',
    'docs/sql/hosted-ledger-concurrency-13d18.sql': '850cd21920d41f033006be9a5ff9c4b18224a65a',
    'docs/sql/hosted-closed-user-rpc-delegation-13d21a.sql': '9e550d0a5ba8228960064a18c99f16758598cc38',
    'docs/sql/hosted-request-destination-scope-13d21b.sql': '14ff3c135bd4a2b2fbaeb50690ad05b7fb74f0ef',
    'docs/sql/hosted-user-recovery-inspection-13d21c.sql': 'bbf0261a5011c58328a4626cb0154ae25355bc49',
}
INCOMPATIBLE_BASELINE = 'docs/sql/hosted-organization-database-quota-13d17.sql'
INCOMPATIBLE_CONSOLIDATED_LEDGER = 'docs/sql/hosted-canonical-v2-consolidated-13d9j.sql'
PLATFORM_FIXTURE = 'tests/sql/fixtures/d3-hosted-platform-review.sql'
ROLE_PROBE = 'tests/sql/fixtures/d3-hosted-role-baseline-probe.sql'
TOMBSTONE_FIXTURE = 'tests/sql/fixtures/d3-disabled-registry-tombstone-review.sql'
FIXTURE_PINS = {
    PLATFORM_FIXTURE: 'ebcb013256bb6cf2eeb5e3847717b45f85f25eac',
    ROLE_PROBE: '0cc4debcda19b7b087ce090ba536d886b93ba1d8',
    TOMBSTONE_FIXTURE: '9d237233ca4b03a2afad08c5ebf616f14cca36a8',
}
FIXTURE_MARKER = 'd3-fixture-v1'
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


def transaction_args(name, data):
    """Reviewed source-specific wrapping; this is not a SQL parser."""
    require(name != INCOMPATIBLE_BASELINE, 'Original 38-table quota baseline is incompatible with D3')
    require(name != INCOMPATIBLE_CONSOLIDATED_LEDGER, 'Consolidated 13D9J is an alternative to the sequential ledger')
    if name in FIXTURE_PINS:
        require(blob_sha(data) == FIXTURE_PINS[name], 'Synthetic review fixture pin mismatch: ' + name)
        return []
    if name in EXTERNAL_TRANSACTIONS:
        require(blob_sha(data) == EXTERNAL_TRANSACTIONS[name], 'Externally transactional SQL pin mismatch: ' + name)
        return ['--single-transaction']
    # A new candidate beginning with SET LOCAL needs explicit wrapper review.
    first = next((line.strip() for line in data.decode('utf-8').splitlines() if line.strip() and not line.lstrip().startswith('--')), '')
    require(not re.match(r'^SET\s+LOCAL\b', first, re.I), 'Unreviewed external transaction boundary: ' + name)
    return []


def read_sql(root, name):
    require(isinstance(name, str) and (name == 'tests/sql/auth-fixture.sql' or re.fullmatch(r'(?:docs/sql|supabase/migrations|tests/sql/fixtures)/[A-Za-z0-9_/-]+\.sql', name)), 'Invalid SQL path')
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


def validate_fixture_order(staged):
    """Fixture use requires all three at reviewed relative boundaries.

    This checks placement only, not the unresolved full dependency order.
    """
    positions = {name: i for i, (name, _) in enumerate(staged)}
    if not set(positions) & set(FIXTURE_PINS):
        return
    boundaries = (
        'tests/sql/auth-fixture.sql', PLATFORM_FIXTURE, 'docs/sql/c2-identity.sql',
        'docs/sql/hosted-machine-foundation-13d10a.sql', ROLE_PROBE,
        'docs/sql/hosted-machine-guard-hook-13d10b.sql',
        'docs/sql/hosted-machine-subject-isolation-13d11a.sql', TOMBSTONE_FIXTURE,
        'docs/sql/hosted-user-storage-proof-13d16a.sql',
    )
    require(all(name in positions for name in boundaries), 'Incomplete synthetic fixture boundaries')
    order = [positions[name] for name in boundaries]
    require(order == sorted(order) and len(set(order)) == len(order), 'Synthetic fixture order mismatch')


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
        transaction_args(name, data)
        paths.add(name)
        found.append((name, sha))
        total += len(data)
        require(total <= MAX_TOTAL, 'Manifest SQL exceeds total byte budget')
        staged.append((name, data))
    require(tuple(found[-len(required_tail):]) == required_tail, 'Reviewed D3 tail missing, reordered, or changed')
    validate_fixture_order(staged)
    return tuple(staged)


@contextmanager
def disposable_cluster(pg_bin, *, managed_role_probe=False, parallel_review=False, billing_driver=False, billing_authorization=False, billing_staff_recovery=False, billing_eligibility=False, billing_identity_eligibility=False, billing_allocation_review=False, billing_journal_review=False, billing_journal_enforcement=False, billing_invoice_journal=False, billing_cycle_closure=False, billing_successor_cycle=False, billing_successor_invoice=False, billing_successor_closure=False,billing_successor_discovery=False):
    require(sys.platform == 'linux' and os.geteuid() != 0, 'Run as an unprivileged Linux user')
    require({name for _, name in socket.if_nameindex()} == {'lo'}, 'Use an isolated network namespace with loopback only')
    require(pg_bin.is_absolute() and pg_bin.is_dir(), 'Provide an absolute PostgreSQL bin directory')
    for name in ('initdb', 'pg_ctl', 'psql', 'postgres'):
        require((pg_bin / name).is_file() and os.access(pg_bin / name, os.X_OK), 'Missing PostgreSQL binary: ' + name)
    bootstrap = "supabase_admin" if managed_role_probe else "postgres"
    work = Path(tempfile.mkdtemp(prefix='tw-d3-review-', dir='/tmp'))
    data, sock, home = work / 'data', work / 'socket', work / 'home'
    sock.mkdir(mode=0o700)
    home.mkdir(mode=0o700)
    env = {'PATH': str(pg_bin) + ':/usr/bin:/bin', 'HOME': str(home), 'LC_ALL': 'C', 'TZ': 'UTC', 'PGCONNECT_TIMEOUT': '3'}
    def command(name, args, timeout=180, **kwargs):
        return subprocess.run([str(pg_bin / name), *args], env=env, cwd=work, timeout=timeout, check=True, stdin=subprocess.DEVNULL, **kwargs)
    attempted_start = False
    try:
        command('initdb', ['-D', str(data), '--username='+bootstrap, '--auth=trust', '--encoding=UTF8', '--no-locale'])
        # Paths come from mkdtemp under /tmp, not caller-supplied server options.
        options = f"-c listen_addresses='' -c unix_socket_directories={sock} -c unix_socket_permissions=0700 -c port=5432 -c tw_review.disposable={FIXTURE_MARKER}"
        attempted_start = True
        command('pg_ctl', ['-D', str(data), '-l', str(work / 'server.log'), '-o', options, '-w', '-t', '30', 'start'], timeout=40)
        client = ['-X', '-w', '-h', str(sock), '-p', '5432', '-U', bootstrap, '-d', 'postgres', '-v', 'ON_ERROR_STOP=1']
        check = command('psql', client + ['-Atc', "SELECT current_setting('data_directory') || '|' || current_setting('listen_addresses') || '|' || current_setting('server_version_num') || '|' || current_setting('tw_review.disposable',true)"], capture_output=True, text=True)
        fields = check.stdout.strip().split('|')
        require(len(fields) == 4 and fields[0] == str(data) and fields[1] == '' and fields[3] == FIXTURE_MARKER, 'Unexpected database endpoint')
        require(re.fullmatch(r'[0-9]{6}', fields[2]) is not None and 170000 <= int(fields[2]) <= 179999, 'PostgreSQL 17 required for historical review')
        def execute(name, body, transaction=(), *, role=None):
            # Only the fixed managed-role experiment can use a second identity.
            require(role is None or (managed_role_probe and role == 'postgres'), 'Unexpected review identity')
            args = client.copy()
            if role is not None:
                args[args.index('-U')+1] = role
            sql = work / 'review.sql'
            sql.write_bytes(body)
            print(name, flush=True)
            command('psql', args + list(transaction) + ['-f', str(sql)])
        if billing_driver:
            require(managed_role_probe and not parallel_review, 'Driver review requires the managed scratch fixture')
            # No caller-supplied node program, socket, credentials or arguments.
            node = Path('/usr/local/bin/node')
            script = ROOT / 'scripts/review-standard-billing-driver.ts'
            require(node.is_file() and os.access(node, os.X_OK) and script.is_file(), 'Fixed driver review runtime missing')
            def run_billing_driver():
                args=[str(node), '--experimental-strip-types', str(script), str(sock)]
                if billing_successor_discovery:
                    args.append('--successor-discovery')
                elif billing_successor_closure:
                    args.append('--successor-closure')
                elif billing_successor_invoice:
                    args.append('--successor-invoice')
                elif billing_successor_cycle:
                    args.append('--successor-cycle')
                elif billing_cycle_closure:
                    args.append('--cycle-closure')
                elif billing_invoice_journal:
                    args.append('--invoice-journal')
                elif billing_journal_enforcement:
                    args.append('--journal-enforcement')
                elif billing_journal_review:
                    args.append('--journal-review')
                elif billing_allocation_review:
                    args.append('--allocation-review')
                elif billing_identity_eligibility:
                    args.append('--identity-eligibility')
                elif billing_eligibility:
                    args.append('--eligibility')
                elif billing_staff_recovery:
                    args.append('--staff-recovery')
                elif billing_authorization:
                    args.append('--authorization')
                subprocess.run(args,
                    env=env, cwd=work, timeout=90, check=True, stdin=subprocess.DEVNULL)
            yield execute, run_billing_driver
        elif not parallel_review:
            yield execute
        else:
            require(managed_role_probe, 'Parallel review requires the managed scratch fixture')
            # These closures are restricted to the already verified private socket.
            # No external DSN, caller environment or arbitrary client options.
            processes = []
            def start_session():
                args = client.copy()
                args[args.index('-U')+1] = 'postgres'
                process = subprocess.Popen([str(pg_bin / 'psql'), *args, '-Atq'],
                    env=env,cwd=work,stdin=subprocess.PIPE,stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,text=True)
                processes.append(process)
                return process
            def observe(sql):
                result = command('psql',client+['-Atqc',sql],timeout=8,capture_output=True,text=True)
                return result.stdout.strip()
            try:
                yield execute, start_session, observe
            finally:
                for process in processes:
                    if process.poll() is None:
                        process.kill()
                    process.communicate(timeout=5)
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


def run_disposable(staged, probe, pg_bin):
    validate_fixture_order(staged)
    prepared = tuple((name, body, transaction_args(name, body)) for name, body in (*staged, (PROBE, probe)))
    with disposable_cluster(pg_bin) as execute:
        for i, (name, body, transaction) in enumerate(prepared, 1):
            execute(f'[{i}/{len(prepared)}] {name}', body, transaction)
    print('PASS: isolated SQL manifest and closed-writer probe. Not release authorization.')


# Isolated role semantics experiment only. No real historical roles, Auth,
# registry, or application schema. Both scripts are fixed, not manifest inputs.
ROLE_BOOTSTRAP = b"""BEGIN;
DO $guard$ BEGIN
 IF current_user<>'supabase_admin' OR session_user<>'supabase_admin'
 OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=current_user AND rolsuper)
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('postgres','d3_review_owner'))
 THEN RAISE EXCEPTION 'Unexpected fresh role probe baseline'; END IF;
END $guard$;
CREATE ROLE postgres LOGIN NOINHERIT NOSUPERUSER NOCREATEDB CREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD NULL;
COMMIT;
"""
ROLE_CREATION_PROBE = b"""BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
SET LOCAL createrole_self_grant='';
DO $guard$ BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=current_user AND rolcreaterole AND NOT rolsuper AND NOT rolbypassrls)
 THEN RAISE EXCEPTION 'Non-superuser creator required';END IF;
END $guard$;
CREATE ROLE d3_review_owner NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
DO $before$ BEGIN
 IF (SELECT count(*) FROM pg_auth_members m JOIN pg_roles r ON r.oid=m.roleid WHERE r.rolname='d3_review_owner')<>1
 OR NOT EXISTS(SELECT 1 FROM pg_auth_members m JOIN pg_roles r ON r.oid=m.roleid JOIN pg_roles u ON u.oid=m.member JOIN pg_roles g ON g.oid=m.grantor
  WHERE r.rolname='d3_review_owner' AND u.rolname='postgres' AND g.rolname='supabase_admin' AND m.admin_option AND NOT m.inherit_option AND NOT m.set_option)
 OR pg_has_role(current_user,'d3_review_owner','USAGE') OR pg_has_role(current_user,'d3_review_owner','SET')
 THEN RAISE EXCEPTION 'Automatic creator membership differs from historical baseline';END IF;
END $before$;
-- Exercise the historical scoped grant/revoke syntax, not grantor repair.
GRANT d3_review_owner TO postgres WITH INHERIT FALSE GRANTED BY postgres;
DO $during$ BEGIN
 IF NOT pg_has_role(current_user,'d3_review_owner','SET') OR pg_has_role(current_user,'d3_review_owner','USAGE')
 THEN RAISE EXCEPTION 'Temporary membership differs';END IF;
END $during$;
SET LOCAL ROLE d3_review_owner;
DO $switched$ BEGIN
 IF current_user<>'d3_review_owner' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Role switch mismatch';END IF;
END $switched$;
RESET ROLE;
REVOKE d3_review_owner FROM postgres GRANTED BY postgres RESTRICT;
DO $after$ BEGIN
 IF (SELECT count(*) FROM pg_auth_members m JOIN pg_roles r ON r.oid=m.roleid WHERE r.rolname='d3_review_owner')<>1
 OR NOT EXISTS(SELECT 1 FROM pg_auth_members m JOIN pg_roles r ON r.oid=m.roleid JOIN pg_roles u ON u.oid=m.member JOIN pg_roles g ON g.oid=m.grantor
  WHERE r.rolname='d3_review_owner' AND u.rolname='postgres' AND g.rolname='supabase_admin' AND m.admin_option AND NOT m.inherit_option AND NOT m.set_option)
 OR pg_has_role(current_user,'d3_review_owner','USAGE') OR pg_has_role(current_user,'d3_review_owner','SET')
 THEN RAISE EXCEPTION 'Original creator membership not restored';END IF;
END $after$;
ROLLBACK;
"""


def run_role_creation_probe(pg_bin):
    with disposable_cluster(pg_bin, managed_role_probe=True) as execute:
        execute('Create local non-superuser installer', ROLE_BOOTSTRAP)
        execute('Review automatic creator grant and scoped membership restoration', ROLE_CREATION_PROBE, role='postgres')
    print('PASS: isolated PG17 role semantics only. Historical schema compatibility not verified.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--print-tail', action='store_true')
    mode.add_argument('--check', action='store_true')
    mode.add_argument('--run', action='store_true')
    mode.add_argument('--review-role-creation', action='store_true')
    parser.add_argument('--manifest', type=Path)
    parser.add_argument('--pg-bin', type=Path)
    args = parser.parse_args()
    if args.print_tail:
        print(json.dumps({'version': 1, 'steps': [{'path': p, 'blobSha': s} for p, s in TAIL]}, indent=2))
        return
    if args.review_role_creation:
        require(args.manifest is None and args.pg_bin is not None, 'Role probe requires --pg-bin and no manifest')
        run_role_creation_probe(args.pg_bin)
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
