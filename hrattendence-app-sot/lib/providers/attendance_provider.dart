/// Attendance Provider - State Management with persistent live timer
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/attendance_models.dart';
import '../models/auth_models.dart';
import '../services/attendance_service.dart';
import '../services/biometric_service.dart';
import '../services/location_service.dart';

class AttendanceProvider extends ChangeNotifier {
  final AttendanceService attendanceService;
  final BiometricService biometricService;

  AttendanceProvider({
    required this.attendanceService,
    required this.biometricService,
  });

  // ── Core state ─────────────────────────────────────────────────────────────
  AttendanceState? _attendanceState;
  bool _isLoading = false;
  bool _isBiometricLoading = false;
  String? _errorMessage;
  String? _successMessage;
  bool _canCheckBiometric = false;

  // FIX: remember the current user's id so every internal
  // syncTodayFromServer() call (initialize, check-in, check-out, refresh)
  // can scope the query to this user, instead of asking the backend for
  // "today's record" with no user filter at all.
  String? _userId;

  // ── Live working timer ─────────────────────────────────────────────────────
  Timer? _timer;
  Duration _elapsed = Duration.zero;
  static const _timerKey = 'checkin_timestamp_epoch';
  static const _breakTimerKey = 'break_timestamp_epoch';
  bool _timerPausedForBreak = false;

  // ── History ────────────────────────────────────────────────────────────────
  List<AttendanceLogEntry> _history = [];
  bool _isHistoryLoading = false;
  String? _historyError;
  int _historyFetchSeq = 0;
  String? _lastHistoryDate;
  String? _lastHistoryFromDate;
  String? _lastHistoryToDate;
  String? _lastHistoryUserId;

  // ── Getters ────────────────────────────────────────────────────────────────
  AttendanceState? get attendanceState => _attendanceState;
  bool get isLoading => _isLoading;
  bool get isBiometricLoading => _isBiometricLoading;
  String? get errorMessage => _errorMessage;
  String? get successMessage => _successMessage;
  bool get canCheckBiometric => _canCheckBiometric;
  bool get isCheckedIn => _attendanceState?.isCheckedIn ?? false;
  bool get isCheckedOut =>
      !isCheckedIn && _attendanceState?.checkOutTime != null;

  // ── Break In / Break Out getters ──────────────────────────────────────
  bool get isOnBreak => _attendanceState?.isOnBreak ?? false;
  bool get hasBreakStarted => _attendanceState?.hasBreakStarted ?? false;
  bool get hasBreakEnded => _attendanceState?.hasBreakEnded ?? false;
  String? get breakInTime => _attendanceState?.breakInTime;
  String? get breakOutTime => _attendanceState?.breakOutTime;
  String get breakInAmPm => _attendanceState?.breakInAmPm ?? '--:--';
  String get breakOutAmPm => _attendanceState?.breakOutAmPm ?? '--:--';
  int? get breakMins => _attendanceState?.breakMins;

  /// A Break In / Break Out button only makes sense while the employee is
  /// clocked in for the day (checked in, not yet checked out).
  bool get canUseBreakButton => isCheckedIn && !isCheckedOut;

  // ── Lunch In / Lunch Out getters ────────────────────────────────────────
  bool get isOnLunch => _attendanceState?.isOnLunch ?? false;
  bool get hasLunchStarted => _attendanceState?.hasLunchStarted ?? false;
  bool get hasLunchEnded => _attendanceState?.hasLunchEnded ?? false;
  String? get lunchInTime => _attendanceState?.lunchInTime;
  String? get lunchOutTime => _attendanceState?.lunchOutTime;
  String get lunchInAmPm => _attendanceState?.lunchInAmPm ?? '--:--';
  String get lunchOutAmPm => _attendanceState?.lunchOutAmPm ?? '--:--';
  int? get lunchMins => _attendanceState?.lunchMins;

  /// A Lunch In / Lunch Out button only makes sense while the employee is
  /// clocked in for the day (checked in, not yet checked out).
  bool get canUseLunchButton => isCheckedIn && !isCheckedOut;

  /// Live elapsed duration since check-in (ticks every second while checked in)
  Duration get elapsed => _elapsed;

  /// True while the working timer is frozen because the employee is
  /// currently on a break (Break In done, Break Out not done yet).
  bool get isTimerPaused => _timerPausedForBreak;

