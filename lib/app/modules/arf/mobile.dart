import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:get/get.dart' show Get, Inst;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/app_lock.dart';
import '../../services/app_lock_service.dart';
import 'catalog.dart';

part 'review.dart';
part 'git_view.dart';
part 'store_view.dart';

typedef ArfSend = Future<ArfData> Function(Map<String, Object?> payload);

const _modes = {
  'build': 'Chỉ build',
  'test': 'Thử nghiệm',
  'production': 'Production',
};
const _targets = {'android': 'CH Play', 'ios': 'App Store', 'both': 'Cả hai'};
const _states = {
  'queued': 'Đang chờ',
  'running': 'Đang chạy',
  'failed': 'Có lỗi',
  'processing': 'Apple đang xử lý',
  'review': 'Đang duyệt',
  'done': 'Hoàn tất',
  'canceled': 'Đã hủy',
};

String _time(Object? raw) {
  final date = DateTime.tryParse('$raw')?.toLocal();
  if (date == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(date.day)}/${two(date.month)} · ${two(date.hour)}:${two(date.minute)}';
}

String _dest(String platform, String mode) {
  final android = switch (mode) {
    'build' => 'AAB',
    'test' => 'Internal',
    _ => 'CH Play 100%',
  };
  final ios = switch (mode) {
    'build' => 'IPA',
    'test' => 'TestFlight',
    _ => 'App Store · tự phát hành sau duyệt',
  };
  return [
    if (platform != 'ios') android,
    if (platform != 'android') ios,
  ].join(' + ');
}

Future<bool> _verifyProduction() async {
  if (!Get.isRegistered<AppLockService>()) return true;
  return Get.find<AppLockService>().confirmSensitiveAction(
    AppLockReason.production,
  );
}

class ArfMobile extends StatefulWidget {
  const ArfMobile({
    super.key,
    required this.host,
    required this.deviceId,
    required this.send,
    required this.online,
    required this.unlink,
    required this.settings,
    this.cleaner,
    this.notifications,
  });
  final String host, deviceId;
  final bool online;
  final ArfSend send;
  final Future<void> Function() unlink;
  final Widget settings;
  final Widget? cleaner;
  final Widget? notifications;

  @override
  State<ArfMobile> createState() => _ArfMobileState();
}

