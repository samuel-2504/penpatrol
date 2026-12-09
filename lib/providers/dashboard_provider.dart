import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import '../models/schedule.dart';

class TunnelMotionEvent {
  final String mode;
  final int durationSeconds;
  final DateTime timestamp;

  const TunnelMotionEvent({
    required this.mode,
    required this.durationSeconds,
    required this.timestamp,
  });
}

class TunnelSprayEvent {
  final int durationSeconds;
  final DateTime timestamp;

  const TunnelSprayEvent({
    required this.durationSeconds,
    required this.timestamp,
  });
}

enum SwineBathPhase { scheduled, ongoing, finished }

class SprayScheduleEvent {
  final String? scheduleTitle;
  final String? scheduleTime;
  final List<String> selectedDays;
  final double? durationMinutes;
  final SwineBathPhase phase;
  final DateTime timestamp;

  const SprayScheduleEvent({
    this.scheduleTitle,
    this.scheduleTime,
    this.selectedDays = const [],
    this.durationMinutes,
    required this.phase,
    required this.timestamp,
  });
}

class FootBathEvent {
  final bool isTest;
  final DateTime timestamp;

  const FootBathEvent({
    required this.isTest,
    required this.timestamp,
  });
}

class ThermalAlertEvent {
  final double highestTemp;
  final DateTime timestamp;

  const ThermalAlertEvent({
    required this.highestTemp,
    required this.timestamp,
  });
}

class HardwareStatusEvent {
  final String title;
  final String message;
  final bool isOnline;
  final DateTime timestamp;

  const HardwareStatusEvent({
    required this.title,
    required this.message,
    required this.isOnline,
    required this.timestamp,
  });
}

bool _parseFirebaseBool(dynamic value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    switch (value.trim().toLowerCase()) {
      case 'true':
      case '1':
      case 'active':
      case 'on':
      case 'running':
        return true;
      case 'false':
      case '0':
      case 'inactive':
      case 'off':
      case 'stopped':
        return false;
    }
  }
  return false;
}

int _parseFirebaseInt(dynamic value, {int fallback = 0}) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? fallback;
  return fallback;
}

class DashboardProvider extends ChangeNotifier {
  final DatabaseReference _dbRef = FirebaseDatabase.instanceFor(
    app: Firebase.app(),
    databaseURL:
        'https://pen-patrol-db-default-rtdb.asia-southeast1.firebasedatabase.app/',
  ).ref();

  StreamSubscription<DatabaseEvent>? _thermalSub;
  StreamSubscription<DatabaseEvent>? _tunnelSub;
  StreamSubscription<DatabaseEvent>? _rootTunnelSub;
  StreamSubscription<DatabaseEvent>? _sprayScheduleSub;
  StreamSubscription<DatabaseEvent>? _footBathSub;
  StreamSubscription<DatabaseEvent>? _swineBathSub;
  StreamSubscription<DatabaseEvent>? _hardwareSub;

  final StreamController<TunnelMotionEvent> _tunnelMotionController =
      StreamController<TunnelMotionEvent>.broadcast();
  Stream<TunnelMotionEvent> get tunnelMotionEvents =>
      _tunnelMotionController.stream;

  final StreamController<TunnelSprayEvent> _tunnelSprayController =
      StreamController<TunnelSprayEvent>.broadcast();
  Stream<TunnelSprayEvent> get tunnelSprayEvents =>
      _tunnelSprayController.stream;

  final StreamController<SprayScheduleEvent> _sprayScheduleController =
      StreamController<SprayScheduleEvent>.broadcast();
  Stream<SprayScheduleEvent> get sprayScheduleEvents =>
      _sprayScheduleController.stream;

  final StreamController<FootBathEvent> _footBathController =
      StreamController<FootBathEvent>.broadcast();
  Stream<FootBathEvent> get footBathEvents => _footBathController.stream;

  final StreamController<ThermalAlertEvent> _thermalAlertController =
      StreamController<ThermalAlertEvent>.broadcast();
  Stream<ThermalAlertEvent> get thermalAlertEvents =>
      _thermalAlertController.stream;

