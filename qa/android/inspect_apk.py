#!/usr/bin/env python3
"""Read an owned APK manifest/signing metadata; never execute or upload it.
Requires Androguard 4.1.3 in a separate developer environment, not the app.
The caller supplies provenance; verify GitHub artifact ZIP digest before use.
"""
import argparse
import hashlib
from importlib.metadata import version
import json
from pathlib import Path
import re


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--apk', type=Path, required=True)
    parser.add_argument('--source-commit', required=True)
    parser.add_argument('--artifact-id', type=int, required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    if not re.fullmatch(r'[a-f0-9]{40}', args.source_commit):
        parser.error('source-commit must be a full Git SHA')
    from loguru import logger
    logger.remove()  # Avoid noisy resource/manifest logging.
    from androguard.core.apk import APK
    from androguard.core.axml import AXMLPrinter
    apk = APK(str(args.apk))
    namespace = '{http://schemas.android.com/apk/res/android}'
    app = apk.get_android_manifest_xml().find('application')
    components = []
    for kind in ['activity', 'activity-alias', 'service', 'receiver', 'provider']:
        for item in app.findall(kind):
            components.append({'kind': kind, 'name': item.get(namespace + 'name'),
                               'exported': item.get(namespace + 'exported'),
                               'permission': item.get(namespace + 'permission'),
                               'has_intent_filter': bool(item.findall('intent-filter'))})
    resource = 'res/xml/data_extraction_rules.xml'
    exclusions = None
    if resource in apk.get_files():
        root = AXMLPrinter(apk.get_file(resource)).get_xml_obj()
        exclusions = {part.tag: [{'domain': item.get('domain'), 'path': item.get('path')}
                                for item in part.findall('exclude')] for part in root}
    report = {
        'source_commit': args.source_commit, 'artifact_id': args.artifact_id,
        'inspection': f'Static APK archive/manifest inspection with Androguard {version("androguard")}, no device execution',
        'sha256': hashlib.sha256(args.apk.read_bytes()).hexdigest(), 'bytes': args.apk.stat().st_size,
        'valid_apk': apk.is_valid_APK(), 'package': apk.get_package(), 'app_name': apk.get_app_name(),
        'min_sdk': apk.get_min_sdk_version(), 'target_sdk': apk.get_target_sdk_version(),
        'main_activity': apk.get_main_activity(), 'permissions': sorted(apk.get_permissions()),
        'application': {key: app.get(namespace + key) for key in [
            'debuggable', 'allowBackup', 'fullBackupContent', 'dataExtractionRules',
            'usesCleartextTraffic', 'networkSecurityConfig']},
        'signed': {'v1': apk.is_signed_v1(), 'v2': apk.is_signed_v2(), 'v3': apk.is_signed_v3()},
        'signing_certificate_sha256': [hashlib.sha256(cert).hexdigest() for cert in apk.get_certificates_der_v2()],
        'components': components, 'backup_exclusions': exclusions,
        'limitations': ['Debug build, not a production release.', 'No emulator or physical Android execution.',
                        'No configured API origin in the default CI build.',
                        'No actual SMS, Telegram delivery, native crash/restart or mobile network test.',
                        'Manifest metadata inspection does not establish absence of DEX/runtime vulnerabilities.'],
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    print('APK metadata written; runtime/device acceptance remains separate.')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
