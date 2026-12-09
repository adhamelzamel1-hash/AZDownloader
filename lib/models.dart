enum SourceKind { video, playlist }

enum MediaFormat { mp4, mp3 }

enum ItemStatus { pending, active, completed, failed, skipped, cancelled }

class PlaylistVideo {
  const PlaylistVideo({
    required this.videoId,
    required this.title,
    required this.url,
    this.duration = 0,
  });

  final String videoId;
  final String title;
  final String url;
  final int duration;

  factory PlaylistVideo.fromMap(Map<Object?, Object?> map) {
    return PlaylistVideo(
      videoId: (map['video_id'] ?? '').toString(),
      title: (map['title'] ?? 'YouTube video').toString(),
      url: (map['url'] ?? '').toString(),
      duration: (map['duration'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, Object?> toMap() => {
    'video_id': videoId,
    'title': title,
    'url': url,
    'duration': duration,
  };
}

class PlaylistInfo {
  const PlaylistInfo({
    required this.playlistId,
    required this.title,
    required this.uploader,
    required this.videos,
    required this.kind,
    this.unavailableCount = 0,
  });

  final String playlistId;
  final String title;
  final String uploader;
  final List<PlaylistVideo> videos;
  final SourceKind kind;
  final int unavailableCount;

  factory PlaylistInfo.fromMap(Map<Object?, Object?> map) {
    final rawVideos = (map['videos'] as List?) ?? const [];
    final kind = (map['kind'] ?? 'playlist').toString() == 'video'
        ? SourceKind.video
        : SourceKind.playlist;
    return PlaylistInfo(
      playlistId: (map['playlist_id'] ?? '').toString(),
      title: (map['title'] ?? 'YouTube playlist').toString(),
      uploader: (map['uploader'] ?? '').toString(),
      videos: rawVideos
          .whereType<Map>()
          .map((video) => PlaylistVideo.fromMap(video))
          .toList(growable: false),
      kind: kind,
      unavailableCount: (map['unavailable_count'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, Object?> toMap() => {
    'playlist_id': playlistId,
    'title': title,
    'uploader': uploader,
    'kind': kind.name,
    'unavailable_count': unavailableCount,
    'videos': videos.map((video) => video.toMap()).toList(growable: false),
  };
}

class DownloadItem {
  const DownloadItem({
    required this.index,
    required this.video,
    this.status = ItemStatus.pending,
    this.progress = 0,
    this.speed = 0,
    this.eta = 0,
    this.phase = 'Waiting',
    this.message = '',
    this.outputUri = '',
  });

  final int index;
  final PlaylistVideo video;
  final ItemStatus status;
  final double progress;
  final double speed;
  final int eta;
  final String phase;
  final String message;
  final String outputUri;

  factory DownloadItem.fromMap(Map<Object?, Object?> map) {
    final videoMap = (map['video'] as Map?) ?? const {};
    final statusName = (map['status'] ?? 'pending').toString();
    final status = ItemStatus.values.firstWhere(
      (value) => value.name == statusName,
      orElse: () => ItemStatus.pending,
    );
    return DownloadItem(
      index: (map['index'] as num?)?.toInt() ?? 0,
      video: PlaylistVideo.fromMap(videoMap),
      status: status,
      progress: (map['progress'] as num?)?.toDouble() ?? 0,
      speed: (map['speed'] as num?)?.toDouble() ?? 0,
      eta: (map['eta'] as num?)?.toInt() ?? 0,
      phase: (map['phase'] ?? '').toString(),
      message: (map['message'] ?? '').toString(),
      outputUri: (map['output_uri'] ?? '').toString(),
    );
  }

  DownloadItem copyWith({
    int? index,
    PlaylistVideo? video,
    ItemStatus? status,
    double? progress,
    double? speed,
    int? eta,
    String? phase,
    String? message,
    String? outputUri,
  }) {
    return DownloadItem(
      index: index ?? this.index,
      video: video ?? this.video,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      speed: speed ?? this.speed,
      eta: eta ?? this.eta,
      phase: phase ?? this.phase,
      message: message ?? this.message,
      outputUri: outputUri ?? this.outputUri,
    );
  }

  Map<String, Object?> toMap() => {
    'index': index,
    'video': video.toMap(),
    'status': status.name,
    'progress': progress,
    'speed': speed,
    'eta': eta,
    'phase': phase,
    'message': message,
    'output_uri': outputUri,
  };
}
