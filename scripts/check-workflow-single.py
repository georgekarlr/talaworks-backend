#!/usr/bin/env python3
"""Run ordered workflow checks on disposable PostgreSQL 16 without sockets.

This covers the SQL functions and assertions. Use the multi-session runner
separately for lock contention, grants and the complete migration sequence.
"""
from pathlib import Path
import os
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def inputs():
    runner = (ROOT / 'scripts/test-disposable-postgres.sh').read_text()
    sequence = runner.split('sql_sequence=(', 1)[1].split(')', 1)[0].split()
    last = 'tests/sql/workflow-transfer-files-regression.sql'
    for name in sequence[:sequence.index(last) + 1]:
        if name.startswith(('docs/sql/', 'tests/sql/auth-fixture', 'tests/sql/workflow-')):
            yield name
    yield 'tests/sql/workflow-admission-fixture.sql'
    yield 'tests/sql/workflow-admission-ordered.sql'
    yield 'tests/sql/workflow-admission-assertions.sql'
    yield 'tests/sql/workflow-sharing-race-fixture.sql'
    yield 'tests/sql/workflow-sharing-ordered.sql'


def main():
    env = {'PATH': os.environ['PATH'], 'LANG': 'C'}
    for program in ('postgres', 'initdb'):
        version = subprocess.check_output([program, '--version'], env=env, text=True)
        if '(PostgreSQL) 16.' not in version:
            raise SystemExit('PostgreSQL 16 is required')
    files = list(inputs())
    commands = []
    for name in files:
        sql = (ROOT / name).read_text()
        sql = re.sub(r'^\\set ON_ERROR_STOP on$', '', sql, flags=re.M)
        if re.search(r'^\\', sql, re.M):
            raise SystemExit(f'Unsupported psql command in {name}')
        # -j accepts a semicolon plus a blank line as the input boundary.
        # Preserve line breaks inside function bodies and comments.
        commands.append('\n'.join(line if line else ' ' for line in sql.splitlines()) + '\n;\n\n')
        commands.append(f"select 'CHECKED {name}';\n\n")
    with tempfile.TemporaryDirectory(prefix='workflow-pg16-') as tmp:
        env['HOME'] = tmp
        data = str(Path(tmp) / 'data')
        subprocess.run(['initdb', '-D', data, '-U', 'fixture', '--auth-local=trust',
                        '--auth-host=reject', '--no-locale', '--encoding=UTF8'],
                       env=env, stdout=subprocess.DEVNULL, check=True)
        result = subprocess.run(['postgres', '--single', '-j', '-D', data, 'postgres'],
                                input=''.join(commands), env=env, text=True,
                                stderr=subprocess.STDOUT, stdout=subprocess.PIPE)
        # Single-user mode can exit successfully after an unhandled SQL error.
        errors = [line for line in result.stdout.splitlines()
                  if re.search(r'\b(ERROR|FATAL|PANIC):', line)]
        if errors:
            raise SystemExit('\n'.join(errors[:5]))
        result.check_returncode()
        for name in files:
            if f'"CHECKED {name}"' not in result.stdout:
                raise SystemExit(f'Missing completion marker for {name}')
    print(f'PASS PostgreSQL 16 single-user mode, {len(files)} inputs, no lock contention tested')


if __name__ == '__main__':
    main()
