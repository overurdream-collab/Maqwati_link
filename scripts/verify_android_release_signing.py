#!/usr/bin/env python3
"""Exercise the actual Gradle release graph using ephemeral CI-only credentials.
Run after Flutter has generated/configured the Android project and built debug.
Never signs a release artifact or overwrites an existing operator key.properties.
"""
import hashlib
import json
import os
from pathlib import Path
import secrets
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
ANDROID = ROOT / 'android'
PROPERTIES = ANDROID / 'key.properties'
MARKER = 'RELEASE_SIGNING_NOT_CONFIGURED'


def main():
    if PROPERTIES.exists():
        raise RuntimeError('Refusing to overwrite an existing operator key.properties')
    wrapper = ANDROID / ('gradlew.bat' if os.name == 'nt' else 'gradlew')
    if not wrapper.is_file() or not shutil.which('keytool'):
        raise RuntimeError('Configured Android Gradle project and JDK keytool are required')
    debug_apk = ROOT / 'build/app/outputs/flutter-apk/app-debug.apk'
    if not debug_apk.is_file():
        raise RuntimeError('Build the debug APK first; this check preserves that artifact')
    before = hashlib.sha256(debug_apk.read_bytes()).hexdigest()
    results = []

    def dry_run(accepted, label, task=':app:assembleRelease'):
        result = subprocess.run([str(wrapper), task, '--dry-run', '--console=plain'],
                                cwd=ANDROID, text=True, capture_output=True, timeout=180)
        if accepted:
            if result.returncode != 0:
                raise RuntimeError('Configured synthetic release graph failed; inspect Gradle privately')
        elif result.returncode == 0 or MARKER not in result.stdout + result.stderr:
            raise RuntimeError('Missing/incomplete release credentials did not fail at the signing gate')
        results.append({'scenario': label, 'result': 'passed'})
        print('PASS:', label)

    try:
        dry_run(False, 'Missing release credentials block the release graph')
        dry_run(False, 'AAB release cannot bypass the signing gate', ':app:bundleRelease')
        dry_run(False, 'Generic assemble cannot bypass the release signing gate', ':app:assemble')
        PROPERTIES.write_text('storeFile=missing-synthetic-keystore.p12\n', encoding='utf-8')
        PROPERTIES.chmod(0o600)
        dry_run(False, 'Incomplete release credentials block the release graph')
        with tempfile.TemporaryDirectory(prefix='maqwati-signing-fixture-') as name:
            keyfile = Path(name) / 'synthetic-only.p12'
            password = secrets.token_hex(24)
            env = {**os.environ, 'MAQWATI_CI_SIGNING_PASSWORD': password}
            generated = subprocess.run([
                'keytool', '-genkeypair', '-keystore', str(keyfile), '-storetype', 'PKCS12',
                '-storepass:env', 'MAQWATI_CI_SIGNING_PASSWORD',
                '-keypass:env', 'MAQWATI_CI_SIGNING_PASSWORD',
                '-alias', 'synthetic-release-fixture', '-keyalg', 'RSA', '-keysize', '2048',
                '-validity', '1', '-dname', 'CN=Maqwati ephemeral CI fixture', '-noprompt',
            ], env=env, text=True, capture_output=True, timeout=30)
            if generated.returncode != 0:
                raise RuntimeError('Synthetic key generation failed; no key contents or credentials logged')
            PROPERTIES.write_text(
                'storeFile=' + keyfile.as_posix() + '\nstorePassword=' + password +
                '\nkeyAlias=synthetic-release-fixture\nkeyPassword=' + password + '\n', encoding='utf-8')
            PROPERTIES.chmod(0o600)
            dry_run(True, 'Complete synthetic credentials configure the release graph (dry run only)')
        if hashlib.sha256(debug_apk.read_bytes()).hexdigest() != before:
            raise RuntimeError('Signing graph check unexpectedly changed the debug APK')
        output = ROOT / '.audit/android-signing'
        output.mkdir(parents=True, exist_ok=True)
        (output / 'verification.json').write_text(json.dumps({
            'checks': results, 'debug_apk_unchanged': True,
            'release_apk_built_or_signed': False,
            'limitations': ['Synthetic temporary key; no production signing or device execution.'],
        }, indent=2) + '\n', encoding='utf-8')
    finally:
        PROPERTIES.unlink(missing_ok=True)
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (RuntimeError, subprocess.TimeoutExpired) as error:
        print('FAIL:', str(error) if isinstance(error, RuntimeError) else 'Signing graph verification timed out')
        sys.exit(1)
