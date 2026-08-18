/// Attendance Models
import 'dart:convert';

/// Converts a bare 24-hour "HH:mm" string (e.g. "15:38") into a 12-hour
/// AM/PM display string (e.g. "03:38 PM"). Falls back to the raw value if
/// it isn't a plain "HH:mm" string, and to a placeholder when null/empty.
/// Shared by CheckIn/CheckOut/Break responses, AttendanceState and
/// AttendanceLogEntry so every screen formats times identically.
String formatTimeAmPm(String? raw) {
  if (raw == null || raw.trim().isEmpty) return '--:--';
  final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(raw.trim());
  if (m == null) return raw;
  final h = int.parse(m.group(1)!);
  final min = m.group(2)!;
  if (h < 0 || h > 23) return raw;
  final period = h >= 12 ? 'PM' : 'AM';
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '${h12.toString().padLeft(2, '0')}:$min $period';
}

/// Response from POST /api/attendance/geofence-check
/// Used to show live "how far am I from office" before check-in.
class GeofenceCheckResponse {
  final bool allowed;
  final double distance; // meters user is from office
  final double radius;   // allowed radius in meters
  final String? error;

  GeofenceCheckResponse({
    required this.allowed,
    required this.distance,
    required this.radius,
    this.error,
  });

  factory GeofenceCheckResponse.fromJson(Map<String, dynamic> json) {
    double d(dynamic v) {
      if (v == null) return 0;
      if (v is num) return v.toDouble();
      return double.tryParse(v.toString()) ?? 0;
    }

    return GeofenceCheckResponse(
      allowed: json['allowed'] == true,
      distance: d(json['distance']),
      radius: d(json['radius']),
      error: json['error']?.toString(),
    );
  }
}

class CheckInResponse {
  final dynamic success;
  final dynamic id;
  final dynamic checkIn;
  final dynamic isLate;
  final dynamic isHalfDay;
  final dynamic autoHalfDay;
  final dynamic warningCount;
  final dynamic maxWarnings;
  final dynamic halfDayAmount;

  CheckInResponse({
    required this.success,
    required this.id,
    required this.checkIn,
    required this.isLate,
    required this.isHalfDay,
    required this.autoHalfDay,
    required this.warningCount,
    required this.maxWarnings,
    required this.halfDayAmount,
  });

  factory CheckInResponse.fromJson(Map<String, dynamic> json) {
    // Some backends nest the actual record under "attendance" / "data" / "record"
    // (same shape as the GET /api/attendance list endpoint).
    final src = (json['attendance'] is Map)
        ? json['attendance'] as Map<String, dynamic>
        : (json['data'] is Map)
        ? json['data'] as Map<String, dynamic>
        : (json['record'] is Map ? json['record'] as Map<String, dynamic> : json);

    bool b(dynamic v) {
      if (v is bool) return v;
      return v?.toString().toLowerCase() == 'true';
    }

    int i(dynamic v) {
      if (v == null) return 0;
      if (v is int) return v;
      if (v is double) return v.toInt();
      return int.tryParse(v.toString()) ?? 0;
    }

    String s(dynamic v) {
      if (v == null) return '';
      return v.toString();
    }

    return CheckInResponse(
      success: json['success'] ?? true,
      id: s(src['id'] ?? src['_id'] ?? src['attendanceId'] ?? json['id']),
      checkIn: s(src['checkIn'] ??
          src['clockIn'] ??
          src['check_in'] ??
          src['punchIn'] ??
          src['time'] ??
          src['checkInTime']),
      isLate: b(src['isLate'] ?? src['late']),
      isHalfDay: b(src['isHalfDay'] ?? src['halfDay']),
      autoHalfDay: b(src['autoHalfDay']),
      warningCount: i(src['warningCount'] ?? src['warnings']),
      maxWarnings: i(src['maxWarnings']) > 0 ? i(src['maxWarnings']) : 3,
      halfDayAmount: src['halfDayAmount'] ?? 0,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'success': success,
      'id': id,
      'checkIn': checkIn,
      'isLate': isLate,
      'isHalfDay': isHalfDay,
      'autoHalfDay': autoHalfDay,
      'warningCount': warningCount,
      'maxWarnings': maxWarnings,
      'halfDayAmount': halfDayAmount,
    };
  }
}

class CheckOutResponse {
  final bool success;
  final String checkOut;
  final int netMins;

  CheckOutResponse({
    required this.success,
    required this.checkOut,
    required this.netMins,
  });

