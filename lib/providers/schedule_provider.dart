import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import '../models/schedule.dart';

class ScheduleUpdatedEvent {
  final Schedule schedule;
  final DateTime timestamp;

  const ScheduleUpdatedEvent({
    required this.schedule,
    required this.timestamp,
  });
}

class ScheduleDeletedEvent {
  final Schedule schedule;
  final DateTime timestamp;

  const ScheduleDeletedEvent({
    required this.schedule,
    required this.timestamp,
  });
}

class ScheduleProvider extends ChangeNotifier {
  final DatabaseReference _dbRef = FirebaseDatabase.instanceFor(
    app: Firebase.app(),
    databaseURL:
        'https://pen-patrol-db-default-rtdb.asia-southeast1.firebasedatabase.app/',
  ).ref();
  StreamSubscription<DatabaseEvent>? _scheduleSub;

  List<Schedule> _schedules = [];
  bool _isLoading = false;
  String? _errorMessage;
  final StreamController<ScheduleUpdatedEvent> _scheduleUpdatedController =
      StreamController<ScheduleUpdatedEvent>.broadcast();
  final StreamController<ScheduleDeletedEvent> _scheduleDeletedController =
      StreamController<ScheduleDeletedEvent>.broadcast();

  List<Schedule> get schedules => List.unmodifiable(_schedules);
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  Stream<ScheduleUpdatedEvent> get scheduleUpdatedEvents =>
      _scheduleUpdatedController.stream;
  Stream<ScheduleDeletedEvent> get scheduleDeletedEvents =>
      _scheduleDeletedController.stream;

  ScheduleProvider() {
    _listenToSchedules();
  }

  /// Real-time stream of Swine Bath schedules from Firebase
  void _listenToSchedules() {
    _isLoading = true;
    notifyListeners();

    _scheduleSub?.cancel();
    _scheduleSub = _dbRef.child('swine_bath_schedules').onValue.listen((event) {
      _isLoading = false;
      if (event.snapshot.value != null && event.snapshot.value is Map) {
        final rawMap = Map<String, dynamic>.from(event.snapshot.value as Map);
        final List<Schedule> loaded = [];

        rawMap.forEach((key, value) {
          if (value is Map) {
            final data = Map<String, dynamic>.from(value);
            loaded.add(Schedule.fromDatabase(key, data));
          }
        });

        final previousById = {
          for (final schedule in _schedules) schedule.id: schedule,
        };
        for (final schedule in loaded) {
          final previous = previousById[schedule.id];
          if (previous != null && _hasChanged(previous, schedule)) {
            _scheduleUpdatedController.add(
              ScheduleUpdatedEvent(
                schedule: schedule,
                timestamp: DateTime.now(),
              ),
            );
          }
        }

        _schedules = loaded;
      } else {
        _schedules = [];
      }
      notifyListeners();
    }, onError: (error) {
      _isLoading = false;
      _errorMessage = error.toString();
      notifyListeners();
    });
  }

  bool _hasChanged(Schedule previous, Schedule current) {
    final daysChanged =
        previous.selectedDays.length != current.selectedDays.length ||
            previous.selectedDays.asMap().entries.any(
                  (entry) => entry.value != current.selectedDays[entry.key],
                );

    return previous.title != current.title ||
        previous.timeString != current.timeString ||
        daysChanged ||
        previous.intensity != current.intensity ||
        previous.duration != current.duration ||
        previous.isEnabled != current.isEnabled ||
        previous.isRepeat != current.isRepeat;
  }

  /// Fetch snapshot for Pull-to-Refresh
  Future<void> fetchSchedules() async {
    _isLoading = true;
    notifyListeners();

    try {
      final snapshot = await _dbRef.child('swine_bath_schedules').get();
      _isLoading = false;

      if (snapshot.exists && snapshot.value is Map) {
        final rawMap = Map<String, dynamic>.from(snapshot.value as Map);
        final List<Schedule> loaded = [];

        rawMap.forEach((key, value) {
          if (value is Map) {
            final data = Map<String, dynamic>.from(value);
            loaded.add(Schedule.fromDatabase(key, data));
          }
        });

        _schedules = loaded;
      } else {
        _schedules = [];
      }
    } catch (e) {
      _isLoading = false;
      _errorMessage = 'Failed to load schedules.';
    } finally {
      notifyListeners();
    }
  }

