import 'dart:io';

import 'package:flutter/services.dart';

/// Standard Android runtime permission support for folder access.
///
/// The Android host owns the system dialog: this service only bridges the
/// `nexadrive/permissions` method channel to Dart.
///
/// Folder access still uses Storage Access Framework document URIs; the
/// storage permission is requested additionally so the standard system
/// dialog (with "Allow only this time") appears when folder access is
/// needed.
class AndroidStoragePermission {
  AndroidStoragePermission._();

  static const MethodChannel _channel = MethodChannel('nexadrive/permissions');

  /// Whether the storage runtime permission is currently granted.
  ///
  /// Non-Android platforms (and hosts without the bridge) report granted so
  /// folder access keeps working there.
  static Future<bool> hasPermission() async {
    if (!Platform.isAndroid) return true;
    try {
      final granted = await _channel.invokeMethod<bool>('hasPermission');
      return granted ?? false;
    } on MissingPluginException {
      return true;
    }
  }

  /// Requests the storage runtime permission.
  ///
  /// Completes with whether the permission is granted once the user has
  /// answered the system dialog. Already-granted requests return true
  /// immediately.
  static Future<bool> requestPermission() async {
    if (!Platform.isAndroid) return true;
    try {
      final granted = await _channel.invokeMethod<bool>('requestPermission');
      return granted ?? false;
    } on MissingPluginException {
      return true;
    }
  }

  /// Ensures the storage permission is granted before folder access.
  static Future<void> ensureForFolderAccess() async {
    if (!Platform.isAndroid) return;
    if (await hasPermission()) return;
    await requestPermission();
  }
}
