import 'package:flutter/material.dart';
import '../services/reminder_service.dart';

class ReminderScreen extends StatefulWidget {
  const ReminderScreen({super.key});

  @override
  State<ReminderScreen> createState() => _ReminderScreenState();
}

class _ReminderScreenState extends State<ReminderScreen> {
  ReminderSettings? _settings;
  bool _permissionDenied = false;
  late final AppLifecycleListener _lifecycleListener;

  @override
  void initState() {
    super.initState();
    // Picks up a permission changed in the phone's settings.
    _lifecycleListener = AppLifecycleListener(onResume: _load);
    _load();
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final settings = await ReminderService.getSettings();
    if (!mounted) return;
    setState(() {
      _settings = settings;
      if (settings.canNotify) _permissionDenied = false;
    });
  }

  Future<void> _setEnabled(bool enabled) async {
    if (enabled && !await ReminderService.requestPermission()) {
      if (mounted) setState(() => _permissionDenied = true);
      return;
    }
    await ReminderService.setEnabled(enabled);
    await _load();
  }

  Future<void> _pickWakeUpTime() async {
    final time = await showTimePicker(
      context: context,
      initialTime: _settings!.wakeUpTime,
      helpText: 'Select your usual wake-up time',
    );
    if (time == null) return;
    await ReminderService.setWakeUpTime(time);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final settings = _settings;
    return Scaffold(
      appBar: AppBar(title: const Text('Morning Reminder')),
      body: settings == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Column(
                    children: [
                      SwitchListTile(
                        title: const Text('Remind me to exercise'),
                        subtitle: const Text(
                            'A notification each morning, unless you\'ve already worked out'),
                        value: settings.enabled,
                        onChanged: _setEnabled,
                      ),
                      if (settings.enabled)
                        ListTile(
                          title: const Text('Wake-up time'),
                          subtitle: const Text(
                              'The reminder usually arrives within 15 minutes, '
                              'or later if your phone is asleep'),
                          trailing: Text(
                            settings.wakeUpTime.format(context),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          onTap: _pickWakeUpTime,
                        ),
                    ],
                  ),
                ),
                if (_permissionDenied ||
                    (settings.enabled && !settings.canNotify))
                  Card(
                    color: Theme.of(context).colorScheme.errorContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'Notifications are blocked. Allow them for BurpeeBata '
                        'in your phone\'s settings to get reminders.',
                        style: TextStyle(
                          color:
                              Theme.of(context).colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