  factory CheckOutResponse.fromJson(Map<String, dynamic> json) {
    // Same nested-shape tolerance as CheckInResponse.
    final src = (json['attendance'] is Map)
        ? json['attendance'] as Map<String, dynamic>
        : (json['data'] is Map)
        ? json['data'] as Map<String, dynamic>
        : (json['record'] is Map ? json['record'] as Map<String, dynamic> : json);

    bool b(dynamic v) {
      if (v is bool) return v;
      return v?.toString().toLowerCase() == 'true';
    }

    int i(dynamic v) {
      if (v == null) return 0;
      if (v is int) return v;
      if (v is double) return v.toInt();
      return int.tryParse(v.toString()) ?? 0;
    }

    String s(dynamic v) {
      if (v == null) return '';
      return v.toString();
    }

    return CheckOutResponse(
      success: b(json['success'] ?? true),
      checkOut: s(src['checkOut'] ??
          src['clockOut'] ??
          src['check_out'] ??
          src['punchOut'] ??
          src['time'] ??
          src['checkOutTime']),
      netMins: i(src['netMins'] ??
          src['workingMins'] ??
          src['working_minutes'] ??
          src['netMinutes']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'success': success,
      'checkOut': checkOut,
      'netMins': netMins,
    };
  }
}

/// Response from POST /api/attendance/break-in
/// { "success": true, "breakIn": "15:26", "message": "Break started." }
class BreakInResponse {
  final bool success;
  final String breakIn;
  final String? message;

  BreakInResponse({
    required this.success,
    required this.breakIn,
    this.message,
  });

  /// "03:26 PM" — 12-hour AM/PM version of [breakIn].
  String get breakInAmPm => formatTimeAmPm(breakIn);

  factory BreakInResponse.fromJson(Map<String, dynamic> json) {
    final src = (json['attendance'] is Map)
        ? json['attendance'] as Map<String, dynamic>
        : (json['data'] is Map)
        ? json['data'] as Map<String, dynamic>
        : (json['record'] is Map ? json['record'] as Map<String, dynamic> : json);

    String s(dynamic v) => v == null ? '' : v.toString();

    return BreakInResponse(
      success: json['success'] != false,
      breakIn: s(src['breakIn'] ?? src['break_in'] ?? src['time']),
      message: json['message']?.toString(),
    );
  }
}

/// Response from POST /api/attendance/break-out
/// { "success": true, "breakOut": "15:15", "breakMins": 15 }
class BreakOutResponse {
  final bool success;
  final String breakOut;
  final int breakMins;
  final String? message;

  BreakOutResponse({
    required this.success,
    required this.breakOut,
    required this.breakMins,
    this.message,
  });

  /// "03:15 PM" — 12-hour AM/PM version of [breakOut].
  String get breakOutAmPm => formatTimeAmPm(breakOut);

  factory BreakOutResponse.fromJson(Map<String, dynamic> json) {
    final src = (json['attendance'] is Map)
        ? json['attendance'] as Map<String, dynamic>
        : (json['data'] is Map)
        ? json['data'] as Map<String, dynamic>
        : (json['record'] is Map ? json['record'] as Map<String, dynamic> : json);

    String s(dynamic v) => v == null ? '' : v.toString();
    int i(dynamic v) {
      if (v == null) return 0;
      if (v is int) return v;
      if (v is double) return v.toInt();
      return int.tryParse(v.toString()) ?? 0;
    }

    return BreakOutResponse(
      success: json['success'] != false,
      breakOut: s(src['breakOut'] ?? src['break_out'] ?? src['time']),
      breakMins: i(src['breakMins'] ?? src['break_mins'] ?? src['breakMinutes']),
      message: json['message']?.toString(),
    );
  }
}

/// Response from POST /api/attendance/lunch-in
/// { "success": true, "lunchIn": "13:15", "message": "Lunch started." }
class LunchInResponse {
  final bool success;
  final String lunchIn;
  final String? message;

  LunchInResponse({
    required this.success,
    required this.lunchIn,
    this.message,
  });

  /// "01:15 PM" — 12-hour AM/PM version of [lunchIn].
  String get lunchInAmPm => formatTimeAmPm(lunchIn);

