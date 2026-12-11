import 'package:shared_preferences/shared_preferences.dart';

/// Application-level choice for folder access to a SAF-selected tree.
///
/// SAF folder selection already grants access to the selected tree; no
/// Android runtime storage permission is requested. This choice only decides
/// whether the URI read grant is kept for later restarts.
enum FolderAccessMode {
  /// Access ends when the app process is killed; the folder must be picked
  /// again on the next launch.
  session,

  /// The persistable URI permission is taken, so configured folders still
  /// work after a restart.
  ongoing
}

/// Persists the user's folder access choice.
///
/// The default is [FolderAccessMode.ongoing] to preserve the existing
/// backup behaviour (configured folders keep working after a restart).
class FolderAccessPolicy {
  FolderAccessPolicy._();

  static const String key = 'nexadrive.folderAccess.mode';

  static Future<FolderAccessMode> mode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(key) == 'session'
          ? FolderAccessMode.session
          : FolderAccessMode.ongoing;
    } catch (_) {
      return FolderAccessMode.ongoing;
    }
  }

  static Future<void> setMode(FolderAccessMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, mode.name);
  }
}
