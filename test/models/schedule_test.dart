import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:penpatrol/models/schedule.dart';

void main() {
  group('Schedule database format', () {
    test('writes explicit flags and numeric weekdays', () {
      final schedule = Schedule(
        id: 'schedule-1',
        title: 'Morning bath',
        time: const TimeOfDay(hour: 8, minute: 5),
        selectedDays: const [1, 7],
        isEnabled: true,
        isRepeat: false,
      );

      expect(schedule.toDatabase(), {
        'title': 'Morning bath',
        'time': '08:05',
        'selectedDays': [1, 7],
        'isEnabled': true,
        'isRepeat': false,
        'intensity': Schedule.defaultIntensity,
        'duration': Schedule.defaultDurationMinutes,
      });
    });

    test('reads legacy weekday names and enabled flag as weekly schedules', () {
      final schedule = Schedule.fromDatabase('legacy', {
        'enabled': true,
        'selectedDays': ['Mon', 'Sun'],
      });

      expect(schedule.isEnabled, isTrue);
      expect(schedule.isRepeat, isTrue);
      expect(schedule.selectedDays, [1, 7]);
    });
  });

  group('defaultRunOnceDay', () {
    test('uses today when the scheduled time is still ahead', () {
      expect(
        Schedule.defaultRunOnceDay(
          DateTime(2026, 12, 3, 10, 0),
          const TimeOfDay(hour: 10, minute: 1),
        ),
        DateTime(2026, 12, 3).weekday,
      );
    });

    test('uses tomorrow after the scheduled time, including week rollover', () {
      expect(
        Schedule.defaultRunOnceDay(
          DateTime(2026, 12, 6, 23, 0),
          const TimeOfDay(hour: 8, minute: 0),
        ),
        DateTime(2026, 12, 7).weekday,
      );
    });
  });

  group('Schedule.isRunningAt', () {
    final schedule = Schedule(
      id: 'schedule-1',
      title: 'Morning bath',
      time: const TimeOfDay(hour: 8, minute: 0),
      selectedDays: const [1],
      duration: 5,
    );

    test('requires enabled state, matching weekday, and scheduled window', () {
      expect(schedule.isRunningAt(DateTime(2026, 12, 7, 8, 0)), isTrue);
      expect(schedule.isRunningAt(DateTime(2026, 12, 7, 7, 59)), isFalse);
      expect(schedule.isRunningAt(DateTime(2026, 12, 7, 8, 5)), isFalse);
      expect(schedule.isRunningAt(DateTime(2026, 12, 8, 8, 0)), isFalse);

      final disabledSchedule = Schedule(
        id: schedule.id,
        title: schedule.title,
        time: schedule.time,
        selectedDays: schedule.selectedDays,
        duration: schedule.duration,
        isEnabled: false,
      );
      expect(
        disabledSchedule.isRunningAt(DateTime(2026, 12, 7, 8, 0)),
        isFalse,
      );
    });
  });
}