  final StreamController<HardwareStatusEvent> _hardwareStatusController =
      StreamController<HardwareStatusEvent>.broadcast();
  Stream<HardwareStatusEvent> get hardwareStatusEvents =>
      _hardwareStatusController.stream;

  Timer? _footBathTimer;
  Timer? _scheduleCheckTimer;
  int footBathRemainingSeconds = 0;

  // --- HARDWARE CONNECTION STATUSES ---
  // Sensors
  bool ultrasonic1Conn = false;
  bool ultrasonic2Conn = false;
  bool ultrasonic3Conn = false;
  bool ultrasonic4Conn = false;
  bool ultrasonic5Conn = false;
  bool tofConn = false;
  bool mlx90640Conn = false;

  // Corner Servos 1-4 (Corners of the pen)
  bool servo1Conn = false;
  bool servo2Conn = false;
  bool servo3Conn = false;
  bool servo4Conn = false;

  // Customized Servos with Ball Valve (Act as solenoid valves)
  bool servo5Conn = false; // Servo 5: Pump 1 to Pen
  bool servo6Conn = false; // Servo 6: Pump 2 to Tunnel
  bool servo7Conn = false; // Servo 7: Pump 2 to Foot Bath

  // Pumps & Relays
  bool pump1Conn = false; // Pump 1 (Relay 1)
  bool pump2Conn = false; // Pump 2 (Relay 2)

  // Backward compatibility getters
  bool get pump1PenConn => pump1Conn;
  bool get pump2TunnelConn => pump2Conn;
  bool get pump1TunnelConn => pump2Conn;
  bool get valve1PenConn => servo5Conn;
  bool get valve2TunnelConn => servo6Conn;
  bool get valve3FBathConn => servo7Conn;
  bool get pir1Conn => ultrasonic1Conn;
  bool get pir2Conn => ultrasonic2Conn;
  bool get pir3Conn => ultrasonic3Conn;
  bool get pir4Conn => ultrasonic4Conn;
  bool get pir5Conn => tofConn;

  // --- OPERATIONAL STATES ---
  bool footBathOn = false;
  bool swineBathOn = false;
  bool tunnelOn = false;
  bool _controlsTunnelOn = false;
  bool _rootTunnelSprayActive = false;
  bool _tunnelMotionDetected = false;
  bool _wasTunnelMotionActive = false;
  String _tunnelMode = 'AUTO';
  int _tunnelSprayDuration = 5;
  bool _rootSprayScheduleActive = false;
  bool _isSwineBathTest = false;
  bool _swineBathJustFinished = false;
  bool _wasFootBathActive = false;
  bool _wasThermalHigh = false;
  bool _hasInitialHardwareSnapshot = false;
  bool? _prevEspOnline;
  Map<String, bool> _prevHardwareStates = {};
  bool espOnline = false;
  String? _activeScheduleId;
  bool _activeScheduleEnabled = false;
  bool _activeScheduleRepeat = true;
  String? _activeScheduleTitle;
  String? _activeScheduleTime;
  List<int> _activeScheduleDays = const [];
  double? _activeScheduleDuration;
  String? _lastScheduledNotifiedId;
  SwineBathPhase? _lastEmittedPhase;
  String? _lastOngoingScheduleId;

  double temperature = 0.0;
  double? _highestTemperature;
  double humidity = 0.0;
  bool hasThermalData = false;
  List<double> thermalGrid = [];

