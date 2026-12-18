import 'dart:async';
import 'dart:io';

import 'package:app_management_center/app/models/remote_control.dart';
import 'package:app_management_center/app/modules/arf/catalog.dart';
import 'package:app_management_center/app/modules/arf/host.dart';
import 'package:app_management_center/app/modules/arf/mobile.dart';
import 'package:app_management_center/app/services/release_runner_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final apps = [
    ArfApp('/demo', 'Demo', package: 'demo', bundle: 'demo.ios'),
    ArfApp('/copy', 'Copy', package: 'demo'),
    ArfApp('/other', 'Other', bundle: 'other.ios'),
  ];
  late Directory dir;
  late ArfHost host;
  late RemoteControlSettings settings;
  late List<List<String>> groups;
  late bool failing;
  Stream<ArfData> execute(ArfData input) async* {
    if (input['action'] == 'storeStatus') {
      yield {
        'store': input['platform'] == 'ios'
            ? {
                'versions': [
                  {
                    'version': '1.2.0',
                    'state': 'WAITING_FOR_REVIEW',
                    'buildNumber': '3',
                  },
                ],
                'builds': [
                  {
                    'id': 'apple-id',
                    'version': '1.2.1',
                    'number': '4',
                    'state': 'VALID',
                  },
                  {
                    'id': 'pending-id',
                    'version': '1.2.1',
                    'number': '5',
                    'state': 'PROCESSING',
                    'issue': 'Đang xử lý',
                  },
                ],
              }
            : {
                'tracks': [
                  {
                    'track': 'production',
                    'releases': [
                      {
                        'name': '1.2.1',
                        'state': 'RELEASE_LIFECYCLE_STATE_IN_REVIEW',
                        'codes': [4],
                      },
                    ],
                  },
                ],
              },
      };
      return;
    }
    if (input['action'] == 'appleSubmit') {
      expect(input['buildId'], 'apple-id');
      expect(input['version'], '1.2.1');
      expect(input['number'], '4');
      groups.add(['appleSubmit']);
      yield {
        'store': {
          'version': '1.2.1',
          'number': '4',
          'state': 'WAITING_FOR_REVIEW',
        },
      };
      return;
    }
    if (input['action'] == 'gitInspect') {
      yield {
        'git': {
          'fingerprint': 'local',
          'branch': 'feature/demo',
          'head': 'ab12cd34',
          'mainHead': 'abcdef12',
          'remoteHead': 'ab12cd34',
          'ahead': 3,
          'canPr': true,
          'files': [
            {'file': 'lib/main.dart', 'selectable': true, 'status': 'M'},
            {'file': '.env', 'selectable': false, 'status': '??'},
          ],
        },
      };
      return;
    }
    if (input['action'] == 'gitApply') {
      expect(input['fingerprint'], 'local');
      groups.add([input['operation']]);
      yield {
        'steps': ['Đang ở main'],
      };
      return;
    }
    if (input['action'] == 'preview') {
      yield {
        'preview': {
          'local': '1.2.0+3',
          'next': '1.2.1+4',
          'live': '1.2.0',
          'flight': '1.2.0+3',
          'checkedAt': DateTime.now().toUtc().toIso8601String(),
          'fingerprint': 'internal',
          'locks': [input['package'] ?? input['bundle']],
          'branch': 'main',
          'head': 'deadbeef123',
          'dirty': 1,
          'play': {'internal': 3, 'production': 2},
          'groups': ['iOS'],
          'problems': [],
        },
      };
      return;
    }
    final jobs = (input['jobs'] as List).cast<ArfData>();
    groups.add(jobs.map((j) => j['name'] as String).toList());
    for (final job in jobs) {
      yield {
        'id': job['id'],
        'status': failing ? 'failed' : 'done',
        'step': 'Upload',
        'error': failing ? 'Mất mạng' : null,
      };
    }
  }

  ArfHost open() => ArfHost(
    storage: File.fromUri(dir.uri.resolve('jobs.json')),
    catalog: () => apps,
    settings: () => settings,
    runner: ReleaseRunnerService(),
    execute: execute,
  );
  Future<ArfData> send(Map<String, Object?> data) => host.handle('owner', data);
  Future<List> history() async => (await send({'action': 'history'}))['jobs'];
  Future<List<String>> preview() async => [
    for (final app in apps)
      (await send({
            'action': 'preview',
            'appId': app.id,
            'platform': app.platform,
          }))['id']
          as String,
  ];
  Future<ArfData> enqueue(
    List<String> ids, {
    String mode = 'build',
    bool confirmed = false,
    int width = 2,
  }) => send({
    'action': 'enqueue',
    'batchId': 'one',
    'mode': mode,
    'confirmProduction': confirmed,
    'previews': ids,
    'parallel': width,
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('arf-test');
    settings = const RemoteControlSettings(enabled: true, allowArf: true);
    failing = false;
    groups = [];
    host = open();
  });
  tearDown(() {
    host.stop();
    dir.deleteSync(recursive: true);
  });

  test(
    'read actual launcher name while preserving a custom AMC label',
    () async {
      final main = Directory('${dir.path}/android/app/src/main');
      final strings = File('${main.path}/res/values/strings.xml')
        ..createSync(recursive: true);
      strings.writeAsStringSync(
        '<resources><string name="app_name">My &amp; Team</string></resources>',
      );
      File('${main.path}/AndroidManifest.xml').writeAsStringSync(
        '<manifest xmlns:android="http://schemas.android.com/apk/res/android">'
        '<application android:label="@string/app_name"/></manifest>',
      );
      final folder = dir.uri.pathSegments.where((s) => s.isNotEmpty).last;
      expect(await ArfApp(dir.path, folder, package: 'a').title(), 'My & Team');
      expect(await ArfApp(dir.path, 'Custom', package: 'a').title(), 'Custom');
    },
  );

  test(
    'cannot use another device preview or reuse a consumed preview',
    () async {
      final ids = await preview();
      final payload = {
        'action': 'enqueue',
        'mode': 'test',
        'batchId': 'b',
        'parallel': 1,
        'previews': ids,
      };
      await expectLater(host.handle('stranger', payload), throwsStateError);
      await enqueue(ids);
      await expectLater(send(payload), throwsStateError);
      expect(await history(), hasLength(ids.length));
    },
  );

  test(
    'serialize shared store ID and restore queued jobs after restart',
    () async {
      final ids = await preview();
      await enqueue(ids);
      await enqueue(ids);
      host = open();
      await host.drain();
      expect(groups, [
        ['Demo', 'Other'],
      ]);
      await host.drain();
      expect(groups.last, ['Copy']);
      expect(
        (await history()).map((j) => j['version']),
        everyElement('1.2.0+3'),
      );
      expect(
        (await host.handle('other', {'action': 'history'}))['jobs'],
        isEmpty,
      );
    },
  );
  test(
    'production needs opt-in and confirmation, rechecked at execution',
    () async {
      final ids = await preview();
      await expectLater(
        enqueue(ids, mode: 'production', confirmed: true),
        throwsStateError,
      );
      settings = settings.copyWith(
        productionApps: apps.map((a) => a.id).toList(),
      );
      await expectLater(enqueue(ids, mode: 'production'), throwsStateError);
      expect(await history(), isEmpty);
      await enqueue(ids, mode: 'production', confirmed: true);
      settings = settings.copyWith(productionApps: []);
      await host.drain();
      expect(groups, isEmpty);
      expect(
        (await history()).where((j) => j['status'] == 'failed'),
        hasLength(2),
      );
    },
  );
  test(
    'serial runs, cancel waiting and retry only one failed attempt',
    () async {
      await enqueue(await preview(), width: 1);
      final pending = (await history()).first;
      await send({
        'action': 'cancel',
        'jobId': pending['id'],
        'attempt': pending['attempt'],
      });
      failing = true;
      await host.drain();
      final failed = (await history()).last;
      failing = false;
      final retry = {
        'action': 'retry',
        'jobId': failed['id'],
        'attempt': failed['attempt'],
      };
      await send(retry);
      await expectLater(send(retry), throwsStateError);
      await host.drain();
      await host.drain();
      expect(groups, [
        ['Demo'],
        ['Demo'],
        ['Copy'],
      ]);
      expect((await history()).first['status'], 'canceled');
    },
  );

  test(
    'Git reviews are granted per app, bound to a phone, confirmed and consumed once',
    () async {
      final request = {'action': 'gitInspect', 'appId': apps.first.id};
      await expectLater(send(request), throwsStateError);
      settings = settings.copyWith(gitApps: [apps.first.id]);
      final p = await preview();
      final review = await send(request);
      final action = {
        'action': 'gitApply',
        'operation': 'merge',
        'previewId': review['previewId'],
        'confirmGit': true,
        'files': [0],
        'stash': true,
      };
      await expectLater(host.handle('other', action), throwsStateError);
      await expectLater(
        send({
          ...action,
          'files': [1],
        }),
        throwsStateError,
      );
      await expectLater(
        send({...action, 'confirmGit': false}),
        throwsStateError,
      );
      settings = settings.copyWith(gitApps: []);
      await expectLater(send(action), throwsStateError);
      settings = settings.copyWith(gitApps: [apps.first.id]);
      await send(action);
      await expectLater(send(action), throwsStateError);
      await expectLater(enqueue(p), throwsStateError);
      expect(groups, [
        ['merge'],
      ]);
    },
  );

  test(
    'local history opens existing build logs without exposing them to the phone',
    () async {
      Stream<ArfData> run(ArfData input) async* {
        if (input['action'] == 'doctor') {
          yield {'missing': [], 'runsDir': dir.path};
        } else {
          yield* execute(input);
        }
      }

      final storage = File.fromUri(dir.uri.resolve('jobs.json'));
      final runner = ReleaseRunnerService();
      ArfHost restore() => ArfHost(
        storage: storage,
        settings: () => settings,
        catalog: () => apps,
        runner: runner,
        execute: run,
      );
      host = restore();
      final ids = await preview();
      await enqueue([ids.first]);
      failing = true;
      await host.drain();
      expect(
        runner.logLines.any((line) => line.contains('Xem Log AMC Remote')),
        true,
      );
      final job = (await history()).single as ArfData;
      final id = job['id'] as String;
      final log = File.fromUri(dir.uri.resolve('mobile/$id/log.txt'))
        ..createSync(recursive: true)
        ..writeAsStringSync('Kotlin: Unresolved reference');
      expect(
        (await history()).single.toString(),
        isNot(contains('Unresolved reference')),
      );
      host = restore();
      expect((await host.localRuns()).single['status'], 'failed');
      final detail = await host.readLocalLog(id);
      expect(detail.file?.path, log.path);
      expect(detail.text, 'Kotlin: Unresolved reference');
      expect(
        runner.logLines.join('\n'),
        isNot(contains('Unresolved reference')),
      );
    },
  );

  testWidgets('Mac reports progress without polling from the phone', (
    tester,
  ) async {
    final pushed = <ArfData>[];
    final release = StreamController<ArfData>();
    late String jobId;
    host = ArfHost(
      storage: File.fromUri(dir.uri.resolve('notify.json')),
      settings: () => settings,
      catalog: () => apps,
      runner: ReleaseRunnerService(),
      pushProgress: (update) async => pushed.add(update),
      execute: (input) {
        if (input['action'] != 'run') return execute(input);
        jobId = (input['jobs'] as List).single['id'];
        return release.stream;
      },
    );
    final ids = await preview();
    await enqueue([ids.first]);
    await tester.pump(const Duration(seconds: 2));
    expect(pushed.single['status'], 'queued');
    final drain = host.drain();
    await tester.pump();
    release.add({'id': jobId, 'status': 'running', 'step': 'Build AAB'});
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(pushed.last['detail'], 'Build AAB');
    release.add({'id': jobId, 'status': 'done'});
    await release.close();
    await drain;
    await tester.pump(const Duration(seconds: 2));
    expect(pushed.map((p) => p['status']), ['queued', 'running', 'done']);
    expect(pushed.last['finished'], 1);
    expect(
      pushed.every((p) => p['batchId'] == 'one' && p['deviceId'] == 'owner'),
      true,
    );
  });

  test(
    'Apple review choice binds the build to its phone and requires active Production permission',
    () async {
      final query = {
        'action': 'storeStatus',
        'appId': apps.first.id,
        'platform': 'ios',
      };
      final locked = await send(query);
      expect((locked['builds'] as List).first['reviewId'], isNull);
      settings = settings.copyWith(productionApps: [apps.first.id]);
      final checked = await send(query);
      final builds = checked['builds'] as List;
      expect(builds.first['id'], isNull);
      expect(builds.last['reviewId'], isNull);
      final request = {
        'action': 'appleSubmit',
        'reviewId': builds.first['reviewId'],
        'confirmProduction': true,
        'version': 'untrusted',
        'number': 'untrusted',
      };
      await expectLater(host.handle('other', request), throwsStateError);
      await expectLater(
        send({...request, 'confirmProduction': false}),
        throwsStateError,
      );
      settings = settings.copyWith(productionApps: []);
      await expectLater(send(request), throwsStateError);
      settings = settings.copyWith(productionApps: [apps.first.id]);
      expect((await send(request))['state'], 'WAITING_FOR_REVIEW');
      await expectLater(send(request), throwsStateError);
      expect(groups, [
        ['appleSubmit'],
      ]);
    },
  );

  testWidgets(
    'store screen switches platforms and submits only after confirmation',
    (tester) async {
      settings = settings.copyWith(productionApps: [apps.first.id]);
      await tester.pumpWidget(
        MaterialApp(
          home: ArfMobile(
            host: 'mac-mini',
            deviceId: 'phone',
            online: true,
            send: (query) async => query['action'] == 'catalog'
                ? {
                    'apps': [
                      {
                        'id': apps.first.id,
                        'name': 'Demo',
                        'platform': 'both',
                        'production': true,
                      },
                    ],
                  }
                : send(query),
            unlink: () async {},
            settings: const SizedBox(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        await tester.tap(find.text(label).first);
        await tester.pumpAndSettle();
      }

      await tap('Demo');
      await tap('Trạng thái trên store');
      expect(find.text('Gửi Apple duyệt'), findsOneWidget);
      await tap('CH Play');
      expect(find.textContaining('Google đang duyệt'), findsOneWidget);
      await tap('App Store');
      await tap('Gửi Apple duyệt');
      expect(find.text('Gửi Apple duyệt?'), findsOneWidget);
      expect(groups, isEmpty);
      await tester.tap(find.widgetWithText(FilledButton, 'Gửi Apple duyệt'));
      await tester.pumpAndSettle();
      expect(groups, [
        ['appleSubmit'],
      ]);
      expect(find.text('1.2.1+4 · Chờ Apple duyệt'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'phone selects files, preserves remaining edits and confirms merge',
    (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      settings = settings.copyWith(gitApps: [apps.first.id]);
      Future<ArfData> call(Map<String, Object?> input) async {
        if (input['action'] == 'catalog') {
          return {
            'apps': [
              {
                'id': apps.first.id,
                'name': 'Demo',
                'platform': 'both',
                'gitEnabled': true,
              },
            ],
          };
        }
        return send(input);
      }

      await tester.pumpWidget(
        MaterialApp(
          home: ArfMobile(
            host: 'mac-mini',
            deviceId: 'phone',
            online: true,
            send: call,
            unlink: () async {},
            settings: const SizedBox(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String text) async {
        final f = find.text(text).first;
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap('Demo');
      await tap('Git');
      await tap('Tự commit · 0/2 file');
      await tap('lib/main.dart');
      await tap('Cất 1 file còn lại khi đổi nhánh');
      await tap('Commit, merge và push main');
      expect(groups, isEmpty);
      await tap('Merge và push main');
      expect(groups, [
        ['merge'],
      ]);
      await tap('Kiểm tra lại phiên bản');
      expect(find.text('Build và upload'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'multi-app test defaults and production review on a narrow phone',
    (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      settings = settings.copyWith(
        productionApps: apps.map((a) => a.id).toList(),
      );
      Future<ArfData> call(Map<String, Object?> input) async {
        if (input['action'] == 'catalog') {
          return {
            'apps': [
              for (final app in apps)
                {
                  'id': app.id,
                  'name': app.name,
                  'platform': app.platform,
                  'production': true,
                },
            ],
          };
        }
        return send(input);
      }

      await tester.pumpWidget(
        MaterialApp(
          home: ArfMobile(
            host: 'mac-mini',
            deviceId: 'phone',
            online: true,
            send: call,
            unlink: () async {},
            settings: const SizedBox(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String text) async {
        await tester.tap(find.text(text).first);
        await tester.pumpAndSettle();
      }

      await tap('Chọn nhiều');
      await tap('Demo');
      await tap('Other');
      await tap('Tiếp tục (2)');
      await tap('Song song 2 app');
      await tap('Kiểm tra phiên bản');
      expect(find.text('Build và upload'), findsOneWidget);
      await tap('Production');
      await tap('Xác nhận Production');
      expect(await history(), isEmpty);
      await tap('Phát hành Production');
      expect(await history(), hasLength(2));
      expect((await history()).first['version'], '1.2.1+4');
      expect(find.textContaining('Demo · 1.2.1+4'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
