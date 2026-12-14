import 'package:flutter/material.dart';

import 'alert_detail_screen.dart';
import 'application/dashboard_view_model.dart';
import 'application/gps_map_view_model.dart';
import 'domain/models.dart';
import 'presentation/alert_actions.dart';
import 'presentation/design_system/design_system.dart';
import 'presentation/formatters.dart';
import 'presentation/monitoring_state.dart';
import 'sensor_detail_screen.dart';

class SupervisorDashboardPage extends StatefulWidget {
  const SupervisorDashboardPage({
    super.key,
    required this.viewModel,
    required this.onSignOut,
    this.onLocate,
  });

  final DashboardViewModel viewModel;
  final VoidCallback onSignOut;

  /// Centres the GPS map on a position; the shell switches to the map tab.
  final ValueChanged<MapFocusRequest>? onLocate;

  @override
  State<SupervisorDashboardPage> createState() =>
      _SupervisorDashboardPageState();
}

enum _WorkerFilter { all, attention, safe, offline }

class _SupervisorDashboardPageState extends State<SupervisorDashboardPage> {
  _WorkerFilter _workerFilter = _WorkerFilter.all;
  String? _siteFilter;
  String _query = '';

  DashboardViewModel get viewModel => widget.viewModel;
  VoidCallback get onSignOut => widget.onSignOut;
  ValueChanged<MapFocusRequest>? get onLocate => widget.onLocate;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: viewModel,
      builder: (context, _) => SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(),
            Expanded(child: ContentSheet(child: _buildBody(context))),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final profile = viewModel.profile;
    return AppPageHeader(
      title: profile.displayName,
      titleSuffix: const RoleTag(label: 'Supervisor'),
      subtitle:
          'Site: ${profile.organizationName ?? 'Not assigned'} • ${viewModel.dataSourceLabel}',
      actions: [
        HeaderIconButton(
          icon: Icons.logout_rounded,
          tooltip: 'Sign out',
          onPressed: onSignOut,
        ),
      ],
      bottom: Align(
        alignment: Alignment.centerLeft,
        child: ConnectionIndicator(
          sourceLabel: viewModel.dataSourceLabel,
          connected: viewModel.backendConnected,
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (viewModel.loadState == MonitoringState.loading) {
      return const StateView(
        kind: StateViewKind.loading,
        title: 'Loading site data',
        message: 'Connecting to your assigned helmets…',
      );
    }
    if (viewModel.loadState == MonitoringState.permissionDenied ||
        viewModel.loadState == MonitoringState.backendError) {
      return MonitoringStatePanel(
        state: viewModel.loadState,
        title: viewModel.loadState == MonitoringState.permissionDenied
            ? 'Monitoring permission denied'
            : 'Monitoring backend unavailable',
        message: viewModel.errorMessage,
        onRetry: viewModel.retry,
      );
    }
    if (viewModel.helmets.isEmpty) {
      return const MonitoringStatePanel(
        state: MonitoringState.empty,
        title: 'No assigned helmets',
        message: 'No helmets are assigned to this supervisor.',
      );
    }

    final attention = _attentionAlerts();
    final filteredHelmets = _filteredHelmets();
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.xl,
      ),
      children: [
        if (viewModel.canSimulateLoraAlert) ...[
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.cell_tower_rounded,
                      size: AppSizes.iconMd,
                      color: AppColors.textPrimary,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        'LoRa fallback — simulation',
                        style: AppTypography.subtitle.copyWith(
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Demo only. Injects the alert record the site gateway '
                  'relay writes when a helmet\'s Wi-Fi is down, so the '
                  'LoRa alert flow can be exercised end to end before '
                  'the radio modules are fitted.',
                  style: AppTypography.caption.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                AppButton(
                  label: 'Simulate LoRa alert',
                  icon: Icons.sensors_rounded,
                  variant: AppButtonVariant.secondary,
                  onPressed: _simulateLoraAlert,
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
        ],
        if (attention.isNotEmpty) ...[
          SectionHeader(
            title: 'Act now',
            subtitle: 'Open alerts awaiting acknowledgement',
            trailing: StatusChip(
              status: SafetyStatus.critical,
              label: '${attention.length} open',
            ),
          ),
          for (final alert in attention)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: _AttentionTile(
                alert: alert,
                workerName: _workerFor(alert),
                onAcknowledge: () => confirmAndAcknowledgeAlert(
                  context,
                  viewModel: viewModel,
                  alertId: alert.alertId,
                ),
                onLocate: _locateAction(alert),
                onOpen: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => AlertDetailScreen(
                      profile: viewModel.profile,
                      alertId: alert.alertId,
                      dependencies: viewModel.dependencies,
                    ),
                  ),
                ),
              ),
            ),
          const SizedBox(height: AppSpacing.lg),
        ],
        _SiteOverview(viewModel: viewModel),
        const SizedBox(height: AppSpacing.md),
        _buildKpis(),
        const SizedBox(height: AppSpacing.lg),
        SectionHeader(
          title: 'Worker status',
          trailing: Text(
            '${filteredHelmets.length} shown',
            style: AppTypography.caption.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
        ),
        _workerFilters(),
        const SizedBox(height: AppSpacing.sm),
        if (filteredHelmets.isEmpty)
          const StateView(
            kind: StateViewKind.empty,
            title: 'No workers match',
            message: 'Adjust the status, site or helmet search filters.',
          )
        else
          AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (
                  var index = 0;
                  index < filteredHelmets.length;
                  index++
                ) ...[
                  _WorkerTile(
                    name: viewModel.workerNameFor(filteredHelmets[index]),
                    details:
                        '${viewModel.siteNameFor(filteredHelmets[index])} • ${filteredHelmets[index].zone ?? 'Zone unavailable'} • '
                        'Helmet #${filteredHelmets[index].helmetId}',
                    updated:
                        viewModel.lastUpdateFor(filteredHelmets[index]) == null
                        ? 'Never updated'
                        : 'Last update ${formatRelativeTime(viewModel.lastUpdateFor(filteredHelmets[index])!)}',
                    statusLabel: viewModel.stateLabelFor(
                      filteredHelmets[index],
                    ),
                    status: safetyStatusForMonitoringState(
                      viewModel.monitoringStateFor(filteredHelmets[index]),
                    ),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => SensorDetailScreen(
                          helmetId: filteredHelmets[index].helmetId,
                          workerName: viewModel.workerNameFor(
                            filteredHelmets[index],
                          ),
                          viewModel: viewModel,
                        ),
                      ),
                    ),
                  ),
                  if (index < filteredHelmets.length - 1) const Divider(),
                ],
              ],
            ),
          ),
        if (viewModel.alerts.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.lg),
          const SectionHeader(
            title: 'Recent activity',
            subtitle: 'Latest incident and acknowledgement changes',
          ),
          _RecentActivity(alerts: viewModel.alerts, workerFor: _workerFor),
        ],
      ],
    );
  }

  Widget _workerFilters() {
    final sites =
        viewModel.sortedHelmets.map(viewModel.siteNameFor).toSet().toList()
          ..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('worker-search'),
          onChanged: (value) => setState(() => _query = value.trim()),
          decoration: const InputDecoration(
            labelText: 'Search workers or helmets',
            prefixIcon: Icon(Icons.search_rounded),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              FilterMenu<_WorkerFilter>(
                label: 'Status',
                value: _workerFilter,
                entries: const [
                  (_WorkerFilter.all, 'All workers'),
                  (_WorkerFilter.attention, 'Needs attention'),
                  (_WorkerFilter.safe, 'Safe'),
                  (_WorkerFilter.offline, 'Offline or stale'),
                ],
                onSelected: (value) => setState(() => _workerFilter = value),
              ),
              const SizedBox(width: AppSpacing.sm),
              FilterMenu<String?>(
                label: 'Site',
                value: _siteFilter,
                entries: [
                  (null, 'All sites'),
                  for (final site in sites) (site, site),
                ],
                onSelected: (value) => setState(() => _siteFilter = value),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<Helmet> _filteredHelmets() => viewModel.sortedHelmets
      .where((helmet) {
        final status = safetyStatusForMonitoringState(
          viewModel.monitoringStateFor(helmet),
        );
        final statusMatches = switch (_workerFilter) {
          _WorkerFilter.all => true,
          _WorkerFilter.attention =>
            status == SafetyStatus.warning || status == SafetyStatus.critical,
          _WorkerFilter.safe => status == SafetyStatus.normal,
          _WorkerFilter.offline =>
            status == SafetyStatus.offline || status == SafetyStatus.stale,
        };
        final siteMatches =
            _siteFilter == null || viewModel.siteNameFor(helmet) == _siteFilter;
        final query = _query.toLowerCase();
        final queryMatches =
            query.isEmpty ||
            helmet.helmetId.toLowerCase().contains(query) ||
            viewModel.workerNameFor(helmet).toLowerCase().contains(query);
        return statusMatches && siteMatches && queryMatches;
      })
      .toList(growable: false);

  Widget _buildKpis() {
    final live = viewModel.statisticsAreLive;
    return ResponsiveTileGrid(
      minTileWidth: 150,
      children: [
        MetricTile(
          label: 'Workers Online',
          value: live ? '${viewModel.onlineHelmetCount}' : null,
          suffix: '/${viewModel.activeHelmets.length}',
          icon: Icons.wifi_tethering_rounded,
          status: SafetyStatus.normal,
        ),
        MetricTile(
          label: 'Active Alerts',
          value: live ? '${viewModel.activeAlertCount}' : null,
          icon: Icons.notification_important_outlined,
          status: live && viewModel.activeAlertCount > 0
              ? SafetyStatus.critical
              : null,
        ),
        MetricTile(
          label: 'Helmets Active',
          value: live ? '${viewModel.activeHelmets.length}' : null,
          icon: Icons.engineering_outlined,
        ),
        MetricTile(
          label: 'Low Battery',
          value: live ? '${viewModel.lowBatteryCount}' : null,
          icon: Icons.battery_alert_rounded,
          status: live && viewModel.lowBatteryCount > 0
              ? SafetyStatus.warning
              : null,
        ),
      ],
    );
  }

  void _simulateLoraAlert() {
    final alert = viewModel.simulateLoraAlert();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          alert == null
              ? 'LoRa simulation is only available in demo mode.'
              : 'Simulated LoRa ${alert.type.name} alert received via the '
                    'site gateway — helmet ${alert.helmetId}.',
        ),
      ),
    );
  }

  /// Unacknowledged, unresolved alerts — critical first, newest first, max 3.
  List<SafetyAlert> _attentionAlerts() {
    final open = viewModel.alerts
        .where(
          (alert) =>
              alert.status != AlertStatus.acknowledged &&
              alert.status != AlertStatus.resolved,
        )
        .toList();
    open.sort((a, b) {
      final aCritical = a.severity == SafetySeverity.critical ? 1 : 0;
      final bCritical = b.severity == SafetySeverity.critical ? 1 : 0;
      if (aCritical != bCritical) return bCritical.compareTo(aCritical);
      return b.serverReceivedAt.compareTo(a.serverReceivedAt);
    });
    return open.take(3).toList(growable: false);
  }

  VoidCallback? _locateAction(SafetyAlert alert) {
    final locate = onLocate;
    final location = alert.location;
    if (locate == null || location == null) return null;
    return () => locate(
      MapFocusRequest.worker(helmetId: alert.helmetId, location: location),
    );
  }

  String _workerFor(SafetyAlert alert) {
    for (final helmet in viewModel.helmets) {
      if (helmet.helmetId == alert.helmetId) {
        return viewModel.workerNameFor(helmet);
      }
    }
    return 'Unassigned';
  }
}