  /// Add a new swine bath schedule to Firebase
  Future<void> addSchedule(Schedule schedule) async {
    await _dbRef
        .child('swine_bath_schedules/${schedule.id}')
        .set(schedule.toDatabase());

    if (schedule.isEnabled) {
      await toggleEnabled(
        schedule.id,
        true,
        activeScheduleOverride: schedule,
      );
    }
  }

  /// Update an existing swine bath schedule in Firebase
  Future<void> updateSchedule(Schedule schedule) async {
    await _dbRef
        .child('swine_bath_schedules/${schedule.id}')
        .set(schedule.toDatabase());
    await _syncHardwareControlNode(
      activeScheduleOverride: schedule.isEnabled ? schedule : null,
      excludedScheduleId: schedule.isEnabled ? null : schedule.id,
    );
  }

  /// Delete schedule from Firebase
  Future<void> removeSchedule(Schedule schedule) async {
    await _dbRef.child('swine_bath_schedules/${schedule.id}').remove();
    _scheduleDeletedController.add(
      ScheduleDeletedEvent(schedule: schedule, timestamp: DateTime.now()),
    );
    await _syncHardwareControlNode(excludedScheduleId: schedule.id);
  }

  /// Toggle schedule ON/OFF in Firebase
  Future<void> toggleEnabled(
    String id,
    bool value, {
    Schedule? activeScheduleOverride,
  }) async {
    final updates = <String, dynamic>{};

    if (value) {
      // Single active schedule rule: Turn this ON and ALL others OFF
      for (final s in _schedules) {
        updates['swine_bath_schedules/${s.id}/isEnabled'] = (s.id == id);
      }
      updates['swine_bath_schedules/$id/isEnabled'] = true;
    } else {
      updates['swine_bath_schedules/$id/isEnabled'] = false;
    }

    await _dbRef.update(updates);
    await _syncHardwareControlNode(
      activeScheduleOverride: value ? activeScheduleOverride : null,
      excludedScheduleId: value ? null : id,
    );
  }

  /// Syncs active schedule parameters directly to the Arduino node in Firebase
  /// Modifies `pump1_pen` (5V Relay) and `valve1_pen` (0-90° Servo on PCA9685)
  Future<void> _syncHardwareControlNode(
      {Schedule? activeScheduleOverride, String? excludedScheduleId}) async {
    Schedule? activeSchedule = activeScheduleOverride;
    if (activeSchedule == null) {
      for (final schedule in _schedules) {
        if (schedule.id != excludedScheduleId && schedule.isEnabled) {
          activeSchedule = schedule;
          break;
        }
      }
    }

    if (activeSchedule != null) {
      // Map Intensity (0 - 100%) to PCA9685 Servo Angle (0° to 90°)
      final int servoAngle =
          ((activeSchedule.intensity / 100.0) * 90.0).round();

      await _dbRef.child('controls/swine_bath').set({
        'pump1_pen': true, // Turn ON 5V relay for pump
        'valve1_pen': servoAngle, // Open Servo via PCA9685
        'intensity_percent': activeSchedule.intensity,
        'duration_minutes': activeSchedule.duration,
        'active_schedule_id': activeSchedule.id,
        'title': activeSchedule.title,
        'time': activeSchedule.timeString,
        'selectedDays': activeSchedule.selectedDays,
        'isEnabled': activeSchedule.isEnabled,
        'isRepeat': activeSchedule.isRepeat,
      });
    } else {
      // Turn OFF hardware controls when no schedule is active
      await _dbRef.child('controls/swine_bath').set({
        'pump1_pen': false, // Turn OFF relay
        'valve1_pen': 0, // Close Servo (0 degrees)
        'intensity_percent': 0.0,
        'duration_minutes': 0.0,
        'active_schedule_id': null,
        'isEnabled': false,
        'isRepeat': false,
        'selectedDays': <int>[],
      });
    }
  }

  @override
  void dispose() {
    _scheduleSub?.cancel();
    _scheduleUpdatedController.close();
    _scheduleDeletedController.close();
    super.dispose();
  }
}