  factory LunchInResponse.fromJson(Map<String, dynamic> json) {
    final src = (json['attendance'] is Map)
        ? json['attendance'] as Map<String, dynamic>
        : (json['data'] is Map)
        ? json['data'] as Map<String, dynamic>
        : (json['record'] is Map ? json['record'] as Map<String, dynamic> : json);

    String s(dynamic v) => v == null ? '' : v.toString();

    return LunchInResponse(
      success: json['success'] != false,
      lunchIn: s(src['lunchIn'] ?? src['lunch_in'] ?? src['time']),
      message: json['message']?.toString(),
    );
  }
}

/// Response from POST /api/attendance/lunch-out
/// { "success": true, "lunchOut": "14:00", "lunchMins": 45 }
class LunchOutResponse {
  final bool success;
  final String lunchOut;
  final int lunchMins;
  final String? message;

  LunchOutResponse({
    required this.success,
    required this.lunchOut,
    required this.lunchMins,
    this.message,
  });

  /// "02:00 PM" — 12-hour AM/PM version of [lunchOut].
  String get lunchOutAmPm => formatTimeAmPm(lunchOut);

  factory LunchOutResponse.fromJson(Map<String, dynamic> json) {
    final src = (json['attendance'] is Map)
        ? json['attendance'] as Map<String, dynamic>
        : (json['data'] is Map)
        ? json['data'] as Map<String, dynamic>
        : (json['record'] is Map ? json['record'] as Map<String, dynamic> : json);

    String s(dynamic v) => v == null ? '' : v.toString();
    int i(dynamic v) {
      if (v == null) return 0;
      if (v is int) return v;
      if (v is double) return v.toInt();
      return int.tryParse(v.toString()) ?? 0;
    }

    return LunchOutResponse(
      success: json['success'] != false,
      lunchOut: s(src['lunchOut'] ?? src['lunch_out'] ?? src['time']),
      lunchMins: i(src['lunchMins'] ?? src['lunch_mins'] ?? src['lunchMinutes']),
      message: json['message']?.toString(),
    );
  }
}

/// Local Attendance State - Saved to SharedPreferences
class AttendanceState {
  final bool isCheckedIn;
  final String? checkInTime;
  final String? checkOutTime;
  final int? netMins;
  final bool? isLate;
  final bool? isHalfDay;
  final int? warningCount;
  final int? maxWarnings;
  final String? checkInId;
  final DateTime date;

  // ── Break In / Break Out (no fixed time window — same shape as
  //    check-in/check-out, "break_in" endpoint just records the start,
  //    "break_out" records the end + adds breakMins into working hours) ──
  final String? breakInTime;
  final String? breakOutTime;
  final int? breakMins;

  // ── Lunch In / Lunch Out (same shape as Break In/Out — the fixed
  //    01:15PM-02:00PM window shown on screen is just informational,
  //    the "lunch_in"/"lunch_out" endpoints simply record the actual
  //    start/end the employee tapped) ──────────────────────────────
  final String? lunchInTime;
  final String? lunchOutTime;
  final int? lunchMins;

  AttendanceState({
    required this.isCheckedIn,
    this.checkInTime,
    this.checkOutTime,
    this.netMins,
    this.isLate,
    this.isHalfDay,
    this.warningCount,
    this.maxWarnings,
    this.checkInId,
    required this.date,
    this.breakInTime,
    this.breakOutTime,
    this.breakMins,
    this.lunchInTime,
    this.lunchOutTime,
    this.lunchMins,
  });

  /// True once Break In has been recorded but Break Out hasn't yet.
  bool get isOnBreak => breakInTime != null && breakOutTime == null;
  bool get hasBreakStarted => breakInTime != null;
  bool get hasBreakEnded => breakOutTime != null;

  /// "03:26 PM" — 12-hour AM/PM formatted break-in time.
  String get breakInAmPm => formatTimeAmPm(breakInTime);

  /// "03:41 PM" — 12-hour AM/PM formatted break-out time.
  String get breakOutAmPm => formatTimeAmPm(breakOutTime);

  /// True once Lunch In has been recorded but Lunch Out hasn't yet.
  bool get isOnLunch => lunchInTime != null && lunchOutTime == null;
  bool get hasLunchStarted => lunchInTime != null;
  bool get hasLunchEnded => lunchOutTime != null;

  /// "01:15 PM" — 12-hour AM/PM formatted lunch-in time.
  String get lunchInAmPm => formatTimeAmPm(lunchInTime);

  /// "02:00 PM" — 12-hour AM/PM formatted lunch-out time.
  String get lunchOutAmPm => formatTimeAmPm(lunchOutTime);

