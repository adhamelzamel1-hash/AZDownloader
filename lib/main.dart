import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'backend_api.dart';
import 'models.dart';

const _background = Color(0xFF0B0F17);
const _card = Color(0xFF141B26);
const _cardAlt = Color(0xFF1B2635);
const _border = Color(0xFF263448);
const _text = Color(0xFFF2F6FC);
const _muted = Color(0xFF92A4BA);
const _accent = Color(0xFF3B82F6);
const _accentHover = Color(0xFF60A5FA);
const _green = Color(0xFF4ADE80);
const _red = Color(0xFFF87171);
const _amber = Color(0xFFFBBF24);

void main() {
  runApp(const PlaylistDownloaderApp());
}

class PlaylistDownloaderApp extends StatelessWidget {
  const PlaylistDownloaderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Playlist Downloader',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: _background,
        colorScheme: ColorScheme.fromSeed(
          seedColor: _accent,
          brightness: Brightness.dark,
          surface: _card,
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: _cardAlt,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 15,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: _border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: _border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: _accent),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: _accent,
            foregroundColor: Colors.white,
            disabledBackgroundColor: const Color(0xFF263448),
            disabledForegroundColor: _muted,
            minimumSize: const Size.fromHeight(48),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: _text,
            side: const BorderSide(color: _border),
            minimumSize: const Size.fromHeight(44),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
        switchTheme: SwitchThemeData(
          thumbColor: WidgetStateProperty.resolveWith(
            (states) =>
                states.contains(WidgetState.selected) ? Colors.white : _muted,
          ),
          trackColor: WidgetStateProperty.resolveWith(
            (states) =>
                states.contains(WidgetState.selected) ? _accent : _border,
          ),
        ),
        dropdownMenuTheme: DropdownMenuThemeData(
          menuStyle: MenuStyle(
            backgroundColor: WidgetStateProperty.all(_cardAlt),
            shape: WidgetStateProperty.all(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: const BorderSide(color: _border),
              ),
            ),
          ),
        ),
      ),
      home: const DownloaderHome(),
    );
  }
}

class DownloaderHome extends StatefulWidget {
  const DownloaderHome({super.key});

  @override
  State<DownloaderHome> createState() => _DownloaderHomeState();
}

class _DownloaderHomeState extends State<DownloaderHome> {
  final DownloaderBackend _backend = DownloaderBackend();
  final TextEditingController _urlController = TextEditingController();
  StreamSubscription<BackendEvent>? _eventSubscription;

  PlaylistInfo? _playlist;
  List<DownloadItem> _items = const [];
  String _status = 'Ready';
  Color _statusColor = _muted;
  bool _previewing = false;
  bool _running = false;
  bool _formatBusy = false;
  bool _startingDownload = false;
  MediaFormat _format = MediaFormat.mp4;
  String _quality = 'Best available';
  bool _skipExisting = true;
  bool _wifiOnly = false;
  int _batchTotal = 0;
  int _batchComplete = 0;
  bool _batchDone = false;
  String _folderUri = '';
  String _folderLabel = 'Not selected';
  String _previewLink = '';
  String? _queuedShareLink;
  String? _pendingShare;
  bool _booted = false;

  bool get _linkBusy => _previewing || _formatBusy;
  bool get _settingsLocked => _running || _linkBusy;
  bool get _hasFailed => _items.any((item) => item.status == ItemStatus.failed);
  PlaylistInfo? get _readyPlaylist {
    final playlist = _playlist;
    if (playlist == null) return null;
    return _urlController.text.trim() == _previewLink ? playlist : null;
  }

  List<String> get _qualities => _format == MediaFormat.mp4
      ? const ['Best available', '1080p', '720p', '480p', '360p']
      : const ['Best available', '320 kbps', '192 kbps', '128 kbps'];

  @override
  void initState() {
    super.initState();
    _eventSubscription = _backend.events.listen(_handleEvent);
    _initialize();
  }

