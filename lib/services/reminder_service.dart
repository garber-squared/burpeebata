import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show TimeOfDay;
import 'package:flutter/services.dart';

class ReminderSettings {
  const ReminderSettings({
    required this.enabled,
    required this.wakeUpTime,
    required this.canNotify,
  });

  final bool enabled;
  final TimeOfDay wakeUpTime;

  /// Whether Android currently lets the app show notifications.
  final bool canNotify;
}

/// Morning reminder settings. The reminder itself runs in native Android code
/// (`MorningReminder.kt`), so it works while the app is closed.
class ReminderService {
  static const _channel = MethodChannel('com.burpeebata.app/morning_reminder');

  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<ReminderSettings> getSettings() async {
    final settings =
        (await _channel.invokeMapMethod<String, dynamic>('getSettings'))!;
    return ReminderSettings(
      enabled: settings['enabled'] as bool,
      wakeUpTime: TimeOfDay(
        hour: settings['hour'] as int,
        minute: settings['minute'] as int,
      ),
      canNotify: settings['canNotify'] as bool,
    );
  }

  static Future<void> setEnabled(bool enabled) =>
      _channel.invokeMethod('setEnabled', enabled);

  static Future<void> setWakeUpTime(TimeOfDay time) => _channel.invokeMethod(
      'setWakeUpTime', {'hour': time.hour, 'minute': time.minute});

  /// Asks for permission to show notifications, if needed. Returns whether
  /// the app has it.
  static Future<bool> requestPermission() async =>
      await _channel.invokeMethod<bool>('requestPermission') ?? false;
}
