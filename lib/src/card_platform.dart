import 'package:flutter/services.dart';

DateTime hongKongNow() => DateTime.now().toUtc().add(const Duration(hours: 8));

String campusDate(DateTime date) => date.toIso8601String().substring(0, 10);

class CardState {
  CardState.fromPlatform(Map<String, Object?> data)
    : paired = data['paired'] == true,
      saved = data['saved'] == true,
      requiresVerification = data['verify'] == true,
      canRetrySavedLogin = data['canRetrySavedLogin'] == true,
      running = data['running'] == true,
      queued = data['queued'] == true,
      failed = data['failed'] == true,
      _date = data['date'] as String?,
      _code = data['code'] as String?;

  final bool paired;
  final bool saved;
  final bool requiresVerification;
  final bool canRetrySavedLogin;
  final bool running;
  final bool queued;
  final bool failed;
  final String? _date;
  final String? _code;

  String? codeOn(DateTime hongKongTime) =>
      _date == campusDate(hongKongTime) ? _code : null;
}

class LoginUpdate {
  const LoginUpdate.save(String username, String password)
    : _username = username,
      _password = password;

  const LoginUpdate.remove() : _username = null, _password = null;

  final String? _username;
  final String? _password;
}

/// Flutter's interface to the native card stores and widgets.
abstract final class CardPlatform {
  static const channel = MethodChannel('alumni/card');

  static Future<CardState> read() async {
    final data = await channel.invokeMapMethod<String, Object?>('state');
    return CardState.fromPlatform(data ?? const {});
  }

  static void onChanged(Future<void> Function()? callback) {
    channel.setMethodCallHandler(
      callback == null
          ? null
          : (call) async {
              if (call.method == 'changed') await callback();
            },
    );
  }

  static Future<void> connect() => channel.invokeMethod<void>('connect');

  static Future<void> refresh({required bool force}) =>
      channel.invokeMethod<void>('refresh', {'force': force});

  static Future<void> retrySavedLogin() =>
      channel.invokeMethod<void>('retrySavedLogin');

  static Future<void> updateLogin(LoginUpdate update) =>
      channel.invokeMethod<void>('login', {
        if (update._username != null) 'username': update._username,
        if (update._password != null) 'password': update._password,
      });

  static Future<bool> pinWidget() async =>
      await channel.invokeMethod<bool>('pin') == true;

  static Future<void> disconnect() => channel.invokeMethod<void>('disconnect');
}