  Future<void> _initialize() async {
    try {
      await _backend.attach();
      await _backend.initialize();
      final folder = await _backend.savedFolder();
      final snapshot = await _backend.snapshot();
      final rawPlaylist = snapshot['playlist'];
      final restoredPlaylist = rawPlaylist is Map
          ? PlaylistInfo.fromMap(rawPlaylist)
          : null;
      final restoredItems = _parseItems(snapshot['items']);
      final wasRunning = snapshot['running'] == true;
      final wasPreviewing = snapshot['previewing'] == true;
      if (!mounted) return;
      setState(() {
        _folderUri = (folder['uri'] ?? '').toString();
        _folderLabel = (folder['label'] ?? 'Not selected').toString();
        _wifiOnly = snapshot['wifi_only'] == true;
        _batchTotal = restoredItems.length;
        _batchComplete = restoredItems
            .where((item) => _isFinishedStatus(item.status))
            .length;
        _playlist = wasRunning ? null : restoredPlaylist;
        _items = restoredItems;
        _running = wasRunning;
        _previewing = wasPreviewing;
        if (wasRunning) {
          _status = 'DOWNLOADING';
          _statusColor = _accentHover;
        } else if (wasPreviewing) {
          _status = 'READING LINK';
          _statusColor = _accentHover;
        } else if (restoredItems.any(
          (item) => item.status == ItemStatus.failed,
        )) {
          _status = 'DOWNLOAD FAILED';
          _statusColor = _red;
        } else if (restoredItems.isNotEmpty &&
            restoredItems.every(
              (item) =>
                  item.status == ItemStatus.completed ||
                  item.status == ItemStatus.skipped,
            )) {
          _status = 'COMPLETED';
          _statusColor = _green;
        } else if (restoredItems.any(
          (item) => item.status == ItemStatus.cancelled,
        )) {
          _status = 'CANCELLED';
          _statusColor = _muted;
        }
      });
    } on BackendException catch (error) {
      if (!mounted) return;
      _showError(error.message);
    }
    if (!mounted) return;
    _booted = true;
    await _drainSharedLink();
    final pending = _pendingShare;
    _pendingShare = null;
    if (pending != null && mounted) _startSharedLink(pending);
  }

  Future<void> _drainSharedLink() async {
    final shared = await _backend.consumeSharedLink();
    if (!mounted || shared == null || shared.trim().isEmpty) return;
    if (!_booted) {
      _pendingShare = shared;
      return;
    }
    _startSharedLink(shared);
  }

  void _startSharedLink(String raw) {
    final link = _extractLink(raw);
    if (link == null) {
      _showError('The shared text did not contain a YouTube or TikTok link.');
      return;
    }
    if (_previewing) {
      _queuedShareLink = link;
      return;
    }
    _urlController.text = link;
    _previewLink = '';
    _startUrlDownload();
  }

  @override
  void dispose() {
    _eventSubscription?.cancel();
    _urlController.dispose();
    _backend.dispose();
    super.dispose();
  }