  factory AttendanceState.fromJson(Map<String, dynamic> json) {
    return AttendanceState(
      isCheckedIn: json['isCheckedIn'] ?? false,
      checkInTime: json['checkIn'],
      checkOutTime: json['checkOutTime'],
      netMins: json['netMins'],
      isLate: json['isLate'],
      isHalfDay: json['isHalfDay'],
      warningCount: json['warningCount'],
      maxWarnings: json['maxWarnings'],
      checkInId: json['checkInId'],
      date: json['date'] != null ? DateTime.parse(json['date']) : DateTime.now(),
      breakInTime: json['breakIn'],
      breakOutTime: json['breakOut'],
      breakMins: json['breakMins'],
      lunchInTime: json['lunchIn'],
      lunchOutTime: json['lunchOut'],
      lunchMins: json['lunchMins'],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'isCheckedIn': isCheckedIn,
      'checkIn': checkInTime,
      'checkOutTime': checkOutTime,
      'netMins': netMins,
      'isLate': isLate,
      'isHalfDay': isHalfDay,
      'warningCount': warningCount,
      'maxWarnings': maxWarnings,
      'checkInId': checkInId,
      'date': date.toIso8601String(),
      'breakIn': breakInTime,
      'breakOut': breakOutTime,
      'breakMins': breakMins,
      // Formatted AM/PM copies, persisted under these exact keys so any
      // screen/report reading raw storage can pick them up directly.
      'break_in_ampm': breakInAmPm,
      'break_out_ampm': breakOutAmPm,
      'lunchIn': lunchInTime,
      'lunchOut': lunchOutTime,
      'lunchMins': lunchMins,
      'lunch_in_ampm': lunchInAmPm,
      'lunch_out_ampm': lunchOutAmPm,
    };
  }

  static String get storageKey => 'attendance_${DateTime.now().toIso8601String().split('T')[0]}';
}

/// A single row of the attendance history list — one calendar day's
/// punch data, as returned by GET /api/attendance.
///
/// Parsing is intentionally permissive (multiple key fallbacks, like the
/// other models in this app) since the exact backend field names for this
/// endpoint haven't been confirmed yet. Once a real sample response is
/// available, tighten this up to match it exactly.
class AttendanceLogEntry {
  final DateTime date;
  final String? checkIn;
  final String? checkOut;
  final int? workingMinutes;
  final String? workingHoursLabel;
  final String status; // present / absent / leave / half_day / weekend / holiday / pending
  final String? leaveType;
  final bool isLate;
  final bool isHalfDay;
  final String? location;

  // ── Break In / Break Out for this day ──────────────────────────────────
  final String? breakIn;
  final String? breakOut;
  final int? breakMinutes;

  // ── Lunch In / Lunch Out for this day ──────────────────────────────────
  final String? lunchIn;
  final String? lunchOut;
  final int? lunchMinutes;

  AttendanceLogEntry({
    required this.date,
    this.checkIn,
    this.checkOut,
    this.workingMinutes,
    this.workingHoursLabel,
    required this.status,
    this.leaveType,
    this.isLate = false,
    this.isHalfDay = false,
    this.location,
    this.breakIn,
    this.breakOut,
    this.breakMinutes,
    this.lunchIn,
    this.lunchOut,
    this.lunchMinutes,
  });

  /// "03:26 PM" — 12-hour AM/PM formatted break-in time for this day.
  String get breakInAmPm => formatTimeAmPm(breakIn);

  /// "03:41 PM" — 12-hour AM/PM formatted break-out time for this day.
  String get breakOutAmPm => formatTimeAmPm(breakOut);

  bool get hasBreak => breakIn != null || breakOut != null;

  /// "00h 15m" — formatted break duration, derived from breakMinutes.
  String get formattedBreakDuration {
    if (breakMinutes == null) return '--';
    final h = breakMinutes! ~/ 60;
    final m = breakMinutes! % 60;
    return '${h.toString().padLeft(2, '0')}h ${m.toString().padLeft(2, '0')}m';
  }

  /// "01:15 PM" — 12-hour AM/PM formatted lunch-in time for this day.
  String get lunchInAmPm => formatTimeAmPm(lunchIn);

  /// "02:00 PM" — 12-hour AM/PM formatted lunch-out time for this day.
  String get lunchOutAmPm => formatTimeAmPm(lunchOut);

  bool get hasLunch => lunchIn != null || lunchOut != null;

  /// "00h 45m" — formatted lunch duration, derived from lunchMinutes.
  String get formattedLunchDuration {
    if (lunchMinutes == null) return '--';
    final h = lunchMinutes! ~/ 60;
    final m = lunchMinutes! % 60;
    return '${h.toString().padLeft(2, '0')}h ${m.toString().padLeft(2, '0')}m';
  }

