import 'dart:async';

import 'package:flutter/services.dart';

class BackendException implements Exception {
  const BackendException(this.message, [this.code]);

  final String message;
  final String? code;

  @override
  String toString() => message;
}

class BackendEvent {
  const BackendEvent(this.type, this.data);

  final String type;
  final Map<String, Object?> data;
}

class DownloaderBackend {
  DownloaderBackend({MethodChannel? methodChannel, EventChannel? eventChannel})
    : _methodChannel =
          methodChannel ??
          const MethodChannel('com.adham.playlist_downloader/backend'),
      _eventChannel =
          eventChannel ??
          const EventChannel('com.adham.playlist_downloader/events');

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  final StreamController<BackendEvent> _events =
      StreamController<BackendEvent>.broadcast();
  StreamSubscription<dynamic>? _subscription;

  Stream<BackendEvent> get events => _events.stream;

  Future<void> attach() async {
    await _subscription?.cancel();
    _methodChannel.setMethodCallHandler((call) async {
      if (call.method == 'sharedLink' && !_events.isClosed) {
        _events.add(const BackendEvent('shared_link_available', {}));
      }
      return null;
    });
    _subscription = _eventChannel.receiveBroadcastStream().listen(
      (dynamic event) {
        if (event is! Map) return;
        final type = (event['type'] ?? '').toString();
        if (type.isEmpty) return;
        final rawData = event['data'];
        _events.add(
          BackendEvent(
            type,
            rawData is Map
                ? Map<String, Object?>.from(rawData)
                : const <String, Object?>{},
          ),
        );
      },
      onError: (Object error) {
        _events.add(
          BackendEvent('engine_error', {
            'message': error is PlatformException
                ? error.message ?? error.toString()
                : error.toString(),
          }),
        );
      },
    );
  }

  Future<Map<String, Object?>> _invoke(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    try {
      final result = await _methodChannel.invokeMethod<Object?>(
        method,
        arguments,
      );
      return result is Map
          ? Map<String, Object?>.from(result)
          : const <String, Object?>{};
    } on PlatformException catch (error) {
      throw BackendException(
        error.message ?? 'The download backend could not complete that action.',
        error.code,
      );
    } on MissingPluginException {
      throw const BackendException(
        'The Android download backend is unavailable in this build.',
      );
    }
  }

  Future<Map<String, Object?>> initialize() => _invoke('initialize');

  Future<Map<String, Object?>> snapshot() => _invoke('snapshot');

  Future<void> preview(String value) async {
    await _invoke('preview', {'value': value});
  }

  Future<void> startDownload(
    Map<String, Object?> playlist, {
    required String format,
    required String quality,
    required bool skipExisting,
  }) async {
    await _invoke('startDownload', {
      'playlist': playlist,
      'format': format,
      'quality': quality,
      'skip_existing': skipExisting,
    });
  }

  Future<void> startDownloadUrl(
    String url, {
    required String format,
    required String quality,
    required bool skipExisting,
  }) async {
    await _invoke('startDownloadUrl', {
      'url': url,
      'format': format,
      'quality': quality,
      'skip_existing': skipExisting,
    });
  }

  Future<void> cancel() => _invoke('cancel');

  Future<void> removeItem(int index) => _invoke('removeItem', {'index': index});

  Future<void> setWifiOnly(bool enabled) =>
      _invoke('setWifiOnly', {'enabled': enabled});

  Future<void> retryFailed() => _invoke('retryFailed');

  Future<Map<String, Object?>> chooseFolder() => _invoke('chooseFolder');

  Future<Map<String, Object?>> savedFolder() => _invoke('savedFolder');

  Future<void> openFolder() => _invoke('openFolder');

  Future<void> openFile(String uri) => _invoke('openFile', {'uri': uri});

  Future<String?> consumeSharedLink() async {
    try {
      final result = await _methodChannel.invokeMethod<Object?>(
        'consumeSharedLink',
      );
      return result is String ? result : null;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> dispose() async {
    _methodChannel.setMethodCallHandler(null);
    await _subscription?.cancel();
    _subscription = null;
    await _events.close();
  }
}