  void _handleEvent(BackendEvent event) {
    if (!mounted) return;
    var sharedAvailable = false;
    String? queuedShare;
    setState(() {
      switch (event.type) {
        case 'preview_started':
          _previewing = true;
          if (!_running) {
            _playlist = null;
            _items = const [];
            _batchTotal = 0;
            _batchComplete = 0;
            _batchDone = false;
            _status = 'READING LINK';
            _statusColor = _accentHover;
          }
        case 'preview_done':
          _previewing = false;
          final playlist = PlaylistInfo.fromMap(
            Map<String, Object?>.from(event.data['playlist'] as Map),
          );
          _playlist = playlist;
          if (!_running) {
            _items = [
              for (var index = 0; index < playlist.videos.length; index++)
                DownloadItem(index: index + 1, video: playlist.videos[index]),
            ];
            _batchTotal = _items.length;
            _batchComplete = 0;
            _batchDone = false;
          }
          final noun = playlist.kind == SourceKind.video ? 'video' : 'playlist';
          _status = _running ? 'DOWNLOADING' : '$noun ready'.toUpperCase();
          _statusColor = _running ? _accentHover : _green;
          queuedShare = _queuedShareLink;
          _queuedShareLink = null;
        case 'preview_error':
          _previewing = false;
          if (!_running) {
            _playlist = null;
            _items = const [];
            _batchTotal = 0;
            _batchComplete = 0;
            _batchDone = false;
            _status = 'PREVIEW FAILED';
            _statusColor = _red;
          }
          _showError(
            (event.data['message'] ?? 'Could not read this link.').toString(),
          );
          queuedShare = _queuedShareLink;
          _queuedShareLink = null;
        case 'queue_started':
          _running = true;
          _items = _parseItems(event.data['items']);
          _batchTotal = _items.length;
          _batchComplete = 0;
          _batchDone = false;
          _status = 'DOWNLOADING';
          _statusColor = _accentHover;
        case 'items_added':
          _running = true;
          final addedItems = _parseItems(event.data['items']);
          final added = addedItems.length - _items.length;
          if (added > 0) _batchTotal += added;
          _items = addedItems;
          _status = 'DOWNLOADING';
          _statusColor = _accentHover;
        case 'retry_started':
          _running = true;
          _batchDone = false;
          final indexes = _indexesFrom(event.data['items']);
          _items = [
            for (final item in _items)
              if (indexes.contains(item.index))
                item.copyWith(
                  status: ItemStatus.pending,
                  progress: 0,
                  speed: 0,
                  eta: 0,
                  phase: 'Waiting',
                  message: '',
                )
              else
                item,
          ];
          _status = 'RETRYING';
          _statusColor = _amber;
        case 'item_update':
          final updated = DownloadItem.fromMap(event.data);
          DownloadItem? previous;
          for (final item in _items) {
            if (item.index == updated.index) {
              previous = item;
              break;
            }
          }
          if (previous != null &&
              _isFinishedStatus(updated.status) &&
              !_isFinishedStatus(previous.status)) {
            _batchComplete += 1;
          }
          _items = [
            for (final item in _items)
              if (item.index == updated.index) updated else item,
          ];
        case 'item_removed':
          final removedIndex = (event.data['index'] as num?)?.toInt();
          DownloadItem? removed;
          for (final item in _items) {
            if (item.index == removedIndex) {
              removed = item;
              break;
            }
          }
          if (removed != null && !_isFinishedStatus(removed.status)) {
            _batchTotal = math.max(_batchComplete, _batchTotal - 1);
          }
          _items = _parseItems(event.data['items']);
          if (_batchDone) _refreshDoneStatus();
        case 'cancel_requested':
          _status = 'CANCELLING';
          _statusColor = _amber;
        case 'queue_done':
          _running = false;
          _batchDone = true;
          _refreshDoneStatus();
        case 'engine_error':
          _running = false;
          _previewing = false;
          _formatBusy = false;
          _batchDone = false;
          _status = 'BACKEND ERROR';
          _statusColor = _red;
          _showError(
            (event.data['message'] ?? 'The download backend stopped.')
                .toString(),
          );
        case 'shared_link_available':
          sharedAvailable = true;
      }
    });
    if (sharedAvailable) _drainSharedLink();
    final pending = queuedShare;
    if (pending != null) _startSharedLink(pending);
  }

  List<DownloadItem> _parseItems(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((item) => DownloadItem.fromMap(item))
        .toList(growable: false);
  }

  bool _isFinishedStatus(ItemStatus status) =>
      status == ItemStatus.completed || status == ItemStatus.skipped;

  void _refreshDoneStatus() {
    final failed = _items
        .where((item) => item.status == ItemStatus.failed)
        .length;
    if (failed > 0) {
      _status = '$failed FAILED';
      _statusColor = _red;
    } else if (_batchTotal > 0 && _batchComplete == _batchTotal) {
      _status = 'COMPLETED';
      _statusColor = _green;
    } else {
      _status = 'CANCELLED';
      _statusColor = _muted;
    }
  }

  Set<int> _indexesFrom(Object? raw) {
    if (raw is! List) return const {};
    return raw
        .whereType<Map>()
        .map((item) => (item['index'] as num?)?.toInt())
        .whereType<int>()
        .toSet();
  }