  bool get isWeekendDay =>
      date.weekday == DateTime.saturday || date.weekday == DateTime.sunday;
  bool get isLeave => status == 'leave';
  bool get isWeekend => status == 'weekend' || status == 'holiday';
  bool get isAbsent => status == 'absent';
  bool get isPending => status == 'pending';

  static const _dayNames = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
  String get dayAbbrev => _dayNames[date.weekday - 1];

  /// "09h 02m" — uses the API's own label if it sent one, otherwise
  /// derives it from minutes, otherwise shows a placeholder.
  String get formattedWorkingHours {
    if (workingHoursLabel != null && workingHoursLabel!.isNotEmpty) {
      return workingHoursLabel!;
    }
    if (workingMinutes != null) {
      final h = workingMinutes! ~/ 60;
      final m = workingMinutes! % 60;
      return '${h.toString().padLeft(2, '0')}h ${m.toString().padLeft(2, '0')}m';
    }
    return '--';
  }

  factory AttendanceLogEntry.fromJson(Map<String, dynamic> json) {
    // Some backends nest the actual record under "attendance" / "record".
    final src = (json['attendance'] is Map)
        ? json['attendance'] as Map<String, dynamic>
        : (json['record'] is Map ? json['record'] as Map<String, dynamic> : json);

    String? str(dynamic v) {
      if (v == null) return null;
      final s = v.toString().trim();
      return s.isEmpty ? null : s;
    }

    bool b(dynamic v) {
      if (v is bool) return v;
      return v?.toString().toLowerCase() == 'true';
    }

    int? iOrNull(dynamic v) {
      if (v == null) return null;
      if (v is int) return v;
      if (v is double) return v.toInt();
      return int.tryParse(v.toString());
    }

    final rawDate = src['date'] ?? src['day'] ?? src['attendanceDate'];
    DateTime parsedDate;
    try {
      parsedDate = rawDate != null ? DateTime.parse(rawDate.toString()) : DateTime.now();
    } catch (_) {
      parsedDate = DateTime.now();
    }

    final checkIn = str(src['checkIn'] ?? src['clockIn'] ?? src['check_in'] ?? src['punchIn']);
    final checkOut = str(src['checkOut'] ?? src['clockOut'] ?? src['check_out'] ?? src['punchOut']);

    final breakIn = str(src['breakIn'] ?? src['break_in']);
    final breakOut = str(src['breakOut'] ?? src['break_out']);
    final breakMinutes = iOrNull(src['breakMins'] ?? src['break_mins'] ?? src['breakMinutes']);

    final lunchIn = str(src['lunchIn'] ?? src['lunch_in']);
    final lunchOut = str(src['lunchOut'] ?? src['lunch_out']);
    final lunchMinutes = iOrNull(src['lunchMins'] ?? src['lunch_mins'] ?? src['lunchMinutes']);

    final workingMinutes = iOrNull(
      src['netMins'] ?? src['net_mins'] ?? src['workingMins'] ?? src['working_minutes'] ?? src['netMinutes'],
    );
    final workingHoursLabel = str(
      src['workingHours'] ?? src['workingHrs'] ?? src['working_hours'],
    );

    final leaveType = str(src['leaveType'] ?? src['leave_type']);
    String status = (str(src['status']) ?? '').toLowerCase();

    // No explicit status from the API — make a reasonable guess from
    // whatever fields *are* present, so the UI still renders sensibly.
    if (status.isEmpty) {
      if (leaveType != null) {
        status = 'leave';
      } else if (checkIn == null && checkOut == null) {
        status = (parsedDate.weekday == DateTime.saturday || parsedDate.weekday == DateTime.sunday)
            ? 'weekend'
            : 'absent';
      } else if (checkIn != null && checkOut == null) {
        status = 'pending';
      } else {
        status = 'present';
      }
    }

    return AttendanceLogEntry(
      date: parsedDate,
      checkIn: checkIn,
      checkOut: checkOut,
      workingMinutes: workingMinutes,
      workingHoursLabel: workingHoursLabel,
      status: status,
      leaveType: leaveType,
      isLate: b(src['isLate'] ?? src['is_late']),
      isHalfDay: b(src['isHalfDay'] ?? src['is_half_day']),
      location: str(src['location'] ?? src['checkin_location']),
      breakIn: breakIn,
      breakOut: breakOut,
      breakMinutes: breakMinutes,
      lunchIn: lunchIn,
      lunchOut: lunchOut,
      lunchMinutes: lunchMinutes,
    );
  }
}