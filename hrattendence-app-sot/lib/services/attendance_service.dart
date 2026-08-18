/// Attendance Service - Handles API calls and local storage
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/attendance_models.dart';
import '../models/auth_models.dart';
import 'api_service.dart';

class AttendanceService {
  final ApiService apiService;

  AttendanceService({required this.apiService});

  /// Check In
  Future<CheckInResponse> checkIn({
    String? location,
    double? latitude,
    double? longitude,
  }) async {
    try {
      final token = await apiService.getToken();
      if (token == null) {
        throw Exception('No authentication token found');
      }

      final response = await http.post(
        Uri.parse('${ApiService.baseUrl}/api/attendance/checkin'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
          // 'ngrok-skip-browser-warning': 'true',
        },
        body: jsonEncode({
          if (location != null) 'location': location,
          if (latitude != null) 'latitude': latitude,
          if (longitude != null) 'longitude': longitude,
        }),
      ).timeout(
        const Duration(seconds: 30),
        onTimeout: () => throw Exception('Check-in timeout'),
      );

      developer.log('────── POST /api/attendance/checkin ──────', name: 'AttendanceService');
      developer.log('Status: ${response.statusCode}', name: 'AttendanceService');
      developer.log('Response: ${response.body}', name: 'AttendanceService');
      // ignore: avoid_print
      print('────── POST /api/attendance/checkin ──────');
      // ignore: avoid_print
      print('Status: ${response.statusCode}');
      // ignore: avoid_print
      print('Response: ${response.body}');

      if (response.statusCode == 200) {
        final checkInResponse = CheckInResponse.fromJson(
          jsonDecode(response.body),
        );

        // Save to local storage
        await _saveAttendanceState(
          AttendanceState(
            isCheckedIn: true,
            checkInTime: checkInResponse.checkIn,
            isLate: checkInResponse.isLate,
            isHalfDay: checkInResponse.isHalfDay,
            warningCount: checkInResponse.warningCount,
            maxWarnings: checkInResponse.maxWarnings,
            checkInId: checkInResponse.id,
            date: DateTime.now(),
          ),
        );

        return checkInResponse;
      } else if (response.statusCode == 403) {
        // Geofence rejection — backend sends { code: "OUTSIDE_GEOFENCE", error: "..." }
        final json = jsonDecode(response.body);
        if (json['code'] == 'OUTSIDE_GEOFENCE') {
          throw Exception(
            json['error'] ?? 'You are outside the allowed office area.',
          );
        }
        throw Exception(json['error'] ?? json['message'] ?? 'Check-in not allowed.');
      } else if (response.statusCode == 400) {
        final json = jsonDecode(response.body);

        // The backend kindly includes today's real state even on the
        // "already checked in" error — use it to heal local storage so
        // the dashboard reflects reality instead of staying stuck on
        // "--:--" until the next successful call.
        if (json['checkIn'] != null) {
          await _saveAttendanceState(
            AttendanceState(
              isCheckedIn: json['checkOut'] == null,
              checkInTime: json['checkIn']?.toString(),
              checkOutTime: json['checkOut']?.toString(),
              isLate: json['isLate'] == true,
              isHalfDay: json['isHalfDay'] == true,
              date: DateTime.now(),
            ),
          );
        }

        throw Exception(
          json['error'] ?? json['message'] ?? 'Check-in failed. Already checked in today?',
        );
      } else if (response.statusCode == 401) {
        await apiService.clearToken();
        throw Exception('Session expired. Please login again.');
      } else {
        throw Exception(
          'Check-in failed: ${response.statusCode} - ${response.reasonPhrase}',
        );
      }
    } catch (e) {
      throw Exception('Check-in error: ${e.toString()}');
    }
  }

