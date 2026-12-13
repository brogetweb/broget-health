import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '../../services/ai/health_broget_service.dart';
import '../../widgets/common.dart';
import '../../core/errors/app_error.dart';
import '../../data/models/models.dart';
import '../dashboard/dashboard_page.dart';

class WaterPage extends ConsumerStatefulWidget {
  const WaterPage({super.key});
  @override
  ConsumerState<WaterPage> createState() => _WaterPageState();
}

class _WaterPageState extends ConsumerState<WaterPage> {
  DateTime day = dayStart(DateTime.now());
  Map<String, dynamic>? data, preferences;
  bool busy = false;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final api = ref.read(apiProvider);
      final result = await Future.wait([
        api.request('GET', '/water?date=${dayKey(day)}'),
        api.request('GET', '/reminders/preferences'),
      ]);
      if (mounted)
        setState(() {
          data = result[0];
          preferences = result[1];
        });
    } catch (e) {
      if (mounted) setState(() => error = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> add(int ml) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final api = ref.read(apiProvider), now = DateTime.now();
      final recorded = DateTime(
        day.year,
        day.month,
        day.day,
        now.hour,
        now.minute,
      );
      await api.request('POST', '/water', {
        'id': const Uuid().v4(),
        'ml': ml,
        'recordedAt': recorded.toUtc().toIso8601String(),
        'timeZone': await api.timeZone,
      });
      await load();
    } catch (e) {
      if (mounted)
        setState(() {
          error = friendlyError(e);
          busy = false;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = (data?['totalMl'] as num?)?.toInt() ?? 0,
        goal = (preferences?['waterGoalMl'] as num?)?.toInt() ?? 2000;
    return PageBody(
      title: 'Your water journal',
      subtitle:
          'Record what you drink and follow the goal you choose. Follow any clinician-directed fluid limits.',
      children: [
        DaySelector(
          day: day,
          onChange: busy
              ? (_) {}
              : (value) {
                  setState(() => day = value);
                  load();
                },
        ),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$total / $goal ml logged',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 12),
              LinearProgressIndicator(value: (total / goal).clamp(0, 1)),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final ml in [150, 250, 500, 750])
                    FilledButton.tonal(
                      onPressed: busy ? null : () => add(ml),
                      child: Text('+ $ml ml'),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Choose your water goal and reminder interval in Settings → Your reminder routine.',
              ),
            ],
          ),
        ),
        if (busy) const LoadingPanel(),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        for (final raw in (data?['entries'] as List? ?? []))
          Panel(
            child: ListTile(
              leading: const Icon(Icons.water_drop_outlined),
              title: Text('${raw['ml']} ml'),
              subtitle: Text(
                DateFormat(
                  'h:mm a',
                ).format(DateTime.parse(raw['recordedAt']).toLocal()),
              ),
              trailing: IconButton(
                tooltip: 'Remove entry',
                icon: const Icon(Icons.delete_outline),
                onPressed: busy
                    ? null
                    : () async {
                        if (!await confirmAction(
                          context,
                          'Remove water entry?',
                          'This removes this entry from your water journal.',
                          label: 'Remove',
                        ))
                          return;
                        setState(() => busy = true);
                        try {
                          await ref
                              .read(apiProvider)
                              .request('DELETE', '/water/${raw['id']}');
                          await load();
                        } catch (e) {
                          if (mounted)
                            setState(() {
                              error = friendlyError(e);
                              busy = false;
                            });
                        }
                      },
              ),
            ),
          ),
      ],
    );
  }
}
