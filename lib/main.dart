import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'alert_detail_screen.dart';
import 'application/app_dependencies.dart';
import 'application/gps_map_view_model.dart';
import 'application/session_controller.dart';
import 'data/admin_repository.dart';
import 'data/firebase_repositories.dart';
import 'data/android_worker_location_tracker.dart';
import 'data/aws_assistant_repository.dart';
import 'data/firebase_notification_repository.dart';
import 'data/firebase_realtime_repositories.dart';
import 'dashboard_screen.dart';
import 'domain/models.dart';
import 'domain/repositories.dart';
import 'firebase_options.dart';
import 'presentation/admin/admin_console_screen.dart';
import 'presentation/design_system/design_system.dart';
import 'role_selection_screen.dart';
import 'splash_screen.dart';
import 'user_role.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const useDemoData = bool.fromEnvironment(
    'USE_DEMO_DATA',
    defaultValue: false,
  );
  if (useDemoData) {
    runApp(MyApp(dependencies: AppDependencies.allMocks()));
    return;
  }
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    if (!kIsWeb) {
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    }
    final notifications = FirebaseSupervisorNotificationRepository();
    final workerLocations = RtdbWorkerLocationRepository();
    runApp(
      MyApp(
        dependencies: AppDependencies(
          authentication: FirebaseAuthenticationRepository(),
          users: RtdbUserRepository(),
          sites: RtdbSiteRepository(),
          helmets: RtdbHelmetRepository(),
          readings: RtdbReadingRepository(),
          workerLocations: workerLocations,
          workerLocationTracker: AndroidWorkerLocationTracker(
            locations: workerLocations,
          ),
          assessments: RtdbAssessmentRepository(),
          assistant: AwsAssistantRepository(),
          alerts: RtdbAlertRepository(),
          configuration: RtdbConfigurationRepository(),
          admin: FirebaseAdminRepository(),
          notifications: notifications,
          dataSourceKind: DataSourceKind.liveFirebase,
        ),
      ),
    );
  } on Object {
    runApp(const _FirebaseInitializationFailureApp());
  }
}

class _FirebaseInitializationFailureApp extends StatelessWidget {
  const _FirebaseInitializationFailureApp();

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildAppTheme(),
    home: const _ChromeMessage(
      icon: Icons.cloud_off_outlined,
      title: 'Firebase unavailable',
      message:
          'Smart Safety could not initialize the live backend. '
          'Check the Firebase configuration and network, then restart the app.',
    ),
  );
}

/// Full-screen message on the dark chrome, with actions in the thumb zone.
class _ChromeMessage extends StatelessWidget {
  const _ChromeMessage({
    required this.icon,
    required this.title,
    required this.message,
    this.actions = const [],
  });