  /// Live geofence distance check — call this before the user taps
  /// Check-in to show "You are Xm away, move within Rm" (optional UX).
  Future<GeofenceCheckResponse> checkGeofence({
    required double latitude,
    required double longitude,
  }) async {
    final token = await apiService.getToken();
    if (token == null) {
      throw Exception('No authentication token found');
    }

    final response = await http.post(
      Uri.parse('${ApiService.baseUrl}/api/attendance/geofence-check'),
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({'latitude': latitude, 'longitude': longitude}),
    ).timeout(const Duration(seconds: 15));

    if (response.statusCode == 200) {
      return GeofenceCheckResponse.fromJson(jsonDecode(response.body));
    }
    throw Exception('Could not check geofence distance.');
  }

  /// Check Out
  Future<CheckOutResponse> checkOut({
    String? location,
    double? latitude,
    double? longitude,
  }) async {
    try {
      final token = await apiService.getToken();
      if (token == null) {
        throw Exception('No authentication token found');
      }

      final response = await http.post(
        Uri.parse('${ApiService.baseUrl}/api/attendance/checkout'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
          // 'ngrok-skip-browser-warning': 'true',
        },
        body: jsonEncode({
          if (location != null) 'location': location,
          if (latitude != null) 'latitude': latitude,
          if (longitude != null) 'longitude': longitude,
        }),
      ).timeout(
        const Duration(seconds: 30),
        onTimeout: () => throw Exception('Check-out timeout'),
      );

      developer.log('────── POST /api/attendance/checkout ──────', name: 'AttendanceService');
      developer.log('Status: ${response.statusCode}', name: 'AttendanceService');
      developer.log('Response: ${response.body}', name: 'AttendanceService');
      // ignore: avoid_print
      print('────── POST /api/attendance/checkout ──────');
      // ignore: avoid_print
      print('Status: ${response.statusCode}');
      // ignore: avoid_print
      print('Response: ${response.body}');

      if (response.statusCode == 200) {
        final checkOutResponse = CheckOutResponse.fromJson(
          jsonDecode(response.body),
        );

        // Update local storage
        final currentState = await getAttendanceState();
        if (currentState != null) {
          await _saveAttendanceState(
            AttendanceState(
              isCheckedIn: false,
              checkInTime: currentState.checkInTime,
              checkOutTime: checkOutResponse.checkOut,
              netMins: checkOutResponse.netMins,
              isLate: currentState.isLate,
              isHalfDay: currentState.isHalfDay,
              warningCount: currentState.warningCount,
              maxWarnings: currentState.maxWarnings,
              checkInId: currentState.checkInId,
              date: DateTime.now(),
            ),
          );
        }

        return checkOutResponse;
      } else if (response.statusCode == 403) {
        // Geofence rejection — same shape as check-in: { code: "OUTSIDE_GEOFENCE", error: "..." }
        final json = jsonDecode(response.body);
        if (json['code'] == 'OUTSIDE_GEOFENCE') {
          throw Exception(
            json['error'] ?? 'You are outside the allowed office area.',
          );
        }
        throw Exception(json['error'] ?? json['message'] ?? 'Check-out not allowed.');
      } else if (response.statusCode == 400) {
        final json = jsonDecode(response.body);

        if (json['checkIn'] != null) {
          await _saveAttendanceState(
            AttendanceState(
              isCheckedIn: json['checkOut'] == null,
              checkInTime: json['checkIn']?.toString(),
              checkOutTime: json['checkOut']?.toString(),
              isLate: json['isLate'] == true,
              isHalfDay: json['isHalfDay'] == true,
              date: DateTime.now(),
            ),
          );
        }

        throw Exception(
          json['error'] ?? json['message'] ?? 'Check-out failed. Please check-in first.',
        );
      } else if (response.statusCode == 401) {
        await apiService.clearToken();
        throw Exception('Session expired. Please login again.');
      } else {
        throw Exception(
          'Check-out failed: ${response.statusCode} - ${response.reasonPhrase}',
        );
      }
    } catch (e) {
      throw Exception('Check-out error: ${e.toString()}');
    }
  }