  Future<void> _preview() async {
    final value = _urlController.text.trim();
    if (value.isEmpty) {
      _showError('Paste a YouTube or TikTok link first.');
      return;
    }
    setState(() {
      _previewing = true;
      _previewLink = value;
      if (!_running) {
        _playlist = null;
        _items = const [];
        _status = 'READING LINK';
        _statusColor = _accentHover;
      }
    });
    try {
      await _backend.preview(value);
    } on BackendException catch (error) {
      if (!mounted) return;
      setState(() {
        _previewing = false;
        if (!_running) {
          _status = 'PREVIEW FAILED';
          _statusColor = _red;
        }
      });
      _showError(error.message);
    }
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted || data?.text == null) return;
    _urlController.text = data!.text!.trim();
    setState(() {});
  }

  Future<void> _chooseFolder() async {
    setState(() => _formatBusy = true);
    try {
      final folder = await _backend.chooseFolder();
      if (!mounted) return;
      setState(() {
        _folderUri = (folder['uri'] ?? '').toString();
        _folderLabel = (folder['label'] ?? 'Selected folder').toString();
      });
    } on BackendException catch (error) {
      _showError(error.message);
    } finally {
      if (mounted) setState(() => _formatBusy = false);
    }
  }

  Future<void> _openFolder() async {
    if (_folderUri.isEmpty) {
      _showError('Choose a download folder first.');
      return;
    }
    try {
      await _backend.openFolder();
    } on BackendException catch (error) {
      _showError(error.message);
    }
  }

  Future<void> _openFile(DownloadItem item) async {
    if (item.outputUri.isEmpty) {
      _showError('This download has no file to open.');
      return;
    }
    try {
      await _backend.openFile(item.outputUri);
    } on BackendException catch (error) {
      _showError(error.message);
    }
  }

  Future<void> _download() async {
    final playlist = _playlist;
    if (playlist == null || playlist.videos.isEmpty) {
      _showError('Preview a video or playlist before downloading.');
      return;
    }
    if (_folderUri.isEmpty) {
      _showError('Choose a folder for your downloads.');
      return;
    }
    final wasRunning = _running;
    setState(() {
      _startingDownload = true;
      if (wasRunning) {
        _status = 'ADDING TO QUEUE';
        _statusColor = _amber;
      } else {
        _running = true;
        _status = 'STARTING';
        _statusColor = _accentHover;
      }
    });
    try {
      await _backend.startDownload(
        playlist.toMap(),
        format: _format.name,
        quality: _quality,
        skipExisting: _skipExisting,
      );
      if (!mounted) return;
      setState(() {
        if (identical(_playlist, playlist)) {
          _playlist = null;
          _previewLink = '';
          _urlController.clear();
        }
      });
    } on BackendException catch (error) {
      if (!mounted) return;
      setState(() {
        if (wasRunning) {
          _status = 'DOWNLOADING';
          _statusColor = _accentHover;
        } else {
          _running = false;
          _status = 'DOWNLOAD FAILED';
          _statusColor = _red;
        }
      });
      _showError(error.message);
    } finally {
      if (mounted) setState(() => _startingDownload = false);
    }
  }

  Future<void> _startUrlDownload() async {
    final value = _urlController.text.trim();
    if (value.isEmpty) {
      _showError('Paste a YouTube or TikTok link first.');
      return;
    }
    if (_folderUri.isEmpty) {
      _showError('Choose a folder for your downloads, then tap Download.');
      return;
    }
    final wasRunning = _running;
    setState(() {
      _startingDownload = true;
      _playlist = null;
      _previewLink = '';
      if (wasRunning) {
        _status = 'ADDING TO QUEUE';
        _statusColor = _amber;
      } else {
        _running = true;
        _items = const [];
        _batchTotal = 0;
        _batchComplete = 0;
        _batchDone = false;
        _status = 'STARTING';
        _statusColor = _accentHover;
      }
    });
    try {
      await _backend.startDownloadUrl(
        value,
        format: _format.name,
        quality: _quality,
        skipExisting: _skipExisting,
      );
      if (!mounted) return;
      setState(() {
        if (_urlController.text.trim() == value) _urlController.clear();
      });
    } on BackendException catch (error) {
      if (!mounted) return;
      setState(() {
        if (wasRunning) {
          _status = 'DOWNLOADING';
          _statusColor = _accentHover;
        } else {
          _running = false;
          _status = 'DOWNLOAD FAILED';
          _statusColor = _red;
        }
      });
      _showError(error.message);
    } finally {
      if (mounted) setState(() => _startingDownload = false);
    }
  }

  void _onDownloadPressed() {
    if (_readyPlaylist != null) {
      _download();
    } else {
      _startUrlDownload();
    }
  }

  Future<void> _cancel() async {
    try {
      await _backend.cancel();
    } on BackendException catch (error) {
      _showError(error.message);
    }
  }

  Future<void> _removeItem(DownloadItem item) async {
    final playlist = _playlist;
    if (!_running &&
        playlist != null &&
        _items.isNotEmpty &&
        _items.every((entry) => entry.status == ItemStatus.pending)) {
      final position = _items.indexWhere((entry) => entry.index == item.index);
      if (position < 0) return;
      final videos = [...playlist.videos]..removeAt(position);
      setState(() {
        _playlist = PlaylistInfo(
          playlistId: playlist.playlistId,
          title: playlist.title,
          uploader: playlist.uploader,
          videos: videos,
          kind: playlist.kind,
          unavailableCount: playlist.unavailableCount,
        );
        _items = [
          for (var index = 0; index < videos.length; index++)
            DownloadItem(index: index + 1, video: videos[index]),
        ];
        _batchTotal = _items.length;
      });
      return;
    }
    try {
      await _backend.removeItem(item.index);
    } on BackendException catch (error) {
      _showError(error.message);
    }
  }

  Future<void> _setWifiOnly(bool value) async {
    setState(() => _wifiOnly = value);
    try {
      await _backend.setWifiOnly(value);
    } on BackendException catch (error) {
      if (!mounted) return;
      setState(() => _wifiOnly = !value);
      _showError(error.message);
    }
  }

  Future<void> _retry() async {
    try {
      await _backend.retryFailed();
    } on BackendException catch (error) {
      _showError(error.message);
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: const Color(0xFF3A2025),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 6),
      ),
    );
  }

  Future<void> _showLicenses() async {
    try {
      final notices = await rootBundle.loadString(
        'assets/THIRD_PARTY_NOTICES.txt',
      );
      if (!mounted) return;
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: _card,
          title: const Text('Third-party licenses'),
          content: SingleChildScrollView(
            child: Text(
              notices,
              style: const TextStyle(color: _muted, fontSize: 11, height: 1.4),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } catch (error) {
      _showError('Could not open the license notices: $error');
    }
  }

  void _showAbout() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _card,
        title: const Text('Playlist Downloader'),
        content: const Text(
          'Version 1.3\n\n'
          'Downloads YouTube videos and playlists, and TikTok videos, as MP4 or MP3.\n'
          'Failed downloads keep retrying by themselves until they finish or you cancel them.\n'
          'YouTube and TikTok may change or block downloaders; update the app if that happens.',
        ),
        actions: [
          TextButton(
            onPressed: _showLicenses,
            child: const Text('Third-party licenses'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 900;
            final header = _buildHeader();
            if (wide) {
              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 18, 24, 16),
                    child: header,
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 0, 24, 22),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 350,
                            child: SingleChildScrollView(
                              child: _buildSettings(),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(child: _buildQueue()),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            }
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  header,
                  const SizedBox(height: 16),
                  _buildSettings(),
                  const SizedBox(height: 16),
                  _buildQueue(),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(13),
          child: Image.asset('assets/icon.png', width: 48, height: 48),
        ),
        const SizedBox(width: 13),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Playlist Downloader',
                style: TextStyle(
                  color: _text,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                'Download YouTube videos, playlists, and TikTok as MP4 or MP3.',
                style: TextStyle(color: _muted, fontSize: 12),
              ),
            ],
          ),
        ),
        IconButton(
          onPressed: _showAbout,
          icon: const Icon(Icons.info_outline, color: _muted),
          tooltip: 'About',
        ),
      ],
    );
  }

  Widget _buildSettings() {
    final playlist = _playlist;
    final ready = _readyPlaylist;
    final count = playlist?.videos.length ?? 0;
    final noun = count == 1 ? 'video' : 'videos';
    final unavailable = playlist?.unavailableCount ?? 0;
    var totalSeconds = 0;
    if (playlist != null) {
      for (final video in playlist.videos) {
        totalSeconds += video.duration;
      }
    }
    final meta = playlist == null
        ? 'Paste a YouTube or TikTok link and tap Download.'
        : [
            '$count $noun',
            if (totalSeconds > 0) _formatDuration(totalSeconds),
            if (unavailable > 0) '$unavailable unavailable',
          ].join('  •  ');

    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionLabel('VIDEO OR PLAYLIST'),
          const SizedBox(height: 8),
          TextField(
            controller: _urlController,
            enabled: !_linkBusy,
            minLines: 1,
            maxLines: 3,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.go,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _linkBusy ? null : _onDownloadPressed(),
            style: const TextStyle(color: _text, fontSize: 13),
            decoration: InputDecoration(
              hintText: 'Paste a YouTube or TikTok link',
              hintStyle: const TextStyle(color: _muted, fontSize: 12),
              suffixIcon: IconButton(
                onPressed: _linkBusy ? null : _paste,
                icon: const Icon(Icons.content_paste, color: _muted),
                tooltip: 'Paste',
              ),
            ),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _linkBusy ? null : _preview,
            icon: _previewing
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.search, color: _accentHover),
            label: Text(_previewing ? 'Reading…' : 'Preview'),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _cardAlt,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  playlist?.title ?? 'No video or playlist loaded',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _text,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 5),
                Text(meta, style: const TextStyle(color: _muted, fontSize: 11)),
                if (_running && playlist != null) ...[
                  const SizedBox(height: 6),
                  const Text(
                    'Will be added after the current download.',
                    style: TextStyle(color: _amber, fontSize: 10),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 18),
          _sectionLabel('FORMAT'),
          const SizedBox(height: 8),
          SegmentedButton<MediaFormat>(
            segments: const [
              ButtonSegment(
                value: MediaFormat.mp4,
                icon: Icon(Icons.movie_outlined),
                label: Text('MP4'),
              ),
              ButtonSegment(
                value: MediaFormat.mp3,
                icon: Icon(Icons.audiotrack),
                label: Text('MP3'),
              ),
            ],
            selected: {_format},
            onSelectionChanged: _settingsLocked
                ? null
                : (selection) {
                    setState(() {
                      _format = selection.first;
                      _quality = 'Best available';
                    });
                  },
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.resolveWith(
                (states) =>
                    states.contains(WidgetState.selected) ? _accent : _cardAlt,
              ),
              foregroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.selected)
                    ? Colors.white
                    : _muted,
              ),
            ),
          ),
          const SizedBox(height: 14),
          _sectionLabel('QUALITY'),
          const SizedBox(height: 7),
          DropdownButtonFormField<String>(
            initialValue: _quality,
            isExpanded: true,
            dropdownColor: _cardAlt,
            decoration: const InputDecoration(labelText: 'Quality'),
            items: _qualities
                .map(
                  (quality) =>
                      DropdownMenuItem(value: quality, child: Text(quality)),
                )
                .toList(growable: false),
            onChanged: _settingsLocked
                ? null
                : (value) {
                    if (value != null) setState(() => _quality = value);
                  },
          ),
          const SizedBox(height: 18),
          _sectionLabel('SAVE TO'),
          const SizedBox(height: 7),
          Container(
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: _cardAlt,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Icon(Icons.folder_open, color: _accentHover, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _folderLabel,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: _text, fontSize: 12),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _folderUri.isEmpty
                            ? 'Choose any folder you can access'
                            : 'Permission remembered',
                        style: const TextStyle(color: _muted, fontSize: 10),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: _settingsLocked ? null : _chooseFolder,
                  child: const Text('Change'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Skip existing files',
                      style: TextStyle(color: _text, fontSize: 12),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Do not download a file twice',
                      style: TextStyle(color: _muted, fontSize: 10),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _skipExisting,
                onChanged: _settingsLocked
                    ? null
                    : (value) => setState(() => _skipExisting = value),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Wi-Fi only',
                      style: TextStyle(color: _text, fontSize: 12),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Never download using mobile data',
                      style: TextStyle(color: _muted, fontSize: 10),
                    ),
                  ],
                ),
              ),
              Switch(value: _wifiOnly, onChanged: _setWifiOnly),
            ],
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed:
                _linkBusy ||
                    _startingDownload ||
                    (ready == null && _urlController.text.trim().isEmpty)
                ? null
                : _onDownloadPressed,
            icon: Icon(_running ? Icons.playlist_add : Icons.download),
            label: Text(
              _running
                  ? 'Add to queue'
                  : ready?.kind == SourceKind.video
                  ? 'Download video'
                  : ready != null
                  ? 'Download playlist'
                  : 'Download',
            ),
          ),
          if (_running || _hasFailed) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                if (_running)
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _cancel,
                      icon: const Icon(Icons.stop, color: _red, size: 18),
                      label: const Text('Cancel'),
                    ),
                  ),
                if (_running) const SizedBox(width: 8),
                if (_hasFailed && !_running)
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _retry,
                      icon: const Icon(Icons.refresh, color: _amber, size: 18),
                      label: const Text('Retry failed'),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 6),
          TextButton.icon(
            onPressed: _folderUri.isEmpty ? null : _openFolder,
            icon: const Icon(Icons.folder_open, size: 17, color: _muted),
            label: const Text('Open download folder'),
          ),
        ],
      ),
    );
  }

  Widget _buildQueue() {
    final total = _batchTotal;
    final complete = _batchComplete;
    final noun = total == 1 ? 'video' : 'videos';
    final remainingWeight = _items.fold<double>(
      0,
      (sum, item) =>
          sum +
          (_isFinishedStatus(item.status)
              ? 0
              : item.status == ItemStatus.active
              ? math.max(0, math.min(1, item.progress / 100))
              : 0),
    );
    final weightedProgress = total == 0
        ? 0.0
        : math.min(1.0, (complete + remainingWeight) / total);

    return _panel(
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'DOWNLOAD QUEUE',
                    style: TextStyle(
                      color: _text,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
                Text(
                  _status,
                  style: TextStyle(
                    color: _statusColor,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (_items.isEmpty)
            Container(
              constraints: const BoxConstraints(minHeight: 260),
              alignment: Alignment.center,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.playlist_play, size: 54, color: _border),
                  const SizedBox(height: 12),
                  const Text(
                    'Paste a link and tap Download. It keeps trying until the video is saved.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: _muted, fontSize: 12),
                  ),
                ],
              ),
            )
          else
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: _queueHeight()),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _items.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) =>
                    _buildItem(_items[index], index + 1),
              ),
            ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    total == 0
                        ? '0 of 0 videos complete'
                        : '$complete of $total $noun complete',
                    style: const TextStyle(color: _muted, fontSize: 11),
                  ),
                ),
                Text(
                  '${(weightedProgress * 100).round()}%',
                  style: const TextStyle(
                    color: _text,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 7),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: total == 0 ? 0 : weightedProgress,
              minHeight: 7,
              backgroundColor: _border,
              valueColor: AlwaysStoppedAnimation<Color>(
                _statusColor == _red ? _red : _accent,
              ),
            ),
          ),
        ],
      ),
    );
  }

  double _queueHeight() {
    final media = MediaQuery.sizeOf(context);
    return math.max(280.0, media.height - 220);
  }

  Widget _buildItem(DownloadItem item, int position) {
    final color = _itemStatusColor(item.status);
    final progress = item.progress < 0
        ? null
        : math.max(0.0, math.min(1.0, item.progress / 100));
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: _cardAlt,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: item.status == ItemStatus.active ? _accent : _border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: item.status == ItemStatus.active
                    ? SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: color,
                        ),
                      )
                    : Icon(_statusIcon(item.status), size: 14, color: color),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.video.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _text,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        if (_playlist?.kind != SourceKind.video)
                          'Video $position of ${_items.length}',
                        if (item.video.duration > 0)
                          _formatDuration(item.video.duration),
                      ].join('  •  '),
                      style: const TextStyle(color: _muted, fontSize: 10),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => _removeItem(item),
                icon: const Icon(Icons.close, size: 18, color: _muted),
                tooltip: item.status == ItemStatus.active
                    ? 'Cancel and remove'
                    : 'Remove from queue',
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              ),
            ],
          ),
          const SizedBox(height: 9),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 5,
              backgroundColor: _border,
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  [
                    item.phase,
                    if (item.message.isNotEmpty) item.message,
                  ].join('  •  '),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: color, fontSize: 10),
                ),
              ),
              if (item.status == ItemStatus.active && item.speed > 0)
                Text(
                  '${_formatSpeed(item.speed)}${item.eta > 0 ? ' • ${_formatEta(item.eta)}' : ''}',
                  style: const TextStyle(color: _muted, fontSize: 10),
                ),
            ],
          ),
          if ((item.status == ItemStatus.completed ||
                  item.status == ItemStatus.skipped) &&
              item.outputUri.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => _openFile(item),
                  style: TextButton.styleFrom(foregroundColor: _accent),
                  icon: Icon(
                    item.outputUri.toLowerCase().endsWith('.mp3')
                        ? Icons.music_note
                        : Icons.play_arrow,
                    size: 17,
                  ),
                  label: const Text('Open'),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _panel({
    required Widget child,
    EdgeInsets padding = const EdgeInsets.all(16),
  }) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _border),
      ),
      child: child,
    );
  }

  Widget _sectionLabel(String text) {
    return Text(
      text,
      style: const TextStyle(
        color: _muted,
        fontSize: 10,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.9,
      ),
    );
  }

  Color _itemStatusColor(ItemStatus status) {
    return switch (status) {
      ItemStatus.active => _accentHover,
      ItemStatus.completed => _green,
      ItemStatus.skipped => _muted,
      ItemStatus.failed => _red,
      ItemStatus.cancelled => _amber,
      ItemStatus.pending => _muted,
    };
  }

  IconData _statusIcon(ItemStatus status) {
    return switch (status) {
      ItemStatus.completed => Icons.check,
      ItemStatus.skipped => Icons.skip_next,
      ItemStatus.failed => Icons.error_outline,
      ItemStatus.cancelled => Icons.stop,
      ItemStatus.pending => Icons.schedule,
      ItemStatus.active => Icons.downloading,
    };
  }
}

String? _extractLink(String text) {
  final match = RegExp(
    r'https?://(?:[A-Za-z0-9-]+\.)*(?:youtube\.com|youtu\.be|tiktok\.com)/[^\s]+',
    caseSensitive: false,
  ).firstMatch(text);
  if (match == null) return null;
  return match.group(0)!.replaceAll(RegExp(r'''[)\]}.,;!?>"']+$'''), '');
}

String _formatDuration(int seconds) {
  if (seconds <= 0) return '';
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  final remaining = seconds % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:${remaining.toString().padLeft(2, '0')}';
  }
  return '$minutes:${remaining.toString().padLeft(2, '0')}';
}

String _formatSpeed(double bytesPerSecond) {
  if (bytesPerSecond >= 1024 * 1024) {
    return '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(1)} MB/s';
  }
  if (bytesPerSecond >= 1024) {
    return '${(bytesPerSecond / 1024).toStringAsFixed(0)} KB/s';
  }
  return '${bytesPerSecond.toStringAsFixed(0)} B/s';
}

String _formatEta(int seconds) {
  if (seconds < 60) return '${seconds}s left';
  return '${(seconds / 60).ceil()}m left';
}