  final IconData icon;
  final String title;
  final String message;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.ink,
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Align(
                  alignment: Alignment.centerLeft,
                  child: BrandMark(size: 40),
                ),
                const Spacer(),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: AppColors.inkRaised,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      border: Border.all(color: AppColors.inkBorder),
                    ),
                    child: Icon(icon, size: 28, color: AppColors.onInk),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: AppTypography.headline.copyWith(
                      color: AppColors.onInk,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  message,
                  style: AppTypography.body.copyWith(
                    color: AppColors.onInkMuted,
                  ),
                ),
                const Spacer(flex: 2),
                ...actions,
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class MyApp extends StatefulWidget {
  const MyApp({
    super.key,
    required this.dependencies,
    this.splashDuration = const Duration(seconds: 3),
  });

  final AppDependencies dependencies;
  final Duration? splashDuration;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  late final SessionController _session;
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  final GlobalKey<ScaffoldMessengerState> _messengerKey =
      GlobalKey<ScaffoldMessengerState>();
  final MapFocusController _mapFocusController = MapFocusController();
  StreamSubscription<AlertNotificationIntent>? _notificationSubscription;
  StreamSubscription<WorkerLocationTrackingState>? _locationSubscription;
  AlertNotificationIntent? _pendingNotification;
  bool _openingNotification = false;
  bool _showingLocationDialog = false;
  WorkerLocationTrackingStatus? _lastLocationNotice;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _session = SessionController(widget.dependencies)..start();
    _session.addListener(_handleSessionChange);
    _notificationSubscription = widget.dependencies.notifications.alertIntents
        .listen(_handleNotificationIntent);
    unawaited(widget.dependencies.notifications.initialize());
    _locationSubscription = widget.dependencies.workerLocationTracker.states
        .listen(_handleLocationState);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(widget.dependencies.workerLocationTracker.refreshPermission());
    }
  }

  void _handleLocationState(WorkerLocationTrackingState state) {
    final worker = _session.profile?.role == UserRole.worker;
    if (!worker || !mounted) return;
    if (state.status == WorkerLocationTrackingStatus.needsBackgroundExplanation) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_showBackgroundLocationExplanation());
      });
      return;
    }
    if (state.status == WorkerLocationTrackingStatus.background) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_showBatteryOptimizationAdviceOnce());
      });
    }
    if (state.message != null && _lastLocationNotice != state.status) {
      _lastLocationNotice = state.status;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _messengerKey.currentState?.showSnackBar(
          SnackBar(content: Text(state.message!)),
        );
      });
    }
  }

  Future<void> _showBackgroundLocationExplanation() async {
    if (_showingLocationDialog || !mounted) return;
    _showingLocationDialog = true;
    final context = _navigatorKey.currentContext;
    if (context == null) {
      _showingLocationDialog = false;
      return;
    }
    final proceed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Share location for safety'),
        content: const Text(
          'SafeHelmet collects and shares your location with authorized '
          'supervisors for safety alerts, including while the app is in the '
          'background or the screen is locked. On the next screen, choose '
          '“Allow all the time”.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    _showingLocationDialog = false;
    if (proceed == true) {
      await widget.dependencies.workerLocationTracker.requestBackgroundAccess();
    } else {
      await widget.dependencies.workerLocationTracker.refreshPermission();
    }
  }

  Future<void> _showBatteryOptimizationAdviceOnce() async {
    if (_showingLocationDialog || !mounted) return;
    final preferences = await SharedPreferences.getInstance();
    const key = 'worker_location_battery_advice_shown';
    if (preferences.getBool(key) == true) return;
    await preferences.setBool(key, true);
    final context = _navigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    _showingLocationDialog = true;
    final openSettings = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Keep safety tracking active'),
        content: const Text(
          'For reliable updates on Xiaomi, Oppo, Vivo and Realme phones, set '
          'SafeHelmet battery use to “No restrictions”.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Later'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Open battery settings'),
          ),
        ],
      ),
    );
    _showingLocationDialog = false;
    if (openSettings == true) {
      await widget.dependencies.workerLocationTracker.openBatterySettings();
    }
  }

  void _handleSessionChange() {
    if (_session.status == SessionStatus.authenticated) {
      unawaited(_openPendingNotification());
    } else {
      _mapFocusController.clear();
    }
  }

  void _handleNotificationIntent(AlertNotificationIntent intent) {
    if (intent.source == NotificationOpenSource.foreground) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _messengerKey.currentState?.showSnackBar(
          SnackBar(
            content: Text(
              intent.severity == SafetySeverity.critical
                  ? 'Critical safety alert received.'
                  : 'New safety alert received.',
            ),
            action: SnackBarAction(
              label: 'View',
              onPressed: () {
                _pendingNotification = intent;
                unawaited(_openPendingNotification());
              },
            ),
          ),
        );
      });
      return;
    }
    _pendingNotification = intent;
    unawaited(_openPendingNotification());
  }

  Future<void> _openPendingNotification() async {
    if (_openingNotification ||
        _session.status != SessionStatus.authenticated ||
        _session.profile == null ||
        _session.profile!.role == UserRole.administrator) {
      return;
    }
    final intent = _pendingNotification;
    if (intent == null) return;
    _openingNotification = true;
    try {
      final alert = await widget.dependencies.alerts.getAuthorizedAlert(
        _session.profile!,
        intent.alertId,
      );
      if (alert == null) {
        _pendingNotification = null;
        _showNeutralAccessMessage();
        return;
      }
      final navigator = _navigatorKey.currentState;
      if (navigator == null) return;
      _pendingNotification = null;
      final mapFocus = criticalNotificationMapFocus(
        actor: _session.profile!,
        alert: alert,
      );
      if (mapFocus != null) {
        navigator.popUntil((route) => route.isFirst);
        _mapFocusController.focus(mapFocus);
        return;
      }
      await navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => AlertDetailScreen(
            profile: _session.profile!,
            alertId: alert.alertId,
            dependencies: widget.dependencies,
          ),
        ),
      );
    } on Object {
      _pendingNotification = null;
      _showNeutralAccessMessage();
    } finally {
      _openingNotification = false;
    }
  }

  void _showNeutralAccessMessage() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _messengerKey.currentState?.showSnackBar(
        const SnackBar(
          content: Text(
            'This alert is unavailable or outside your assigned scope.',
          ),
        ),
      );
    });
  }

  @override
  void dispose() {
    _session.removeListener(_handleSessionChange);
    WidgetsBinding.instance.removeObserver(this);
    _notificationSubscription?.cancel();
    _locationSubscription?.cancel();
    widget.dependencies.notifications.dispose();
    widget.dependencies.workerLocationTracker.dispose();
    _mapFocusController.dispose();
    _session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      scaffoldMessengerKey: _messengerKey,
      debugShowCheckedModeBanner: false,
      title: 'Smart Safety',
      theme: buildAppTheme(),
      builder: (context, child) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _session.recordUserActivity(),
        child: child,
      ),
      // Always show splash screen on app start
      home: SplashScreen(
        builder: (context) => AuthWrapper(
          session: _session,
          mapFocusController: _mapFocusController,
        ),
        duration: widget.splashDuration,
      ),
    );
  }
}