  DashboardProvider() {
    _listenToFirebase();
    _scheduleCheckTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _evaluateSwineBathState(),
    );
  }

  void _listenToFirebase() {
    // 1. Listen to hardware connection states from Arduino
    _hardwareSub = _dbRef.child('hardware_status').onValue.listen((event) {
      bool? currentEspOnline;
      if (event.snapshot.value is Map) {
        final data = Map<String, dynamic>.from(event.snapshot.value as Map);
        if (data['esp_online'] is bool) {
          currentEspOnline = data['esp_online'] as bool;
          espOnline = currentEspOnline;
        } else {
          espOnline = false;
        }

        // Sensors
        ultrasonic1Conn =
            ((data['ultrasonic_1'] ?? data['pir_1']) as bool?) ?? false;
        ultrasonic2Conn =
            ((data['ultrasonic_2'] ?? data['pir_2']) as bool?) ?? false;
        ultrasonic3Conn =
            ((data['ultrasonic_3'] ?? data['pir_3']) as bool?) ?? false;
        ultrasonic4Conn =
            ((data['ultrasonic_4'] ?? data['pir_4']) as bool?) ?? false;
        ultrasonic5Conn =
            ((data['ultrasonic_5'] ?? data['pir_5']) as bool?) ?? false;
        tofConn = ((data['tof'] ?? data['vl53l1x'] ?? data['tof_vl53l1x'])
                as bool?) ??
            false;
        mlx90640Conn = (data['mlx90640'] as bool?) ?? false;

        // Corner Servos 1-4 (Corners of the pen)
        servo1Conn = ((data['servo_1'] ?? data['servo1']) as bool?) ?? false;
        servo2Conn = ((data['servo_2'] ?? data['servo2']) as bool?) ?? false;
        servo3Conn = ((data['servo_3'] ?? data['servo3']) as bool?) ?? false;
        servo4Conn = ((data['servo_4'] ?? data['servo4']) as bool?) ?? false;

        // Ball Valve Servos 5-8 (Solenoid valves)
        servo5Conn = ((data['servo_5'] ?? data['servo5'] ?? data['valve1_pen'])
                as bool?) ??
            false;
        servo6Conn = ((data['servo_6'] ??
                data['servo6'] ??
                data['valve2_tunnel']) as bool?) ??
            false;
        servo7Conn = ((data['servo_7'] ??
                data['servo7'] ??
                data['valve3_fBath']) as bool?) ??
            false;

        // Pumps (Relays 1 & 2)
        pump1Conn = ((data['pump_1'] ??
                data['pump1'] ??
                data['pump1_pen'] ??
                data['relay_1'] ??
                data['relay1']) as bool?) ??
            false;
        pump2Conn = ((data['pump_2'] ??
                data['pump2'] ??
                data['pump2_tunnel'] ??
                data['relay_2'] ??
                data['relay2']) as bool?) ??
            false;
      } else {
        espOnline = false;
        ultrasonic1Conn = false;
        ultrasonic2Conn = false;
        ultrasonic3Conn = false;
        ultrasonic4Conn = false;
        ultrasonic5Conn = false;
        tofConn = false;
        mlx90640Conn = false;
        servo1Conn = false;
        servo2Conn = false;
        servo3Conn = false;
        servo4Conn = false;
        servo5Conn = false;
        servo6Conn = false;
        servo7Conn = false;
        pump1Conn = false;
        pump2Conn = false;
      }
      _checkHardwareStatusChanges(currentEspOnline: currentEspOnline);
      notifyListeners();
    });

    // 2. Listen to thermal_sensor node
    _thermalSub = _dbRef.child('thermal_sensor').onValue.listen((event) {
      if (event.snapshot.value is Map) {
        final data = Map<String, dynamic>.from(event.snapshot.value as Map);
        temperature = (data['avg_temp'] as num?)?.toDouble() ?? temperature;
        humidity = (data['humidity'] as num?)?.toDouble() ?? humidity;
        hasThermalData = data['avg_temp'] is num;

        final rawGrid = (data['grid'] ?? data['frame']) as List?;
        List<double>? currentGrid;
        if (rawGrid != null && rawGrid.isNotEmpty) {
          currentGrid = rawGrid.map((e) => (e as num).toDouble()).toList();
          thermalGrid = currentGrid;
        }
        final maxTemp = data['max_temp'];
        _highestTemperature = maxTemp is num
            ? maxTemp.toDouble()
            : currentGrid?.reduce((a, b) => a > b ? a : b);
      } else {
        temperature = 0;
        _highestTemperature = null;
        humidity = 0;
        hasThermalData = false;
        thermalGrid = [];
      }
      _checkThermalHighAlert();
      notifyListeners();
    });

    // 3. Listen to disinfection_tunnel status (controls & root node)
    _tunnelSub =
        _dbRef.child('controls/disinfection_tunnel').onValue.listen((event) {
      if (event.snapshot.value is Map) {
        final data = Map<String, dynamic>.from(event.snapshot.value as Map);
        _controlsTunnelOn = _parseFirebaseBool(
          data['spray_active'] ??
              data['active'] ??
              data['running'] ??
              data['is_active'],
        );
      } else {
        _controlsTunnelOn = false;
      }
      _updateTunnelState();
      notifyListeners();
    });

    _rootTunnelSub =
        _dbRef.child('disinfection_tunnel').onValue.listen((event) {
      if (event.snapshot.value is Map) {
        final data = Map<String, dynamic>.from(event.snapshot.value as Map);
        _rootTunnelSprayActive = _parseFirebaseBool(
          data['spray_active'] ??
              data['active'] ??
              data['running'] ??
              data['is_active'],
        );
        _tunnelMotionDetected = _parseFirebaseBool(
          data['motion_detected'] ??
              data['motion'] ??
              data['detected_motion'] ??
              data['pir_detected'],
        );
        _tunnelMode = data['mode']?.toString() ?? 'AUTO';
        _tunnelSprayDuration = data['spray_duration_seconds'] != null
            ? _parseFirebaseInt(data['spray_duration_seconds'], fallback: 5)
            : _parseFirebaseInt(data['duration_seconds'], fallback: 5);
      } else {
        _rootTunnelSprayActive = false;
        _tunnelMotionDetected = false;
      }
      _updateTunnelState();
      notifyListeners();
    });

    // 4. Listen to foot_bath status
    _footBathSub = _dbRef.child('controls/foot_bath').onValue.listen((event) {
      bool isTest = false;
      if (event.snapshot.value is Map) {
        final data = Map<String, dynamic>.from(event.snapshot.value as Map);
        final bool active = (data['active'] as bool?) ?? false;
        isTest = (data['test_active'] as bool?) ?? false;
        if (!active && footBathOn && _footBathTimer != null) {
          _footBathTimer?.cancel();
          _footBathTimer = null;
          footBathRemainingSeconds = 0;
        }
        footBathOn = active;
      } else {
        footBathOn = false;
      }
      _checkFootBathAlert(isTest: isTest);
      notifyListeners();
    });

    // 5. Listen to swine_bath status
    _swineBathSub = _dbRef.child('controls/swine_bath').onValue.listen((event) {
      if (event.snapshot.value is Map) {
        final data = Map<String, dynamic>.from(event.snapshot.value as Map);
        swineBathOn =
            (data['pump1_pen'] as bool?) ?? false; // True if pump is on
        _isSwineBathTest = (data['test_active'] as bool?) ?? false;
        _activeScheduleId = data['active_schedule_id']?.toString();
        _activeScheduleEnabled =
            (data['isEnabled'] as bool?) ?? (_activeScheduleId != null);
        _activeScheduleRepeat = data['isRepeat'] as bool? ?? true;
        _activeScheduleTitle = data['title']?.toString();
        _activeScheduleTime = data['time']?.toString();
        _activeScheduleDays = _parseScheduleDays(data['selectedDays']);
        _activeScheduleDuration =
            (data['duration_minutes'] as num?)?.toDouble();
      } else {
        swineBathOn = false;
        _isSwineBathTest = false;
        _activeScheduleId = null;
        _activeScheduleEnabled = false;
        _activeScheduleRepeat = true;
        _activeScheduleTitle = null;
        _activeScheduleTime = null;
        _activeScheduleDays = const [];
        _activeScheduleDuration = null;
      }
      _evaluateSwineBathState();
      notifyListeners();
    });

    // 6. Listen to root spray_schedule status
    _sprayScheduleSub = _dbRef.child('spray_schedule').onValue.listen((event) {
      if (event.snapshot.value is Map) {
        final data = Map<String, dynamic>.from(event.snapshot.value as Map);
        final status = data['status']?.toString().toUpperCase() ?? '';
        _rootSprayScheduleActive = (data['active'] as bool?) ??
            (data['ongoing'] as bool?) ??
            (data['spray_active'] as bool?) ??
            (data['is_active'] as bool?) ??
            (data['running'] as bool?) ??
            (status == 'ACTIVE' || status == 'ONGOING' || status == 'RUNNING');
        if (_rootSprayScheduleActive) {
          _activeScheduleTitle =
              data['title']?.toString() ?? _activeScheduleTitle;
          _activeScheduleDuration =
              (data['duration_minutes'] as num?)?.toDouble() ??
                  _activeScheduleDuration;
        }
      } else {
        _rootSprayScheduleActive = false;
      }
      _evaluateSwineBathState();
      notifyListeners();
    });
  }

  // --- COMPONENT STATUS GETTERS ---

  String get footBathStatus {
    if (footBathOn) return 'ACTIVE';
    return (valve3FBathConn && pump2TunnelConn) ? 'READY' : 'OFFLINE';
  }

  bool get isSwineBathRunningNow {
    if (_rootSprayScheduleActive) return true;
    if (_isSwineBathTest && swineBathOn) return true;
    if (_activeScheduleId != null) {
      return _activeSchedule.isRunningAt(DateTime.now());
    }
    return swineBathOn;
  }

  Schedule get _activeSchedule => Schedule(
        id: _activeScheduleId ?? '',
        title: _activeScheduleTitle ?? 'Swine Bath',
        time: _parseTime(_activeScheduleTime),
        selectedDays: _activeScheduleDays,
        duration: _activeScheduleDuration ?? Schedule.defaultDurationMinutes,
        isEnabled: _activeScheduleEnabled,
        isRepeat: _activeScheduleRepeat,
      );

  static TimeOfDay _parseTime(String? time) {
    final parts = time?.split(':') ?? const [];
    final hour = parts.length == 2 ? int.tryParse(parts[0]) : null;
    final minute = parts.length == 2 ? int.tryParse(parts[1]) : null;
    if (hour == null ||
        minute == null ||
        hour < 0 ||
        hour > 23 ||
        minute < 0 ||
        minute > 59) {
      return const TimeOfDay(hour: 0, minute: 0);
    }
    return TimeOfDay(hour: hour, minute: minute);
  }

  String get swineBathStatus {
    if (isSwineBathRunningNow) return 'ACTIVE';
    if (_swineBathJustFinished ||
        espOnline ||
        (valve1PenConn && pump1PenConn)) {
      return 'READY';
    }
    return 'OFFLINE';
  }

  String get tunnelStatus {
    if (tunnelOn) return 'ACTIVE';
    return (valve2TunnelConn && pump2TunnelConn) ? 'READY' : 'OFFLINE';
  }

  String get sensorsStatus {
    final allConnected = ultrasonic1Conn &&
        ultrasonic2Conn &&
        ultrasonic3Conn &&
        ultrasonic4Conn &&
        ultrasonic5Conn &&
        tofConn &&
        mlx90640Conn;
    return allConnected ? 'READY' : 'OFFLINE';
  }

  String get servosStatus {
    final allConnected = servo1Conn &&
        servo2Conn &&
        servo3Conn &&
        servo4Conn &&
        servo5Conn &&
        servo6Conn &&
        servo7Conn;
    return allConnected ? 'READY' : 'OFFLINE';
  }

  String get pumpsStatus {
    return (pump1Conn && pump2Conn) ? 'READY' : 'OFFLINE';
  }

  int get onlineSensorsCount => [
        mlx90640Conn,
        ultrasonic1Conn,
        ultrasonic2Conn,
        ultrasonic3Conn,
        ultrasonic4Conn,
        ultrasonic5Conn,
        tofConn,
      ].where((c) => c).length;

  int get onlineServosCount => [
        servo1Conn,
        servo2Conn,
        servo3Conn,
        servo4Conn,
        servo5Conn,
        servo6Conn,
        servo7Conn,
      ].where((c) => c).length;

  int get onlinePumpsCount => [
        pump1Conn,
        pump2Conn,
      ].where((c) => c).length;

  // --- CONTROL COMMANDS SENT TO ARDUINO VIA FIREBASE ---

  Future<void> triggerFootBath({int seconds = 10}) async {
    _footBathTimer?.cancel();
    footBathOn = true;
    footBathRemainingSeconds = seconds;
    notifyListeners();

    try {
      await _dbRef.child('controls/foot_bath').set({
        'active': true,
        'pump2_tunnel': true,
        'valve3_fBath': 180, // 180 degrees customized servo
      });
    } catch (e) {
      debugPrint('Error triggering foot bath: $e');
    }

    _footBathTimer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      if (footBathRemainingSeconds > 1) {
        footBathRemainingSeconds--;
        notifyListeners();
      } else {
        timer.cancel();
        _footBathTimer = null;
        footBathRemainingSeconds = 0;
        await stopFootBath();
      }
    });
  }

  Future<void> stopFootBath() async {
    _footBathTimer?.cancel();
    _footBathTimer = null;
    footBathRemainingSeconds = 0;
    footBathOn = false;
    notifyListeners();

    try {
      await _dbRef.child('controls/foot_bath').set({
        'active': false,
        'pump2_tunnel': false,
        'valve3_fBath': 0,
      });
    } catch (e) {
      debugPrint('Error stopping foot bath: $e');
    }
  }

  Future<void> toggleFootBath(bool v) async {
    if (v) {
      await triggerFootBath(seconds: 10);
    } else {
      await stopFootBath();
    }
  }

  // Trigger 5-Second System Diagnostic Test
  Future<void> setSystemTestStatus(String systemName, bool isOn) async {
    if (systemName == 'Swine Bath') {
      await _dbRef.child('controls/swine_bath').update({
        'test_active': isOn,
        'pump1_pen': isOn,
        'valve1_pen': isOn ? 180 : 0,
        'servo1': isOn ? 180 : 0,
        'servo2': isOn ? 180 : 0,
        'servo3': isOn ? 180 : 0,
        'servo4': isOn ? 180 : 0,
      });
    } else if (systemName == 'Disinfection Tunnel') {
      await _dbRef.child('controls/disinfection_tunnel').update({
        'test_active': isOn,
        'spray_active': isOn,
        'pump2_tunnel': isOn,
        'valve2_tunnel': isOn ? 180 : 0,
      });
    } else if (systemName == 'Foot Bath') {
      await _dbRef.child('controls/foot_bath').update({
        'test_active': isOn,
        'active': isOn,
        'pump2_tunnel': isOn,
        'valve3_fBath': isOn ? 180 : 0,
      });
    }
  }

  void _checkTunnelMotionAlert() {
    final isMotionAndActive = _tunnelMotionDetected && tunnelOn;
    if (isMotionAndActive && !_wasTunnelMotionActive) {
      _wasTunnelMotionActive = true;
      _tunnelMotionController.add(
        TunnelMotionEvent(
          mode: _tunnelMode,
          durationSeconds: _tunnelSprayDuration,
          timestamp: DateTime.now(),
        ),
      );
    } else if (!isMotionAndActive) {
      _wasTunnelMotionActive = false;
    }
  }

  void _updateTunnelState() {
    final wasTunnelOn = tunnelOn;
    tunnelOn = _controlsTunnelOn || _rootTunnelSprayActive;

    if (tunnelOn && !wasTunnelOn) {
      _tunnelSprayController.add(
        TunnelSprayEvent(
          durationSeconds: _tunnelSprayDuration,
          timestamp: DateTime.now(),
        ),
      );
    }

    _checkTunnelMotionAlert();
  }

  static const List<String> _weekdayNames = [
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun',
  ];

  static List<int> _parseScheduleDays(dynamic value) {
    if (value is! List) return const [];
    final days = <int>{};
    for (final day in value) {
      final parsed =
          day is num ? day.toInt() : _weekdayNames.indexOf(day.toString()) + 1;
      if (parsed >= 1 && parsed <= 7) days.add(parsed);
    }
    return days.toList()..sort();
  }

  List<String> get _activeScheduleDayLabels => _activeScheduleDays
      .map((day) => _weekdayNames[day - 1])
      .toList(growable: false);

  void _evaluateSwineBathState() {
    final now = DateTime.now();
    final hasSchedule = _activeScheduleId != null &&
        _activeScheduleEnabled &&
        !_isSwineBathTest;
    final runningNow = isSwineBathRunningNow;

    if (runningNow) {
      _swineBathJustFinished = false;
      if (_lastEmittedPhase != SwineBathPhase.ongoing ||
          _lastOngoingScheduleId != _activeScheduleId) {
        _lastEmittedPhase = SwineBathPhase.ongoing;
        _lastOngoingScheduleId = _activeScheduleId;
        _sprayScheduleController.add(
          SprayScheduleEvent(
            scheduleTitle: _activeScheduleTitle,
            scheduleTime: _activeScheduleTime,
            selectedDays: _activeScheduleDayLabels,
            durationMinutes: _activeScheduleDuration,
            phase: SwineBathPhase.ongoing,
            timestamp: now,
          ),
        );
        notifyListeners();
      }
      return;
    }

    if (_lastEmittedPhase == SwineBathPhase.ongoing) {
      _lastEmittedPhase = SwineBathPhase.finished;
      _swineBathJustFinished = true;
      _sprayScheduleController.add(
        SprayScheduleEvent(
          scheduleTitle: _activeScheduleTitle,
          scheduleTime: _activeScheduleTime,
          selectedDays: _activeScheduleDayLabels,
          durationMinutes: _activeScheduleDuration,
          phase: SwineBathPhase.finished,
          timestamp: now,
        ),
      );
      _lastOngoingScheduleId = null;
      if (!_activeScheduleRepeat &&
          _activeScheduleEnabled &&
          _activeScheduleId != null) {
        final scheduleId = _activeScheduleId!;
        _activeScheduleEnabled = false;
        unawaited(_disableCompletedRunOnceSchedule(scheduleId));
      }
      notifyListeners();
      return;
    }

    if (hasSchedule) {
      if (_lastScheduledNotifiedId != _activeScheduleId) {
        _lastScheduledNotifiedId = _activeScheduleId;
        _lastEmittedPhase = SwineBathPhase.scheduled;
        _sprayScheduleController.add(
          SprayScheduleEvent(
            scheduleTitle: _activeScheduleTitle,
            scheduleTime: _activeScheduleTime,
            selectedDays: _activeScheduleDayLabels,
            durationMinutes: _activeScheduleDuration,
            phase: SwineBathPhase.scheduled,
            timestamp: now,
          ),
        );
      }
    } else {
      _lastScheduledNotifiedId = null;
      _lastEmittedPhase = null;
    }
  }

  Future<void> _disableCompletedRunOnceSchedule(String scheduleId) async {
    try {
      await _dbRef.update({
        'swine_bath_schedules/$scheduleId/isEnabled': false,
        'controls/swine_bath/isEnabled': false,
        'controls/swine_bath/pump1_pen': false,
        'controls/swine_bath/valve1_pen': 0,
        'controls/swine_bath/intensity_percent': 0.0,
      });
    } catch (error) {
      debugPrint('Failed to turn off completed swine bath schedule: $error');
    }
  }

  void _checkFootBathAlert({required bool isTest}) {
    if (footBathOn && !_wasFootBathActive) {
      _wasFootBathActive = true;
      _footBathController.add(
        FootBathEvent(
          isTest: isTest,
          timestamp: DateTime.now(),
        ),
      );
    } else if (!footBathOn) {
      _wasFootBathActive = false;
    }
  }

  void _checkThermalHighAlert() {
    final highestTemp = _highestTemperature;
    final isHighTemp = highestTemp != null && highestTemp >= 40.0;
    if (isHighTemp && !_wasThermalHigh) {
      _wasThermalHigh = true;
      _thermalAlertController.add(
        ThermalAlertEvent(
          highestTemp: highestTemp,
          timestamp: DateTime.now(),
        ),
      );
    } else if (!isHighTemp) {
      _wasThermalHigh = false;
    }
  }

  Map<String, bool> _currentHardwareStates() => {
        'Thermal Camera (MLX90640)': mlx90640Conn,
        'Ultrasonic Sensor 1': ultrasonic1Conn,
        'Ultrasonic Sensor 2': ultrasonic2Conn,
        'Ultrasonic Sensor 3': ultrasonic3Conn,
        'Ultrasonic Sensor 4': ultrasonic4Conn,
        'Ultrasonic Sensor 5 (Foot Bath)': ultrasonic5Conn,
        'ToF Sensor VL53L1X': tofConn,
        'Servo 1': servo1Conn,
        'Servo 2': servo2Conn,
        'Servo 3': servo3Conn,
        'Servo 4': servo4Conn,
        'Servo 5': servo5Conn,
        'Servo 6': servo6Conn,
        'Servo 7': servo7Conn,
        'Pump 1': pump1Conn,
        'Pump 2': pump2Conn,
      };

  void _checkHardwareStatusChanges({required bool? currentEspOnline}) {
    final currentStates = _currentHardwareStates();
    final now = DateTime.now();

    if (!_hasInitialHardwareSnapshot) {
      _hasInitialHardwareSnapshot = true;
      _prevEspOnline = currentEspOnline;
      _prevHardwareStates = currentStates;

      if (currentEspOnline == false) {
        _hardwareStatusController.add(
          HardwareStatusEvent(
            title: 'ESP32 Controller Offline',
            message: 'ESP32 controller is currently offline.',
            isOnline: false,
            timestamp: now,
          ),
        );
      }
      return;
    }

    if (currentEspOnline != null && currentEspOnline != _prevEspOnline) {
      _prevEspOnline = currentEspOnline;
      _hardwareStatusController.add(
        HardwareStatusEvent(
          title: currentEspOnline
              ? 'ESP32 Controller Online'
              : 'ESP32 Controller Offline',
          message: currentEspOnline
              ? 'ESP32 controller is back online.'
              : 'ESP32 controller went offline.',
          isOnline: currentEspOnline,
          timestamp: now,
        ),
      );
    }

    final cameOnline = <String>[];
    final wentOffline = <String>[];
    currentStates.forEach((name, isOn) {
      final prev = _prevHardwareStates[name] ?? false;
      if (isOn && !prev) {
        cameOnline.add(name);
      } else if (!isOn && prev) {
        wentOffline.add(name);
      }
    });

    final onlineCount =
        onlineSensorsCount + onlineServosCount + onlinePumpsCount;

    if (wentOffline.isNotEmpty) {
      final title = wentOffline.length == 1
          ? 'Hardware Offline: ${wentOffline.first}'
          : '${wentOffline.length} Hardware Components Offline';
      final preview = wentOffline.take(3).join(', ');
      final suffix = wentOffline.length > 3 ? '...' : '';
      _hardwareStatusController.add(
        HardwareStatusEvent(
          title: title,
          message: '$preview$suffix went offline ($onlineCount of 16 online).',
          isOnline: false,
          timestamp: now,
        ),
      );
    }

    if (cameOnline.isNotEmpty) {
      final title = cameOnline.length == 1
          ? 'Hardware Online: ${cameOnline.first}'
          : '${cameOnline.length} Hardware Components Online';
      final preview = cameOnline.take(3).join(', ');
      final suffix = cameOnline.length > 3 ? '...' : '';
      _hardwareStatusController.add(
        HardwareStatusEvent(
          title: title,
          message: '$preview$suffix came online ($onlineCount of 16 online).',
          isOnline: true,
          timestamp: now,
        ),
      );
    }

    _prevHardwareStates = currentStates;
  }

  @override
  void dispose() {
    _footBathTimer?.cancel();
    _scheduleCheckTimer?.cancel();
    _hardwareSub?.cancel();
    _thermalSub?.cancel();
    _tunnelSub?.cancel();
    _rootTunnelSub?.cancel();
    _sprayScheduleSub?.cancel();
    _footBathSub?.cancel();
    _swineBathSub?.cancel();
    _tunnelMotionController.close();
    _tunnelSprayController.close();
    _sprayScheduleController.close();
    _footBathController.close();
    _thermalAlertController.close();
    _hardwareStatusController.close();
    super.dispose();
  }
}
