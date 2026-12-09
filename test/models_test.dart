import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_downloader_android/models.dart';

void main() {
  test('parses a single video preview', () {
    final info = PlaylistInfo.fromMap({
      'playlist_id': 'l5OZu-IrXpw',
      'title': 'SINGULARITY',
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
    });

    expect(info.kind, SourceKind.video);
    expect(info.videos, hasLength(1));
    expect(info.videos.single.duration, 391);
    expect(info.toMap()['kind'], 'video');
  });

  test('parses playlist availability and item state', () {
    final info = PlaylistInfo.fromMap({
      'playlist_id': 'PL6B3937A5D230E335',
      'title': 'Official Blender Open Movies',
      'kind': 'playlist',
      'unavailable_count': 2,
      'videos': [
        {'video_id': 'l5OZu-IrXpw', 'title': 'SINGULARITY', 'duration': 391},
      ],
    });
    final item = DownloadItem.fromMap({
      'index': 1,
      'video': info.videos.single.toMap(),
      'status': 'failed',
      'progress': 42,
      'phase': 'Failed',
      'message': 'Connection interrupted',
    });

    expect(info.kind, SourceKind.playlist);
    expect(info.unavailableCount, 2);
    expect(item.status, ItemStatus.failed);
    expect(item.progress, 42);
    expect(
      item.copyWith(status: ItemStatus.pending, progress: 0).status,
      ItemStatus.pending,
    );
    expect(item.message, 'Connection interrupted');
  });
}
