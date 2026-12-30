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
  Completer<void>? initializeGate;

  setUp(() {
    backendSnapshot = {};
    methodCalls.clear();
    sharedLinks.clear();
    initializeGate = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, (call) async {
          methodCalls.add(call);
          switch (call.method) {
            case 'initialize':
              final gate = initializeGate;
              if (gate != null) await gate.future;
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

  testWidgets('shared YouTube link starts downloading straight away', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    sharedLinks.add('Me at the zoo https://youtu.be/jNQXAC9IVRw?si=abc123');
    await tester.pumpWidget(const PlaylistDownloaderApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(methodCalls.where((call) => call.method == 'preview'), isEmpty);
    var startCall = methodCalls.singleWhere(
      (call) => call.method == 'startDownloadUrl',
    );
    var arguments = Map<String, Object?>.from(
      startCall.arguments as Map<Object?, Object?>,
    );
    expect(arguments['url'], 'https://youtu.be/jNQXAC9IVRw?si=abc123');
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

    startCall = methodCalls.lastWhere(
      (call) => call.method == 'startDownloadUrl',
    );
    arguments = Map<String, Object?>.from(
      startCall.arguments as Map<Object?, Object?>,
    );
    expect(arguments['url'], 'https://www.youtube.com/watch?v=l5OZu-IrXpw');
    expect(arguments['format'], 'mp4');
    expect(arguments['quality'], 'Best available');
    expect(arguments['skip_existing'], true);
    expect(methodCalls.where((call) => call.method == 'preview'), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shared TikTok link starts downloading straight away', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    sharedLinks.add(
      "Check out @hankgreen1's video! #TikTok > "
      'https://www.tiktok.com/@hankgreen1/video/7047596209028074758',
    );
    await tester.pumpWidget(const PlaylistDownloaderApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(methodCalls.where((call) => call.method == 'preview'), isEmpty);
    var startCall = methodCalls.singleWhere(
      (call) => call.method == 'startDownloadUrl',
    );
    var arguments = Map<String, Object?>.from(
      startCall.arguments as Map<Object?, Object?>,
    );
    expect(
      arguments['url'],
      'https://www.tiktok.com/@hankgreen1/video/7047596209028074758',
    );
    expect(arguments['format'], 'mp4');
    expect(arguments['quality'], 'Best available');
    expect(arguments['skip_existing'], true);

    sharedLinks.add('https://vm.tiktok.com/ZTR45GpSF/');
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

    startCall = methodCalls.lastWhere(
      (call) => call.method == 'startDownloadUrl',
    );
    arguments = Map<String, Object?>.from(
      startCall.arguments as Map<Object?, Object?>,
    );
    expect(arguments['url'], 'https://vm.tiktok.com/ZTR45GpSF/');
    expect(methodCalls.where((call) => call.method == 'preview'), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('defers a cold-start shared link until the folder is loaded', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    initializeGate = Completer<void>();
    sharedLinks.add('Me at the zoo https://youtu.be/jNQXAC9IVRw?si=abc123');
    await tester.pumpWidget(const PlaylistDownloaderApp());
    await tester.pump();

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
    expect(
      find.textContaining('Choose a folder for your downloads'),
      findsNothing,
    );
    expect(
      methodCalls.where((call) => call.method == 'startDownloadUrl'),
      isEmpty,
    );

    initializeGate!.complete();
    initializeGate = null;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 100));

    final startCall = methodCalls.singleWhere(
      (call) => call.method == 'startDownloadUrl',
    );
    final arguments = Map<String, Object?>.from(
      startCall.arguments as Map<Object?, Object?>,
    );
    expect(arguments['url'], 'https://youtu.be/jNQXAC9IVRw?si=abc123');
    expect(arguments['format'], 'mp4');
    expect(arguments['quality'], 'Best available');
    expect(arguments['skip_existing'], true);
    expect(tester.takeException(), isNull);
  });

  testWidgets('downloads a pasted link without preview and shows retries', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Map<String, Object?> item(
      int index,
      String id,
      String title,
      String status, {
      double progress = 0,
      String phase = 'Waiting',
      String message = '',
      String outputUri = '',
    }) => {
      'index': index,
      'video': {
        'video_id': id,
        'title': title,
        'url': 'https://www.youtube.com/watch?v=$id',
        'duration': id.isEmpty ? 0 : 19,
      },
      'status': status,
      'progress': progress,
      'speed': 0.0,
      'eta': 0,
      'phase': phase,
      'message': message,
      'output_uri': outputUri,
    };

    Future<void> emit(Map<String, Object?> event) async {
      await tester.runAsync(() async {
        nativeEvents!.add(event);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    await tester.pumpWidget(const PlaylistDownloaderApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    await tester.enterText(
      find.byType(TextField),
      'https://youtu.be/jNQXAC9IVRw',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Download'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(methodCalls.where((call) => call.method == 'preview'), isEmpty);
    final startCall = methodCalls.singleWhere(
      (call) => call.method == 'startDownloadUrl',
    );
    expect(startCall.arguments, {
      'url': 'https://youtu.be/jNQXAC9IVRw',
      'format': 'mp4',
      'quality': 'Best available',
      'skip_existing': true,
    });

    final placeholder = item(
      1,
      '',
      'Reading link…',
      'active',
      phase: 'Reading link…',
    );
    await emit({
      'type': 'queue_started',
      'data': {
        'items': [placeholder],
      },
    });
    expect(find.text('DOWNLOADING'), findsOneWidget);
    expect(find.text('Reading link…'), findsWidgets);
    expect(find.text('0 of 1 video complete'), findsOneWidget);

    await emit({
      'type': 'item_update',
      'data': {
        ...placeholder,
        'phase': 'Retrying in 4s (try 2)',
        'message': 'ValueError: Temporary YouTube error',
      },
    });
    expect(find.textContaining('Retrying in 4s (try 2)'), findsOneWidget);
    expect(find.textContaining('Temporary YouTube error'), findsOneWidget);

    final resolved = item(1, 'jNQXAC9IVRw', 'Me at the zoo', 'pending');
    await emit({
      'type': 'items_added',
      'data': {
        'items': [resolved],
        'total': 1,
      },
    });
    expect(find.text('Me at the zoo'), findsOneWidget);
    expect(find.text('0 of 1 video complete'), findsOneWidget);

    await emit({
      'type': 'item_update',
      'data': {
        ...resolved,
        'status': 'active',
        'progress': 40.0,
        'phase': 'Downloading',
      },
    });
    expect(find.text('40%'), findsOneWidget);

    await emit({
      'type': 'item_update',
      'data': {
        ...resolved,
        'status': 'completed',
        'progress': 100.0,
        'phase': 'Completed',
        'output_uri': 'content://documents/me-at-the-zoo.mp4',
      },
    });
    expect(find.text('1 of 1 video complete'), findsOneWidget);

    await emit({
      'type': 'queue_done',
      'data': {'completed': 1},
    });
    expect(find.text('COMPLETED'), findsOneWidget);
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

  testWidgets('removes queued items and clears finished ones automatically', (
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
      'phase': status == 'active'
          ? 'Downloading'
          : status == 'completed'
          ? 'Completed'
          : 'Waiting',
    };
    final first = item(1, 'first', 'First video', 'active');
    final second = item(2, 'second', 'Second video', 'pending');
    backendSnapshot = {
      'running': true,
      'previewing': false,
      'playlist': {
        'playlist_id': 'mix',
        'title': 'Mix',
        'uploader': 'Test',
        'kind': 'playlist',
        'videos': [video('first', 'First video'), video('second', 'Second video')],
      },
      'items': [first, second],
    };

    await tester.pumpWidget(const PlaylistDownloaderApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('First video'), findsOneWidget);
    expect(find.text('Second video'), findsOneWidget);
    expect(find.text('0 of 2 videos complete'), findsOneWidget);
    expect(find.byTooltip('Cancel and remove'), findsOneWidget);

    await tester.tap(find.byTooltip('Remove from queue'));
    await tester.pump();
    final removeCall = methodCalls.singleWhere(
      (call) => call.method == 'removeItem',
    );
    expect(removeCall.arguments, {'index': 2});

    await tester.runAsync(() async {
      nativeEvents!.add({
        'type': 'item_removed',
        'data': {
          'index': 2,
          'items': [first],
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Second video'), findsNothing);
    expect(find.text('0 of 1 video complete'), findsOneWidget);

    await tester.runAsync(() async {
      nativeEvents!.add({
        'type': 'item_update',
        'data': {
          ...first,
          'status': 'completed',
          'progress': 100.0,
          'phase': 'Completed',
          'output_uri': 'content://documents/first.mp4',
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('1 of 1 video complete'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);

    await tester.runAsync(() async {
      nativeEvents!.add({
        'type': 'item_removed',
        'data': {'index': 1, 'items': <Object?>[]},
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('First video'), findsNothing);
    expect(
      find.text(
        'Paste a link and tap Download. It keeps trying until the video is saved.',
      ),
      findsOneWidget,
    );
    expect(find.text('1 of 1 video complete'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);

    await tester.runAsync(() async {
      nativeEvents!.add({
        'type': 'queue_done',
        'data': {'completed': 1},
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('COMPLETED'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('drops a previewed item from the list before downloading', (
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
      'duration': 60,
    };

    await tester.pumpWidget(const PlaylistDownloaderApp());
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      nativeEvents!.add({
        'type': 'preview_done',
        'data': {
          'playlist': {
            'playlist_id': 'mix',
            'title': 'Mix',
            'uploader': 'Test',
            'kind': 'playlist',
            'videos': [
              video('first', 'First video'),
              video('second', 'Second video'),
            ],
          },
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();

    expect(find.text('0 of 2 videos complete'), findsOneWidget);
    expect(find.byTooltip('Remove from queue'), findsNWidgets(2));

    await tester.tap(find.byTooltip('Remove from queue').first);
    await tester.pumpAndSettle();

    expect(find.text('First video'), findsNothing);
    expect(find.text('Second video'), findsOneWidget);
    expect(find.text('0 of 1 video complete'), findsOneWidget);
    expect(
      methodCalls.where((call) => call.method == 'removeItem'),
      isEmpty,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('toggles Wi-Fi only through the backend', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    backendSnapshot = {'running': false, 'previewing': false, 'wifi_only': true};

    await tester.pumpWidget(const PlaylistDownloaderApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final wifiSwitch = find.byType(Switch).last;
    expect(tester.widget<Switch>(wifiSwitch).value, isTrue);

    await tester.tap(wifiSwitch);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final wifiCall = methodCalls.singleWhere(
      (call) => call.method == 'setWifiOnly',
    );
    expect(wifiCall.arguments, {'enabled': false});
    expect(tester.widget<Switch>(wifiSwitch).value, isFalse);
    expect(tester.takeException(), isNull);
  });
}