class _ArfMobileState extends State<ArfMobile> with WidgetsBindingObserver {
  List<ArfData> apps = [], jobs = [];
  final selected = <String>{};
  int tab = 0;
  bool picking = false;
  bool loading = false;
  bool stale = true;
  bool foreground = true;
  String? error;
  Timer? timer;
  String get cache => 'arf.cache.${widget.deviceId}';
  bool get active => jobs.any(
    (job) => ['queued', 'running', 'processing'].contains(job['status']),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_restore());
    timer = Timer.periodic(const Duration(seconds: 5), (timer) {
      if (foreground &&
          widget.online &&
          (active || stale || (tab == 1 && timer.tick % 6 == 0))) {
        unawaited(refresh(catalog: stale));
      }
    });
  }

  @override
  void didUpdateWidget(ArfMobile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.online && widget.online) unawaited(refresh());
    if (!widget.online) stale = true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground) unawaited(refresh());
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  List<ArfData> rows(ArfData data, String key) =>
      (data[key] as List).cast<ArfData>();

  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final value = prefs.getString(cache);
    if (value != null && stale) {
      try {
        final data = jsonDecode(value) as ArfData;
        setState(() {
          apps = rows(data, 'apps');
          jobs = rows(data, 'jobs');
        });
      } catch (_) {
        await prefs.remove(cache);
      }
    }
    if (mounted) await refresh();
  }

  Future<void> refresh({bool catalog = true}) async {
    if (loading || !widget.online) return;
    setState(() => loading = true);
    try {
      final updated = catalog
          ? rows(await widget.send({'action': 'catalog'}), 'apps')
          : apps;
      final history = rows(await widget.send({'action': 'history'}), 'jobs');
      if (!mounted) return;
      setState(() {
        apps = updated;
        jobs = history;
        error = null;
        stale = !widget.online;
        selected.retainAll(apps.map((app) => app['id'] as String));
      });
      final prefs = await SharedPreferences.getInstance();
      if (mounted) {
        await prefs.setString(cache, jsonEncode({'apps': apps, 'jobs': jobs}));
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = e.toString();
          stale = true;
        });
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void _toggle(String id) => setState(() {
    picking = true;
    if (!selected.add(id)) selected.remove(id);
  });

  Future<void> review(List<ArfData> chosen) async {
    final sent = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _Review(apps: chosen, send: widget.send),
      ),
    );
    if (!mounted || sent != true) return;
    setState(() {
      picking = false;
      selected.clear();
      tab = 1;
    });
    await refresh(catalog: false);
  }

  Future<void> changeJob(ArfData job, String action) async {
    final production = action == 'retry' && job['mode'] == 'production';
    if (production) {
      final confirmed = await _confirm(
        context,
        'Thử lại Production?',
        "${job['name']} · ${job['version']}\n${_dest(job['platform'], job['mode'])}\n${job['step'] ?? ''}",
        'Thử lại Production',
      );
      if (!confirmed || !await _verifyProduction()) return;
    }
    if (!mounted) return;
    try {
      await widget.send({
        'action': action,
        'jobId': job['id'],
        'attempt': job['attempt'],
        'confirmProduction': production,
      });
      if (mounted) await refresh(catalog: false);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  Future<void> _unlink() async {
    if (!await _confirm(context, 'Bỏ liên kết?', widget.host, 'Bỏ liên kết')) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    await prefs.remove(cache);
    await widget.unlink();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final online = widget.online && !stale;
    final count = jobs
        .where((j) => ['running', 'queued'].contains(j['status']))
        .length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('AMC Remote'),
        actions: [
          if (widget.cleaner != null) widget.cleaner!,
          if (widget.notifications != null) widget.notifications!,
          widget.settings,
          IconButton(
            tooltip: 'Bỏ liên kết',
            onPressed: _unlink,
            icon: const Icon(Icons.link_off),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 8, 4),
              child: Row(
                children: [
                  Icon(
                    Icons.circle,
                    size: 9,
                    color: online ? Colors.teal : colors.outline,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      "${widget.host} · ${online
                          ? 'Online'
                          : widget.online
                          ? 'Đang đồng bộ'
                          : 'Offline'}",
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Làm mới',
                    onPressed: widget.online && !loading ? refresh : null,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
            ),
            if (loading && stale) const LinearProgressIndicator(),
            if (error != null || (!online && apps.isNotEmpty))
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 6,
                ),
                child: Text(
                  error ?? 'Dữ liệu đã lưu trên điện thoại',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            if (tab == 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 12, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        picking ? 'Đã chọn ${selected.length}' : 'Ứng dụng',
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: online
                          ? () => setState(() {
                              picking = !picking;
                              selected.clear();
                            })
                          : null,
                      child: Text(picking ? 'Hủy' : 'Chọn nhiều'),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: refresh,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                  children: [
                    if (tab == 0) ...[
                      if (apps.isEmpty && !loading)
                        _Empty(
                          icon: Icons.apps,
                          text: online
                              ? 'Thêm ứng dụng vào AMC trên Mac.'
                              : 'Đang chờ Mac kết nối.',
                        ),
                      for (final app in apps) _appCard(app, online),
                    ] else ...[
                      if (jobs.isEmpty)
                        _Empty(
                          icon: Icons.history,
                          text: 'Chưa có lần chạy nào.',
                        ),
                      for (final job in jobs) _jobCard(job, online),
                    ],
                  ],
                ),
              ),
            ),
            if (picking && tab == 0)
              Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: !online || selected.isEmpty
                        ? null
                        : () => review(
                            apps
                                .where((app) => selected.contains(app['id']))
                                .toList(),
                          ),
                    child: Text('Tiếp tục (${selected.length})'),
                  ),
                ),
              ),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        indicatorColor: colors.primary.withValues(alpha: 0.20),
        selectedIndex: tab,
        onDestinationSelected: (i) {
          setState(() => tab = i);
          if (i == 1) unawaited(refresh(catalog: false));
        },
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.apps_rounded),
            selectedIcon: Icon(Icons.apps_rounded, color: colors.primary),
            label: 'Ứng dụng',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: count > 0,
              label: Text('$count'),
              child: Icon(
                Icons.history,
                color: tab == 1 ? colors.primary : null,
              ),
            ),
            label: 'Lịch sử',
          ),
        ],
      ),
    );
  }

  Widget _appCard(ArfData app, bool online) {
    final last = jobs.where((job) => job['appId'] == app['id']).firstOrNull;
    final chosen = selected.contains(app['id']);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      color: chosen ? Theme.of(context).colorScheme.secondaryContainer : null,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(vertical: 8, horizontal: 14),
        leading: _Icon(app),
        title: Text(
          app['name'],
          style: const TextStyle(fontWeight: FontWeight.w600),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          [
            app['platform'] == 'both'
                ? 'CH Play + App Store'
                : _targets[app['platform']]!,
            if (last != null) "${last['version']} · ${_states[last['status']]}",
          ].join('\n'),
        ),
        trailing: Icon(
          picking
              ? (chosen ? Icons.check_circle : Icons.radio_button_unchecked)
              : Icons.chevron_right,
        ),
        onLongPress: online ? () => _toggle(app['id']) : null,
        onTap: !online
            ? null
            : () => picking ? _toggle(app['id']) : review([app]),
      ),
    );
  }

  Widget _jobCard(ArfData job, bool online) {
    final status = job['status'];
    final failed = status == 'failed';
    final queued = status == 'queued';
    final running = status == 'running';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ExpansionTile(
        leading: running
            ? const SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(switch (status) {
                'done' => Icons.check_circle_outline,
                'failed' => Icons.error_outline,
                'canceled' => Icons.block,
                _ => Icons.schedule,
              }, color: failed ? Theme.of(context).colorScheme.error : null),
        title: Text("${job['name']} · ${job['version']}"),
        subtitle: Text(
          "${_modes[job['mode']]} · ${running ? job['step'] ?? 'Bắt đầu' : _states[status]}\n${_time(job['createdAt'])}",
        ),
        expandedAlignment: Alignment.centerLeft,
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_dest(job['platform'], job['mode'])),
              if (job['uploadOnly'] == true)
                const Text('Chỉ upload TestFlight'),
              for (final key in ['android', 'ios', 'git', 'sha'])
                if (job[key] != null) Text('${job[key]}'),
              if (job['mode'] != 'build' && online)
                TextButton.icon(
                  icon: const Icon(Icons.fact_check_outlined),
                  label: const Text('Trạng thái trên store'),
                  onPressed: () {
                    final app = apps
                        .where((a) => a['id'] == job['appId'])
                        .firstOrNull;
                    if (app == null) return;
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => _StoreReviewView(
                          app: app,
                          send: widget.send,
                          initialPlatform: job['platform'] == 'android'
                              ? 'android'
                              : 'ios',
                          initialVersion: (job['version'] as String?)
                              ?.split('+')
                              .first,
                        ),
                      ),
                    );
                  },
                ),
              if (job['artifacts'] != null)
                Text("Trên Mac · ${job['artifacts'].join(' · ')}"),
              SelectableText(
                "runs/mobile/${job['id']}",
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (job['log'] != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    (job['log'] as List).join('\n'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              if (failed)
                Text(
                  job['error'] ?? 'Bước bị lỗi',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (queued || failed)
                OutlinedButton(
                  onPressed: online
                      ? () => changeJob(job, queued ? 'cancel' : 'retry')
                      : null,
                  child: Text(queued ? 'Hủy tác vụ' : 'Thử lại bước lỗi'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Icon extends StatefulWidget {
  const _Icon(this.app);
  final ArfData app;

  @override
  State<_Icon> createState() => _IconState();
}

class _IconState extends State<_Icon> {
  String? _encoded;
  MemoryImage? _image;

  @override
  Widget build(BuildContext context) {
    final data = widget.app['icon'] as String?;
    if (_encoded != data) {
      _encoded = data;
      try {
        _image = data == null ? null : MemoryImage(base64Decode(data));
      } on FormatException {
        _image = null;
      }
    }
    final name = widget.app['name'] as String;
    final fallback = CircleAvatar(
      radius: 23,
      child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase()),
    );
    final provider = _image;
    if (provider == null) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(11),
      child: Image(
        image: provider,
        width: 46,
        height: 46,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.text});
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 96),
    child: Column(
      children: [Icon(icon, size: 42), const SizedBox(height: 12), Text(text)],
    ),
  );
}

Future<bool> _confirm(
  BuildContext context,
  String title,
  String message,
  String button,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(button),
          ),
        ],
      ),
    ) ??
    false;
