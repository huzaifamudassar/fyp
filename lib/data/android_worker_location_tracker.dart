import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../domain/models.dart';
import '../domain/repositories.dart';

final class AndroidWorkerLocationTracker implements WorkerLocationTracker {
  AndroidWorkerLocationTracker({required WorkerLocationRepository locations})
    : _locations = locations;

  static const _batteryChannel = MethodChannel(
    'com.example.smart_safety/battery_settings',
  );

  final WorkerLocationRepository _locations;
  final StreamController<WorkerLocationTrackingState> _states =
      StreamController.broadcast();
  StreamSubscription<Position>? _positionSubscription;
  Timer? _heartbeatTimer;
  Timer? _restartTimer;
  bool _backgroundMode = true;
  int _consecutiveStreamErrors = 0;
  UserProfile? _actor;
  Helmet? _helmet;
  WorkerLocationTrackingState _state = const WorkerLocationTrackingState(
    WorkerLocationTrackingStatus.idle,
  );

  @override
  WorkerLocationTrackingState get state => _state;

  @override
  Stream<WorkerLocationTrackingState> get states => _states.stream;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  void _emit(WorkerLocationTrackingStatus status, [String? message]) {
    _state = WorkerLocationTrackingState(status, message: message);
    if (!_states.isClosed) _states.add(_state);
  }

  @override
  Future<void> activate({
    required UserProfile actor,
    required Helmet helmet,
  }) async {
    await deactivate();
    if (!_isAndroid) {
      _emit(WorkerLocationTrackingStatus.unavailable);
      return;
    }
    _actor = actor;
    _helmet = helmet;
    if (!await Geolocator.isLocationServiceEnabled()) {
      _emit(
        WorkerLocationTrackingStatus.serviceDisabled,
        'Turn on device location to share your position.',
      );
      return;
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      _emit(
        WorkerLocationTrackingStatus.permissionDenied,
        'Location permission is denied. Simulated GPS remains available for demos.',
      );
      return;
    }
    if (permission == LocationPermission.whileInUse) {
      _emit(WorkerLocationTrackingStatus.needsBackgroundExplanation);
      return;
    }
    await _startStream(background: true);
  }

  @override
  Future<void> requestBackgroundAccess() async {
    if (!_isAndroid || _actor == null || _helmet == null) return;
    var permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.whileInUse) {
      await Geolocator.openAppSettings();
      permission = await Geolocator.checkPermission();
    }
    if (permission == LocationPermission.always) {
      await _startStream(background: true);
    } else {
      await _startStream(background: false);
    }
  }

  @override
  Future<void> refreshPermission() async {
    if (!_isAndroid || _actor == null || _helmet == null) return;
    final permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.always) {
      await _startStream(background: true);
    } else if (permission == LocationPermission.whileInUse) {
      await _startStream(background: false);
    }
  }

  Future<void> _startStream({required bool background}) async {
    _backgroundMode = background;
    await _positionSubscription?.cancel();
    const notification = ForegroundNotificationConfig(
      notificationTitle: 'SafeHelmet location sharing',
      notificationText: 'SafeHelmet is sharing your location for safety',
      notificationChannelName: 'Worker safety location',
      enableWakeLock: true,
      setOngoing: true,
    );
    final settings = AndroidSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 20,
      intervalDuration: const Duration(seconds: 30),
      foregroundNotificationConfig: background ? notification : null,
    );
    _positionSubscription = Geolocator.getPositionStream(
      locationSettings: settings,
    ).listen(_handlePosition, onError: _handleStreamError);
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(_publishCurrentPosition());
    });
    _emitActiveStatus();
  }

  void _emitActiveStatus() => _emit(
    _backgroundMode
        ? WorkerLocationTrackingStatus.background
        : WorkerLocationTrackingStatus.foregroundOnly,
    _backgroundMode
        ? 'Phone GPS is shared while the app is in the background.'
        : 'Foreground location is active. Background updates are not allowed.',
  );

  void _handlePosition(Position position) {
    // A delivered fix proves the stream is healthy again: clear the error
    // streak and lift a previously reported 'unavailable' state.
    final wasUnavailable =
        _state.status == WorkerLocationTrackingStatus.unavailable;
    _consecutiveStreamErrors = 0;
    if (wasUnavailable) _emitActiveStatus();
    unawaited(_publish(position));
  }

  /// A single stream error is usually transient (a lost fix indoors, a
  /// fused-location hiccup). Restart the stream once after a short delay
  /// and only report 'unavailable' when errors keep coming — previously
  /// the first error flipped the whole tracker to 'unavailable' and the
  /// banner stayed even though tracking could have recovered.
  void _handleStreamError(Object _) {
    _consecutiveStreamErrors++;
    if (_consecutiveStreamErrors >= 3) {
      _emit(
        WorkerLocationTrackingStatus.unavailable,
        'Phone GPS updates are currently unavailable.',
      );
      return;
    }
    _restartTimer?.cancel();
    _restartTimer = Timer(const Duration(seconds: 5), () {
      if (_actor == null || _helmet == null) return;
      unawaited(_startStream(background: _backgroundMode));
    });
  }

  Future<void> _publishCurrentPosition() async {
    try {
      // One-shot refresh with plain settings (no foreground-service
      // notification config) and a time limit. A failed refresh — very
      // common indoors with no GPS fix — is NOT a tracking failure: the
      // position stream stays authoritative, so the error is swallowed
      // instead of marking the tracker 'unavailable' every 30 seconds.
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      _handlePosition(position);
    } on Object {
      // Transient: no fix right now. The stream will deliver when it can.
    }
  }

  Future<void> _publish(Position position) async {
    final actor = _actor;
    final helmet = _helmet;
    if (actor == null || helmet == null) return;
    try {
      await _locations.writeLocation(
        actor: actor,
        helmet: helmet,
        latitudeDegrees: position.latitude,
        longitudeDegrees: position.longitude,
        accuracyM: position.accuracy,
      );
    } on Object {
      _emit(
        WorkerLocationTrackingStatus.unavailable,
        'The latest phone location could not be uploaded.',
      );
    }
  }

  @override
  Future<void> openBatterySettings() async {
    if (_isAndroid) await _batteryChannel.invokeMethod<void>('open');
  }

  @override
  Future<void> deactivate() async {
    await _positionSubscription?.cancel();
    _heartbeatTimer?.cancel();
    _restartTimer?.cancel();
    _heartbeatTimer = null;
    _restartTimer = null;
    _positionSubscription = null;
    _consecutiveStreamErrors = 0;
    _actor = null;
    _helmet = null;
    _emit(WorkerLocationTrackingStatus.idle);
  }

  @override
  void dispose() {
    unawaited(_positionSubscription?.cancel());
    _heartbeatTimer?.cancel();
    _restartTimer?.cancel();
    _states.close();
  }
}
