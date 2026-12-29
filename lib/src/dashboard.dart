import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'alumni_theme.dart';
import 'card_platform.dart';
import 'login_dialog.dart';

class Dashboard extends StatefulWidget {
  const Dashboard({super.key});

  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> with WidgetsBindingObserver {
  CardState? card;
  bool working = false;
  Timer? midnight;
  Timer? widgetUpdate;
  String? error;
  int request = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    CardPlatform.onChanged(readCard);
    resume();
  }

  @override
  void dispose() {
    CardPlatform.onChanged(null);
    WidgetsBinding.instance.removeObserver(this);
    midnight?.cancel();
    widgetUpdate?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    if (lifecycle == AppLifecycleState.resumed) resume();
  }

  Future<void> resume() async {
    midnight?.cancel();
    final now = hongKongNow();
    final next = DateTime.utc(now.year, now.month, now.day + 1);
    midnight = Timer(next.difference(now) + const Duration(seconds: 1), resume);
    await readCard();
    if (mounted && paired && !verify && code == null && !busy) {
      await perform(() => CardPlatform.refresh(force: false));
    }
  }

  bool get paired => card?.paired == true;
  bool get saved => card?.saved == true;
  bool get verify => card?.requiresVerification == true;
  bool get busy => working || card?.running == true;
  String? get code => card?.codeOn(hongKongNow());

  Future<void> readCard() async {
    final serial = ++request;
    try {
      final updated = await CardPlatform.read();
      if (!mounted || request != serial) return;
      setState(() => card = updated);
      // WidgetKit can be renewing a session in another process when the app opens.
      widgetUpdate?.cancel();
      if (Platform.isIOS && updated.running) {
        widgetUpdate = Timer(const Duration(seconds: 2), readCard);
      }
    } on PlatformException {
      if (mounted && request == serial) {
        setState(() => error = 'Unlock your phone and try again.');
      }
    }
  }

  Future<void> perform(Future<void> Function() action) async {
    if (working) return;
    setState(() {
      working = true;
      error = null;
    });
    try {
      await action();
    } on PlatformException catch (exception) {
      if (mounted) setState(() => error = exception.message ?? 'Try again.');
    } finally {
      if (mounted) {
        await readCard();
        if (mounted) setState(() => working = false);
      }
    }
  }

  Future<void> editLogin() async {
    final fields = await showDialog<LoginUpdate>(
      context: context,
      builder: (_) => LoginDialog(saved: saved),
    );
    if (mounted && fields != null) {
      await perform(() => CardPlatform.updateLogin(fields));
    }
  }

  Future<void> disconnect() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Disconnect eCard?'),
        content: const Text(
          'This clears the QR code, saved login and portal session on this phone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) await perform(CardPlatform.disconnect);
  }

  Future<void> addWidget() async {
    if (Platform.isAndroid && await CardPlatform.pinWidget()) {
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add the widget'),
        content: Text(
          Platform.isIOS
              ? 'Touch and hold the Home Screen, then choose Edit → Add Widget or tap +. Search for Alumni QR, choose a size and tap Add Widget.'
              : 'Touch and hold the home screen, open Widgets and choose Alumni QR.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  String? get status {
    if (error != null) return error;
    if ((working && paired) || card?.running == true) {
      return 'Refreshing your code…';
    }
    if (card?.queued == true) return 'Waiting to refresh your code.';
    if (verify) {
      if (card?.canRetrySavedLogin == true) {
        return 'Try your saved login again or open the PolyU Portal to sign in.';
      }
      return 'Sign in to PolyU or update your saved login to resume daily refresh.';
    }
    if (card?.failed == true) {
      return 'Couldn’t refresh. Check your connection and try again.';
    }
    if (!paired) {
      return 'Sign in to PolyU and open Campus Access QR Code on your Alumni eCard.';
    }
    if (code == null) return 'Refresh to get today’s code from PolyU.';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final colors = theme.colorScheme;
    final needsPortal = !paired || verify;
    final value = code;
    final today = MaterialLocalizations.of(
      context,
    ).formatMediumDate(hongKongNow());
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(22, 28, 22, 32),
              children: [
                Row(
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        color: navy,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      padding: const EdgeInsets.all(11),
                      child: const Icon(
                        Icons.qr_code_scanner_rounded,
                        color: mint,
                        size: 28,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Campus access',
                            style: text.headlineSmall?.copyWith(
                              color: colors.onSurface,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            'PolyU Alumni eCard',
                            style: TextStyle(color: colors.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 26),
                if (card == null && error == null)
                  const Center(child: CircularProgressIndicator())
                else ...[
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (value != null) ...[
                          Center(
                            child: QrImageView(
                              data: value,
                              size: 250,
                              padding: const EdgeInsets.all(24),
                              backgroundColor: Colors.white,
                              errorCorrectionLevel: QrErrorCorrectLevel.M,
                              semanticsLabel: 'Campus access QR code',
                            ),
                          ),
                          Text(
                            'Valid $today · HKT',
                            textAlign: TextAlign.center,
                            style: text.titleMedium,
                          ),
                        ] else
                          Text(
                            paired
                                ? 'Today’s code is unavailable'
                                : 'Connect your eCard',
                            style: text.titleLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: colors.onSurface,
                            ),
                          ),
                        if (status != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                status!,
                                style: TextStyle(
                                  color: colors.onSurfaceVariant,
                                  fontSize: 16,
                                  height: 1.4,
                                ),
                              ),
                            ),
                          ),
                        const SizedBox(height: 20),
                        FilledButton.icon(
                          onPressed: busy
                              ? null
                              : () => perform(
                                  needsPortal
                                      ? CardPlatform.connect
                                      : () => CardPlatform.refresh(force: true),
                                ),
                          icon: Icon(needsPortal ? Icons.login : Icons.refresh),
                          label: Text(
                            needsPortal ? 'Open PolyU Portal' : 'Refresh code',
                          ),
                        ),
                        if (card?.canRetrySavedLogin == true)
                          OutlinedButton(
                            onPressed: busy || card?.queued == true
                                ? null
                                : () => perform(CardPlatform.retrySavedLogin),
                            child: const Text('Retry saved login'),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  if (paired)
                    ListTile(
                      leading: const Icon(Icons.lock_outline),
                      title: const Text('Automatic sign-in'),
                      subtitle: Text(
                        !saved
                            ? 'Set up with Alumni NetID'
                            : verify
                            ? 'Paused · Update login'
                            : 'On · Manage saved login',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: busy ? null : editLogin,
                    ),
                  ListTile(
                    leading: const Icon(Icons.widgets_outlined),
                    title: const Text('Add home screen widget'),
                    onTap: addWidget,
                  ),
                  if (paired && !verify)
                    ListTile(
                      leading: const Icon(Icons.open_in_new),
                      title: const Text('Reconnect in PolyU Portal'),
                      onTap: busy ? null : () => perform(CardPlatform.connect),
                    ),
                  if (paired)
                    ListTile(
                      leading: const Icon(Icons.link_off),
                      title: const Text('Disconnect eCard'),
                      onTap: working ? null : disconnect,
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
