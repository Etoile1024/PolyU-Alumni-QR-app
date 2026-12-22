# Unofficial PolyU Alumni QR app

The app for iPhone and iPad (iOS and iPadOS 17+) and Android (8.0+). This app contains a widget that can refresh the campus code while the screen is closed.

## Screenshots

| Connect your eCard | Daily pass in dark mode | Android Home Screen widget |
| --- | --- | --- |
| <img src="docs/screenshots/connect-ecard.png" width="260" alt="Alumni QR setup screen with the Open PolyU Portal and Add home screen widget options"> | <img src="docs/screenshots/daily-pass-dark.png" width="260" alt="Alumni QR dark dashboard showing the redacted daily pass, refresh button and automatic sign-in settings"> | <img src="docs/screenshots/home-screen-widget.png" width="260" alt="Alumni QR widget on the Android Home Screen with the QR area redacted and the validity date visible"> |

## Project layout

- `lib/main.dart` starts Flutter. `lib/src/` contains the dashboard, saved-login dialog, theme and typed platform channel.
- `android/app/src/main/` contains the Android widget, WorkManager refresh, portal activity and secure storage.
- `ios/Runner/` contains the iPhone app and portal enrollment. `ios/Widget/` contains the widget, and `ios/Shared/` holds the refresh and Keychain code used by both iOS targets.
- `shared/portal/connect_portal.js` observes the eCard response during enrollment. Both builds bundle this same file.

## Connect your card

1. Open **Alumni QR** and tap **Open PolyU Portal**. Sign in with your Alumni NetID and complete any verification.
2. On your Alumni eCard, tap **Campus Access QR Code**. The app links the current card and displays the one-day code.
3. For unattended renewal, tap **Automatic sign-in**, enter your NetID and NetPassword, and tap **Save**. You can update both fields or choose **Remove login** later.
4. Add **Alumni QR** through your phone’s widget picker. On iPhone, touch and hold the Home Screen, choose **Edit → Add Widget** or tap **+**, then search for **Alumni QR**. The medium iPhone widget includes a refresh button.

The app uses the Hong Kong calendar date and requests a refresh after midnight. The operating system decides when background work runs. The phone must be online to get a new code. After a restart, unlock the phone once. Today’s saved code can be displayed offline.

A valid PolyU session is used first. When it expires, the app can try the saved login once. Additional verification, a rejected password or an account mismatch pauses automatic sign-in. Open the app to sign in again or update the saved login. **Disconnect eCard** removes the local card, session and saved credentials.

iOS stores the card, portal cookies and optional login in a device-only Keychain item shared with the widget. Android protects the saved card and credentials with Android Keystore and uses the app's WebView cookie store. The portal integration depends on the web sign-in flow and QR response format. The Burp project is excluded from both builds.

## Build

Use Flutter 3.50.3 or a compatible SDK, and run these commands from the project root.

```sh
flutter pub get
flutter analyze
flutter test
```

### iPhone and iPad

1. Install Xcode and its iOS platform support. Open `ios/Runner.xcworkspace`.
2. In the **Runner** project’s build settings, set **ALUMNI_BUNDLE_ID** to a unique reverse-domain identifier. The app, widget and shared Keychain group derive their identifiers from it.
3. In **Signing & Capabilities** for both **Runner** and **CampusWidget**, select the same Apple development team, enable automatic signing and keep the same Keychain Sharing group. The provisioning profiles must allow that group.
4. Select the **Runner** scheme and your connected iPhone or iPad. Run from Xcode or use `flutter run --release` for a standalone install. A device build requires Apple signing.

To build for Simulator, run `flutter build ios --simulator`. To run the native renewal tests, select an iPhone simulator and use **Product → Test** in Xcode. Tests use synthetic portal replies and a separate Keychain item.

The unsigned device build is at `build/ios/AlumniQR-unsigned.ipa`. It requires signing and provisioning for both the app and its widget before installation.

### Android

Use JDK 21 and the Android SDK. Run `flutter build apk --release`. The personal APK at `build/app/outputs/flutter-apk/app-release.apk` uses the local Android debug signing key for compatibility with the previous personal build. Install it over the earlier version on the same device to retain the paired card and settings.
