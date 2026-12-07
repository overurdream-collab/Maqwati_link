# Android acceptance tooling

`inspect_apk.py` reads an owned APK locally with Androguard 4.1.3. It never runs the APK or sends it to an analysis service. Install tooling outside the checkout, for example on Linux:

```sh
python3 -m venv /tmp/maqwati-apk-audit
/tmp/maqwati-apk-audit/bin/pip install -r qa/android/requirements.txt
/tmp/maqwati-apk-audit/bin/python qa/android/inspect_apk.py --apk /path/to/verified.apk --source-commit FULL_GIT_SHA --artifact-id GITHUB_ARTIFACT_ID --output /tmp/maqwati-apk-report.json
```

Download from the authenticated GitHub artifact, verify the ZIP digest in its metadata, and extract the APK before inspection. The provenance arguments are supplied by the operator; the script does not authenticate GitHub or independently prove them. Output includes APK/certificate hashes, manifest permissions/components and known backup-exclusion resources. The absence of that named resource, custom network configuration, unexpected exported components or permissions requires investigation; successful parsing is not a security clearance. The signed flags report signing-block metadata and do not cryptographically verify the content digest. Use Android SDK apksigner verify --verbose --print-certs on the same APK for that separate check. No DEX vulnerability scan, phone launch, native restart/offline behavior, SMS or Telegram delivery is established.

For the actual release task graph guard use `python3 scripts/verify_android_release_signing.py` after configuring SDK/JDK and building debug. The five scenarios use no production keys and build/sign no release artifact. See [the signing guide](../../docs/android/RELEASE_SIGNING_AR.md) and [the acceptance matrix](../../docs/handover/ACCEPTANCE_AR.md).

An APK signed by an ephemeral CI debug key may not update a previously installed APK. Compare certificate fingerprints, preserve the original application ID and approved signing key, and never uninstall an app containing unsent financial records to work around an update-signature error.
