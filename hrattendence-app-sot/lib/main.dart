import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hrm_attendance_app/screens/admin/admin_attendance_screen.dart';
import 'package:hrm_attendance_app/screens/admin/admin_employee_screen.dart';
import 'package:hrm_attendance_app/screens/admin/admin_leave_screen.dart';
import 'package:hrm_attendance_app/services/leave_service.dart';
import 'package:provider/provider.dart';
import 'theme/app_theme.dart';
import 'widgets/bottom_nav.dart';
import 'screens/attendance_dashboard.dart';
import 'screens/team_reports_screen.dart';
import 'screens/employee_profile_screen.dart';
import 'screens/attendance_history_screen.dart';
import 'screens/leave_management_screen.dart';
import 'screens/login_screen.dart';
import 'screens/splash_screen.dart';
import 'screens/admin/admin_login_screen.dart';
import 'screens/admin/admin_dashboard.dart';
import 'services/api_service.dart';
import 'services/attendance_service.dart';
import 'services/biometric_service.dart';
import 'providers/auth_provider.dart';
import 'providers/profile_provider.dart';
import 'providers/attendance_provider.dart';
import 'providers/dashboard_provider.dart';
import 'providers/leave_provider.dart';
import 'services/admin_api_service.dart';
import 'services/admin_review_service.dart';
import 'providers/admin_providers.dart';
import 'providers/admin_review_provider.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
  ));
  // GoogleFonts.config.allowRuntimeFetching = false;
  runApp(const HRMApp());
}

class HRMApp extends StatelessWidget {
  const HRMApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        // ── Core Services ──
        Provider<ApiService>(
          create: (_) => ApiService(),
        ),
        Provider<BiometricService>(
          create: (_) => BiometricService(),
        ),

        // ── Admin API Service (depends on ApiService) ──
        Provider<AdminApiService>(
          create: (ctx) => AdminApiService(ctx.read<ApiService>()),
        ),

        // ── Admin Providers (auth, dashboard, employees, attendance, leave, salary, settings) ──
        // Registered at top-level so login/forgot-password/register/OTP screens
        // (which run BEFORE admin login) can also access AdminAuthProvider.
        ChangeNotifierProvider<AdminAuthProvider>(
          create: (ctx) => AdminAuthProvider(ctx.read<AdminApiService>()),
        ),
        ChangeNotifierProvider<AdminDashboardProvider>(
          create: (ctx) => AdminDashboardProvider(ctx.read<AdminApiService>()),
        ),
        ChangeNotifierProvider<AdminEmployeeProvider>(
          create: (ctx) => AdminEmployeeProvider(ctx.read<AdminApiService>()),
        ),
        ChangeNotifierProvider<AdminAttendanceProvider>(
          create: (ctx) => AdminAttendanceProvider(ctx.read<AdminApiService>()),
        ),
        ChangeNotifierProvider<AdminLeaveProvider>(
          create: (ctx) => AdminLeaveProvider(ctx.read<AdminApiService>()),
        ),
        ChangeNotifierProvider<AdminSalaryProvider>(
          create: (ctx) => AdminSalaryProvider(ctx.read<AdminApiService>()),
        ),
        ChangeNotifierProvider<AdminSettingsProvider>(
          create: (ctx) => AdminSettingsProvider(ctx.read<AdminApiService>()),
        ),
        ChangeNotifierProvider<AdminNotificationsProvider>(
          create: (ctx) => AdminNotificationsProvider(ctx.read<AdminApiService>()),
        ),
        Provider<AdminReviewService>(
          create: (ctx) => AdminReviewService(ctx.read<ApiService>()),
        ),
        ChangeNotifierProvider<AdminReviewProvider>(
          create: (ctx) => AdminReviewProvider(ctx.read<AdminReviewService>()),
        ),
        Provider<AttendanceService>(
          create: (ctx) => AttendanceService(
            apiService: ctx.read<ApiService>(),
          ),
        ),

        // ── Auth ──
        ChangeNotifierProvider<AuthProvider>(
          create: (ctx) => AuthProvider(
            apiService: ctx.read<ApiService>(),
          )..initialize(),
        ),

        // ── Profile ──
        ChangeNotifierProvider<ProfileProvider>(
          create: (ctx) => ProfileProvider(
            apiService: ctx.read<ApiService>(),
          ),
        ),

        // ── Dashboard / Employee Stats ──
        ChangeNotifierProvider<EmployeeStatsProvider>(
          create: (ctx) => EmployeeStatsProvider(
            apiService: ctx.read<ApiService>(),
          ),
        ),

