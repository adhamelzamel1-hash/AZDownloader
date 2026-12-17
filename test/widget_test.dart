import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_downloader_android/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methodChannel = MethodChannel('com.adham.playlist_downloader/backend');
  const eventChannel = EventChannel('com.adham.playlist_downloader/events');
  StreamController<Map<String, Object?>>? nativeEvents;
  Map<String, Object?> backendSnapshot = {};
  final methodCalls = <MethodCall>[];
  final sharedLinks = <String>[];

  setUp(() {
    backendSnapshot = {};
    methodCalls.clear();
    sharedLinks.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, (call) async {
          methodCalls.add(call);
          switch (call.method) {
            case 'initialize':
              return {'ready': true};
            case 'consumeSharedLink':
              return sharedLinks.isEmpty ? null : sharedLinks.removeAt(0);
            case 'savedFolder':
              return {
                'uri': 'content://tree/primary%3ADownload',
                'label': 'Download',
              };
            case 'snapshot':
              return backendSnapshot;
            default:
              return <String, Object?>{};
          }
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          eventChannel,
          MockStreamHandler.inline(
            onListen: (arguments, sink) {
              nativeEvents = StreamController<Map<String, Object?>>(sync: true);
              nativeEvents!.stream.listen(sink.success);
            },
            onCancel: (arguments) {
              nativeEvents?.close();
              nativeEvents = null;
            },
          ),
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(eventChannel, null);
  });

  testWidgets('shows the dark workflow and accepts a single-video event', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const PlaylistDownloaderApp());
    await tester.pumpAndSettle();

    expect(find.text('Playlist Downloader'), findsOneWidget);
    expect(find.text('VIDEO OR PLAYLIST'), findsOneWidget);
    expect(find.text('DOWNLOAD QUEUE'), findsOneWidget);
    expect(find.text('No video or playlist loaded'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.runAsync(() async {
      nativeEvents!.add({
        'type': 'preview_done',
        'data': {
          'playlist': {
            'playlist_id': 'l5OZu-IrXpw',
            'title': 'SINGULARITY - Painterly Space Adventure',
            'uploader': 'Blender',
            'kind': 'video',
            'videos': [
              {
                'video_id': 'l5OZu-IrXpw',
                'title': 'SINGULARITY - Painterly Space Adventure',
                'url': 'https://www.youtube.com/watch?v=l5OZu-IrXpw',
                'duration': 391,
              },
            ],
          },
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();

    expect(find.text('Download video'), findsOneWidget);
    expect(find.text('1 video  •  6:31'), findsOneWidget);
    expect(find.text('0 of 1 video complete'), findsOneWidget);
    expect(find.textContaining('Video 1 of 1'), findsNothing);

    await tester.tap(find.text('MP3'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Best available').last);
    await tester.pumpAndSettle();
    expect(find.text('128 kbps'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('restores active queue controls from a backend snapshot', (
    tester,
  ) async {
    backendSnapshot = {
      'running': true,
      'previewing': false,
      'playlist': {
        'playlist_id': 'l5OZu-IrXpw',
        'title': 'SINGULARITY - Painterly Space Adventure',
        'uploader': 'Blender',
        'kind': 'video',
        'videos': [
          {
            'video_id': 'l5OZu-IrXpw',
            'title': 'SINGULARITY - Painterly Space Adventure',
            'url': 'https://www.youtube.com/watch?v=l5OZu-IrXpw',
            'duration': 391,
          },
        ],
      },
      'items': [
        {
          'index': 1,
          'video': {
            'video_id': 'l5OZu-IrXpw',
            'title': 'SINGULARITY - Painterly Space Adventure',
            'url': 'https://www.youtube.com/watch?v=l5OZu-IrXpw',
            'duration': 391,
          },
          'status': 'active',
          'progress': 42.0,
          'phase': 'Downloading',
        },
      ],
    };

    await tester.pumpWidget(const PlaylistDownloaderApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('DOWNLOADING'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Open'), findsNothing);
    expect(find.text('SINGULARITY - Painterly Space Adventure'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('previews and queues another video while downloading', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Map<String, Object?> video(String id, String title) => {
      'video_id': id,
      'title': title,
      'url': 'https://www.youtube.com/watch?v=$id',
      'duration': 120,
    };
    Map<String, Object?> playlist(String id, String title) => {
      'playlist_id': id,
      'title': title,
      'uploader': 'Test',
      'kind': 'video',
      'videos': [video(id, title)],
    };
    Map<String, Object?> item(
      int index,
      String id,
      String title,
      String status,
    ) => {
      'index': index,
      'video': video(id, title),
      'status': status,
      'progress': status == 'active' ? 42.0 : 0.0,
      'phase': status == 'active' ? 'Downloading' : 'Waiting',
    };

    backendSnapshot = {
      'running': true,
      'previewing': false,
      'playlist': playlist('first', 'First video'),
      'items': [item(1, 'first', 'First video', 'active')],
    };

    await tester.pumpWidget(const PlaylistDownloaderApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isTrue);
    await tester.enterText(find.byType(TextField), 'https://youtu.be/second');
    await tester.tap(find.text('Preview'));
    await tester.pump();
    expect(
      methodCalls.where((call) => call.method == 'preview').single.arguments,
      {'value': 'https://youtu.be/second'},
    );

    await tester.runAsync(() async {
      nativeEvents!.add({
        'type': 'preview_done',
        'data': {'playlist': playlist('second', 'Second video')},
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.text('Will be added after the current download.'),
      findsOneWidget,
    );
    expect(find.text('Add to queue'), findsOneWidget);
    await tester.tap(find.text('Add to queue'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final startCall = methodCalls.singleWhere(
      (call) => call.method == 'startDownload',
    );
    final arguments = Map<String, Object?>.from(
      startCall.arguments as Map<Object?, Object?>,
    );
    expect(
      (arguments['playlist'] as Map<Object?, Object?>)['playlist_id'],
      'second',
    );

    await tester.runAsync(() async {
      nativeEvents!.add({
        'type': 'items_added',
        'data': {
          'items': [
            item(1, 'first', 'First video', 'active'),
            item(2, 'second', 'Second video', 'pending'),
          ],
          'total': 2,
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('0 of 2 videos complete'), findsOneWidget);
    expect(find.text('Second video'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shared YouTube link previews and starts downloading', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Map<String, Object?> playlist([
      String id = 'jNQXAC9IVRw',
      String title = 'Me at the zoo',
    ]) => {
      'playlist_id': id,
      'title': title,
      'uploader': 'jawed',
      'kind': 'video',
      'videos': [
        {
          'video_id': id,
          'title': title,
          'url': 'https://www.youtube.com/watch?v=$id',
          'duration': 19,
        },
      ],
    };

    Future<void> emitPreviewAndSettle([Map<String, Object?>? data]) async {
      await tester.runAsync(() async {
        nativeEvents!.add({
          'type': 'preview_done',
          'data': {'playlist': data ?? playlist()},
        });
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    sharedLinks.add('Me at the zoo https://youtu.be/jNQXAC9IVRw?si=abc123');
    await tester.pumpWidget(const PlaylistDownloaderApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(
      methodCalls.where((call) => call.method == 'preview').single.arguments,
      {'value': 'https://youtu.be/jNQXAC9IVRw?si=abc123'},
    );

    await emitPreviewAndSettle();

    var startCall = methodCalls.singleWhere(
      (call) => call.method == 'startDownload',
    );
    var arguments = Map<String, Object?>.from(
      startCall.arguments as Map<Object?, Object?>,
    );
    expect(
      (arguments['playlist'] as Map<Object?, Object?>)['playlist_id'],
      'jNQXAC9IVRw',
    );
    expect(arguments['format'], 'mp4');
    expect(arguments['quality'], 'Best available');
    expect(arguments['skip_existing'], true);

    sharedLinks.add('Another video https://www.youtube.com/watch?v=l5OZu-IrXpw');
    await tester.runAsync(() async {
      await TestDefaultBinaryMessengerBinding
          .instance
          .defaultBinaryMessenger
          .handlePlatformMessage(
            methodChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('sharedLink'),
            ),
            (_) {},
          );
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      methodCalls.where((call) => call.method == 'preview').last.arguments,
      {'value': 'https://www.youtube.com/watch?v=l5OZu-IrXpw'},
    );
    await emitPreviewAndSettle(playlist('l5OZu-IrXpw', 'Another video'));
    startCall = methodCalls.lastWhere((call) => call.method == 'startDownload');
    arguments = Map<String, Object?>.from(
      startCall.arguments as Map<Object?, Object?>,
    );
    expect(
      (arguments['playlist'] as Map<Object?, Object?>)['playlist_id'],
      'l5OZu-IrXpw',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('opens a completed download through the backend', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const outputUri = 'content://documents/video.mp4';
    backendSnapshot = {
      'running': false,
      'previewing': false,
      'playlist': {
        'playlist_id': 'l5OZu-IrXpw',
        'title': 'SINGULARITY - Painterly Space Adventure',
        'uploader': 'Blender',
        'kind': 'video',
        'videos': [
          {
            'video_id': 'l5OZu-IrXpw',
            'title': 'SINGULARITY - Painterly Space Adventure',
            'url': 'https://www.youtube.com/watch?v=l5OZu-IrXpw',
            'duration': 391,
          },
        ],
      },
      'items': [
        {
          'index': 1,
          'video': {
            'video_id': 'l5OZu-IrXpw',
            'title': 'SINGULARITY - Painterly Space Adventure',
            'url': 'https://www.youtube.com/watch?v=l5OZu-IrXpw',
            'duration': 391,
          },
          'status': 'completed',
          'progress': 100.0,
          'phase': 'Completed',
          'output_uri': outputUri,
        },
      ],
    };

    await tester.pumpWidget(const PlaylistDownloaderApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('COMPLETED'), findsOneWidget);
    expect(find.text('Open'), findsOneWidget);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    final openCall = methodCalls.singleWhere(
      (call) => call.method == 'openFile',
    );
    expect(openCall.arguments, {'uri': outputUri});
    expect(tester.takeException(), isNull);
  });
}
