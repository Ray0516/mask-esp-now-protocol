import 'package:flutter/services.dart';

/// Android notification bridge. Notifications are raised only for a new
/// yellow/orange/red state transition, not for every repeated telemetry packet.
class AppNotifications {
  static const MethodChannel _channel = MethodChannel('vita_air/notifications');

  static Future<bool> alertsEnabled() async {
    try {
      return await _channel.invokeMethod<bool>('getAlertsEnabled') ?? true;
    } on PlatformException {
      return true;
    } on MissingPluginException {
      return true;
    }
  }

  static Future<bool> setAlertsEnabled(bool enabled) async {
    try {
      return await _channel.invokeMethod<bool>('setAlertsEnabled', {
            'enabled': enabled,
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<bool> requestPermission() async {
    try {
      return await _channel.invokeMethod<bool>('requestPermission') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<bool> showMaskAlert({
    required int slot,
    required String title,
    required String body,
  }) async {
    try {
      return await _channel.invokeMethod<bool>('showAlert', {
            'slot': slot,
            'title': title,
            'body': body,
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<void> openNotificationSettings() async {
    try {
      await _channel.invokeMethod<void>('openNotificationSettings');
    } on PlatformException {
      // Keep notification preference controls usable if system settings fail.
    } on MissingPluginException {
      // No native notification settings on unsupported platforms.
    }
  }
}
