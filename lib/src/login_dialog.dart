import 'package:material_ui/material_ui.dart';

import 'card_platform.dart';

class LoginDialog extends StatefulWidget {
  const LoginDialog({super.key, required this.saved});
  final bool saved;

  @override
  State<LoginDialog> createState() => _LoginDialogState();
}

class _LoginDialogState extends State<LoginDialog> {
  final username = TextEditingController();
  final password = TextEditingController();
  final form = GlobalKey<FormState>();

  @override
  void dispose() {
    username.dispose();
    password.dispose();
    super.dispose();
  }

  void save() {
    if (form.currentState!.validate()) {
      Navigator.pop(
        context,
        LoginUpdate.save(username.text.trim(), password.text),
      );
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Automatic sign-in'),
    scrollable: true,
    content: Form(
      key: form,
      child: AutofillGroup(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Save your login securely on this phone so the widget can sign in when your session expires. PolyU may still ask you to verify.',
            ),
            const SizedBox(height: 20),
            TextFormField(
              controller: username,
              autocorrect: false,
              enableSuggestions: false,
              autofillHints: const [AutofillHints.username],
              decoration: const InputDecoration(labelText: 'Alumni NetID'),
              textInputAction: TextInputAction.next,
              validator: (value) =>
                  value!.trim().isEmpty ? 'Enter your NetID' : null,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: password,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              autofillHints: const [AutofillHints.password],
              decoration: const InputDecoration(labelText: 'NetPassword'),
              onFieldSubmitted: (_) => save(),
              validator: (value) =>
                  value!.isEmpty ? 'Enter your password' : null,
            ),
          ],
        ),
      ),
    ),
    actions: [
      if (widget.saved)
        TextButton(
          onPressed: () => Navigator.pop(context, const LoginUpdate.remove()),
          child: const Text('Remove login'),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: save, child: const Text('Save')),
    ],
  );
}
