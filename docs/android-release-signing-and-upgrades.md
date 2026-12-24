# Android release signing and in-place upgrades

Android permits an app update only when the new APK has the same application ID,
is signed by the same certificate, and has a higher version code.

PlusVPN keeps the application ID `com.plusvpn.client`. CI assigns each build a
monotonically increasing version code (`100000 + GITHUB_RUN_NUMBER`) so a newer
CI artifact can replace an older one without uninstalling the app.

## Configure a stable release key

A CI runner's default Android debug keystore is not a stable release identity.
The release workflow supports a private keystore supplied through repository
Actions secrets. Generate the key once, back it up securely, and keep using
that exact key for every future release:

```bash
keytool -genkeypair -v \
  -keystore plusvpn-release.jks \
  -alias plusvpn \
  -keyalg RSA -keysize 2048 -validity 10000
base64 -w 0 plusvpn-release.jks
```

Add the resulting Base64 string and the matching values under **Repository
Settings → Secrets and variables → Actions**:

- `ANDROID_KEYSTORE_BASE64`
- `ANDROID_KEYSTORE_PASSWORD`
- `ANDROID_KEY_ALIAS`
- `ANDROID_KEY_PASSWORD`

Do not commit the keystore or passwords. Back up the keystore securely; losing
it prevents future APKs from updating installations signed with that key.

If these secrets are absent, CI deliberately retains a debug-signed fallback
for development/testing and emits a warning. Such fallback APKs are not
guaranteed to update APKs from other CI runs. Configure the four secrets before
distributing updateable release APKs. Play Store publishing should use the
proper Play App Signing/release process, not the test fallback.

## Upgrade validation still required

Before declaring the issue closed, install a previous APK, install the new APK
over it without uninstalling, and verify that app data, saved profiles, and
settings remain intact. CI compilation alone cannot perform this device-level
upgrade test.
