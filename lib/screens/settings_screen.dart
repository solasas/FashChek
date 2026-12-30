import 'package:flutter/material.dart';

import '../services/settings_store.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.settings});

  final SettingsStore settings;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static final _tokenPattern = RegExp(r'^hf_[A-Za-z0-9]+$');

  final _controller = TextEditingController();
  bool? _hasToken; // null while loading
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load() => _guard(() async {
    final token = await widget.settings.readToken();
    if (mounted) setState(() => _hasToken = token != null);
  });

  Future<void> _save() async {
    final token = _controller.text.trim();
    if (!_tokenPattern.hasMatch(token)) {
      setState(
        () => _error =
            'Hugging Face tokens start with hf_ and contain only '
            'letters and numbers.',
      );
      return;
    }
    await _guard(() async {
      await widget.settings.saveToken(token);
      _controller.clear();
      _done(hasToken: true, message: 'Token saved');
    });
  }

  Future<void> _delete() => _guard(() async {
    await widget.settings.deleteToken();
    _done(hasToken: false, message: 'Token deleted');
  });

  void _done({required bool hasToken, required String message}) {
    if (!mounted) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _hasToken = hasToken;
      _error = null;
    });
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _guard(Future<void> Function() action) async {
    try {
      await action();
    } on Exception {
      if (!mounted) return;
      setState(() {
        _hasToken ??= false;
        _error = "Could not use this device's secure storage.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasToken = _hasToken;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: hasToken == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('Hugging Face token', style: text.titleMedium),
                const SizedBox(height: 8),
                const Text(
                  'Optional. Without a token the app uses the Space '
                  'anonymously, which may allow fewer images. Create one at '
                  'huggingface.co/settings/tokens and give it the least '
                  'access possible.',
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Icon(hasToken ? Icons.check_circle : Icons.info_outline),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        hasToken ? 'A token is saved' : 'No token saved',
                      ),
                    ),
                    if (hasToken)
                      TextButton(
                        onPressed: _delete,
                        child: const Text('Delete'),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _controller,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _save(),
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    labelText: hasToken ? 'Replace token' : 'Token',
                    hintText: 'hf_…',
                    errorText: _error,
                    errorMaxLines: 3,
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(onPressed: _save, child: const Text('Save token')),
                const SizedBox(height: 16),
                Text(
                  "The token is kept in this device's secure storage and sent "
                  'only to Hugging Face.',
                  style: text.bodySmall,
                ),
              ],
            ),
    );
  }
}