  /// Formatted as  HH:MM:SS
  String get elapsedFormatted {
    final h = _elapsed.inHours.toString().padLeft(2, '0');
    final m = (_elapsed.inMinutes % 60).toString().padLeft(2, '0');
    final s = (_elapsed.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  List<AttendanceLogEntry> get history => _history;
  bool get isHistoryLoading => _isHistoryLoading;
  String? get historyError => _historyError;

  // ══════════════════════════════════════════════════════════════════════════
  //  INITIALIZE  (call on app start / provider creation)
  // ══════════════════════════════════════════════════════════════════════════
  Future<void> initialize({String? userId}) async {
    if (userId != null && userId.isNotEmpty) _userId = userId;
    try {
      _canCheckBiometric = await biometricService.canCheckBiometrics();
      _errorMessage = null;

      // Always try to get the real state from server first so
      // check-in → check-out button appears correctly after app resume.
      final serverState = await attendanceService.syncTodayFromServer(userId: _userId);
      if (serverState != null) {
        _attendanceState = serverState;
      } else {
        // FIX: syncTodayFromServer() returns null in TWO different
        // situations — (a) a genuine "no attendance record for today"
        // (e.g. yesterday was never checked out and it's now a new day),
        // in which case it already cleared local storage for us, or
        // (b) a network/parse error, where local storage was left as-is.
        // The old code trusted whatever was left in local storage either
        // way — so on a network hiccup at app start it would silently
        // resurrect *yesterday's* "checked-in, no checkout" state and the
        // dashboard would show the Checkout button instead of Check-in.
        // We now also verify the cached state's date is actually today's
        // before trusting it.
        final localState = await attendanceService.getAttendanceState();
        final now = DateTime.now();
        final isToday = localState != null &&
            localState.date.year == now.year &&
            localState.date.month == now.month &&
            localState.date.day == now.day;

        if (isToday) {
          _attendanceState = localState;
        } else {
          // Stale (from an earlier day) or missing — discard it so the
          // dashboard correctly falls back to "not checked in" rather
          // than showing yesterday's leftover state.
          if (localState != null) {
            await attendanceService.clearAttendanceState();
          }
          _attendanceState = null;
        }
      }

      // Resume timer if user was checked-in before app was killed
      if (isCheckedIn) {
        await _resumeTimer();
      }
    } catch (e) {
      _errorMessage = 'Initialization error: ${e.toString()}';
    } finally {
      notifyListeners();
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  TIMER  helpers
  // ══════════════════════════════════════════════════════════════════════════

  /// Starts timer from NOW and persists the timestamp so it survives app kill.
  Future<void> _startTimer() async {
    final prefs = await SharedPreferences.getInstance();
    // Store epoch seconds of check-in moment
    await prefs.setInt(_timerKey, DateTime.now().millisecondsSinceEpoch);
    _launchTicker();
  }

  /// Resumes timer using the stored timestamp (called on app restart).
  ///
  /// FIX: the persisted [_timerKey] epoch used to be trusted blindly — if a
  /// previous day's check-in was never cleanly checked-out (app killed,
  /// crash, etc.) this key could survive into a new day and make the timer
  /// show 24h+ extra ("28:13:04" instead of "04:13:04"). We now verify the
  /// stored epoch is actually from *today* before using it; if it belongs
  /// to an earlier day we discard it and fall back to the server's
  /// `checkInTime` for today instead.
  Future<void> _resumeTimer() async {
    final prefs = await SharedPreferences.getInstance();
    var epoch = prefs.getInt(_timerKey);
    final breakEpoch = prefs.getInt(_breakTimerKey);

    final now = DateTime.now();
    bool isToday(DateTime d) =>
        d.year == now.year && d.month == now.month && d.day == now.day;

    // Stale epoch from a previous day (e.g. yesterday's check-in never got
    // cleaned up) — discard it so it can't inflate today's elapsed time.
    if (epoch != null && !isToday(DateTime.fromMillisecondsSinceEpoch(epoch))) {
      await prefs.remove(_timerKey);
      await prefs.remove(_breakTimerKey);
      epoch = null;
    }

    DateTime? checkInMoment;
    if (epoch != null) {
      checkInMoment = DateTime.fromMillisecondsSinceEpoch(epoch);
    } else if (_attendanceState?.checkInTime != null) {
      // Fallback: parse "HH:mm" string from AttendanceState (always
      // resolves to *today's* date, so this can never be stale).
      checkInMoment = AttendanceService.parseTimeString(_attendanceState!.checkInTime!);
      // Re-persist under today's epoch so future resumes read a clean value.
      await prefs.setInt(_timerKey, checkInMoment.millisecondsSinceEpoch);
    }

    if (checkInMoment == null) {
      _launchTicker();
      return;
    }

    // Still on break/lunch (either we have a locally-persisted pause-start
    // timestamp, or the server-synced state says Break In / Lunch In without
    // a matching Out yet) — freeze elapsed at the moment the pause started
    // instead of counting break/lunch time as "working".
    final onPauseNow = breakEpoch != null || isOnBreak || isOnLunch;
    if (onPauseNow) {
      final pauseStartMoment = breakEpoch != null
          ? DateTime.fromMillisecondsSinceEpoch(breakEpoch)
          : DateTime.now();
      _elapsed = pauseStartMoment.difference(checkInMoment);
      if (_elapsed.isNegative) _elapsed = Duration.zero;
      _timer?.cancel();
      _timer = null;
      _timerPausedForBreak = true;
      notifyListeners();
      return;
    }

    _elapsed = DateTime.now().difference(checkInMoment);
    if (_elapsed.isNegative) _elapsed = Duration.zero;
    _launchTicker();
  }

  /// Creates a periodic ticker that increments [_elapsed] every second.
  void _launchTicker() {
    _timer?.cancel();
    _timerPausedForBreak = false;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      _elapsed += const Duration(seconds: 1);
      notifyListeners();
    });
  }

  /// Stops the timer and removes the persisted timestamp.
  Future<void> _stopTimer() async {
    _timer?.cancel();
    _timer = null;
    _timerPausedForBreak = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_timerKey);
    await prefs.remove(_breakTimerKey);
    notifyListeners();
  }

  /// Freezes the live working timer for the duration of a break — called
  /// right after a successful Break In. [_elapsed] simply stops advancing
  /// until [_resumeTimerAfterBreak] is called, so break time is never
  /// counted as working time on-screen (matches the backend, which
  /// subtracts break_mins from net working minutes at checkout).
  Future<void> _pauseTimerForBreak() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_breakTimerKey, DateTime.now().millisecondsSinceEpoch);
    _timer?.cancel();
    _timer = null;
    _timerPausedForBreak = true;
    notifyListeners();
  }

  /// Resumes the live working timer from wherever it was frozen — called
  /// right after a successful Break Out.
  Future<void> _resumeTimerAfterBreak() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_breakTimerKey);
    _launchTicker();
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  CHECK IN
  // ══════════════════════════════════════════════════════════════════════════
  Future<bool> checkIn({String? location}) async {
    try {
      // Block same-day re-check-in
      if (isCheckedIn || isCheckedOut) {
        _errorMessage = isCheckedOut
            ? 'You have already completed attendance for today.'
            : 'You are already checked in.';
        notifyListeners();
        return false;
      }

      // Step 0 – GPS location (required for geofence check on backend)
      _errorMessage = null;
      notifyListeners();

      UserLocation? userLocation;
      try {
        userLocation = await LocationService.getUserLocation();
      } on LocationException catch (e) {
        _errorMessage = e.message;
        notifyListeners();
        return false;
      }

      // Step 1 – Biometric
      _isBiometricLoading = true;
      _errorMessage = null;
      notifyListeners();

      final reason = await biometricService.getAuthenticationReason(
        action: 'punch in',
      );
      final result = await biometricService.authenticateStrict(reason: reason);
      _isBiometricLoading = false;

      if (!_handleBiometricResult(result)) return false;

      // Step 2 – API
      _isLoading = true;
      notifyListeners();

      final response = await attendanceService.checkIn(
        location: location,
        latitude: userLocation.latitude,
        longitude: userLocation.longitude,
      );

      _attendanceState = AttendanceState(
        isCheckedIn: true,
        checkInTime: response.checkIn,
        isLate: response.isLate,
        isHalfDay: response.isHalfDay,
        warningCount: response.warningCount,
        maxWarnings: response.maxWarnings,
        checkInId: response.id,
        date: DateTime.now(),
      );

      _successMessage = 'Check-in successful at ${response.checkIn}';
      _errorMessage = null;

      // Step 3 – Start persistent timer
      _elapsed = Duration.zero;
      await _startTimer();

      // Step 4 – Sync real state from server to ensure isCheckedIn is correct
      // and checkout button appears immediately.
      try {
        final serverState = await attendanceService.syncTodayFromServer(userId: _userId);
        if (serverState != null) {
          _attendanceState = AttendanceState(
            isCheckedIn: serverState.isCheckedIn,
            checkInTime: serverState.checkInTime ?? response.checkIn?.toString(),
            checkOutTime: serverState.checkOutTime,
            netMins: serverState.netMins,
            isLate: serverState.isLate ?? response.isLate,
            isHalfDay: serverState.isHalfDay ?? response.isHalfDay,
            warningCount: serverState.warningCount ?? response.warningCount as int?,
            maxWarnings: serverState.maxWarnings ?? response.maxWarnings as int?,
            checkInId: _attendanceState?.checkInId,
            date: serverState.date,
          );
        }
      } catch (_) {
        // Server sync failed — keep optimistic local state
      }

      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = e.toString().replaceAll('Exception:', '').trim();
      _successMessage = null;
      // The service may have just healed local storage (e.g. backend said
      // "already checked in today" and handed back the real state) — pull
      // it back in so the dashboard reflects it immediately, not just
      // after the next app restart.
      try {
        _attendanceState = await attendanceService.getAttendanceState();
      } catch (_) {}
      notifyListeners();
      return false;
    } finally {
      _isLoading = false;
      _isBiometricLoading = false;
      notifyListeners();
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  LIVE GEOFENCE DISTANCE (optional — shown before user taps Check-in)
  // ══════════════════════════════════════════════════════════════════════════
  GeofenceCheckResponse? _geofenceStatus;
  bool _isCheckingGeofence = false;
  String? _geofenceError;

  GeofenceCheckResponse? get geofenceStatus => _geofenceStatus;
  bool get isCheckingGeofence => _isCheckingGeofence;
  String? get geofenceError => _geofenceError;

  /// Fetches current distance from office without checking in — lets the UI
  /// show "You are 250m away. Move within 100m to check in." ahead of time.
  Future<void> refreshGeofenceStatus() async {
    _isCheckingGeofence = true;
    _geofenceError = null;
    notifyListeners();
    try {
      final loc = await LocationService.getUserLocation();
      _geofenceStatus = await attendanceService.checkGeofence(
        latitude: loc.latitude,
        longitude: loc.longitude,
      );
    } on LocationException catch (e) {
      _geofenceError = e.message;
      _geofenceStatus = null;
    } catch (_) {
      _geofenceError = 'Could not check your distance from office.';
      _geofenceStatus = null;
    } finally {
      _isCheckingGeofence = false;
      notifyListeners();
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  CHECK OUT
  // ══════════════════════════════════════════════════════════════════════════
  Future<bool> checkOut({String? location}) async {
    try {
      if (!isCheckedIn) {
        _errorMessage = 'You have not checked in yet.';
        notifyListeners();
        return false;
      }

      // Step 0 – GPS location (required for geofence check on backend)
      _errorMessage = null;
      notifyListeners();

      UserLocation? userLocation;
      try {
        userLocation = await LocationService.getUserLocation();
      } on LocationException catch (e) {
        _errorMessage = e.message;
        notifyListeners();
        return false;
      }

      // Step 1 – Biometric
      _isBiometricLoading = true;
      _errorMessage = null;
      notifyListeners();

      final reason = await biometricService.getAuthenticationReason(
        action: 'punch out',
      );
      final result = await biometricService.authenticateStrict(reason: reason);
      _isBiometricLoading = false;

      if (!_handleBiometricResult(result)) return false;

      // Step 2 – API
      _isLoading = true;
      notifyListeners();

      final response = await attendanceService.checkOut(
        location: location,
        latitude: userLocation.latitude,
        longitude: userLocation.longitude,
      );

      if (_attendanceState != null) {
        _attendanceState = AttendanceState(
          isCheckedIn: false,
          checkInTime: _attendanceState!.checkInTime,
          checkOutTime: response.checkOut,
          netMins: response.netMins,
          isLate: _attendanceState!.isLate,
          isHalfDay: _attendanceState!.isHalfDay,
          warningCount: _attendanceState!.warningCount,
          maxWarnings: _attendanceState!.maxWarnings,
          checkInId: _attendanceState!.checkInId,
          date: DateTime.now(),
        );
      }

      _successMessage =
      'Check-out successful at ${response.checkOut}.\nWorked: ${AttendanceService.formatNetMinutes(response.netMins)}';
      _errorMessage = null;

      // Step 3 – Stop timer
      await _stopTimer();

      // Step 4 – Sync real state from server to confirm checkout is recorded.
      try {
        final serverState = await attendanceService.syncTodayFromServer(userId: _userId);
        if (serverState != null) {
          _attendanceState = AttendanceState(
            isCheckedIn: serverState.isCheckedIn,
            checkInTime: serverState.checkInTime ?? _attendanceState?.checkInTime,
            checkOutTime: serverState.checkOutTime ?? response.checkOut,
            netMins: serverState.netMins ?? response.netMins,
            isLate: serverState.isLate ?? _attendanceState?.isLate,
            isHalfDay: serverState.isHalfDay ?? _attendanceState?.isHalfDay,
            warningCount: serverState.warningCount ?? _attendanceState?.warningCount,
            maxWarnings: serverState.maxWarnings ?? _attendanceState?.maxWarnings,
            checkInId: _attendanceState?.checkInId,
            date: serverState.date,
          );
        }
      } catch (_) {
        // Server sync failed — keep optimistic local state
      }

      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = e.toString().replaceAll('Exception:', '').trim();
      _successMessage = null;
      // The service may have just healed local storage (e.g. backend said
      // "already checked in today" and handed back the real state) — pull
      // it back in so the dashboard reflects it immediately, not just
      // after the next app restart.
      try {
        _attendanceState = await attendanceService.getAttendanceState();
      } catch (_) {}
      notifyListeners();
      return false;
    } finally {
      _isLoading = false;
      _isBiometricLoading = false;
      notifyListeners();
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  BREAK IN
  // ══════════════════════════════════════════════════════════════════════════
  Future<bool> breakIn({String? location}) async {
    try {
      if (!isCheckedIn) {
        _errorMessage = 'Please check in first.';
        notifyListeners();
        return false;
      }
      if (isCheckedOut) {
        _errorMessage = 'Check-out already done.';
        notifyListeners();
        return false;
      }
      if (isOnBreak) {
        _errorMessage = 'Break has already been started.';
        notifyListeners();
        return false;
      }

      _errorMessage = null;
      _isLoading = true;
      notifyListeners();

      // GPS is required — same as check-in/check-out — so the backend can
      // geofence-verify it and so it's never sent as null in the body.
      UserLocation? userLocation;
      try {
        userLocation = await LocationService.getUserLocation();
      } on LocationException catch (e) {
        _errorMessage = e.message;
        _isLoading = false;
        notifyListeners();
        return false;
      }

      final response = await attendanceService.breakIn(
        location: location,
        latitude: userLocation.latitude,
        longitude: userLocation.longitude,
      );

      if (_attendanceState != null) {
        _attendanceState = AttendanceState(
          isCheckedIn: _attendanceState!.isCheckedIn,
          checkInTime: _attendanceState!.checkInTime,
          checkOutTime: _attendanceState!.checkOutTime,
          netMins: _attendanceState!.netMins,
          isLate: _attendanceState!.isLate,
          isHalfDay: _attendanceState!.isHalfDay,
          warningCount: _attendanceState!.warningCount,
          maxWarnings: _attendanceState!.maxWarnings,
          checkInId: _attendanceState!.checkInId,
          date: DateTime.now(),
          breakInTime: response.breakIn,
          breakOutTime: null,
          breakMins: null,
        );
      }

      _successMessage = response.message ?? 'Break started at ${response.breakInAmPm}';
      _errorMessage = null;

      // Freeze the live working timer while on break.
      await _pauseTimerForBreak();

      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = e.toString().replaceAll('Exception:', '').trim();
      _successMessage = null;
      notifyListeners();
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  BREAK OUT
  // ══════════════════════════════════════════════════════════════════════════
  Future<bool> breakOut({String? location}) async {
    try {
      if (!isOnBreak) {
        _errorMessage = hasBreakEnded
            ? 'Break has already ended.'
            : 'Break has not been started.';
        notifyListeners();
        return false;
      }

      _errorMessage = null;
      _isLoading = true;
      notifyListeners();

      UserLocation? userLocation;
      try {
        userLocation = await LocationService.getUserLocation();
      } on LocationException catch (e) {
        _errorMessage = e.message;
        _isLoading = false;
        notifyListeners();
        return false;
      }

      final response = await attendanceService.breakOut(
        location: location,
        latitude: userLocation.latitude,
        longitude: userLocation.longitude,
      );

      if (_attendanceState != null) {
        _attendanceState = AttendanceState(
          isCheckedIn: _attendanceState!.isCheckedIn,
          checkInTime: _attendanceState!.checkInTime,
          checkOutTime: _attendanceState!.checkOutTime,
          netMins: _attendanceState!.netMins,
          isLate: _attendanceState!.isLate,
          isHalfDay: _attendanceState!.isHalfDay,
          warningCount: _attendanceState!.warningCount,
          maxWarnings: _attendanceState!.maxWarnings,
          checkInId: _attendanceState!.checkInId,
          date: DateTime.now(),
          breakInTime: _attendanceState!.breakInTime,
          breakOutTime: response.breakOut,
          breakMins: response.breakMins,
        );
      }

      _successMessage = response.message ??
          'Break ended at ${response.breakOutAmPm}.\nBreak time: ${AttendanceService.formatNetMinutes(response.breakMins)}';
      _errorMessage = null;

      // Resume the live working timer from where it was frozen.
      await _resumeTimerAfterBreak();

      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = e.toString().replaceAll('Exception:', '').trim();
      _successMessage = null;
      notifyListeners();
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  LUNCH IN
  // ══════════════════════════════════════════════════════════════════════════
  Future<bool> lunchIn({String? location}) async {
    try {
      if (!isCheckedIn) {
        _errorMessage = 'Please check in first.';
        notifyListeners();
        return false;
      }
      if (isCheckedOut) {
        _errorMessage = 'Check-out already done.';
        notifyListeners();
        return false;
      }
      if (isOnLunch) {
        _errorMessage = 'Lunch has already been started.';
        notifyListeners();
        return false;
      }

      _errorMessage = null;
      _isLoading = true;
      notifyListeners();

      // GPS is required — same as check-in/check-out — so the backend can
      // geofence-verify it and so it's never sent as null in the body.
      UserLocation? userLocation;
      try {
        userLocation = await LocationService.getUserLocation();
      } on LocationException catch (e) {
        _errorMessage = e.message;
        _isLoading = false;
        notifyListeners();
        return false;
      }

      final response = await attendanceService.lunchIn(
        location: location,
        latitude: userLocation.latitude,
        longitude: userLocation.longitude,
      );

      if (_attendanceState != null) {
        _attendanceState = AttendanceState(
          isCheckedIn: _attendanceState!.isCheckedIn,
          checkInTime: _attendanceState!.checkInTime,
          checkOutTime: _attendanceState!.checkOutTime,
          netMins: _attendanceState!.netMins,
          isLate: _attendanceState!.isLate,
          isHalfDay: _attendanceState!.isHalfDay,
          warningCount: _attendanceState!.warningCount,
          maxWarnings: _attendanceState!.maxWarnings,
          checkInId: _attendanceState!.checkInId,
          date: DateTime.now(),
          breakInTime: _attendanceState!.breakInTime,
          breakOutTime: _attendanceState!.breakOutTime,
          breakMins: _attendanceState!.breakMins,
          lunchInTime: response.lunchIn,
          lunchOutTime: null,
          lunchMins: null,
        );
      }

      _successMessage = response.message ?? 'Lunch started at ${response.lunchInAmPm}';
      _errorMessage = null;

      // Freeze the live working timer while on lunch (same as break).
      await _pauseTimerForBreak();

      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = e.toString().replaceAll('Exception:', '').trim();
      _successMessage = null;
      notifyListeners();
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  LUNCH OUT
  // ══════════════════════════════════════════════════════════════════════════
  Future<bool> lunchOut({String? location}) async {
    try {
      if (!isOnLunch) {
        _errorMessage = hasLunchEnded
            ? 'Lunch has already ended.'
            : 'Lunch has not been started.';
        notifyListeners();
        return false;
      }

      _errorMessage = null;
      _isLoading = true;
      notifyListeners();

      UserLocation? userLocation;
      try {
        userLocation = await LocationService.getUserLocation();
      } on LocationException catch (e) {
        _errorMessage = e.message;
        _isLoading = false;
        notifyListeners();
        return false;
      }

      final response = await attendanceService.lunchOut(
        location: location,
        latitude: userLocation.latitude,
        longitude: userLocation.longitude,
      );

      if (_attendanceState != null) {
        _attendanceState = AttendanceState(
          isCheckedIn: _attendanceState!.isCheckedIn,
          checkInTime: _attendanceState!.checkInTime,
          checkOutTime: _attendanceState!.checkOutTime,
          netMins: _attendanceState!.netMins,
          isLate: _attendanceState!.isLate,
          isHalfDay: _attendanceState!.isHalfDay,
          warningCount: _attendanceState!.warningCount,
          maxWarnings: _attendanceState!.maxWarnings,
          checkInId: _attendanceState!.checkInId,
          date: DateTime.now(),
          breakInTime: _attendanceState!.breakInTime,
          breakOutTime: _attendanceState!.breakOutTime,
          breakMins: _attendanceState!.breakMins,
          lunchInTime: _attendanceState!.lunchInTime,
          lunchOutTime: response.lunchOut,
          lunchMins: response.lunchMins,
        );
      }

      _successMessage = response.message ??
          'Lunch ended at ${response.lunchOutAmPm}.\nLunch time: ${AttendanceService.formatNetMinutes(response.lunchMins)}';
      _errorMessage = null;

      // Resume the live working timer from where it was frozen.
      await _resumeTimerAfterBreak();

      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = e.toString().replaceAll('Exception:', '').trim();
      _successMessage = null;
      notifyListeners();
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  HISTORY
  // ══════════════════════════════════════════════════════════════════════════
  Future<void> fetchAttendanceHistory({
    String? userId,
    String? date,
    String? fromDate,
    String? toDate,
  }) async {
    final seq = ++_historyFetchSeq;
    _lastHistoryDate = date;
    _lastHistoryFromDate = fromDate;
    _lastHistoryToDate = toDate;
    _lastHistoryUserId = userId;

    _isHistoryLoading = true;
    _historyError = null;
    notifyListeners();

    try {
      final result = await attendanceService.getAttendanceHistory(
        userId: userId,
        date: date,
        fromDate: fromDate,
        toDate: toDate,
      );

      if (seq != _historyFetchSeq) return;

      _history = result;
      _historyError = null;
    } catch (e) {
      if (seq != _historyFetchSeq) return;
      _historyError = e is ApiException
          ? e.message
          : 'Failed to load attendance. Please try again.';
    } finally {
      if (seq == _historyFetchSeq) {
        _isHistoryLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> refreshHistory() => fetchAttendanceHistory(
    userId: _lastHistoryUserId,
    date: _lastHistoryDate,
    fromDate: _lastHistoryFromDate,
    toDate: _lastHistoryToDate,
  );

  /// Force-sync today's attendance state from the server.
  /// Useful when navigating back to the dashboard or pulling to refresh.
  ///
  /// FIX (1): `syncTodayFromServer()` returns `null` in TWO different
  /// situations — (a) a network/parse error where we should keep the
  /// existing state as a fallback, and (b) a *successful* call that found
  /// no attendance record for today (e.g. yesterday was never checked out
  /// and it's now a new day) — in which case it already cleared local
  /// storage for us. The old code only handled the `!= null` branch, so
  /// case (b) silently did nothing: yesterday's stale `_attendanceState`
  /// (and its still-ticking timer) stayed on screen instead of resetting
  /// to "not checked in", and the Check-in button never came back after a
  /// refresh. We now explicitly re-check local storage on `null` and
  /// clear in-memory state/timer when it's really empty.
  ///
  /// FIX (2): even after FIX (1), the local-cache fallback was trusted
  /// blindly. On a genuine network error mid-day, if local storage still
  /// held an *earlier day's* unfinished check-in (checked in yesterday,
  /// never checked out), this would resurrect that stale state on pull-
  /// to-refresh and show "Checkout" instead of "Check-in" for today. We
  /// now verify the cached state's date is actually today's — same check
  /// already used in initialize() — before trusting it.
  /// FIX (3): scope this to the current user too — same reasoning as
  /// syncTodayFromServer()'s userId fix. Accepts an optional `userId` in
  /// case the caller has a fresher value; otherwise falls back to the id
  /// already remembered from initialize().
  Future<void> syncFromServer({String? userId}) async {
    if (userId != null && userId.isNotEmpty) _userId = userId;
    try {
      final serverState = await attendanceService.syncTodayFromServer(userId: _userId);
      if (serverState != null) {
        _attendanceState = serverState;
        if (isCheckedIn && (_timer == null || !(_timer?.isActive ?? false))) {
          await _resumeTimer();
        } else if (!isCheckedIn) {
          await _stopTimer();
        }
      } else {
        // Either a genuine "no record for today" (local cache was already
        // cleared by syncTodayFromServer) or a network hiccup. Re-check
        // local storage rather than assuming yesterday's in-memory state
        // is still valid — and make sure it's actually *today's* state
        // before trusting it.
        final localState = await attendanceService.getAttendanceState();
        final now = DateTime.now();
        final isToday = localState != null &&
            localState.date.year == now.year &&
            localState.date.month == now.month &&
            localState.date.day == now.day;

        if (isToday) {
          _attendanceState = localState;
          if (isCheckedIn && (_timer == null || !(_timer?.isActive ?? false))) {
            await _resumeTimer();
          } else if (!isCheckedIn) {
            await _stopTimer();
            _elapsed = Duration.zero;
          }
        } else {
          // Stale (from an earlier day) or missing — discard it so the
          // dashboard correctly falls back to "not checked in" instead of
          // showing yesterday's leftover Checkout state.
          if (localState != null) {
            await attendanceService.clearAttendanceState();
          }
          _attendanceState = null;
          await _stopTimer();
          _elapsed = Duration.zero;
        }
      }
    } catch (e) {
      debugPrint('syncFromServer error: $e');
    } finally {
      notifyListeners();
    }
  }

  /// Fully resets local attendance state — timer, elapsed time, cached
  /// today's-state, and any persisted check-in/break timestamps.
  ///
  /// FIX: call this on logout. [AttendanceProvider] lives at the top of
  /// the widget tree for the whole app lifetime (it isn't recreated per
  /// login), so without this a still-running timer / "checked in" state
  /// from the previous account leaked straight into the next login — a
  /// brand-new user could see the working timer already running even
  /// though they never tapped Check-in.
  Future<void> reset() async {
    _timer?.cancel();
    _timer = null;
    _timerPausedForBreak = false;
    _elapsed = Duration.zero;
    _attendanceState = null;
    _isLoading = false;
    _isBiometricLoading = false;
    _errorMessage = null;
    _successMessage = null;
    _history = [];
    _historyError = null;
    _userId = null;

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_timerKey);
    await prefs.remove(_breakTimerKey);
    await attendanceService.clearAttendanceState();

    notifyListeners();
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  HELPERS
  // ══════════════════════════════════════════════════════════════════════════
  bool _handleBiometricResult(BiometricResult result) {
    switch (result) {
      case BiometricResult.success:
        return true;
      case BiometricResult.cancelled:
        _errorMessage = 'Authentication cancelled.';
        break;
      case BiometricResult.failed:
        _errorMessage =
        '❌ Fingerprint not recognized.\nOnly your registered finger works.';
        break;
      case BiometricResult.notAvailable:
      // Emulators / test devices usually have no fingerprint enrolled.
      // In debug builds only, skip biometric so check-in/out can still
      // be tested end-to-end. Release builds keep enforcing it.
        if (kDebugMode) {
          debugPrint(
              '⚠️ [DEBUG] No biometric enrolled — skipping check (debug build only).');
          return true;
        }
        _errorMessage =
        'No fingerprint enrolled.\nPlease set up fingerprint in device Settings.';
        break;
      case BiometricResult.notSupported:
        if (kDebugMode) {
          debugPrint(
              '⚠️ [DEBUG] Biometric not supported on this device — skipping check (debug build only).');
          return true;
        }
        _errorMessage = 'This device does not support fingerprint authentication.';
        break;
      case BiometricResult.lockedOut:
        _errorMessage =
        '🔒 Too many failed attempts.\nDevice is locked. Try again later.';
        break;
    }
    notifyListeners();
    return false;
  }

  void clearMessages() {
    _errorMessage = null;
    _successMessage = null;
    notifyListeners();
  }

  // ── Text helpers used by other screens ────────────────────────────────────
  String getStatusText() {
    if (isCheckedIn) return 'Checked In at ${_attendanceState?.checkInTime}';
    if (isCheckedOut) return 'Checked Out at ${_attendanceState?.checkOutTime}';
    return 'Not checked in';
  }

  String getLateStatusText() {
    if (_attendanceState?.isLate ?? false) return '⚠️ Late Check-in';
    if (isCheckedIn || isCheckedOut) return '✓ On Time';
    return '';
  }

  String getHalfDayStatusText() {
    if (_attendanceState?.isHalfDay ?? false) return '⏱️ Half Day';
    return '';
  }

  String getWorkingDurationText() {
    if (isCheckedOut && _attendanceState?.netMins != null) {
      return 'Working Duration: ${AttendanceService.formatNetMinutes(_attendanceState!.netMins!)}';
    }
    return '';
  }

  String getBreakStatusText() {
    if (isOnBreak) return '☕ On Break since $breakInAmPm';
    if (hasBreakEnded) return '☕ Break: $breakInAmPm - $breakOutAmPm';
    return '';
  }

  String getWarningText() {
    final warnings = _attendanceState?.warningCount ?? 0;
    final maxWarnings = _attendanceState?.maxWarnings ?? 3;
    if (warnings > 0) return '⚠️ Warnings: $warnings/$maxWarnings';
    return '';
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}