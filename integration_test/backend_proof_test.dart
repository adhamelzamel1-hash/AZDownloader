import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:playlist_downloader_android/backend_api.dart';
import 'package:playlist_downloader_android/models.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const methodChannel = MethodChannel('com.adham.playlist_downloader/backend');
  const videoId = 'l5OZu-IrXpw';
  const playlistId = 'PLB-fjsSahyXQBneydFsFmJ-BwzO-KVSgB';
  const userVideoUrl = 'https://youtu.be/IOSxN7e5FpA?si=0QzD_xSJ-XUsBI8A';

  testWidgets('previews the user short link as one video', (tester) async {
    await tester.runAsync(() async {
      final backend = DownloaderBackend();
      addTearDown(backend.dispose);
      await backend.attach();
      await backend.initialize();

      final preview = backend.events
          .firstWhere(
            (event) =>
                event.type == 'preview_done' || event.type == 'preview_error',
          )
          .timeout(const Duration(minutes: 4));
      await backend.preview(userVideoUrl);
      final event = await preview;
      debugPrint('User link preview: ${event.type} ${event.data}');
      expect(event.type, 'preview_done');
      final playlist = Map<String, Object?>.from(event.data['playlist'] as Map);
      expect(playlist['kind'], 'video');
      expect((playlist['videos'] as List), hasLength(1));
      expect((playlist['videos'] as List).single['video_id'], 'IOSxN7e5FpA');
    });
  });

  testWidgets('embedded yt-dlp previews and FFmpeg creates MP4 and MP3', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final backend = DownloaderBackend();
      addTearDown(backend.dispose);
      await backend.attach();
      final versions = await backend.initialize();
      expect(versions['ready'], true);
      expect(versions['yt_dlp'], isNotEmpty);
      expect(versions['ffmpeg'], isNotEmpty);
      debugPrint('Backend versions: $versions');

      final preview = backend.events
          .firstWhere(
            (event) =>
                event.type == 'preview_done' || event.type == 'preview_error',
          )
          .timeout(const Duration(minutes: 4));
      await backend.preview(videoId);
      final event = await preview;
      debugPrint('Preview event: ${event.type} ${event.data}');
      expect(event.type, 'preview_done');
      expect(event.data['playlist'], isA<Map>());
      final playlist = Map<String, Object?>.from(event.data['playlist'] as Map);
      expect(playlist['kind'], 'video');
      expect((playlist['videos'] as List), hasLength(1));

      final proof = await methodChannel
          .invokeMapMethod<String, dynamic>('debugDownloadProof', {
            'url': 'https://www.youtube.com/watch?v=$videoId',
          })
          .timeout(const Duration(minutes: 8));
      debugPrint('Download proof: $proof');
      expect(proof?['ready'], true);
      expect((proof?['mp4_bytes'] as num?)?.toInt(), greaterThan(10000));
      expect(
        (proof?['transcoded_mp4_bytes'] as num?)?.toInt(),
        greaterThan(10000),
      );
      expect((proof?['mp3_bytes'] as num?)?.toInt(), greaterThan(10000));
      expect(proof?['mp4_path'], isNotEmpty);
      expect(proof?['transcoded_mp4_path'], isNotEmpty);
      expect(proof?['mp3_path'], isNotEmpty);
    });
  });

  testWidgets('saved-folder queue downloads a playlist and skips existing', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final backend = DownloaderBackend();
      addTearDown(backend.dispose);
      await backend.attach();
      await backend.initialize();
      var folder = await backend.savedFolder();
      if ((folder['uri'] ?? '').toString().isEmpty) {
        await backend.chooseFolder();
        folder = await backend.savedFolder();
      }
      expect(folder['uri'], isNotEmpty);

      final preview = backend.events
          .firstWhere(
            (event) =>
                event.type == 'preview_done' || event.type == 'preview_error',
          )
          .timeout(const Duration(minutes: 4));
      await backend.preview(playlistId);
      final previewEvent = await preview;
      debugPrint('Playlist preview: ${previewEvent.type} ${previewEvent.data}');
      expect(previewEvent.type, 'preview_done');
      final playlist = Map<String, Object?>.from(
        previewEvent.data['playlist'] as Map,
      );
      expect(playlist['kind'], 'playlist');
      final videos = (playlist['videos'] as List).length;
      expect(videos, greaterThanOrEqualTo(2));

      final latest = <int, DownloadItem>{};
      final updates = backend.events
          .where((event) => event.type == 'item_update')
          .listen((event) {
            final item = DownloadItem.fromMap(event.data);
            latest[item.index] = item;
          });
      addTearDown(updates.cancel);

      final firstDone = backend.events
          .firstWhere((event) => event.type == 'queue_done')
          .timeout(const Duration(minutes: 10));
      await backend.startDownload(
        playlist,
        format: 'mp4',
        quality: '360p',
        skipExisting: true,
      );
      await firstDone;
      expect(latest, hasLength(videos));
      expect(
        latest.values.every((item) => item.status == ItemStatus.completed),
        isTrue,
      );
      expect(
        latest.values.every((item) => item.outputUri.startsWith('content://')),
        isTrue,
      );
      final savedUris = latest.values.map((item) => item.outputUri).toSet();

      latest.clear();
      final secondDone = backend.events
          .firstWhere((event) => event.type == 'queue_done')
          .timeout(const Duration(minutes: 4));
      await backend.startDownload(
        playlist,
        format: 'mp4',
        quality: '360p',
        skipExisting: true,
      );
      await secondDone;
      expect(latest, hasLength(videos));
      expect(
        latest.values.every((item) => item.status == ItemStatus.skipped),
        isTrue,
      );
      expect(latest.values.map((item) => item.outputUri).toSet(), savedUris);
    });
  });

  testWidgets('cancels an active download cleanly', (tester) async {
    await tester.runAsync(() async {
      final backend = DownloaderBackend();
      addTearDown(backend.dispose);
      await backend.attach();
      await backend.initialize();
      final folder = await backend.savedFolder();
      expect(folder['uri'], isNotEmpty);

      final preview = backend.events
          .firstWhere(
            (event) =>
                event.type == 'preview_done' || event.type == 'preview_error',
          )
          .timeout(const Duration(minutes: 4));
      await backend.preview(videoId);
      final previewEvent = await preview;
      expect(previewEvent.type, 'preview_done');
      final playlist = Map<String, Object?>.from(
        previewEvent.data['playlist'] as Map,
      );

      DownloadItem? latest;
      final updates = backend.events
          .where((event) => event.type == 'item_update')
          .listen((event) => latest = DownloadItem.fromMap(event.data));
      addTearDown(updates.cancel);
      final downloading = backend.events
          .where((event) => event.type == 'item_update')
          .map((event) => DownloadItem.fromMap(event.data))
          .firstWhere(
            (item) =>
                item.status == ItemStatus.active && item.phase == 'Downloading',
          )
          .timeout(const Duration(minutes: 4));
      final done = backend.events
          .firstWhere((event) => event.type == 'queue_done')
          .timeout(const Duration(minutes: 10));

      await backend.startDownload(
        playlist,
        format: 'mp4',
        quality: '360p',
        skipExisting: false,
      );
      await downloading;
      await backend.cancel();
      await done;

      expect(latest, isNotNull);
      expect(latest!.status, ItemStatus.cancelled);
      expect(latest!.outputUri, isEmpty);
    });
  });

  testWidgets('re-attempts a genuinely failed video', (tester) async {
    await tester.runAsync(() async {
      final backend = DownloaderBackend();
      addTearDown(backend.dispose);
      await backend.attach();
      await backend.initialize();
      final folder = await backend.savedFolder();
      expect(folder['uri'], isNotEmpty);

      final playlist = PlaylistInfo(
        playlistId: 'retry-proof',
        title: 'Retry proof',
        uploader: '',
        kind: SourceKind.video,
        videos: const [
          PlaylistVideo(
            videoId: 'AAAAAAAAAAA',
            title: 'Unavailable retry proof',
            url: 'https://www.youtube.com/watch?v=AAAAAAAAAAA',
          ),
        ],
      ).toMap();

      DownloadItem? latest;
      var activeAttempts = 0;
      final updates = backend.events
          .where((event) => event.type == 'item_update')
          .listen((event) {
            final item = DownloadItem.fromMap(event.data);
            latest = item;
            if (item.status == ItemStatus.active) activeAttempts++;
          });
      addTearDown(updates.cancel);

      final firstDone = backend.events
          .firstWhere((event) => event.type == 'queue_done')
          .timeout(const Duration(minutes: 4));
      await backend.startDownload(
        playlist,
        format: 'mp4',
        quality: '360p',
        skipExisting: false,
      );
      await firstDone;
      expect(latest?.status, ItemStatus.failed);
      expect(latest?.message, isNotEmpty);
      expect(activeAttempts, 1);

      final retryStarted = backend.events
          .firstWhere((event) => event.type == 'retry_started')
          .timeout(const Duration(seconds: 30));
      final retryDone = backend.events
          .firstWhere((event) => event.type == 'queue_done')
          .timeout(const Duration(minutes: 4));
      await backend.retryFailed();
      final retryEvent = await retryStarted;
      expect((retryEvent.data['items'] as List).single['status'], 'pending');
      await retryDone;

      expect(activeAttempts, 2);
      expect(latest?.status, ItemStatus.failed);
      expect(latest?.outputUri, isEmpty);
    });
  });
}
