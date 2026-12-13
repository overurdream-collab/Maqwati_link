"""Audit locked hosted Dart packages against OSV; sends package versions only."""
import json
import pathlib
import re
import urllib.request

root = pathlib.Path(__file__).resolve().parents[1]
lock = (root / 'pubspec.lock').read_text(encoding='utf-8').split('\nsdks:', 1)[0]
packages = []
for match in re.finditer(r'^  ([a-zA-Z0-9_]+):\n(.*?)(?=^  [a-zA-Z0-9_]+:|\Z)', lock, re.M | re.S):
    name, block = match.groups()
    if re.search(r'^    source: hosted$', block, re.M):
        version = re.search(r'^    version: "([^"]+)"$', block, re.M)
        if not version:
            raise SystemExit('Cannot parse locked version for ' + name)
        packages.append({'package': {'name': name, 'ecosystem': 'Pub'}, 'version': version[1]})
if not packages:
    raise SystemExit('No hosted packages found; refusing an empty audit')
request = urllib.request.Request('https://api.osv.dev/v1/querybatch',
    data=json.dumps({'queries': packages}).encode(), headers={'Content-Type': 'application/json'})
with urllib.request.urlopen(request, timeout=60) as response:
    results = json.load(response)['results']
if len(results) != len(packages):
    raise SystemExit('Incomplete OSV response')
findings = [{'package': package['package']['name'], 'version': package['version'],
             'advisories': [v['id'] for v in result.get('vulns', [])]}
            for package, result in zip(packages, results) if result.get('vulns')]
print(json.dumps({'source': 'OSV', 'packages_checked': len(packages), 'findings': findings}, indent=2))
raise SystemExit(1 if findings else 0)