/// Live breakdown of every assigned helmet by safety state.
class _SiteOverview extends StatelessWidget {
  const _SiteOverview({required this.viewModel});

  final DashboardViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final counts = <SafetyStatus, int>{};
    for (final helmet in viewModel.helmets) {
      final status = safetyStatusForMonitoringState(
        viewModel.monitoringStateFor(helmet),
      );
      final bucket = switch (status) {
        SafetyStatus.normal => SafetyStatus.normal,
        SafetyStatus.warning || SafetyStatus.pending => SafetyStatus.warning,
        SafetyStatus.critical => SafetyStatus.critical,
        _ => SafetyStatus.offline,
      };
      counts[bucket] = (counts[bucket] ?? 0) + 1;
    }
    final total = viewModel.helmets.length;
    final normal = counts[SafetyStatus.normal] ?? 0;
    final warning = counts[SafetyStatus.warning] ?? 0;
    final atRisk = counts[SafetyStatus.critical] ?? 0;
    final silent = counts[SafetyStatus.offline] ?? 0;

    final headlineStatus = atRisk > 0
        ? SafetyStatus.critical
        : warning > 0
        ? SafetyStatus.warning
        : normal == total
        ? SafetyStatus.normal
        : SafetyStatus.offline;
    final headline = atRisk > 0
        ? '$atRisk ${atRisk == 1 ? 'worker' : 'workers'} at risk'
        : warning > 0
        ? '$warning ${warning == 1 ? 'worker needs' : 'workers need'} attention'
        : normal == total
        ? 'All workers within safe limits'
        : '$silent ${silent == 1 ? 'helmet is' : 'helmets are'} not reporting';
    final segments = [
      (SafetyStatus.normal, normal, 'Safe'),
      (SafetyStatus.warning, warning, 'Attention'),
      (SafetyStatus.critical, atRisk, 'At risk'),
      (SafetyStatus.offline, silent, 'No live data'),
    ];

