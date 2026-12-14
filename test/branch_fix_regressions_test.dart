import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_safety/application/app_dependencies.dart';
import 'package:smart_safety/application/dashboard_view_model.dart';
import 'package:smart_safety/data/mock_repositories.dart';
import 'package:smart_safety/domain/models.dart';
import 'package:smart_safety/domain/repositories.dart';
import 'package:smart_safety/presentation/components/metric_tile.dart';
import 'package:smart_safety/sensor_detail_screen.dart';
import 'package:smart_safety/worker_dashboard_page.dart';

/// Regression coverage for the 2026-11-22 phone reports on
/// feature/push-alert-trigger:
/// 1. The sensor detail GPS tile said "Unavailable" while the worker's
///    phone GPS existed (the tile ignored phone GPS entirely).
/// 2. The gas cards said "Unavailable" for live helmets because they read
///    only the ppm estimate, which stays null until a clean-air baseline
///    is mapped — the raw MQ-7 / MQ-135 counts were never shown.
/// 3. MetricTile values ('unassessed', 'helmet001') overflowed their
///    half-width tiles on the worker profile.
void main() {
  final now = DateTime.utc(2026, 11, 22, 12);

  DashboardViewModel viewModelFor(
    UserProfile profile, {
    WorkerLocationRepository? workerLocations,
    ReadingRepository? readings,
  }) {
    final data = MockDataSet.currentDemo(referenceTimeUtc: now);
    final dependencies = AppDependencies(
      authentication: MockAuthenticationRepository(data),
      users: MockUserRepository(data),
      sites: MockSiteRepository(data),
      helmets: MockHelmetRepository(data),
      readings: readings ?? MockReadingRepository(data),
      workerLocations:
          workerLocations ?? const NoopWorkerLocationRepository(),
      assessments: MockAssessmentRepository(data),
      alerts: MockAlertRepository(data),
      configuration: MockConfigurationRepository(data),
      dataSourceKind: DataSourceKind.deterministicMock,
    );
    return DashboardViewModel(
      profile: profile,
      dependencies: dependencies,
      clock: () => now,
      freshnessTick: const Duration(hours: 1),
    )..start();
  }

  MockDataSet demo() => MockDataSet.currentDemo(referenceTimeUtc: now);

  /// The live helmet's shape: raw ADC counts, no ppm estimate (no
  /// clean-air baseline mapped yet), no helmet GPS fix.
  SensorReading liveRawReading() => SensorReading(
    eventId: 'live-1',
    helmetId: 'H-03',
    deviceTimestamp: now,
    serverReceivedAt: now,
    temperatureC: 25.9,
    humidityPct: 49.2,
    heatIndexC: 25.8,
    gasWarmUp: false,
    mq7Raw: 2754,
    mq135Raw: 975,
    gpsStatus: GpsStatus.invalid,
    connectivity: ConnectivityStatus.online,
    firmwareVersion: '1.0.0',
    severity: SafetySeverity.unassessed,
  );

  testWidgets('sensor detail GPS tile uses the worker phone GPS', (
    tester,
  ) async {
    final phoneLocations = _FixedWorkerLocations({
      'H-05': WorkerLocation(
        latitudeDegrees: 31.5204,
        longitudeDegrees: 74.3587,
        accuracyM: 8,
        // Fresh relative to the real clock: the GPS tile's staleness
        // check uses wall-clock time, not the fixture clock.
        updatedAt: DateTime.now().toUtc(),
        source: 'phoneGps',
      ),
    });
    final viewModel = viewModelFor(
      demo().users['supervisor-demo']!,
      workerLocations: phoneLocations,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: SensorDetailScreen(
          helmetId: 'H-05',
          workerName: 'Omar Farooq',
          viewModel: viewModel,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));

    await tester.scrollUntilVisible(find.text('GPS Status'), 80);
    await tester.pump();
    expect(find.text('Phone GPS'), findsOneWidget);
    expect(find.text('GPS lost'), findsNothing);
    viewModel.dispose();
  });

  testWidgets('sensor detail: MQ-7 card shows counts, MQ-135 has a card', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final viewModel = viewModelFor(
      demo().users['supervisor-demo']!,
      readings: _SingleReadingRepository(liveRawReading()),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: SensorDetailScreen(
          helmetId: 'H-03',
          workerName: 'Ali Shah',
          viewModel: viewModel,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));

    expect(find.text('Gas Level (MQ-7)'), findsOneWidget);
    expect(find.text('2754 raw ADC'), findsOneWidget);
    expect(find.text('Air Quality (MQ-135)'), findsOneWidget);
    expect(find.text('975 raw ADC'), findsOneWidget);
    expect(find.text('Raw ADC — not ppm'), findsWidgets);
    viewModel.dispose();
  });

  testWidgets('worker dashboard gas cards fall back to raw counts', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final viewModel = viewModelFor(
      demo().users['worker-ali']!,
      readings: _SingleReadingRepository(liveRawReading()),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: WorkerDashboardPage(viewModel: viewModel, onSignOut: () {}),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));

    expect(find.text('Gas Level (MQ-7)'), findsOneWidget);
    expect(find.text('2754 raw ADC'), findsOneWidget);
    expect(find.text('Air Quality (MQ-135)'), findsOneWidget);
    expect(find.text('975 raw ADC'), findsOneWidget);
    viewModel.dispose();
  });

  testWidgets('MetricTile shrinks long values instead of overflowing', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 160,
            child: MetricTile(
              label: 'Safety State',
              value: 'unassessed',
              icon: Icons.shield_outlined,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('unassessed'), findsOneWidget);
  });
}

final class _FixedWorkerLocations implements WorkerLocationRepository {
  const _FixedWorkerLocations(this.locations);

  final Map<String, WorkerLocation> locations;

  @override
  Stream<Map<String, WorkerLocation>> watchLatestLocations(
    UserProfile actor,
  ) => Stream.value(locations);

  @override
  Future<void> writeLocation({
    required UserProfile actor,
    required Helmet helmet,
    required double latitudeDegrees,
    required double longitudeDegrees,
    required double accuracyM,
  }) async {}
}

final class _SingleReadingRepository implements ReadingRepository {
  const _SingleReadingRepository(this.reading);

  final SensorReading reading;

  @override
  Stream<bool> watchBackendConnection() => Stream.value(true);

  @override
  Stream<Map<String, SensorReading>> watchLatestReadings(
    UserProfile actor,
  ) => Stream.value({reading.helmetId: reading});

  @override
  Stream<List<SensorReading>> watchHelmetReadings(
    UserProfile actor,
    String helmetId,
  ) => Stream.value([reading]);
}
