import 'session_vault.dart';

/// Phones and desktop: app-private storage (SharedPreferences), which other
/// apps cannot read.
SessionVault platformSessionVault() => PrefsSessionVault();