        // ── Attendance ──
        ChangeNotifierProvider<AttendanceProvider>(
          create: (ctx) => AttendanceProvider(
            attendanceService: ctx.read<AttendanceService>(),
            biometricService: ctx.read<BiometricService>(),
          ),
        ),
        ChangeNotifierProvider(
          create: (ctx) =>
              ProfileProvider(apiService: ctx.read<ApiService>()),
        ),

        // ── Leave ──
        Provider<LeaveService>(
          create: (context) => LeaveService(
            apiService: context.read<ApiService>(),
          ),
        ),
        ChangeNotifierProvider<LeaveProvider>(
          create: (context) => LeaveProvider(
            leaveService: context.read<LeaveService>(),
          ),
        ),
      ],
      child: MaterialApp(
        title: 'HRM Attendance',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.theme,
        home: const AuthWrapper(),
        routes: {
          '/home': (context) => const MainShell(),
          '/login': (context) => const LoginScreen(),
          '/splash': (context) => const SplashScreen(),
          '/admin-login': (context) => const AdminLoginScreen(),
          '/admin-home': (context) => const AdminRouteGuard(child: AdminDashboard()),
          '/employee-attendence': (context) => const AdminAttendanceScreen(),
          '/add-employee': (context) => const AdminEmployeeScreen(),
          '/leave': (context) => const AdminLeaveScreen(),
        },
      ),
    );
  }
}

/// Defense-in-depth: even if a button somewhere navigates to '/admin-home'
/// directly (bypassing the login form's own validation), this guard blocks
/// access unless the user actually holds a valid auth token, and bounces
/// them back to the admin login screen otherwise.
class AdminRouteGuard extends StatefulWidget {
  final Widget child;
  const AdminRouteGuard({super.key, required this.child});

  @override
  State<AdminRouteGuard> createState() => _AdminRouteGuardState();
}

class _AdminRouteGuardState extends State<AdminRouteGuard> {
  bool? _authorized;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final authProvider = context.read<AuthProvider>();
    // Re-validate against secure storage directly (not just in-memory
    // provider state), in case this route was reached via a fresh
    // navigation stack (e.g. deep link) where AuthProvider hasn't been
    // initialized yet.
    bool loggedIn = authProvider.isLoggedIn;
    if (!loggedIn) {
      loggedIn = await authProvider.apiService.isLoggedIn();
    }
    if (!mounted) return;
    setState(() => _authorized = loggedIn);
    if (!loggedIn) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Navigator.of(context).pushReplacementNamed('/admin-login');
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_authorized == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (_authorized == false) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    return widget.child;
  }
}

class AuthWrapper extends StatelessWidget {
  const AuthWrapper({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<AuthProvider>(
      builder: (context, authProvider, _) {
        if (authProvider.isLoading && !authProvider.isLoggedIn) {
          return Scaffold(
            body: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircularProgressIndicator(
                    valueColor: AlwaysStoppedAnimation<Color>(
                      AppTheme.primaryColor,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Loading...',
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ],
              ),
            ),
          );
        }
        if (authProvider.isLoggedIn) {
          // Route to admin dashboard if role is admin
          if (authProvider.user?.role == 'admin') {
            return const AdminDashboard();
          }
          return const MainShell();
        } else {
          return const LoginScreen();
        }
      },
    );
  }
}

class MainShell extends StatefulWidget {

  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _currentIndex = 0;

  // FIX: the phone's hardware/gesture back button used to close the app
  // immediately from the home screen. Now the first back press just shows
  // a "Press back again to exit" toast with an Exit action on the right —
  // the app only actually exits if the user taps that Exit action, or
  // presses back again within 2 seconds.
  DateTime? _lastBackPressTime;

  final List<Widget> _screens = [
    const AttendanceDashboard(),
    const AttendanceHistoryScreen(),
    const LeaveManagementScreen(),
    const TeamReportsScreen(),
    const EmployeeProfileScreen(),
  ];

  void _handleBackPress(bool didPop) {
    if (didPop) return;

    final now = DateTime.now();
    final isDoubleTap = _lastBackPressTime != null &&
        now.difference(_lastBackPressTime!) < const Duration(seconds: 2);

    if (isDoubleTap) {
      SystemNavigator.pop();
      return;
    }

    _lastBackPressTime = now;

    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Press back again to exit'),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: 'Exit',
          onPressed: () => SystemNavigator.pop(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvoked: _handleBackPress,
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          bottom: false,
          child: _screens[_currentIndex],
        ),
        bottomNavigationBar: SafeArea(
          child: AppBottomNav(
            currentIndex: _currentIndex,
            onTap: (i) => setState(() => _currentIndex = i),
          ),
        ),
      ),
    );
  }
}