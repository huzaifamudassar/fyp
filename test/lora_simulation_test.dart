import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_safety/alert_detail_screen.dart';
import 'package:smart_safety/application/app_dependencies.dart';
import 'package:smart_safety/application/dashboard_view_model.dart';
import 'package:smart_safety/data/mock_repositories.dart';
import 'package:smart_safety/domain/models.dart';
import 'package:smart_safety/supervisor_dashboard_page.dart';

void main() {
  final now = DateTime.utc(2026, 12, 3, 10, 0);

  AppDependencies depsFor(MockDataSet data, {MockAlertRepository? alerts}) =>
      AppDependencies(
        authentication: MockAuthenticationRepository(data),
        users: MockUserRepository(data),
        sites: MockSiteRepository(data),
        helmets: MockHelmetRepository(data),
        readings: MockReadingRepository(data),
        assessments: MockAssessmentRepository(data),
        alerts: alerts ?? MockAlertRepository(data),
        configuration: MockConfigurationRepository(data),
        dataSourceKind: DataSourceKind.deterministicMock,
      );

  group('LoRa relay record shape', () {
    test('parses with top-level transport and numeric-only evidence', () {
      final alert = SafetyAlert.fromJson({
        'schemaVersion': '1.0',
        'alertId': 'lora-alert-1',
        'eventId': 'lora_H-03_1796256105750_2',
        'helmetId': 'H-03',
        'siteId': 'site-main',
        'workerId': 'worker-ali',
        'alertType': 'gas',
        'severity': 'critical',
        'sensorValue': 3450,
        'threshold': 3000,
        'unit': 'rawAdc',
        'evidence': {'mq7Raw': 3450, 'localFallStatus': 1, 'rssiDbm': -73},
        'deviceTimestamp': 1796256105750,
        'serverReceivedAt': 1796256106000,
        'status': 'delivered',
        'deliveredAt': 1796256106500,
        'transport': 'lora',
        'assessmentStatus': 'notAssessed',
      });

      expect(alert.transport, 'lora');
      expect(alert.evidence['mq7Raw'], 3450);
      expect(alert.toJson()['transport'], 'lora');

      final acknowledged = alert.acknowledged(
        actorUid: 'supervisor-demo',
        at: now,
      );
      expect(acknowledged.transport, 'lora');
      final resolved = acknowledged.resolved(
        actorUid: 'supervisor-demo',
        at: now,
        note: 'Confirmed safe.',
      );
      expect(resolved.transport, 'lora');
    });
  });

  group('MockAlertRepository.simulateLoraAlert', () {
    test('injects alternating LoRa alerts that complete the lifecycle',
        () async {
      final data = MockDataSet.currentDemo(referenceTimeUtc: now);
      final repository = MockAlertRepository(data, clock: () => now);
      final supervisor = data.users['supervisor-demo']!;

      final first = repository.simulateLoraAlert();
      expect(first.transport, 'lora');
      expect(first.type, AlertType.gas);
      expect(first.severity, SafetySeverity.critical);
      expect(first.evidence['mq7Raw'], 3450);

      final listed = await repository
          .watchAuthorizedAlerts(supervisor)
          .first;
      expect(listed.map((alert) => alert.alertId), contains(first.alertId));

      final second = repository.simulateLoraAlert();
      expect(second.type, AlertType.fall);
      expect(second.alertId, isNot(first.alertId));
      expect(second.evidence['localFallStatus'], 5);

      final acknowledged = await repository.acknowledge(
        actor: supervisor,
        alertId: first.alertId,
      );
      expect(acknowledged.status, AlertStatus.acknowledged);
      expect(acknowledged.transport, 'lora');

      final resolved = await repository.resolve(
        actor: supervisor,
        alertId: first.alertId,
        resolutionNote: 'Worker confirmed safe in person.',
      );
      expect(resolved.status, AlertStatus.resolved);
    });
  });

  group('LoRa simulation UI', () {
    testWidgets('dashboard offers the simulation and the alert arrives', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(500, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final data = MockDataSet.currentDemo(referenceTimeUtc: now);
      final supervisor = data.users['supervisor-demo']!;
      final viewModel = DashboardViewModel(
        profile: supervisor,
        dependencies: depsFor(data),
        clock: () => now,
        freshnessTick: const Duration(hours: 1),
      )..start();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SupervisorDashboardPage(
              viewModel: viewModel,
              onSignOut: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(viewModel.canSimulateLoraAlert, isTrue);
      await tester.tap(find.text('Simulate LoRa alert'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Simulated LoRa gas alert'),
        findsOneWidget,
      );
      expect(
        viewModel.alerts.any((alert) => alert.transport == 'lora'),
        isTrue,
      );
      // Let the SnackBar's dismiss timer fire before the tree is disposed.
      await tester.pump(const Duration(seconds: 5));
      viewModel.dispose();
    });

    testWidgets('alert detail explains the LoRa fallback transport', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(500, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final data = MockDataSet.currentDemo(referenceTimeUtc: now);
      final repository = MockAlertRepository(data, clock: () => now);
      final alert = repository.simulateLoraAlert();
      final supervisor = data.users['supervisor-demo']!;

      await tester.pumpWidget(
        MaterialApp(
          home: AlertDetailScreen(
            profile: supervisor,
            alertId: alert.alertId,
            dependencies: depsFor(data, alerts: repository),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Received via LoRa fallback'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('MQ-7 raw ADC'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('MQ-7 raw ADC'), findsOneWidget);
    });
  });
}
