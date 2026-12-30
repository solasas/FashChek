import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Keeps the Hugging Face token and the upload consent in the Keychain (iOS)
/// or encrypted by the Keystore (Android).
class SettingsStore {
  const SettingsStore([
    this._storage = const FlutterSecureStorage(
      iOptions: IOSOptions(
        // Never leaves this device, not even in a backup.
        accessibility: KeychainAccessibility.unlocked_this_device,
      ),
    ),
  ]);

  static const _tokenKey = 'hf_token';
  static const _consentKey = 'upload_consent';

  final FlutterSecureStorage _storage;

  Future<String?> readToken() => _storage.read(key: _tokenKey);
  Future<void> saveToken(String token) =>
      _storage.write(key: _tokenKey, value: token);
  Future<void> deleteToken() => _storage.delete(key: _tokenKey);

  Future<bool> hasConsent() async =>
      await _storage.read(key: _consentKey) == 'yes';
  Future<void> saveConsent() => _storage.write(key: _consentKey, value: 'yes');
}