    return AppCard(
      status: headlineStatus,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Site safety overview',
            style: AppTypography.label.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Icon(
                headlineStatus.icon,
                size: AppSizes.iconLg,
                color: headlineStatus.palette.strong,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    headline,
                    style: AppTypography.title.copyWith(
                      color: headlineStatus.palette.text,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          ExcludeSemantics(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: SizedBox(
                height: 12,
                child: Row(
                  children: [
                    for (final (status, count, _) in segments)
                      if (count > 0)
                        Expanded(
                          flex: count,
                          child: Container(
                            margin: const EdgeInsets.only(right: 2),
                            color: status.palette.strong,
                          ),
                        ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.sm,
            children: [
              for (final (status, count, label) in segments)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      status.icon,
                      size: AppSizes.iconSm,
                      color: status.palette.strong,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Text(
                      '$count $label',
                      style: AppTypography.caption.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AttentionTile extends StatelessWidget {
  const _AttentionTile({
    required this.alert,
    required this.workerName,
    required this.onOpen,
    required this.onAcknowledge,
    this.onLocate,
  });

  final SafetyAlert alert;
  final String workerName;
  final VoidCallback onOpen;
  final VoidCallback onAcknowledge;

  /// Null when the alert has no position or the map is not available.
  final VoidCallback? onLocate;

  @override
  Widget build(BuildContext context) {
    final status = safetyStatusForSeverity(alert.severity);
    return OneShotAttention(
      signal: alert.alertId,
      enabled: status == SafetyStatus.critical,
      child: AppCard(
        status: status,
        onTap: onOpen,
        semanticLabel:
            '${alertTypeLabel(alert.type)} alert for $workerName, ${status.label}. Open details',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconTile(icon: alertTypeIcon(alert.type), status: status),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${alertTypeLabel(alert.type)} — $workerName',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.bodyStrong.copyWith(
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        'Helmet ${alert.helmetId} • ${formatRelativeTime(alert.serverReceivedAt)}',
                        style: AppTypography.caption.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.textSecondary,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Expanded(
                  child: AppButton(
                    key: Key('attention-acknowledge-${alert.alertId}'),
                    label: 'Acknowledge',
                    icon: Icons.done_rounded,
                    onPressed: onAcknowledge,
                  ),
                ),
                if (onLocate != null) ...[
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: AppButton(
                      key: Key('attention-locate-${alert.alertId}'),
                      label: 'Locate',
                      icon: Icons.my_location_rounded,
                      variant: AppButtonVariant.secondary,
                      onPressed: onLocate,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _WorkerTile extends StatelessWidget {
  const _WorkerTile({
    required this.name,
    required this.details,
    required this.updated,
    required this.statusLabel,
    required this.status,
    required this.onTap,
  });

  final String name;
  final String details;
  final String updated;
  final String statusLabel;
  final SafetyStatus status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '$name, $statusLabel, $updated',
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          children: [
            InitialsAvatar(name: name, status: status),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.bodyStrong.copyWith(
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    details,
                    style: AppTypography.caption.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    updated,
                    style: AppTypography.caption.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  StatusChip(status: status, label: statusLabel),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            const Icon(
              Icons.chevron_right_rounded,
              color: AppColors.textSecondary,
            ),
          ],
        ),
      ),
    ),
  );
}

class _RecentActivity extends StatelessWidget {
  const _RecentActivity({required this.alerts, required this.workerFor});

  final List<SafetyAlert> alerts;
  final String Function(SafetyAlert alert) workerFor;

  @override
  Widget build(BuildContext context) {
    final recent = [...alerts]
      ..sort((a, b) => b.serverReceivedAt.compareTo(a.serverReceivedAt));
    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (var index = 0; index < recent.take(5).length; index++) ...[
            _ActivityRow(
              alert: recent[index],
              workerName: workerFor(recent[index]),
            ),
            if (index < recent.take(5).length - 1) const Divider(),
          ],
        ],
      ),
    );
  }
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({required this.alert, required this.workerName});

  final SafetyAlert alert;
  final String workerName;

  @override
  Widget build(BuildContext context) {
    final status = safetyStatusForSeverity(alert.severity);
    final lifecycle = switch (alert.status) {
      AlertStatus.acknowledged => 'Acknowledged',
      AlertStatus.resolved => 'Resolved',
      AlertStatus.viewed => 'Viewed',
      AlertStatus.delivered => 'Delivered',
      AlertStatus.created => 'Detected',
    };
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            status.icon,
            size: AppSizes.iconMd,
            color: status.palette.strong,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$lifecycle · ${alertTypeLabel(alert.type)}',
                  style: AppTypography.bodyStrong,
                ),
                Text(
                  '$workerName · Helmet ${alert.helmetId}',
                  style: AppTypography.caption.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          Text(
            formatRelativeTime(alert.serverReceivedAt),
            style: AppTypography.caption.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
