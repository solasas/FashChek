import 'package:flutter/material.dart';

import '../services/settings_store.dart';
import '../widgets/content_width.dart';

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
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: hasToken == null
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: ContentWidth(child: _content(hasToken)),
              ),
            ),
    );
  }

  Widget _content(bool hasToken) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final secondary = theme.textTheme.bodyMedium?.copyWith(
      color: colors.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Hugging Face token', style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(
          'Optional. Without a token the app uses the Space anonymously, '
          'which may allow fewer images.',
          style: secondary,
        ),
        const SizedBox(height: 16),
        Card(
          color: hasToken ? colors.secondaryContainer : null,
          child: ListTile(
            textColor: hasToken ? colors.onSecondaryContainer : null,
            iconColor: hasToken ? colors.onSecondaryContainer : null,
            leading: Icon(hasToken ? Icons.check_circle : Icons.key_off),
            title: Text(hasToken ? 'A token is saved' : 'No token saved'),
            trailing: hasToken
                ? TextButton(onPressed: _delete, child: const Text('Delete'))
                : null,
          ),
        ),
        const SizedBox(height: 24),
        TextField(
          controller: _controller,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _save(),
          decoration: InputDecoration(
            labelText: hasToken ? 'Replace token' : 'Token',
            hintText: 'hf_…',
            errorText: _error,
            errorMaxLines: 3,
          ),
        ),
        const SizedBox(height: 12),
        FilledButton(onPressed: _save, child: const Text('Save token')),
        const SizedBox(height: 24),
        Text(
          'Create a token at huggingface.co/settings/tokens and give it the '
          "least access possible. It is kept in this device's secure storage "
          'and sent only to Hugging Face.',
          style: secondary,
        ),
      ],
    );
  }
}
