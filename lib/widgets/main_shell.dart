import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/alert.dart';
import '../models/schedule.dart';
import '../providers/alerts_provider.dart';
import '../providers/dashboard_provider.dart';
import '../providers/history_provider.dart';
import '../providers/schedule_provider.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../screens/alerts_screen.dart';
import '../screens/dashboard_screen.dart';
import '../screens/swine_bath_screen.dart';
import '../screens/history_screen.dart';
import '../utils/schedule_format.dart';

/// Hosts the 3 primary tabs (Dashboard / Swine Bath / History) behind a
/// persistent bottom nav bar.
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;
  StreamSubscription<TunnelMotionEvent>? _tunnelMotionSub;
  StreamSubscription<TunnelSprayEvent>? _tunnelSpraySub;
  StreamSubscription<SprayScheduleEvent>? _sprayScheduleSub;
  StreamSubscription<FootBathEvent>? _footBathSub;
  StreamSubscription<ThermalAlertEvent>? _thermalAlertSub;
  StreamSubscription<HardwareStatusEvent>? _hardwareStatusSub;
  StreamSubscription<ScheduleUpdatedEvent>? _scheduleUpdatedSub;
  StreamSubscription<ScheduleDeletedEvent>? _scheduleDeletedSub;
  Timer? _snackBarTimer;
  final Map<String, DateTime> _recentNotificationEvents = {};

  static const _screens = [
    DashboardScreen(),
    SwineBathScreen(),
    HistoryScreen(),
  ];

  @override
  void initState() {
    super.initState();
    final dashboardProvider = context.read<DashboardProvider>();
    final scheduleProvider = context.read<ScheduleProvider>();
    _tunnelMotionSub =
        dashboardProvider.tunnelMotionEvents.listen(_handleTunnelMotionEvent);
    _tunnelSpraySub =
        dashboardProvider.tunnelSprayEvents.listen(_handleTunnelSprayEvent);
    _sprayScheduleSub =
        dashboardProvider.sprayScheduleEvents.listen(_handleSprayScheduleEvent);
    _footBathSub =
        dashboardProvider.footBathEvents.listen(_handleFootBathEvent);
    _thermalAlertSub =
        dashboardProvider.thermalAlertEvents.listen(_handleThermalAlertEvent);
    _hardwareStatusSub = dashboardProvider.hardwareStatusEvents
        .listen(_handleHardwareStatusEvent);
    _scheduleUpdatedSub =
        scheduleProvider.scheduleUpdatedEvents.listen(_handleScheduleUpdated);
    _scheduleDeletedSub =
        scheduleProvider.scheduleDeletedEvents.listen(_handleScheduleDeleted);
  }

  Future<void> _handleScheduleDeleted(ScheduleDeletedEvent event) {
    final schedule = event.schedule;
    final days = schedule.selectedDays
        .map((day) => Schedule.weekdayLabels[day - 1])
        .join(', ');
    final description =
        'Swine bath schedule "${schedule.title}" for ${schedule.timeString} '
        'on $days was deleted.';

    return _recordSystemNotification(
      title: 'Swine Bath Schedule Deleted',
      shortMessage: '"${schedule.title}" was deleted.',
      description: description,
      historyCategory: 'Swine Bath',
      severity: AlertSeverity.info,
      icon: Icons.delete_outline_rounded,
      accentColor: AppColors.teal,
      timestamp: event.timestamp,
    );
  }

  Future<void> _handleScheduleUpdated(ScheduleUpdatedEvent event) {
    final schedule = event.schedule;
    final days = schedule.selectedDays
        .map((day) => Schedule.weekdayLabels[day - 1])
        .join(', ');
    final intensityLabel = scheduleIntensityLabel(schedule.intensity);
    final description =
        'Swine bath schedule "${schedule.title}" was updated to run at '
        '${schedule.timeString} on $days for '
        '${schedule.duration.toStringAsFixed(0)} min at '
        '${intensityLabel.toLowerCase()} intensity.';

    return _recordSystemNotification(
      title: 'Swine Bath Schedule Updated',
      shortMessage: '"${schedule.title}" was updated.',
      description: description,
      historyCategory: 'Swine Bath',
      severity: AlertSeverity.info,
      icon: Icons.edit_calendar_rounded,
      accentColor: AppColors.teal,
      timestamp: event.timestamp,
    );
  }

  Future<void> _handleTunnelMotionEvent(TunnelMotionEvent event) {
    return _recordSystemNotification(
      title: 'Disinfection Tunnel Activated',
      shortMessage:
          'Motion detected while the tunnel spray ran for ${event.durationSeconds} seconds.',
      description:
          'Motion detected on tunnel during the disinfection spray (${event.mode} mode), which ran for ${event.durationSeconds} seconds.',
      historyCategory: 'Tunnel',
      severity: AlertSeverity.warning,
      icon: Icons.notifications_active_rounded,
      accentColor: AppColors.amber,
      timestamp: event.timestamp,
    );
  }

  Future<void> _handleTunnelSprayEvent(TunnelSprayEvent event) {
    return _recordSystemNotification(
      title: 'Disinfection Tunnel Spray Active',
      shortMessage:
          'Disinfection tunnel spray ran for ${event.durationSeconds} seconds.',
      description:
          'Disinfection tunnel spray ran for ${event.durationSeconds} seconds.',
      historyCategory: 'Tunnel',
      severity: AlertSeverity.info,
      icon: Icons.water_drop_rounded,
      accentColor: AppColors.teal,
      timestamp: event.timestamp,
    );
  }

  Future<void> _handleSprayScheduleEvent(SprayScheduleEvent event) {
    final scheduleName = event.scheduleTitle;
    final hasName = scheduleName != null && scheduleName.isNotEmpty;
    final durationText = event.durationMinutes != null
        ? ' (${event.durationMinutes!.round()} min)'
        : '';
    final daysText =
        event.selectedDays.isNotEmpty ? event.selectedDays.join(', ') : '';
    final timeText = event.scheduleTime ?? '';
    final whenText = [
      if (timeText.isNotEmpty) timeText,
      if (daysText.isNotEmpty) daysText,
    ].join(' · ');

    switch (event.phase) {
      case SwineBathPhase.scheduled:
        final targetText = whenText.isNotEmpty ? ' at $whenText' : '';
        final shortMessage = hasName
            ? '"$scheduleName" is scheduled to run$targetText.'
            : 'Swine bath is scheduled to run$targetText.';
        final description = hasName
            ? 'Swine bath schedule "$scheduleName" is enabled and will run$targetText$durationText.'
            : 'Swine bath schedule is enabled and will run$targetText$durationText.';

        return _recordSystemNotification(
          title: 'Swine Bath Scheduled',
          shortMessage: shortMessage,
          description: description,
          historyCategory: 'Swine Bath',
          severity: AlertSeverity.info,
          icon: Icons.schedule_rounded,
          accentColor: AppColors.teal,
          timestamp: event.timestamp,
        );

      case SwineBathPhase.ongoing:
        final shortMessage = hasName
            ? '"$scheduleName" swine bath is currently ongoing.'
            : 'Swine bath is currently ongoing.';
        final description = hasName
            ? 'Swine bath "$scheduleName" is currently ongoing${whenText.isNotEmpty ? ' ($whenText)' : ''}$durationText.'
            : 'Swine bath is currently ongoing$durationText.';

        return _recordSystemNotification(
          title: 'Swine Bath Ongoing',
          shortMessage: shortMessage,
          description: description,
          historyCategory: 'Swine Bath',
          severity: AlertSeverity.info,
          icon: Icons.water_drop_rounded,
          accentColor: AppColors.teal,
          timestamp: event.timestamp,
        );

      case SwineBathPhase.finished:
        final shortMessage = hasName
            ? '"$scheduleName" swine bath has finished.'
            : 'Swine bath has finished.';
        final description = hasName
            ? 'Swine bath "$scheduleName" has finished${whenText.isNotEmpty ? ' ($whenText)' : ''}$durationText.'
            : 'Swine bath cycle has finished$durationText.';

        return _recordSystemNotification(
          title: 'Swine Bath Finished',
          shortMessage: shortMessage,
          description: description,
          historyCategory: 'Swine Bath',
          severity: AlertSeverity.info,
          icon: Icons.check_circle_rounded,
          accentColor: AppColors.teal,
          timestamp: event.timestamp,
        );
    }
  }

  Future<void> _handleFootBathEvent(FootBathEvent event) {
    final message = event.isTest
        ? 'Foot bath diagnostic test ran for 10 seconds.'
        : 'Foot bath ran for 10 seconds.';

    return _recordSystemNotification(
      title: 'Foot Bath Activated',
      shortMessage: message,
      description: message,
      historyCategory: 'Foot Bath',
      severity: AlertSeverity.info,
      icon: Icons.water_drop_rounded,
      accentColor: Colors.lightBlue,
      timestamp: event.timestamp,
    );
  }

  Future<void> _handleThermalAlertEvent(ThermalAlertEvent event) {
    final tempText = event.highestTemp.toStringAsFixed(1);
    return _recordSystemNotification(
      title: 'High Thermal Warning',
      shortMessage: 'Thermal highest temperature reached $tempText°C.',
      description:
          'Thermal highest temperature reached $tempText°C (warning threshold: 40.0°C).',
      historyCategory: 'Thermal',
      severity: AlertSeverity.warning,
      icon: Icons.warning_amber_rounded,
      accentColor: AppColors.orange,
      timestamp: event.timestamp,
    );
  }

  Future<void> _handleHardwareStatusEvent(HardwareStatusEvent event) {
    return _recordSystemNotification(
      title: event.title,
      shortMessage: event.message,
      description: event.message,
      historyCategory: 'System',
      severity: event.isOnline ? AlertSeverity.info : AlertSeverity.warning,
      icon: event.isOnline ? Icons.memory_rounded : Icons.warning_amber_rounded,
      accentColor: event.isOnline ? AppColors.teal : AppColors.orange,
      timestamp: event.timestamp,
    );
  }

  Future<void> _recordSystemNotification({
    required String title,
    required String shortMessage,
    required String description,
    required String historyCategory,
    required AlertSeverity severity,
    required IconData icon,
    required Color accentColor,
    required DateTime timestamp,
  }) async {
    if (!mounted) return;

    final eventKey = '$historyCategory|$title|$description';
    final now = DateTime.now();
    _recentNotificationEvents.removeWhere(
      (_, recordedAt) =>
          now.difference(recordedAt) > const Duration(seconds: 5),
    );
    final previousEvent = _recentNotificationEvents[eventKey];
    if (previousEvent != null &&
        now.difference(previousEvent) <= const Duration(seconds: 5)) {
      return;
    }
    _recentNotificationEvents[eventKey] = now;

    final alertsProvider = context.read<AlertsProvider>();
    final historyProvider = context.read<HistoryProvider>();

    _snackBarTimer?.cancel();
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    final controller = messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.titleBarBlue,
        duration: const Duration(seconds: 3),
        content: Row(
          children: [
            Icon(icon, color: accentColor),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  Text(
                    shortMessage,
                    style: const TextStyle(fontSize: 12, color: Colors.white70),
                  ),
                ],
              ),
            ),
          ],
        ),
        action: SnackBarAction(
          label: 'VIEW',
          textColor: accentColor,
          onPressed: () {
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const AlertsScreen()),
            );
          },
        ),
      ),
    );
    _snackBarTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        controller.close();
      }
    });

    try {
      await Future.wait([
        alertsProvider.addAlert(
          Alert(
            id: '',
            title: title,
            subtitle: description,
            timestamp: timestamp,
            severity: severity,
            read: false,
          ),
        ),
        historyProvider.addLog(
          category: historyCategory,
          title: title,
          description: description,
        ),
      ]);
    } catch (e) {
      debugPrint('Failed to record system notification/history: $e');
    }
  }

  @override
  void dispose() {
    _snackBarTimer?.cancel();
    _tunnelMotionSub?.cancel();
    _tunnelSpraySub?.cancel();
    _sprayScheduleSub?.cancel();
    _footBathSub?.cancel();
    _thermalAlertSub?.cancel();
    _hardwareStatusSub?.cancel();
    _scheduleUpdatedSub?.cancel();
    _scheduleDeletedSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: _screens,
      ),
      bottomNavigationBar: _BottomNav(
        currentIndex: _index,
        onTap: (i) => setState(() => _index = i),
      ),
    );
  }
}

class _BottomNav extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;

  const _BottomNav({required this.currentIndex, required this.onTap});

  static const _items = [
    (icon: Icons.home_rounded, label: 'Dashboard'),
    (icon: Icons.water_drop_rounded, label: 'Swine Bath'),
    (icon: Icons.history_rounded, label: 'History'),
  ];

  @override
  Widget build(BuildContext context) {
    final muted = context.extras.muted;
    final border = context.extras.border;
    final card = context.extras.card;

    return Container(
      decoration: BoxDecoration(
        color: card,
        border: Border(top: BorderSide(color: border)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(
            children: List.generate(_items.length, (i) {
              final active = i == currentIndex;
              final item = _items[i];
              return Expanded(
                child: InkWell(
                  onTap: () => onTap(i),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        item.icon,
                        color: active ? AppColors.teal : muted,
                        size: 22,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        item.label,
                        style: TextStyle(
                          color: active ? AppColors.teal : muted,
                          fontSize: 11,
                          fontWeight:
                              active ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 4),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        height: 2,
                        width: active ? 20 : 0,
                        decoration: BoxDecoration(
                          color: AppColors.teal,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}
