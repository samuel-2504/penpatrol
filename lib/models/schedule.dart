import 'package:flutter/material.dart';

class Schedule {
  static const minDurationMinutes = 1.0;
  static const maxDurationMinutes = 10.0;
  static const defaultDurationMinutes = 5.0;
  static const defaultIntensity = 35 / 90 * 100;
  static const weekdayLabels = [
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun'
  ];

  final String id;
  final String title;
  final TimeOfDay time;
  final List<int> selectedDays;
  final double intensity;
  final double duration;
  final bool isRepeat;
  final bool isEnabled;

  Schedule({
    required this.id,
    required this.title,
    required this.time,
    required this.selectedDays,
    this.intensity = defaultIntensity,
    this.duration = defaultDurationMinutes,
    this.isRepeat = true,
    this.isEnabled = true,
  });

  String get timeString =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

  bool isRunningAt(DateTime now) {
    if (!isEnabled || !selectedDays.contains(now.weekday)) return false;
    final start = DateTime(
      now.year,
      now.month,
      now.day,
      time.hour,
      time.minute,
    );
    final end = start.add(Duration(seconds: (duration * 60).round()));
    return !now.isBefore(start) && now.isBefore(end);
  }

  Map<String, dynamic> toDatabase() => {
        'title': title,
        'time': timeString,
        'selectedDays': selectedDays,
        'isEnabled': isEnabled,
        'isRepeat': isRepeat,
        'intensity': intensity,
        'duration': duration,
      };

  factory Schedule.fromDatabase(String id, Map<String, dynamic> data) {
    final timeParts = (data['time']?.toString() ?? '08:00').split(':');
    final hour = timeParts.length == 2 ? int.tryParse(timeParts[0]) : null;
    final minute = timeParts.length == 2 ? int.tryParse(timeParts[1]) : null;
    final time = hour != null &&
            minute != null &&
            hour >= 0 &&
            hour < 24 &&
            minute >= 0 &&
            minute < 60
        ? TimeOfDay(hour: hour, minute: minute)
        : const TimeOfDay(hour: 8, minute: 0);

    return Schedule(
      id: id,
      title: data['title']?.toString() ?? 'Swine Bath',
      time: time,
      selectedDays: _parseSelectedDays(data['selectedDays']),
      isEnabled:
          data['isEnabled'] as bool? ?? data['enabled'] as bool? ?? false,
      isRepeat: data['isRepeat'] as bool? ?? true,
      intensity: (data['intensity'] as num?)?.toDouble() ?? defaultIntensity,
      duration:
          (data['duration'] as num?)?.toDouble() ?? defaultDurationMinutes,
    );
  }

  static List<int> _parseSelectedDays(dynamic value) {
    if (value is! List) return [];
    final days = <int>{};
    for (final day in value) {
      final parsed =
          day is num ? day.toInt() : weekdayLabels.indexOf(day.toString()) + 1;
      if (parsed >= 1 && parsed <= 7) days.add(parsed);
    }
    return days.toList()..sort();
  }

  static int defaultRunOnceDay(DateTime now, TimeOfDay scheduledTime) {
    final scheduledToday = DateTime(
      now.year,
      now.month,
      now.day,
      scheduledTime.hour,
      scheduledTime.minute,
    );
    final dayOffset = scheduledToday.isAfter(now) ? 0 : 1;
    return DateTime(now.year, now.month, now.day + dayOffset).weekday;
  }
}
