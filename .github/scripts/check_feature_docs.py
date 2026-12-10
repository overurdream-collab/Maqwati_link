#!/usr/bin/env python3
"""Require runtime/configuration changes to carry docs and a handover step.
This policy gate validates changed paths; reviewers still assess factual accuracy.
"""
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
PREFIXES = ('lib/', 'server/', 'test/', 'web/', 'android/',
            'deploy/', 'qa/', 'scripts/', '.github/workflows/', '.github/scripts/')
DEPENDENCIES = {'pubspec.yaml', 'pubspec.lock', 'server/package.json', 'server/package-lock.json'}


def evaluate_paths(paths):
    paths = set(paths)
    runtime = sorted(p for p in paths if p.startswith(PREFIXES) or p in DEPENDENCIES)
    if not runtime:
        return []
    errors = []
    if not any(p.startswith('docs/') and p.endswith('.md') for p in paths):
        errors.append('Runtime/configuration change requires a docs/*.md update')
    if 'docs/handover/PROGRESS.json' not in paths:
        errors.append('Runtime/configuration change requires an updated handover progress manifest')
    if not any(p.startswith('docs/handover/steps/') and p.endswith('.md') for p in paths):
        errors.append('Runtime/configuration change requires a new or updated handover step record')
    if 'docs/IMPLEMENTATION_LOG.md' not in paths:
        errors.append('Runtime/configuration change requires an implementation log entry')
    return errors


def main():
    checked = subprocess.run([sys.executable, str(ROOT / 'scripts/check_handover_docs.py')], cwd=ROOT, check=False)
    if checked.returncode:
        return checked.returncode
    base, head = os.environ.get('DOCS_BASE_SHA', ''), os.environ.get('DOCS_HEAD_SHA', '')
    if not base or not head:
        print('Change gate: no PR comparison supplied; structural handover check completed.')
        return 0
    proc = subprocess.run(['git', 'diff', '--name-only', base, head], cwd=ROOT,
                          text=True, capture_output=True, check=False)
    if proc.returncode:
        print('Unable to determine changed paths:', proc.stderr, file=sys.stderr)
        return 1
    errors = evaluate_paths(proc.stdout.splitlines())
    for error in errors:
        print('ERROR:', error)
    if errors:
        return 1
    print('PASS: changed code/configuration has linked documentation, progress and handover records.')
    print('Reviewers still verify actual results and the commit to which each result belongs.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
