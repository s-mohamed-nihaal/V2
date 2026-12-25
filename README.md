# Unani Academy

Flutter app for BUMS study materials, using Supabase and Razorpay.

## Release signing
Create an upload keystore once and keep a backup:

    keytool -genkey -v -keystore android/upload-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload

Create `android/key.properties` (never commit it):

    storeFile=upload-keystore.jks
    storePassword=...
    keyPassword=...
    keyAlias=upload

For GitHub Actions, add the secrets `KEYSTORE_BASE64` (`base64 -w0 android/upload-keystore.jks`),
`KEYSTORE_PASSWORD`, `KEY_PASSWORD` and `KEY_ALIAS`.

## Build
    flutter pub get
    flutter build appbundle --release
