# Working on Alumni QR

## Project layout

- `lib/main.dart` starts Flutter. `lib/src/` contains the dashboard, theme, login dialog and `alumni/card` method-channel client.
- `android/app/src/main/` contains enrollment, secure storage, WorkManager refresh and the Android widget. Keep the release keep rules in `android/app/proguard-rules.pro` when changing WorkManager.
- `ios/Runner/` contains the iOS app and enrollment. `ios/Shared/` contains code used by the app and `ios/Widget/`. Use `ios/Runner.xcworkspace` to build or test in Xcode.
- `shared/portal/connect_portal.js` is bundled by both platforms. Check both consumers when changing the enrollment script or method-channel contract.

## QR and sign-in behavior

- Treat the Hong Kong calendar date as the validity boundary. Hide expired codes in the app and both widgets.
- The native targets run background refresh. Preserve account and card matching on session renewal, and pause automatic sign-in when PolyU requests verification or rejects the login.
- Keep credentials and session cookies in the platform’s protected storage. Use the same signing team and shared Keychain group for the iOS app and widget.
- Keep traffic captures, private signing material and portal credentials out of commits, build assets and logs. Use synthetic portal responses for tests and documentation. Redact QR areas before capturing documentation screenshots.

## Validation

- Run `dart format lib test`, `flutter analyze` and `flutter test` for Flutter changes.
- For Android widget or refresh changes, launch `flutter build apk --release` output in an emulator and check the widget. The release build uses code shrinking.
- For iOS widget or refresh changes, build with `flutter build ios --simulator` and run the **Runner** scheme tests in Xcode. Keep the app and widget marketing and build versions aligned.