  /// Break In — POST /api/attendance/break-in
  /// No fixed time window: the employee can start a break any time; the
  /// backend just records the start. Mirrors checkIn() exactly.
  Future<BreakInResponse> breakIn({
    String? location,
    double? latitude,
    double? longitude,
  }) async {
    try {
      final token = await apiService.getToken();
      if (token == null) {
        throw Exception('No authentication token found');
      }

      final response = await http.post(
        Uri.parse('${ApiService.baseUrl}/api/attendance/break-in'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          if (location != null) 'location': location,
          if (latitude != null) 'latitude': latitude,
          if (longitude != null) 'longitude': longitude,
        }),
      ).timeout(
        const Duration(seconds: 30),
        onTimeout: () => throw Exception('Break-in timeout'),
      );

      _logResponse('POST /api/attendance/break-in', {
        'location': location,
        'latitude': latitude,
        'longitude': longitude,
      }, response);

      if (response.statusCode == 200) {
        final breakInResponse = BreakInResponse.fromJson(jsonDecode(response.body));

        // Preserve everything already known about today and layer the
        // break-in time on top of it.
        final current = await getAttendanceState();
        await _saveAttendanceState(
          AttendanceState(
            isCheckedIn: current?.isCheckedIn ?? true,
            checkInTime: current?.checkInTime,
            checkOutTime: current?.checkOutTime,
            netMins: current?.netMins,
            isLate: current?.isLate,
            isHalfDay: current?.isHalfDay,
            warningCount: current?.warningCount,
            maxWarnings: current?.maxWarnings,
            checkInId: current?.checkInId,
            date: DateTime.now(),
            breakInTime: breakInResponse.breakIn,
            breakOutTime: null,
            breakMins: null,
          ),
        );

        return breakInResponse;
      } else if (response.statusCode == 403) {
        final json = jsonDecode(response.body);
        if (json['code'] == 'OUTSIDE_GEOFENCE') {
          throw Exception(json['error'] ?? 'You are outside the allowed office area.');
        }
        throw Exception(json['error'] ?? json['message'] ?? 'Break-in not allowed.');
      } else if (response.statusCode == 400) {
        final json = jsonDecode(response.body);
        throw Exception(
          json['error'] ?? json['message'] ?? 'Please check in first.',
        );
      } else if (response.statusCode == 401) {
        await apiService.clearToken();
        throw Exception('Session expired. Please login again.');
      } else {
        throw Exception('Break-in failed: ${response.statusCode} - ${response.reasonPhrase}');
      }
    } catch (e) {
      throw Exception('Break-in error: ${e.toString()}');
    }
  }

  /// Break Out — POST /api/attendance/break-out
  /// Break time gets added to the same `break_mins` total that Lunch Out
  /// uses — so working-hours calculation automatically accounts for it.
  Future<BreakOutResponse> breakOut({
    String? location,
    double? latitude,
    double? longitude,
  }) async {
    try {
      final token = await apiService.getToken();
      if (token == null) {
        throw Exception('No authentication token found');
      }

      final response = await http.post(
        Uri.parse('${ApiService.baseUrl}/api/attendance/break-out'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          if (location != null) 'location': location,
          if (latitude != null) 'latitude': latitude,
          if (longitude != null) 'longitude': longitude,
        }),
      ).timeout(
        const Duration(seconds: 30),
        onTimeout: () => throw Exception('Break-out timeout'),
      );

      _logResponse('POST /api/attendance/break-out', {
        'location': location,
        'latitude': latitude,
        'longitude': longitude,
      }, response);

      if (response.statusCode == 200) {
        final breakOutResponse = BreakOutResponse.fromJson(jsonDecode(response.body));

        final current = await getAttendanceState();
        await _saveAttendanceState(
          AttendanceState(
            isCheckedIn: current?.isCheckedIn ?? true,
            checkInTime: current?.checkInTime,
            checkOutTime: current?.checkOutTime,
            netMins: current?.netMins,
            isLate: current?.isLate,
            isHalfDay: current?.isHalfDay,
            warningCount: current?.warningCount,
            maxWarnings: current?.maxWarnings,
            checkInId: current?.checkInId,
            date: DateTime.now(),
            breakInTime: current?.breakInTime,
            breakOutTime: breakOutResponse.breakOut,
            breakMins: breakOutResponse.breakMins,
          ),
        );

        return breakOutResponse;
      } else if (response.statusCode == 403) {
        final json = jsonDecode(response.body);
        if (json['code'] == 'OUTSIDE_GEOFENCE') {
          throw Exception(json['error'] ?? 'You are outside the allowed office area.');
        }
        throw Exception(json['error'] ?? json['message'] ?? 'Break-out not allowed.');
      } else if (response.statusCode == 400) {
        final json = jsonDecode(response.body);
        throw Exception(
          json['error'] ?? json['message'] ?? 'Break has not been started.',
        );
      } else if (response.statusCode == 401) {
        await apiService.clearToken();
        throw Exception('Session expired. Please login again.');
      } else {
        throw Exception('Break-out failed: ${response.statusCode} - ${response.reasonPhrase}');
      }
    } catch (e) {
      throw Exception('Break-out error: ${e.toString()}');
    }
  }

  /// Lunch In — POST /api/attendance/lunch-in
  /// No fixed time window enforced client-side (the "01:15PM-02:00PM" label
  /// shown on screen is informational only); the backend records the start.
  /// Mirrors breakIn() exactly.
  Future<LunchInResponse> lunchIn({
    String? location,
    double? latitude,
    double? longitude,
  }) async {
    try {
      final token = await apiService.getToken();
      if (token == null) {
        throw Exception('No authentication token found');
      }

      final response = await http.post(
        Uri.parse('${ApiService.baseUrl}/api/attendance/lunch-in'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          if (location != null) 'location': location,
          if (latitude != null) 'latitude': latitude,
          if (longitude != null) 'longitude': longitude,
        }),
      ).timeout(
        const Duration(seconds: 30),
        onTimeout: () => throw Exception('Lunch-in timeout'),
      );

      _logResponse('POST /api/attendance/lunch-in', {
        'location': location,
        'latitude': latitude,
        'longitude': longitude,
      }, response);

      if (response.statusCode == 200) {
        final lunchInResponse = LunchInResponse.fromJson(jsonDecode(response.body));

        // Preserve everything already known about today and layer the
        // lunch-in time on top of it.
        final current = await getAttendanceState();
        await _saveAttendanceState(
          AttendanceState(
            isCheckedIn: current?.isCheckedIn ?? true,
            checkInTime: current?.checkInTime,
            checkOutTime: current?.checkOutTime,
            netMins: current?.netMins,
            isLate: current?.isLate,
            isHalfDay: current?.isHalfDay,
            warningCount: current?.warningCount,
            maxWarnings: current?.maxWarnings,
            checkInId: current?.checkInId,
            date: DateTime.now(),
            breakInTime: current?.breakInTime,
            breakOutTime: current?.breakOutTime,
            breakMins: current?.breakMins,
            lunchInTime: lunchInResponse.lunchIn,
            lunchOutTime: null,
            lunchMins: null,
          ),
        );

        return lunchInResponse;
      } else if (response.statusCode == 403) {
        final json = jsonDecode(response.body);
        if (json['code'] == 'OUTSIDE_GEOFENCE') {
          throw Exception(json['error'] ?? 'You are outside the allowed office area.');
        }
        throw Exception(json['error'] ?? json['message'] ?? 'Lunch-in not allowed.');
      } else if (response.statusCode == 400) {
        final json = jsonDecode(response.body);
        throw Exception(
          json['error'] ?? json['message'] ?? 'Please check in first.',
        );
      } else if (response.statusCode == 401) {
        await apiService.clearToken();
        throw Exception('Session expired. Please login again.');
      } else {
        throw Exception('Lunch-in failed: ${response.statusCode} - ${response.reasonPhrase}');
      }
    } catch (e) {
      throw Exception('Lunch-in error: ${e.toString()}');
    }
  }

  /// Lunch Out — POST /api/attendance/lunch-out
  Future<LunchOutResponse> lunchOut({
    String? location,
    double? latitude,
    double? longitude,
  }) async {
    try {
      final token = await apiService.getToken();
      if (token == null) {
        throw Exception('No authentication token found');
      }

      final response = await http.post(
        Uri.parse('${ApiService.baseUrl}/api/attendance/lunch-out'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          if (location != null) 'location': location,
          if (latitude != null) 'latitude': latitude,
          if (longitude != null) 'longitude': longitude,
        }),
      ).timeout(
        const Duration(seconds: 30),
        onTimeout: () => throw Exception('Lunch-out timeout'),
      );

      _logResponse('POST /api/attendance/lunch-out', {
        'location': location,
        'latitude': latitude,
        'longitude': longitude,
      }, response);

      if (response.statusCode == 200) {
        final lunchOutResponse = LunchOutResponse.fromJson(jsonDecode(response.body));

        final current = await getAttendanceState();
        await _saveAttendanceState(
          AttendanceState(
            isCheckedIn: current?.isCheckedIn ?? true,
            checkInTime: current?.checkInTime,
            checkOutTime: current?.checkOutTime,
            netMins: current?.netMins,
            isLate: current?.isLate,
            isHalfDay: current?.isHalfDay,
            warningCount: current?.warningCount,
            maxWarnings: current?.maxWarnings,
            checkInId: current?.checkInId,
            date: DateTime.now(),
            breakInTime: current?.breakInTime,
            breakOutTime: current?.breakOutTime,
            breakMins: current?.breakMins,
            lunchInTime: current?.lunchInTime,
            lunchOutTime: lunchOutResponse.lunchOut,
            lunchMins: lunchOutResponse.lunchMins,
          ),
        );

        return lunchOutResponse;
      } else if (response.statusCode == 403) {
        final json = jsonDecode(response.body);
        if (json['code'] == 'OUTSIDE_GEOFENCE') {
          throw Exception(json['error'] ?? 'You are outside the allowed office area.');
        }
        throw Exception(json['error'] ?? json['message'] ?? 'Lunch-out not allowed.');
      } else if (response.statusCode == 400) {
        final json = jsonDecode(response.body);
        throw Exception(
          json['error'] ?? json['message'] ?? 'Lunch has not been started.',
        );
      } else if (response.statusCode == 401) {
        await apiService.clearToken();
        throw Exception('Session expired. Please login again.');
      } else {
        throw Exception('Lunch-out failed: ${response.statusCode} - ${response.reasonPhrase}');
      }
    } catch (e) {
      throw Exception('Lunch-out error: ${e.toString()}');
    }
  }

  /// Get attendance history — GET /api/attendance
  /// Query params (all optional, send only what's needed):
  ///   userId   — the employee whose history this is
  ///   date     — a single day, e.g. "2026-06-12"
  ///   fromDate — start of a range, e.g. "2026-06-01"
  ///   toDate   — end of a range, e.g. "2026-06-30"
  Future<List<AttendanceLogEntry>> getAttendanceHistory({
    String? userId,
    String? date,
    String? fromDate,
    String? toDate,
  }) async {
    final token = await apiService.getToken();

    final queryParams = <String, String>{
      if (userId != null && userId.isNotEmpty) 'userId': userId,
      if (date != null && date.isNotEmpty) 'date': date,
      if (fromDate != null && fromDate.isNotEmpty) 'fromDate': fromDate,
      if (toDate != null && toDate.isNotEmpty) 'toDate': toDate,
    };

    final uri = Uri.parse('${ApiService.baseUrl}/api/attendance').replace(
      queryParameters: queryParams.isNotEmpty ? queryParams : null,
    );

    http.Response response;

    try {
      response = await http.get(
        uri,
        headers: {
          'Content-Type': 'application/json',
          // 'ngrok-skip-browser-warning': 'true',
          if (token != null) 'Authorization': 'Bearer $token',
        },
      ).timeout(const Duration(seconds: 30));

      _logResponse('GET $uri', queryParams, response);
    } on SocketException {
      throw ApiException(message: 'No internet connection. Please check your network.');
    } on HttpException {
      throw ApiException(message: 'Could not reach the server. Please try again.');
    } on FormatException {
      throw ApiException(message: 'Invalid response from server. Please try again later.');
    } on Exception catch (e) {
      if (e.toString().contains('TimeoutException')) {
        throw ApiException(message: 'Connection timeout. Please try again.');
      }
      throw ApiException(message: 'Failed to load attendance. Please try again.');
    }

    if (response.statusCode == 200) {
      dynamic decoded;
      try {
        decoded = jsonDecode(response.body);
      } catch (_) {
        throw ApiException(
          message: 'Invalid response from server. Please try again later.',
          statusCode: response.statusCode,
        );
      }
      return _parseAttendanceList(decoded);
    } else if (response.statusCode == 401) {
      await apiService.clearToken();
      throw ApiException(message: 'Session expired. Please login again.', statusCode: 401);
    } else if (response.statusCode == 404) {
      // No records for this range — treat as an empty list, not an error.
      return [];
    } else if (response.statusCode >= 500) {
      throw ApiException(message: 'Server error. Please try again later.', statusCode: response.statusCode);
    } else {
      throw ApiException(message: _parseErrorMessage(response), statusCode: response.statusCode);
    }
  }

  /// Normalizes whatever shape the backend sends — a raw list, or a map
  /// wrapping the list under "attendance"/"records"/"data"/"results", or
  /// even a single record object (e.g. when filtering by one `date`) —
  /// into a flat List<AttendanceLogEntry>.
  List<AttendanceLogEntry> _parseAttendanceList(dynamic decoded) {
    List<dynamic> rawList;

    if (decoded is List) {
      rawList = decoded;
    } else if (decoded is Map) {
      final listCandidate = decoded['attendance'] ??
          decoded['records'] ??
          decoded['data'] ??
          decoded['results'] ??
          decoded['logs'];
      if (listCandidate is List) {
        rawList = listCandidate;
      } else if (decoded.containsKey('checkIn') ||
          decoded.containsKey('clockIn') ||
          decoded.containsKey('date')) {
        // Looks like a single record object rather than a list.
        rawList = [decoded];
      } else {
        rawList = [];
      }
    } else {
      rawList = [];
    }

    return rawList
        .whereType<Map<String, dynamic>>()
        .map((e) => AttendanceLogEntry.fromJson(e))
        .toList();
  }

  String _parseErrorMessage(http.Response response) {
    try {
      final json = jsonDecode(response.body);
      if (json is Map) {
        return (json['message'] ?? json['error'] ?? 'Error: ${response.statusCode}').toString();
      }
    } catch (_) {}
    return 'Error: ${response.statusCode} - ${response.reasonPhrase}';
  }

  /// Logs the full request/response cycle to the console so it's easy to
  /// verify the API integration end-to-end while testing — mirrors the
  /// exact logging used by LeaveService for GET /api/leaves.
  void _logResponse(String label, Object? requestPayload, http.Response response) {
    developer.log('────── $label ──────', name: 'AttendanceService');
    developer.log('Request: $requestPayload', name: 'AttendanceService');
    developer.log('Status: ${response.statusCode}', name: 'AttendanceService');
    developer.log('Response: ${response.body}', name: 'AttendanceService');

    // Also plain `print`, since `developer.log` output is sometimes filtered
    // out of the regular console depending on how the app is run.
    // ignore: avoid_print
    print('────── $label ──────');
    // ignore: avoid_print
    print('Request: $requestPayload');
    // ignore: avoid_print
    print('Status: ${response.statusCode}');
    // ignore: avoid_print
    print('Response: ${response.body}');
  }

  /// Get today's attendance state from local storage
  Future<AttendanceState?> getAttendanceState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = AttendanceState.storageKey;
      final json = prefs.getString(key);

      if (json == null) return null;

      return AttendanceState.fromJson(jsonDecode(json));
    } catch (e) {
      print('Error getting attendance state: $e');
      return null;
    }
  }

  /// Save attendance state to local storage
  Future<void> _saveAttendanceState(AttendanceState state) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = AttendanceState.storageKey;
      await prefs.setString(key, jsonEncode(state.toJson()));
    } catch (e) {
      print('Error saving attendance state: $e');
    }
  }

  /// Clear today's attendance state
  Future<void> clearAttendanceState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = AttendanceState.storageKey;
      await prefs.remove(key);
    } catch (e) {
      print('Error clearing attendance state: $e');
    }
  }

  /// Sync today's attendance state from the server.
  /// Calls GET /api/attendance?date=<today> and updates local storage.
  /// Returns the refreshed [AttendanceState], or null if no record found.
  /// FIX: this was the only attendance query in the whole app that never
  /// passed `userId` (every other call — e.g. fetchAttendanceHistory /
  /// GET /api/attendance?userId=<current user>&... — explicitly scopes by
  /// user). Without it, a `date`-only query can come back with whichever
  /// record the backend picks by default, which may not even belong to
  /// the currently logged-in employee — showing a stranger's "checked-in,
  /// not checked-out" state (i.e. a Checkout button) right after a fresh
  /// login. Always scope this to the current user when we have their id.
  Future<AttendanceState?> syncTodayFromServer({String? userId}) async {
    try {
      final today = DateTime.now().toIso8601String().split('T')[0];
      final records = await getAttendanceHistory(date: today, userId: userId);

      if (records.isEmpty) {
        // No attendance record for today — clear stale local state.
        await clearAttendanceState();
        return null;
      }

      final record = records.first;

      // Build a fresh AttendanceState from what the server returned.
      // Backend sends check_in / check_out (snake_case) which AttendanceLogEntry
      // already normalises into .checkIn / .checkOut for us.
      // net_mins → workingMinutes, is_late → isLate, is_half_day → isHalfDay.
      final newState = AttendanceState(
        isCheckedIn: record.checkIn != null && record.checkOut == null,
        checkInTime: record.checkIn,
        checkOutTime: record.checkOut,
        netMins: record.workingMinutes,   // parsed from net_mins by AttendanceLogEntry
        isLate: record.isLate,            // parsed from is_late
        isHalfDay: record.isHalfDay,      // parsed from is_half_day
        date: record.date,
        breakInTime: record.breakIn,      // parsed from break_in
        breakOutTime: record.breakOut,    // parsed from break_out
        breakMins: record.breakMinutes,   // parsed from break_mins
        lunchInTime: record.lunchIn,      // parsed from lunch_in
        lunchOutTime: record.lunchOut,    // parsed from lunch_out
        lunchMins: record.lunchMinutes,   // parsed from lunch_mins
      );

      await _saveAttendanceState(newState);
      return newState;
    } catch (e) {
      // Network / parse errors — fall back to local cache silently.
      developer.log('syncTodayFromServer error: $e', name: 'AttendanceService');
      return null;
    }
  }

  /// Check if already checked in today
  Future<bool> isCheckedInToday() async {
    final state = await getAttendanceState();
    return state?.isCheckedIn ?? false;
  }

  /// Format net minutes to HH:MM format
  static String formatNetMinutes(int minutes) {
    final m = minutes.abs();
    final hours = m ~/ 60;
    final mins = m % 60;
    return '${hours.toString().padLeft(2, '0')}:${mins.toString().padLeft(2, '0')}';
  }
  /// Format time string (e.g., "09:45" from API)
  static DateTime parseTimeString(String timeStr) {
    try {
      final parts = timeStr.split(':');
      final now = DateTime.now();
      return DateTime(now.year, now.month, now.day, int.parse(parts[0]), int.parse(parts[1]));
    } catch (e) {
      return DateTime.now();
    }
  }

  /// Calculate working duration between check-in and checkout
  static int calculateWorkingMinutes(String checkIn, String checkOut) {
    try {
      final checkInTime = parseTimeString(checkIn);
      final checkOutTime = parseTimeString(checkOut);
      return checkOutTime.difference(checkInTime).inMinutes;
    } catch (e) {
      return 0;
    }
  }
}