class AuthWrapper extends StatelessWidget {
  const AuthWrapper({
    super.key,
    required this.session,
    required this.mapFocusController,
  });

  final SessionController session;
  final MapFocusController mapFocusController;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: session,
      builder: (context, _) {
        if (session.status == SessionStatus.loading) {
          return const Scaffold(
            backgroundColor: AppColors.ink,
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  BrandMark(size: 56),
                  SizedBox(height: AppSpacing.lg),
                  SizedBox.square(
                    dimension: AppSizes.iconLg,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.onInk,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        if (session.status == SessionStatus.authenticated &&
            session.profile != null &&
            session.profile!.role != UserRole.administrator) {
          final profile = session.profile!;
          return DashboardScreen(
            key: ValueKey(
              '${profile.uid}-${profile.updatedAt.millisecondsSinceEpoch}-'
              '${profile.role.name}-${profile.siteIds.join(',')}-'
              '${profile.authorizedHelmetIds.join(',')}',
            ),
            session: session,
            profile: profile,
            mapFocusController: mapFocusController,
          );
        }

        if (session.status == SessionStatus.authenticated &&
            session.profile?.role == UserRole.administrator) {
          return AdminConsoleScreen(
            dependencies: session.dependencies,
            profile: session.profile!,
            onSignOut: session.signOut,
          );
        }

        if (session.status == SessionStatus.error ||
            session.status == SessionStatus.accessDenied ||
            session.status == SessionStatus.disabled) {
          return _SessionMessageScreen(
            icon: session.status == SessionStatus.disabled
                ? Icons.block_outlined
                : Icons.lock_outline_rounded,
            title: session.status == SessionStatus.disabled
                ? 'Account disabled'
                : session.status == SessionStatus.accessDenied
                ? 'Access denied'
                : 'Unable to continue',
            message: session.errorMessage ?? 'Unable to load your profile.',
            actionLabel: 'Return to sign in',
            onAction: session.signOut,
          );
        }

        return RoleSelectionScreen(session: session);
      },
    );
  }
}

class _SessionMessageScreen extends StatelessWidget {
  const _SessionMessageScreen({
    required this.icon,
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String actionLabel;
  final Future<void> Function() onAction;

  @override
  Widget build(BuildContext context) => _ChromeMessage(
    icon: icon,
    title: title,
    message: message,
    actions: [
      SizedBox(
        height: 56,
        child: FilledButton(
          onPressed: onAction,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.onInk,
            foregroundColor: AppColors.ink,
            textStyle: AppTypography.bodyStrong,
          ),
          child: Text(actionLabel),
        ),
      ),
    ],
  );
}
