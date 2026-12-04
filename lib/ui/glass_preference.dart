import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Device-wide switch for the liquid-glass dock. Off, the dock is an opaque
/// material with a fixed highlight: no backdrop passes and no motion sensors.
/// On by default; read once before the first frame.
class GlassPreference extends ChangeNotifier {
  static final instance = GlassPreference();
  static const _key = 'glass_effect_enabled';

  bool _enabled = true;
  bool get enabled => _enabled;
  bool saving = false;

  Future<void> load() async {
    try {
      _enabled = await SharedPreferencesAsync().getBool(_key) ?? true;
    } catch (_) {
      return; // Keep the default; the profile switch can still save.
    }
    notifyListeners();
  }

  Future<void> setEnabled(bool next) async {
    if (saving || next == _enabled) return;
    saving = true;
    final previous = _enabled;
    _enabled = next;
    notifyListeners();
    try {
      await SharedPreferencesAsync().setBool(_key, next);
    } catch (_) {
      _enabled = previous;
      rethrow;
    } finally {
      saving = false;
      notifyListeners();
    }
  }
}
