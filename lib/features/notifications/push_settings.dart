import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../services/push_service.dart';
import '../../widgets/common.dart';

class PushSettings extends ConsumerStatefulWidget {
  const PushSettings({super.key});
  @override
  ConsumerState<PushSettings> createState() => _PushSettingsState();
}

class _PushSettingsState extends ConsumerState<PushSettings> {
  bool busy = false;
  String? message;
  Future<void> enable() async {
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await ref.read(pushServiceProvider).enable();
      if (mounted)
        setState(
          () => message =
              'Device registered. Enable personalized reminders and choose your routine below.',
        );
    } catch (e) {
      if (mounted)
        setState(
          () => message = e is FormatException
              ? e.message
              : 'Could not register this device. Check notification permissions and try again.',
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Device notifications',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        const Text(
          'Allow popup notifications on this device. Reminders also stay in your inbox. Delivery requires internet and OS/browser permission. A force-stopped app must be reopened to receive notifications.',
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: busy ? null : enable,
          icon: const Icon(Icons.notifications_active_outlined),
          label: Text(busy ? 'Registering…' : 'Enable device notifications'),
        ),
        if (message != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Semantics(liveRegion: true, child: Text(message!)),
          ),
      ],
    ),
  );
}
