#!/usr/bin/env python3
"""Validate the current handover structure and local references, not claim accuracy.
Historical sections explicitly marked after current-handover:end are excluded.
No network calls, secret reads, deployment or application execution.
"""
import json
from pathlib import Path
import re
import sys
from urllib.parse import unquote

ROOT = Path(__file__).resolve().parents[1]
REQUIRED = (
    'START_HERE_AR.md', 'ARCHITECTURE_AR.md', 'RUNBOOK_AR.md',
    'ACCEPTANCE_AR.md', 'STEP_TEMPLATE_AR.md',
)
ALLOWED = {'documented', 'in_progress', 'verified', 'implemented_pending_live', 'pending', 'blocked', 'delivered'}


def local_file(raw):
    raw = unquote(raw.split('#', 1)[0]).strip()
    if not raw or re.match(r'^[a-zA-Z][a-zA-Z0-9+.-]*:', raw):
        return None
    return raw


def validate():
    errors = []
    folder = ROOT / 'docs/handover'
    for name in REQUIRED:
        if not (folder / name).is_file():
            errors.append(f'Missing handover guide: {name}')
    try:
        progress = json.loads((folder / 'PROGRESS.json').read_text(encoding='utf-8'))
    except (OSError, ValueError) as error:
        return errors + [f'Invalid progress manifest: {error}']
    if not isinstance(progress, dict):
        return errors + ['Progress manifest must be an object']
    if progress.get('schema_version') != 1 or not re.fullmatch(r'[a-f0-9]{40}', str(progress.get('source_commit', ''))):
        errors.append('Progress requires schema_version=1 and a full source_commit')
    entries = progress.get('steps')
    if not isinstance(entries, list) or not entries:
        return errors + ['Progress requires a nonempty steps array']
    ids = set()
    for entry in entries:
        if not isinstance(entry, dict):
            errors.append('A progress step is not an object')
            continue
        key = entry.get('id')
        if not isinstance(key, str) or not re.fullmatch(r'[A-Z]+[0-9]{2}', key) or key in ids:
            errors.append(f'Invalid/duplicate step ID: {key}')
        if isinstance(key, str):
            ids.add(key)
        for field in ('title', 'next_action', 'record', 'source_commit'):
            if not isinstance(entry.get(field), str) or not entry[field].strip():
                errors.append(f'{key}: missing {field}')
        if not re.fullmatch(r'[a-f0-9]{40}', str(entry.get('source_commit', ''))):
            errors.append(f'{key}: source_commit must be a full SHA')
        if entry.get('status') not in ALLOWED:
            errors.append(f'{key}: unsupported status')
        evidence = entry.get('evidence')
        if not isinstance(evidence, list) or any(not isinstance(item, str) for item in evidence):
            errors.append(f'{key}: evidence must be a string array')
            evidence = []
        if entry.get('status') in {'verified', 'delivered'} and not evidence:
            errors.append(f'{key}: a verified/delivered step requires evidence')
        for value in [entry.get('record', ''), *evidence]:
            path = local_file(str(value))
            if path and not (ROOT / path).is_file():
                errors.append(f'{key}: missing record/evidence: {path}')
    guides = [ROOT / 'README.md', ROOT / 'HANDOVER_AR.md', ROOT / 'docs/INDEX_AR.md',
              ROOT / 'docs/IMPLEMENTATION_STATUS_AR.md', ROOT / 'docs/DEVELOPER_HANDOVER_AR.md',
              ROOT / 'docs/DEVELOPMENT_WORKFLOW_AR.md', *folder.rglob('*.md')]
    for guide in guides:
        if not guide.is_file():
            continue
        text = guide.read_text(encoding='utf-8').split('<!-- current-handover:end -->', 1)[0]
        text = re.sub(r'```.*?```', '', text, flags=re.S)
        for target in re.findall(r'\[[^\]\n]+\]\(([^)\n]+)\)', text):
            target = target.strip().split(' "', 1)[0].strip('<>')
            path = local_file(target)
            if path and not (guide.parent / path).resolve().exists():
                errors.append(f'{guide.relative_to(ROOT)}: missing link: {target}')
    evidence_file = ROOT / str(progress.get('ci_evidence', ''))
    try:
        ci = json.loads(evidence_file.read_text(encoding='utf-8'))
        if ci['source_commit'] != progress['source_commit'] or not ci['runs']:
            errors.append('Pinned baseline CI evidence does not match the baseline manifest')
        if any(run['status'] != 'completed' or run['conclusion'] != 'success' for run in ci['runs']):
            errors.append('A pinned baseline CI run is not successful')
        if any(a['workflow_run']['head_sha'] != ci['source_commit'] for a in ci['artifacts']):
            errors.append('APK artifact belongs to a different source commit')
    except (OSError, ValueError, KeyError, TypeError) as error:
        errors.append(f'Invalid pinned baseline CI evidence: {error}')
    return errors


def main():
    errors = validate()
    for error in errors:
        print('ERROR:', error)
    if errors:
        return 1
    print('PASS: current handover links, progress records and pinned baseline CI provenance')
    print('This validates structure and references, not factual test outcomes or production readiness.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
