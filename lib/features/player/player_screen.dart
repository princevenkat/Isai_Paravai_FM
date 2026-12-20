import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;
import 'package:audio_service/audio_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/config/api_config.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/theme/app_fonts.dart';
import '../../data/models/radio_station.dart';
import '../../services/audio/radio_audio_handler.dart';
import '../../services/audio/radio_player_service.dart';
import '../../services/storage/brand_config_service.dart';
import '../../shared/providers/radio_providers.dart';
import '../../shared/widgets/audio_wave_visualizer.dart';
import '../../shared/widgets/live_badge.dart';
import 'widgets/equalizer_sheet.dart';

class _LyricLine {
  final int? timeMs;
  final String text;
  final bool isBreak;

  const _LyricLine({this.timeMs, required this.text, this.isBreak = false});
}

class _TrackLyrics {
  final bool hasLyrics;
  final bool isSynced;
  final List<_LyricLine> lines;

  const _TrackLyrics({
    required this.hasLyrics,
    required this.isSynced,
    required this.lines,
  });

  static const empty = _TrackLyrics(
    hasLyrics: false,
    isSynced: false,
    lines: [],
  );
}

class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({super.key});

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  bool _isDismissing = false;
  final ScrollController _lyricsScrollController = ScrollController();
  bool _showLyrics = false;
  bool _lyricsLoading = false;
  String _loadedLyricsTrackId = '';
  int _lastActiveLyricIdx = -1;
  DateTime? _lastUserLyricsScrollAt;
  double? _dragFrequencyMhz;
  final Map<String, _TrackLyrics> _lyricsCache = {};
  final Map<String, List<GlobalKey>> _lyricLineKeys = {};

  @override
  void dispose() {
    _lyricsScrollController.dispose();
    super.dispose();
  }

  String _resolveLyricsEndpoint(MediaItem track) {
    final explicit = (track.extras?['lyricsUrl'] ?? '').toString().trim();
    final cleanBase = ApiConfig.baseUrl.replaceFirst(RegExp(r'/+$'), '');
    if (explicit.isNotEmpty) {
      if (explicit.startsWith('/')) return '$cleanBase$explicit';
      return explicit;
    }
    return '$cleanBase/api/drive/lyrics?trackUrl=${Uri.encodeComponent(track.id)}';
  }

  Future<void> _ensureLyricsLoaded(MediaItem? track) async {
    if (track == null || track.id.isEmpty) return;
    final trackId = track.id;
    if (_lyricsCache.containsKey(trackId)) {
      if (_loadedLyricsTrackId != trackId) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            setState(() {
              _loadedLyricsTrackId = trackId;
              _lastActiveLyricIdx = -1;
              _lastUserLyricsScrollAt = null;
            });
          }
        });
      }
      return;
    }
    if (_lyricsLoading && _loadedLyricsTrackId == trackId) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() {
          _lyricsLoading = true;
          _loadedLyricsTrackId = trackId;
          _lastActiveLyricIdx = -1;
          _lastUserLyricsScrollAt = null;
        });
      }
    });

    try {
      final url = _resolveLyricsEndpoint(track);
      final res = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final json =
            jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
        final rawText = (json['raw'] ?? '').toString();
        final rawParsed = _parseRawLrcSyncedLines(rawText);
        final isSynced = rawParsed.isNotEmpty || (json['isSynced'] == true);

        List<_LyricLine> lines = rawParsed;
        if (lines.isEmpty) {
          final rawLines = (json['lines'] as List<dynamic>? ?? []);
          lines = rawLines
              .map(
                (e) {
                  final text = (e['text'] ?? '').toString().trim();
                  final isBreak = e['isBreak'] == true ||
                      (isSynced && text.isEmpty && e['timeMs'] != null);
                  return _LyricLine(
                    timeMs: (e['timeMs'] as num?)?.toInt(),
                    text: text,
                    isBreak: isBreak,
                  );
                },
              )
              .where((l) => l.text.isNotEmpty || l.isBreak)
              .toList();
        }

        if (isSynced && lines.isNotEmpty) {
          lines = _normalizeSyncedLinesWithBreaks(lines);
        }

        _lyricsCache[trackId] = _TrackLyrics(
          hasLyrics: (json['hasLyrics'] == true || lines.isNotEmpty) &&
              lines.any((l) => !l.isBreak && l.text.isNotEmpty),
          isSynced: isSynced,
          lines: lines,
        );
      } else {
        _lyricsCache[trackId] = _TrackLyrics.empty;
      }
    } catch (_) {
      _lyricsCache[trackId] = _TrackLyrics.empty;
    } finally {
      if (mounted) {
        setState(() {
          _lyricsLoading = false;
        });
      }
    }
  }

  List<_LyricLine> _parseRawLrcSyncedLines(String rawText) {
    final cleanRaw = rawText.replaceFirst('\uFEFF', '');
    if (cleanRaw.trim().isEmpty) return const [];

    int offsetMs = 0;
    final offsetMatch = RegExp(
      r'^\[offset\s*:\s*([+-]?\d+)\s*\]',
      caseSensitive: false,
      multiLine: true,
    ).firstMatch(cleanRaw);
    if (offsetMatch != null) {
      offsetMs = int.tryParse(offsetMatch.group(1) ?? '0') ?? 0;
    }

    final timeTagRegex = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
    final parsed = <_LyricLine>[];

    for (final rawLine in cleanRaw.split(RegExp(r'\r?\n'))) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty) continue;
      final matches = timeTagRegex.allMatches(trimmed).toList();
      if (matches.isEmpty) continue;

      final lyricText = trimmed.replaceAll(timeTagRegex, '').trim();
      for (final m in matches) {
        final min = int.tryParse(m.group(1) ?? '0') ?? 0;
        final sec = int.tryParse(m.group(2) ?? '0') ?? 0;
        final frac = m.group(3) ?? '';
        int ms = 0;
        if (frac.isNotEmpty) {
          ms = frac.length == 1
              ? (int.tryParse(frac) ?? 0) * 100
              : frac.length == 2
                  ? (int.tryParse(frac) ?? 0) * 10
                  : int.tryParse(frac.substring(0, 3)) ?? 0;
        }
        final rawMs = (min * 60 + sec) * 1000 + ms;
        final adjustedMs = math.max(0, rawMs - offsetMs);
        parsed.add(
          _LyricLine(
            timeMs: adjustedMs,
            text: lyricText,
            isBreak: lyricText.isEmpty,
          ),
        );
      }
    }

    if (parsed.isEmpty) return const [];
    parsed.sort((a, b) => (a.timeMs ?? 0).compareTo(b.timeMs ?? 0));
    return parsed;
  }

  List<_LyricLine> _normalizeSyncedLinesWithBreaks(List<_LyricLine> input) {
    final result = <_LyricLine>[];

    final firstTime = input.first.timeMs;
    if (firstTime != null && firstTime >= 7000 && !input.first.isBreak) {
      result.add(const _LyricLine(timeMs: 0, text: '', isBreak: true));
    }

    for (int i = 0; i < input.length; i++) {
      final curr = input[i];
      if (curr.isBreak) {
        if (result.isNotEmpty && result.last.isBreak) continue;
        result.add(curr);
        continue;
      }

      result.add(curr);

      if (i + 1 < input.length) {
        final next = input[i + 1];
        if (!next.isBreak &&
            curr.timeMs != null &&
            next.timeMs != null &&
            (next.timeMs! - curr.timeMs!) >= 14000) {
          result.add(
            _LyricLine(
              timeMs: curr.timeMs! + 7500,
              text: '',
              isBreak: true,
            ),
          );
        }
      }
    }

    return result;
  }

  int _findActiveLyricIndex(List<_LyricLine> lines, int positionMs) {
    int active = -1;
    for (int i = 0; i < lines.length; i++) {
      final t = lines[i].timeMs;
      if (t != null && t <= positionMs + 150) {
        active = i;
      } else if (t != null && t > positionMs + 150) {
        break;
      }
    }
    return active;
  }

  List<GlobalKey> _getLyricKeys(String trackId, int count) {
    final existing = _lyricLineKeys[trackId];
    if (existing != null && existing.length == count) {
      return existing;
    }
    final generated = List<GlobalKey>.generate(count, (_) => GlobalKey());
    _lyricLineKeys[trackId] = generated;
    return generated;
  }

  void _autoScrollLyricsTo(int activeIdx, List<GlobalKey> keys) {
    if (activeIdx < 0 ||
        activeIdx >= keys.length ||
        _lastActiveLyricIdx == activeIdx) {
      return;
    }
    final lastManual = _lastUserLyricsScrollAt;
    if (lastManual != null &&
        DateTime.now().difference(lastManual).inMilliseconds < 2800) {
      return;
    }
    _lastActiveLyricIdx = activeIdx;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = keys[activeIdx].currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.28,
          duration: const Duration(milliseconds: 420),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  void _dismissPlayer() {
    if (_isDismissing) return;
    _isDismissing = true;
    if (!mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/home');
    }
  }

  ({String singers, String album, String musicDirector}) _extractTrackMeta(
    MediaItem track, [
    String? stationName,
  ]) {
    String cleanMeta(String raw) {
      var val = raw;
      const knownSlugs = [
        'my_playlists',
        'my_playlist',
        'tamil_fm',
        'tamil_hits',
        'artists',
        'music_directors',
        'old_is_gold',
        'ceylon',
        'srilanka',
        'comedy',
        'news',
        'devotional',
        'instrumental',
        'christian',
        'muslim',
        'all',
      ];
      for (final slug in knownSlugs) {
        val = val.replaceAll(RegExp(slug, caseSensitive: false), '');
      }
      return val.replaceAll(RegExp(r'^[•\-\.\s]+|[•\-\.\s]+$'), '').trim();
    }

    String movieFromTitle = '';
    final fromMatch = RegExp(
      r'\((?:from\s+)?([^\)]+)\)|\[(?:from\s+)?([^\]]+)\]',
      caseSensitive: false,
    ).firstMatch(track.title);
    if (fromMatch != null) {
      final rawExtracted = (fromMatch.group(1) ?? fromMatch.group(2) ?? '')
          .trim();
      final cleaned = rawExtracted
          .replaceAll('"', '')
          .replaceAll("'", '')
          .replaceFirst(RegExp(r'^from\s+', caseSensitive: false), '')
          .trim();
      if (cleaned.isNotEmpty &&
          !cleaned.toLowerCase().contains('my_playlist')) {
        movieFromTitle = cleaned;
      }
    }

    final explicitAlbum = (track.extras?['trackAlbum'] ?? '').toString().trim();
    final rawAlbum = movieFromTitle.isNotEmpty
        ? movieFromTitle
        : (explicitAlbum.isNotEmpty
              ? explicitAlbum
              : (track.album ?? '').trim());
    final cleanedAlbum = cleanMeta(rawAlbum);
    final isSameAsHeader = stationName != null &&
        stationName.isNotEmpty &&
        (cleanedAlbum.toLowerCase() == stationName.toLowerCase() ||
            cleanedAlbum.toLowerCase().contains(stationName.toLowerCase()) ||
            stationName.toLowerCase().contains(cleanedAlbum.toLowerCase()));
    final album =
        (cleanedAlbum.isNotEmpty &&
            cleanedAlbum.toLowerCase() != track.title.toLowerCase() &&
            !isSameAsHeader)
        ? cleanedAlbum
        : '';

    final explicitSingers = (track.extras?['singers'] ?? '').toString().trim();
    final rawArtist = explicitSingers.isNotEmpty
        ? explicitSingers
        : (track.artist ?? '');
    var cleanedArtist = cleanMeta(rawArtist);
    final suffixPattern = ' - ${track.title}';
    if (track.title.isNotEmpty &&
        cleanedArtist.toLowerCase().endsWith(suffixPattern.toLowerCase())) {
      cleanedArtist = cleanedArtist
          .substring(0, cleanedArtist.length - suffixPattern.length)
          .trim();
    }
    final singers =
        (cleanedArtist.isNotEmpty &&
            cleanedArtist.toLowerCase() != track.title.toLowerCase() &&
            (stationName == null ||
                cleanedArtist.toLowerCase() != stationName.toLowerCase()))
        ? cleanedArtist
        : '';

    final musicDirector = cleanMeta(
      (track.extras?['musicDirector'] ?? '').toString(),
    );

    return (singers: singers, album: album, musicDirector: musicDirector);
  }

  String _formatTrackSubtitle(MediaItem track, [String? stationName]) {
    final meta = _extractTrackMeta(track, stationName);
    final parts = <String>[
      if (meta.singers.isNotEmpty) meta.singers,
      if (meta.album.isNotEmpty &&
          meta.album.toLowerCase() != meta.singers.toLowerCase())
        meta.album,
      if (meta.musicDirector.isNotEmpty &&
          meta.musicDirector.toLowerCase() != meta.singers.toLowerCase())
        meta.musicDirector,
    ];
    return parts.join(' • ');
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(brandConfigProvider);
    final playerService = ref.watch(radioPlayerServiceProvider);
    final state = playerService.state;
    final station = state.currentStation;

    if (station == null) {
      return Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded),
            onPressed: _dismissPlayer,
          ),
        ),
        body: Center(
          child: Text(
            'வானொலி எதுவும் தேர்ந்தெடுக்கப்படவில்லை',
            style: TextStyle(color: AppColors.textSecondary),
          ),
        ),
      );
    }

    final isFav = ref.watch(favoriteIdsProvider).contains(station.id);
    final currentItemBg = playerService.currentMediaItem;
    final hasPlaylistBg = playerService.hasPlaylist;
    final playlistTracksBg = playerService.playlistTracks;
    final currentTrackIdxBg = playerService.currentTrackIndex;
    final supportsLyricsBg =
        hasPlaylistBg ||
        station.category == 'my_playlists' ||
        ((currentItemBg?.extras?['lyricsUrl'] ?? '').toString().isNotEmpty);
    final displayArtworkBg =
        (currentItemBg?.artUri != null &&
            currentItemBg!.artUri.toString().isNotEmpty)
        ? currentItemBg.artUri.toString()
        : station.logoUrl;
    final showAmbientArtworkBackdrop = displayArtworkBg.isNotEmpty;
    final topSublabel = hasPlaylistBg && playlistTracksBg.isNotEmpty
        ? '(${currentTrackIdxBg + 1} of ${playlistTracksBg.length})'
        : (station.location.isNotEmpty ? station.location : 'LIVE FM');

    return PopScope(
      canPop: !_showLyrics,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _showLyrics) {
          setState(() => _showLyrics = false);
        }
      },
      child: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            Container(
              decoration: BoxDecoration(gradient: AppColors.backgroundGradient),
            ),
            if (showAmbientArtworkBackdrop)
              Positioned.fill(
                child: IgnorePointer(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ImageFiltered(
                        imageFilter: ImageFilter.blur(sigmaX: 55, sigmaY: 55),
                        child: CachedNetworkImage(
                          imageUrl: displayArtworkBg,
                          memCacheWidth: 256,
                          memCacheHeight: 256,
                          fit: BoxFit.cover,
                          errorWidget: (_, __, ___) => const SizedBox.shrink(),
                        ),
                      ),
                      Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              AppColors.mainBackground.withAlpha(185),
                              AppColors.cardBackground.withAlpha(190),
                              AppColors.mainBackground.withAlpha(240),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            SafeArea(
              child: Column(
                children: [
                  // Minimal Top Header (<  |  Title / (1 of N)  |  •••)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onVerticalDragUpdate: (details) {
                      if ((details.primaryDelta ?? 0) > 8) {
                        _dismissPlayer();
                      }
                    },
                    onVerticalDragEnd: (details) {
                      if ((details.primaryVelocity ?? 0) > 150) {
                        _dismissPlayer();
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
                      child: Row(
                        children: [
                          IconButton(
                            icon: const Icon(
                              Icons.arrow_back_ios_new_rounded,
                              size: 20,
                              color: Colors.white,
                            ),
                            tooltip: 'Back',
                            onPressed: _dismissPlayer,
                          ),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  supportsLyricsBg ? station.name : 'RADIO',
                                  style: TextStyle(
                                    fontSize: supportsLyricsBg ? 15 : 13,
                                    fontWeight: supportsLyricsBg
                                        ? FontWeight.w600
                                        : FontWeight.w700,
                                    letterSpacing: supportsLyricsBg ? 0.0 : 2.4,
                                    color: supportsLyricsBg
                                        ? AppColors.textPrimary
                                        : AppColors.textSecondary,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  topSublabel,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                    color: AppColors.textSecondary,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.more_horiz_rounded,
                              size: 24,
                              color: Colors.white,
                            ),
                            tooltip: 'More Options',
                            onPressed: () => _showPlayerOptionsSheet(
                              context,
                              ref,
                              station: station,
                              playerService: playerService,
                              state: state,
                              isFav: isFav,
                              supportsLyrics: supportsLyricsBg,
                              currentItem: currentItemBg,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                // Player Content with Swipe-down Overscroll Detection
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final availableHeight = constraints.maxHeight;
                      final artworkSize = math
                          .min(
                            availableHeight * 0.46,
                            constraints.maxWidth * 0.82,
                          )
                          .clamp(210.0, 330.0);

                      final currentItem = playerService.currentMediaItem;
                      final playlistTracks = playerService.playlistTracks;
                      final hasPlaylist = playerService.hasPlaylist;

                      final displayArtworkUrl =
                          (currentItem?.artUri != null &&
                              currentItem!.artUri.toString().isNotEmpty)
                          ? currentItem.artUri.toString()
                          : station.logoUrl;

                      final displayTitle =
                          (currentItem != null &&
                              currentItem.title.isNotEmpty &&
                              currentItem.title != station.name)
                          ? currentItem.title
                          : station.name;

                      final displaySubtitle = hasPlaylist && currentItem != null
                          ? _formatTrackSubtitle(currentItem, station.name)
                          : (currentItem != null &&
                                (currentItem.artist ?? '').isNotEmpty &&
                                !currentItem.artist!.toLowerCase().contains(
                                  'my_playlist',
                                ))
                          ? currentItem.artist!.replaceAll(
                              RegExp(r'^[•\-\.\s]+|[•\-\.\s]+$'),
                              '',
                            )
                          : (station.tamilName.isNotEmpty
                                ? station.tamilName
                                : (station.location.isNotEmpty &&
                                          station.location != station.name
                                      ? station.location
                                      : ''));

                      final handler = playerService.audioHandler;
                      final player = handler is RadioAudioHandler
                          ? handler.player
                          : null;

                      final supportsLyrics =
                          hasPlaylist ||
                          station.category == 'my_playlists' ||
                          ((currentItem?.extras?['lyricsUrl'] ?? '')
                              .toString()
                              .isNotEmpty);

                      if (_showLyrics &&
                          supportsLyrics &&
                          currentItem != null) {
                        _ensureLyricsLoaded(currentItem);
                      } else if (!supportsLyrics && _showLyrics) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) setState(() => _showLyrics = false);
                        });
                      }

                      return AnimatedSwitcher(
                        duration: const Duration(milliseconds: 280),
                        child: (_showLyrics && supportsLyrics)
                            ? _buildImmersiveLyricsView(
                                key: ValueKey(
                                  'lyrics_screen_${currentItem?.id ?? ''}',
                                ),
                                station: station,
                                currentItem: currentItem,
                                displayArtworkUrl: displayArtworkUrl,
                                displayTitle: displayTitle,
                                displaySubtitle: displaySubtitle,
                                isFav: isFav,
                                hasPlaylist: hasPlaylist,
                                player: player,
                                playerService: playerService,
                                state: state,
                              )
                            : (!supportsLyrics)
                            ? _buildFmTunerRadioView(
                                key: const ValueKey('fm_tuner_radio_view'),
                                context: context,
                                ref: ref,
                                station: station,
                                playerService: playerService,
                                state: state,
                                isFav: isFav,
                              )
                            : NotificationListener<ScrollNotification>(
                                key: const ValueKey('artwork_player_view'),
                                onNotification: (notification) {
                                  if (notification.depth != 0) return false;
                                  if (notification
                                      is ScrollUpdateNotification) {
                                    if (notification.metrics.pixels < -35) {
                                      _dismissPlayer();
                                      return true;
                                    }
                                  } else if (notification
                                      is OverscrollNotification) {
                                    if (notification.overscroll < -10) {
                                      _dismissPlayer();
                                      return true;
                                    }
                                  } else if (notification
                                      is ScrollEndNotification) {
                                    if (notification.metrics.pixels < -15 ||
                                        (notification
                                                    .dragDetails
                                                    ?.primaryVelocity ??
                                                0) >
                                            200) {
                                      _dismissPlayer();
                                      return true;
                                    }
                                  }
                                  return false;
                                },
                                child: SingleChildScrollView(
                                  physics: const BouncingScrollPhysics(
                                    parent: AlwaysScrollableScrollPhysics(),
                                  ),
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                      minHeight: availableHeight,
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 14,
                                      ),
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceEvenly,
                                        children: [
                                          const SizedBox(height: 8),

                                          // Hero Album Artwork (swipe left/right to skip)
                                          GestureDetector(
                                            onHorizontalDragEnd: (details) {
                                              final vel =
                                                  details.primaryVelocity ?? 0;
                                              if (vel < -250) {
                                                if (hasPlaylist) {
                                                  playerService.skipNext();
                                                } else {
                                                  playerService.nextStation();
                                                }
                                              } else if (vel > 250) {
                                                if (hasPlaylist) {
                                                  playerService.skipPrevious();
                                                } else {
                                                  playerService
                                                      .previousStation();
                                                }
                                              }
                                            },
                                            child: Container(
                                              width: artworkSize,
                                              height: artworkSize,
                                              decoration: BoxDecoration(
                                                borderRadius:
                                                    BorderRadius.circular(16),
                                                border: Border.all(
                                                  color: state.isPlaying
                                                      ? AppColors.primaryPurple
                                                            .withAlpha(150)
                                                      : AppColors.cardBorder
                                                            .withAlpha(140),
                                                  width: 1.2,
                                                ),
                                                boxShadow: [
                                                  BoxShadow(
                                                    color: AppColors
                                                        .primaryPurple
                                                        .withAlpha(
                                                          state.isPlaying
                                                              ? 125
                                                              : 55,
                                                        ),
                                                    blurRadius: state.isPlaying
                                                        ? 34
                                                        : 20,
                                                    spreadRadius:
                                                        state.isPlaying ? 4 : 1,
                                                    offset: const Offset(0, 10),
                                                  ),
                                                  if (state.isPlaying)
                                                    BoxShadow(
                                                      color: AppColors
                                                          .neonHighlight
                                                          .withAlpha(55),
                                                      blurRadius: 36,
                                                      spreadRadius: 2,
                                                      offset: const Offset(
                                                        0,
                                                        4,
                                                      ),
                                                    ),
                                                ],
                                              ),
                                              child: ClipRRect(
                                                borderRadius:
                                                    BorderRadius.circular(15),
                                                child: CachedNetworkImage(
                                                  imageUrl: displayArtworkUrl,
                                                  memCacheWidth: 800,
                                                  memCacheHeight: 800,
                                                  maxWidthDiskCache: 900,
                                                  maxHeightDiskCache: 900,
                                                  fit: BoxFit.cover,
                                                  placeholder: (_, __) =>
                                                      Container(
                                                        color: AppColors
                                                            .secondaryBackground,
                                                        child: Icon(
                                                          Icons
                                                              .music_note_rounded,
                                                          size:
                                                              artworkSize * 0.35,
                                                          color: Colors.white
                                                              .withAlpha(120),
                                                        ),
                                                      ),
                                                  errorWidget: (_, __, ___) =>
                                                      Container(
                                                        color: AppColors
                                                            .secondaryBackground,
                                                        child: Icon(
                                                          Icons
                                                              .music_note_rounded,
                                                          size:
                                                              artworkSize * 0.35,
                                                          color: Colors.white
                                                              .withAlpha(120),
                                                        ),
                                                      ),
                                                ),
                                              ),
                                            ),
                                          ),

                                          const SizedBox(height: 16),

                                          // Centered Song Title, Singers, Album & Music Director
                                          Builder(
                                            builder: (context) {
                                              final meta =
                                                  (hasPlaylist &&
                                                      currentItem != null)
                                                  ? _extractTrackMeta(
                                                      currentItem,
                                                      station.name,
                                                    )
                                                  : (
                                                      singers: displaySubtitle,
                                                      album: '',
                                                      musicDirector: '',
                                                    );
                                              final secondaryParts = <String>[
                                                if (meta.album.isNotEmpty)
                                                  meta.album,
                                                if (meta
                                                        .musicDirector
                                                        .isNotEmpty &&
                                                    meta.musicDirector
                                                            .toLowerCase() !=
                                                        meta.singers
                                                            .toLowerCase())
                                                  meta.musicDirector,
                                              ];
                                              return Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 24,
                                                    ),
                                                child: Column(
                                                  children: [
                                                    _MarqueeText(
                                                      text: displayTitle,
                                                      style: TextStyle(
                                                        fontSize: 20,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: AppColors
                                                            .textPrimary,
                                                      ),
                                                    ),
                                                    if (meta
                                                        .singers
                                                        .isNotEmpty) ...[
                                                      const SizedBox(height: 5),
                                                      _MarqueeText(
                                                        text: meta.singers,
                                                        style: TextStyle(
                                                          fontSize: 13.5,
                                                          color: AppColors
                                                              .textSecondary,
                                                          fontWeight:
                                                              FontWeight.w500,
                                                        ),
                                                      ),
                                                    ],
                                                    if (secondaryParts
                                                        .isNotEmpty) ...[
                                                      const SizedBox(height: 3),
                                                      _MarqueeText(
                                                        text: secondaryParts
                                                            .join('  •  '),
                                                        style: TextStyle(
                                                          fontSize: 12,
                                                          color: AppColors
                                                              .neonHighlight
                                                              .withAlpha(220),
                                                          fontWeight:
                                                              FontWeight.w600,
                                                        ),
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                              );
                                            },
                                          ),

                                          // Status message / Error banner & active sleep timer
                                          _buildStatusBanner(
                                            context,
                                            ref,
                                            state,
                                          ),
                                          if (state.sleepTimerRemaining != null)
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                top: 6,
                                              ),
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                      vertical: 4,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: AppColors
                                                      .cardBackground
                                                      .withAlpha(210),
                                                  borderRadius:
                                                      BorderRadius.circular(16),
                                                  border: Border.all(
                                                    color: AppColors
                                                        .neonHighlight
                                                        .withAlpha(150),
                                                  ),
                                                ),
                                                child: Text(
                                                  '${AppStrings.sleepTimer}: ${_formatDuration(state.sleepTimerRemaining!)}',
                                                  style: TextStyle(
                                                    color:
                                                        AppColors.neonHighlight,
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                                ),
                                              ),
                                            ),

                                          // Coral Scrubber Progress Bar or Volume Slider
                                          _buildProgressOrVolumeSlider(
                                            player: player,
                                            state: state,
                                            playerService: playerService,
                                          ),

                                          // Apple Music 5-Control Transport Row
                                          Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 22,
                                            ),
                                            child: Row(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.spaceEvenly,
                                              children: [
                                                if (hasPlaylist &&
                                                    player != null)
                                                  _buildLoopButton(player)
                                                else
                                                  LiveBadge(
                                                    status: station.status,
                                                    compact: true,
                                                  ),
                                                IconButton(
                                                  icon: const Icon(
                                                    Icons.skip_previous_rounded,
                                                    color: Colors.white,
                                                    size: 36,
                                                  ),
                                                  onPressed: () {
                                                    if (hasPlaylist) {
                                                      playerService
                                                          .skipPrevious();
                                                    } else {
                                                      playerService
                                                          .previousStation();
                                                    }
                                                  },
                                                ),
                                                _buildRingPlayPauseButton(
                                                  size: 68,
                                                  iconSize: 38,
                                                  isLoading: state.isLoading,
                                                  isPlaying: state.isPlaying,
                                                  onPressed: () => playerService
                                                      .togglePlayPause(),
                                                ),
                                                IconButton(
                                                  icon: const Icon(
                                                    Icons.skip_next_rounded,
                                                    color: Colors.white,
                                                    size: 36,
                                                  ),
                                                  onPressed: () {
                                                    if (hasPlaylist) {
                                                      playerService.skipNext();
                                                    } else {
                                                      playerService
                                                          .nextStation();
                                                    }
                                                  },
                                                ),
                                                if (hasPlaylist &&
                                                    player != null)
                                                  _buildShuffleButton(player)
                                                else
                                                  IconButton(
                                                    icon: Icon(
                                                      Icons.equalizer_rounded,
                                                      color:
                                                          ref
                                                              .watch(
                                                                equalizerProvider,
                                                              )
                                                              .isEnabled
                                                          ? AppColors
                                                                .neonHighlight
                                                          : AppColors
                                                                .textSecondary,
                                                      size: 24,
                                                    ),
                                                    tooltip: 'Equalizer',
                                                    onPressed: () =>
                                                        _showEqualizerDialog(
                                                          context,
                                                        ),
                                                  ),
                                              ],
                                            ),
                                          ),

                                          // Minimal Centered Bottom Utility Strip (Queue, Lyrics, Favorite)
                                          Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              if (hasPlaylist)
                                                IconButton(
                                                  icon: Badge(
                                                    label: Text(
                                                      '${playlistTracks.length}',
                                                    ),
                                                    backgroundColor:
                                                        AppColors.neonHighlight,
                                                    textColor: Colors.black,
                                                    textStyle: const TextStyle(
                                                      fontSize: 9.5,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                    ),
                                                    child: Icon(
                                                      Icons.queue_music_rounded,
                                                      color: AppColors
                                                          .neonHighlight,
                                                      size: 25,
                                                    ),
                                                  ),
                                                  tooltip: 'Playlist Queue',
                                                  onPressed: () =>
                                                      _showPlaylistSheet(
                                                        context,
                                                        playerService,
                                                      ),
                                                ),
                                              if (supportsLyrics) ...[
                                                if (hasPlaylist)
                                                  const SizedBox(width: 16),
                                                IconButton(
                                                  icon: Icon(
                                                    Icons.lyrics_rounded,
                                                    color:
                                                        AppColors.neonHighlight,
                                                    size: 23,
                                                  ),
                                                  tooltip: 'Lyrics',
                                                  onPressed: () {
                                                    setState(() {
                                                      _showLyrics = true;
                                                      _lastActiveLyricIdx = -1;
                                                      _lastUserLyricsScrollAt =
                                                          null;
                                                    });
                                                    _ensureLyricsLoaded(
                                                      currentItem,
                                                    );
                                                  },
                                                ),
                                              ],
                                              if (hasPlaylist || supportsLyrics)
                                                const SizedBox(width: 16),
                                              IconButton(
                                                icon: Icon(
                                                  isFav
                                                      ? Icons.favorite
                                                      : Icons.favorite_border,
                                                  color: isFav
                                                      ? AppColors.accentPurple
                                                      : AppColors.textSecondary,
                                                  size: 22,
                                                ),
                                                tooltip: 'Favorite',
                                                onPressed: () {
                                                  ref
                                                      .read(
                                                        favoriteIdsProvider
                                                            .notifier,
                                                      )
                                                      .toggle(station.id);
                                                },
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),

                              ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
    );
  }

  Widget _buildStatusBanner(
    BuildContext context,
    WidgetRef ref,
    RadioPlayerState state,
  ) {
    if (state.status == PlayerStatus.error) {
      return Container(
        margin: const EdgeInsets.symmetric(horizontal: 24),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.error.withAlpha(30),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.error.withAlpha(100)),
        ),
        child: Row(
          children: [
            Icon(Icons.info_outline, color: AppColors.error, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                state.errorMessage ?? 'Stream currently unavailable.',
                style: const TextStyle(color: Colors.white, fontSize: 11),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              onPressed: () {
                ref.read(radioPlayerServiceProvider).retry();
              },
              child: Text(
                'Retry',
                style: TextStyle(
                  color: AppColors.neonHighlight,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (state.status == PlayerStatus.loading ||
        state.status == PlayerStatus.buffering ||
        state.status == PlayerStatus.reconnecting) {
      return Container(
        margin: const EdgeInsets.symmetric(horizontal: 24),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: AppColors.primaryPurple.withAlpha(20),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.primaryPurple.withAlpha(80)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(
                  AppColors.neonHighlight,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              state.status == PlayerStatus.buffering
                  ? 'Buffering...'
                  : 'Connecting...',
              style: TextStyle(color: AppColors.neonHighlight, fontSize: 11),
            ),
          ],
        ),
      );
    }

    return const SizedBox.shrink();
  }

  void _showEqualizerDialog(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => const EqualizerSheet(),
    );
  }

  void _showSleepTimerDialog(BuildContext context, WidgetRef ref) {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.cardBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Sleep Timer',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _buildTimerOption(
                ctx,
                ref,
                '15 Minutes',
                const Duration(minutes: 15),
              ),
              _buildTimerOption(
                ctx,
                ref,
                '30 Minutes',
                const Duration(minutes: 30),
              ),
              _buildTimerOption(
                ctx,
                ref,
                '45 Minutes',
                const Duration(minutes: 45),
              ),
              _buildTimerOption(
                ctx,
                ref,
                '60 Minutes',
                const Duration(minutes: 60),
              ),
              Divider(color: AppColors.cardBorder),
              ListTile(
                leading: const Icon(
                  Icons.timer_off_outlined,
                  color: AppColors.error,
                ),
                title: const Text(
                  'Turn Off Timer',
                  style: TextStyle(color: AppColors.error),
                ),
                onTap: () {
                  ref.read(radioPlayerServiceProvider).cancelSleepTimer();
                  Navigator.of(ctx).pop();
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTimerOption(
    BuildContext context,
    WidgetRef ref,
    String title,
    Duration duration,
  ) {
    return ListTile(
      leading: Icon(Icons.alarm, color: AppColors.neonHighlight),
      title: Text(
        title,
        style: const TextStyle(color: Colors.white, fontSize: 14),
      ),
      onTap: () {
        ref.read(radioPlayerServiceProvider).startSleepTimer(duration);
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Sleep timer set for ${duration.inMinutes} minutes'),
            duration: const Duration(seconds: 2),
          ),
        );
      },
    );
  }

  void _showPlaylistSheet(
    BuildContext context,
    RadioPlayerService playerService,
  ) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.65,
          minChildSize: 0.4,
          maxChildSize: 0.92,
          builder: (_, scrollController) {
            final tracks = playerService.playlistTracks;
            final currentIdx = playerService.currentTrackIndex;
            final currentStation = playerService.state.currentStation;
            return Container(
              decoration: BoxDecoration(
                color: AppColors.cardBackground,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(24),
                ),
                border: Border.all(color: AppColors.cardBorder),
              ),
              child: Column(
                children: [
                  const SizedBox(height: 12),
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white.withAlpha(80),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 14,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.queue_music_rounded,
                              color: AppColors.neonHighlight,
                              size: 22,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Playlist Queue (${tracks.length})',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                        Text(
                          'Track ${currentIdx + 1} of ${tracks.length}',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.neonHighlight,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Divider(color: AppColors.cardBorder, height: 1),
                  Expanded(
                    child: ListView.separated(
                      controller: scrollController,
                      itemCount: tracks.length,
                      separatorBuilder: (_, __) =>
                          Divider(color: Colors.white.withAlpha(10), height: 1),
                      itemBuilder: (context, idx) {
                        final track = tracks[idx];
                        final isCurrent = idx == currentIdx;
                        return ListTile(
                          leading: SizedBox(
                            width: 32,
                            child: Center(
                              child: isCurrent && playerService.state.isPlaying
                                  ? const FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: AudioWaveVisualizer(
                                        isPlaying: true,
                                        height: 14,
                                        barCount: 3,
                                      ),
                                    )
                                  : Text(
                                      '${idx + 1}',
                                      style: TextStyle(
                                        color: isCurrent
                                            ? AppColors.neonHighlight
                                            : AppColors.textSecondary,
                                        fontWeight: isCurrent
                                            ? FontWeight.bold
                                            : FontWeight.normal,
                                        fontSize: 13,
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                            ),
                          ),
                          title: Text(
                            track.title,
                            style: TextStyle(
                              color: isCurrent
                                  ? AppColors.neonHighlight
                                  : Colors.white,
                              fontWeight: isCurrent
                                  ? FontWeight.bold
                                  : FontWeight.w600,
                              fontSize: 14,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle:
                              _formatTrackSubtitle(
                                track,
                                currentStation?.name,
                              ).isNotEmpty
                              ? Text(
                                  _formatTrackSubtitle(
                                    track,
                                    currentStation?.name,
                                  ),
                                  style: TextStyle(
                                    color: AppColors.textSecondary,
                                    fontSize: 12,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                )
                              : null,
                          trailing: Icon(
                            isCurrent
                                ? (playerService.state.isPlaying
                                      ? Icons.pause_circle_filled_rounded
                                      : Icons.play_circle_filled_rounded)
                                : Icons.play_arrow_rounded,
                            color: isCurrent
                                ? AppColors.neonHighlight
                                : AppColors.textSecondary,
                            size: 24,
                          ),
                          onTap: () {
                            playerService.skipToTrack(idx);
                            Navigator.of(ctx).pop();
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildRingPlayPauseButton({
    required double size,
    required double iconSize,
    required bool isLoading,
    required bool isPlaying,
    required VoidCallback onPressed,
  }) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppColors.cardBackground.withAlpha(170),
        border: Border.all(
          color: isPlaying ? AppColors.neonHighlight : Colors.white,
          width: 2.5,
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.primaryPurple.withAlpha(isPlaying ? 150 : 75),
            blurRadius: isPlaying ? 20 : 12,
            spreadRadius: isPlaying ? 2 : 0.5,
          ),
          if (isPlaying)
            BoxShadow(
              color: AppColors.neonHighlight.withAlpha(70),
              blurRadius: 24,
              spreadRadius: 2,
            ),
        ],
      ),
      child: isLoading
          ? Padding(
              padding: EdgeInsets.all(size * 0.25),
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                valueColor: AlwaysStoppedAnimation<Color>(
                  AppColors.neonHighlight,
                ),
              ),
            )
          : IconButton(
              icon: Icon(
                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                color: Colors.white,
                size: iconSize,
              ),
              onPressed: onPressed,
            ),
    );
  }

  Widget _buildLoopButton(AudioPlayer player) {
    return StreamBuilder<LoopMode>(
      stream: player.loopModeStream,
      builder: (context, snap) {
        final mode = snap.data ?? LoopMode.off;
        final isActive = mode != LoopMode.off;
        return IconButton(
          icon: Icon(
            mode == LoopMode.one
                ? Icons.repeat_one_rounded
                : Icons.repeat_rounded,
            color: isActive ? AppColors.neonHighlight : AppColors.textSecondary,
            size: 24,
          ),
          tooltip: 'Repeat',
          onPressed: () {
            final next = mode == LoopMode.off
                ? LoopMode.all
                : (mode == LoopMode.all ? LoopMode.one : LoopMode.off);
            player.setLoopMode(next);
          },
        );
      },
    );
  }

  Widget _buildShuffleButton(AudioPlayer player) {
    return StreamBuilder<bool>(
      stream: player.shuffleModeEnabledStream,
      builder: (context, snap) {
        final enabled = snap.data ?? false;
        return IconButton(
          icon: Icon(
            Icons.shuffle_rounded,
            color: enabled ? AppColors.neonHighlight : AppColors.textSecondary,
            size: 24,
          ),
          tooltip: 'Shuffle',
          onPressed: () async {
            final next = !enabled;
            await player.setShuffleModeEnabled(next);
            if (next) {
              await player.shuffle();
            }
          },
        );
      },
    );
  }

  void _showPlayerOptionsSheet(
    BuildContext context,
    WidgetRef ref, {
    required dynamic station,
    required RadioPlayerService playerService,
    required RadioPlayerState state,
    required bool isFav,
    required bool supportsLyrics,
    required MediaItem? currentItem,
  }) {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.cardBackground,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: AppColors.cardBorder, width: 1),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: AppColors.textMuted,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                ListTile(
                  leading: Icon(
                    isFav ? Icons.favorite : Icons.favorite_border,
                    color: isFav ? AppColors.accentPurple : Colors.white,
                  ),
                  title: Text(
                    isFav ? 'Remove from Favorites' : 'Add to Favorites',
                    style: const TextStyle(color: Colors.white),
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    ref.read(favoriteIdsProvider.notifier).toggle(station.id);
                  },
                ),
                if (supportsLyrics)
                  ListTile(
                    leading: Icon(
                      _showLyrics ? Icons.album_rounded : Icons.lyrics_rounded,
                      color: AppColors.neonHighlight,
                    ),
                    title: Text(
                      _showLyrics ? 'Show Album Artwork' : 'Show Lyrics',
                      style: const TextStyle(color: Colors.white),
                    ),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      setState(() {
                        _showLyrics = !_showLyrics;
                        _lastActiveLyricIdx = -1;
                        _lastUserLyricsScrollAt = null;
                      });
                      if (_showLyrics) _ensureLyricsLoaded(currentItem);
                    },
                  ),
                if (playerService.hasPlaylist)
                  ListTile(
                    leading: Icon(
                      Icons.queue_music_rounded,
                      color: AppColors.neonHighlight,
                    ),
                    title: Text(
                      'Playlist Queue (${playerService.playlistTracks.length})',
                      style: const TextStyle(color: Colors.white),
                    ),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _showPlaylistSheet(context, playerService);
                    },
                  ),
                ListTile(
                  leading: Icon(
                    Icons.equalizer_rounded,
                    color: AppColors.neonHighlight,
                  ),
                  title: const Text(
                    'Audio Equalizer',
                    style: TextStyle(color: Colors.white),
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _showEqualizerDialog(context);
                  },
                ),
                ListTile(
                  leading: Icon(
                    Icons.timer_outlined,
                    color: AppColors.neonHighlight,
                  ),
                  title: Text(
                    state.sleepTimerRemaining != null
                        ? 'Sleep Timer (${_formatDuration(state.sleepTimerRemaining!)})'
                        : 'Sleep Timer',
                    style: const TextStyle(color: Colors.white),
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _showSleepTimerDialog(context, ref);
                  },
                ),
                ListTile(
                  leading: const Icon(
                    Icons.share_outlined,
                    color: Colors.white,
                  ),
                  title: const Text(
                    'Share',
                    style: TextStyle(color: Colors.white),
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    final link = station.websiteUrl.isNotEmpty
                        ? station.websiteUrl
                        : AppStrings.playStoreUrl;
                    Share.share(
                      '📻 Listening to ${station.name} on ${BrandConfigService.instance.appFullName}!\n\n👉 Tune in: $link',
                      subject: station.name,
                    );
                  },
                ),
                Divider(
                  color: AppColors.cardBorder.withAlpha(120),
                  height: 12,
                ),
                ListTile(
                  leading: Icon(
                    Icons.stop_circle_outlined,
                    color: AppColors.error,
                  ),
                  title: Text(
                    'Stop & Close Player',
                    style: TextStyle(
                      color: AppColors.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    await playerService.closePlayer();
                    if (mounted) {
                      _dismissPlayer();
                    }
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildLyricsEntryPill({
    required bool active,
    required VoidCallback onTap,
  }) {
    final radius = BorderRadius.circular(20);
    return Material(
      color: Colors.transparent,
      borderRadius: radius,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        splashColor: AppColors.neonHighlight.withAlpha(55),
        highlightColor: AppColors.primaryPurple.withAlpha(45),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: radius,
            gradient: active
                ? AppColors.primaryGradient
                : LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      AppColors.primaryPurple.withAlpha(70),
                      AppColors.cardBackground.withAlpha(220),
                      AppColors.accentPurple.withAlpha(55),
                    ],
                  ),
            border: Border.all(
              color: active
                  ? AppColors.neonHighlight.withAlpha(180)
                  : AppColors.neonHighlight.withAlpha(110),
              width: 1.1,
            ),
            boxShadow: [
              BoxShadow(
                color:
                    (active ? AppColors.primaryPurple : AppColors.neonHighlight)
                        .withAlpha(active ? 110 : 40),
                blurRadius: active ? 16 : 12,
                spreadRadius: 0.5,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                active ? Icons.album_rounded : Icons.lyrics_rounded,
                size: 15.5,
                color: active ? Colors.white : AppColors.neonHighlight,
              ),
              const SizedBox(width: 5.5),
              Text(
                active ? 'Artwork' : 'Lyrics',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.25,
                  color: Colors.white,
                  shadows: [
                    Shadow(color: Colors.black.withAlpha(90), blurRadius: 4),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProgressOrVolumeSlider({
    required AudioPlayer? player,
    required RadioPlayerState state,
    required RadioPlayerService playerService,
    bool compact = false,
  }) {
    return StreamBuilder<Duration>(
      stream: player?.positionStream,
      initialData: player?.position ?? Duration.zero,
      builder: (context, posSnapshot) {
        final rawPosition = posSnapshot.data ?? Duration.zero;
        final rawDuration = player?.duration ?? Duration.zero;
        final usePendingResume =
            rawDuration <= Duration.zero &&
            playerService.hasPendingResume &&
            playerService.pendingResumeDuration > Duration.zero;
        final position = usePendingResume
            ? playerService.pendingResumePosition
            : rawPosition;
        final duration = usePendingResume
            ? playerService.pendingResumeDuration
            : rawDuration;
        final hasDuration = duration > Duration.zero;

        if (hasDuration) {
          return Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 16),
            child: Column(
              children: [
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: compact ? 2.5 : 3.0,
                    thumbShape: RoundSliderThumbShape(
                      enabledThumbRadius: compact ? 5 : 5.5,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 13,
                    ),
                    activeTrackColor: AppColors.neonHighlight,
                    inactiveTrackColor: AppColors.primaryPurple.withAlpha(65),
                    thumbColor: Colors.white,
                    overlayColor: AppColors.primaryPurple.withAlpha(45),
                  ),
                  child: Slider(
                    value: position.inMilliseconds.toDouble().clamp(
                      0.0,
                      duration.inMilliseconds.toDouble(),
                    ),
                    min: 0.0,
                    max: duration.inMilliseconds.toDouble(),
                    onChanged: (val) {
                      _lastUserLyricsScrollAt = null;
                      _lastActiveLyricIdx = -1;
                      player?.seek(Duration(milliseconds: val.toInt()));
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _formatDuration(position),
                        style: TextStyle(
                          fontSize: compact ? 11 : 12,
                          color: AppColors.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        _formatDuration(duration),
                        style: TextStyle(
                          fontSize: compact ? 11 : 12,
                          color: AppColors.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Row(
            children: [
              IconButton(
                icon: Icon(
                  state.isMuted
                      ? Icons.volume_off_rounded
                      : Icons.volume_down_rounded,
                  color: AppColors.textSecondary,
                  size: 20,
                ),
                onPressed: () => playerService.toggleMute(),
              ),
              Expanded(
                child: Slider(
                  value: state.isMuted ? 0.0 : state.volume,
                  min: 0.0,
                  max: 1.0,
                  onChanged: (val) => playerService.setVolume(val),
                ),
              ),
              Icon(
                Icons.volume_up_rounded,
                color: AppColors.textSecondary,
                size: 20,
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildImmersiveLyricsView({
    Key? key,
    required dynamic station,
    required MediaItem? currentItem,
    required String displayArtworkUrl,
    required String displayTitle,
    required String displaySubtitle,
    required bool isFav,
    required bool hasPlaylist,
    required AudioPlayer? player,
    required RadioPlayerService playerService,
    required RadioPlayerState state,
  }) {
    final trackId = currentItem?.id ?? '';
    final cachedLyrics = _lyricsCache[trackId];
    final isLoading = _lyricsLoading && cachedLyrics == null;

    Widget lyricsBody;
    if (isLoading) {
      lyricsBody = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(
              strokeWidth: 2.5,
              valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
            ),
            const SizedBox(height: 14),
            Text(
              'Loading lyrics...',
              style: TextStyle(
                color: Colors.white.withAlpha(180),
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    } else if (cachedLyrics == null ||
        !cachedLyrics.hasLyrics ||
        cachedLyrics.lines.isEmpty) {
      lyricsBody = Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.format_quote_rounded,
                size: 46,
                color: Colors.white.withAlpha(110),
              ),
              const SizedBox(height: 12),
              const Text(
                'Looks like there aren’t any lyrics for this song yet',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 17,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Upload a matching .lrc file in Google Drive or paste lyrics in Admin.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withAlpha(155),
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 18),
              TextButton.icon(
                onPressed: () => setState(() => _showLyrics = false),
                icon: const Icon(Icons.album_rounded, color: Colors.white),
                label: const Text(
                  'Show Artwork',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                style: TextButton.styleFrom(
                  backgroundColor: Colors.white.withAlpha(24),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    } else {
      final keys = _getLyricKeys(trackId, cachedLyrics.lines.length);
      lyricsBody = StreamBuilder<Duration>(
        stream: player?.positionStream,
        initialData: player?.position ?? Duration.zero,
        builder: (context, posSnap) {
          final streamPosMs = (posSnap.data ?? Duration.zero).inMilliseconds;
          final posMs =
              (streamPosMs == 0 && playerService.hasPendingResume)
                  ? playerService.pendingResumePosition.inMilliseconds
                  : streamPosMs;
          final lines = cachedLyrics.lines;
          final activeIdx = cachedLyrics.isSynced
              ? _findActiveLyricIndex(lines, posMs)
              : -1;
          if (cachedLyrics.isSynced && activeIdx >= 0) {
            _autoScrollLyricsTo(activeIdx, keys);
          }

          return ShaderMask(
            shaderCallback: (bounds) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.transparent,
                Colors.white,
                Colors.white,
                Colors.transparent,
              ],
              stops: [0.0, 0.08, 0.86, 1.0],
            ).createShader(bounds),
            blendMode: BlendMode.dstIn,
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification is ScrollUpdateNotification &&
                    notification.dragDetails != null) {
                  _lastUserLyricsScrollAt = DateTime.now();
                }
                return false;
              },
              child: SingleChildScrollView(
                controller: _lyricsScrollController,
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                padding: const EdgeInsets.fromLTRB(26, 28, 26, 140),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (int idx = 0; idx < lines.length; idx++)
                      _buildAppleMusicLyricLine(
                        lineKey: keys[idx],
                        line: lines[idx],
                        isSynced: cachedLyrics.isSynced,
                        isActive: idx == activeIdx,
                        isPassed:
                            cachedLyrics.isSynced &&
                            activeIdx >= 0 &&
                            idx < activeIdx,
                        isPlaying: state.isPlaying,
                        breakProgress:
                            (lines[idx].isBreak &&
                                idx == activeIdx &&
                                lines[idx].timeMs != null)
                            ? (((posMs - lines[idx].timeMs!) /
                                      math.max(
                                        1000,
                                        ((idx + 1 < lines.length &&
                                                    lines[idx + 1].timeMs !=
                                                        null)
                                                ? lines[idx + 1].timeMs!
                                                : (player
                                                          ?.duration
                                                          ?.inMilliseconds ??
                                                      (lines[idx].timeMs! +
                                                          8000))) -
                                            lines[idx].timeMs!,
                                      ))
                                  .clamp(0.0, 1.0))
                            : (idx < activeIdx ? 1.0 : 0.0),
                        onTap: lines[idx].timeMs != null && player != null
                            ? () {
                                _lastUserLyricsScrollAt = null;
                                _lastActiveLyricIdx = -1;
                                player.seek(
                                  Duration(milliseconds: lines[idx].timeMs!),
                                );
                              }
                            : null,
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    }

    return Column(
      key: key,
      children: [
        // Compact Sticky Header (Apple Music / Amazon Music style thumbnail + title)
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 6, 18, 6),
          child: Row(
            children: [
              GestureDetector(
                onTap: () => setState(() => _showLyrics = false),
                child: Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withAlpha(90),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: CachedNetworkImage(
                      imageUrl: displayArtworkUrl,
                      memCacheWidth: 160,
                      memCacheHeight: 160,
                      fit: BoxFit.cover,
                      errorWidget: (_, __, ___) => Container(
                        color: AppColors.secondaryBackground,
                        child: const Icon(
                          Icons.music_note_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => _showLyrics = false),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayTitle,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (displaySubtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          displaySubtitle,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: Colors.white.withAlpha(175),
                            fontWeight: FontWeight.w500,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              IconButton(
                icon: Icon(
                  isFav ? Icons.favorite : Icons.favorite_border,
                  color: isFav
                      ? AppColors.accentPurple
                      : Colors.white.withAlpha(215),
                  size: 22,
                ),
                onPressed: () {
                  ref.read(favoriteIdsProvider.notifier).toggle(station.id);
                },
              ),
            ],
          ),
        ),

        // Borderless Full-Height Scrolling Lyrics Canvas
        Expanded(child: lyricsBody),

        // Docked Compact Controls + Apple Music Quote Toggle
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildProgressOrVolumeSlider(
                player: player,
                state: state,
                playerService: playerService,
                compact: true,
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  if (hasPlaylist)
                    IconButton(
                      icon: Icon(
                        Icons.queue_music_rounded,
                        color: Colors.white.withAlpha(210),
                        size: 24,
                      ),
                      tooltip: 'Playlist Queue',
                      onPressed: () =>
                          _showPlaylistSheet(context, playerService),
                    )
                  else
                    const SizedBox(width: 48),
                  IconButton(
                    icon: const Icon(
                      Icons.skip_previous_rounded,
                      color: Colors.white,
                      size: 34,
                    ),
                    onPressed: () {
                      if (hasPlaylist) {
                        playerService.skipPrevious();
                      } else {
                        playerService.previousStation();
                      }
                    },
                  ),
                  _buildRingPlayPauseButton(
                    size: 56,
                    iconSize: 32,
                    isLoading: state.isLoading,
                    isPlaying: state.isPlaying,
                    onPressed: () => playerService.togglePlayPause(),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.skip_next_rounded,
                      color: Colors.white,
                      size: 34,
                    ),
                    onPressed: () {
                      if (hasPlaylist) {
                        playerService.skipNext();
                      } else {
                        playerService.nextStation();
                      }
                    },
                  ),
                  _buildLyricsEntryPill(
                    active: true,
                    onTap: () => setState(() => _showLyrics = false),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAppleMusicLyricLine({
    required GlobalKey lineKey,
    required _LyricLine line,
    required bool isSynced,
    required bool isActive,
    required bool isPassed,
    bool isPlaying = false,
    double breakProgress = 0.0,
    required VoidCallback? onTap,
  }) {
    if (line.isBreak) {
      return GestureDetector(
        key: lineKey,
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: _InstrumentalBreakDots(
          isActive: isActive,
          isPassed: isPassed,
          isPlaying: isPlaying,
          progress: breakProgress,
        ),
      );
    }

    final textColor = !isSynced
        ? Colors.white.withAlpha(220)
        : isActive
        ? Colors.white
        : (isPassed ? Colors.white.withAlpha(55) : Colors.white.withAlpha(120));

    return GestureDetector(
      key: lineKey,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: AnimatedScale(
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          scale: isActive ? 1.02 : 1.0,
          alignment: Alignment.centerLeft,
          child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOut,
            textAlign: TextAlign.left,
            style: AppFonts.lyrics(
              fontSize: !isSynced ? 15 : (isActive ? 18 : 15),
              height: 1.34,
              letterSpacing: isActive ? -0.35 : -0.15,
              fontWeight: !isSynced
                  ? AppFonts.lyricsUnsyncedWeight
                  : (isActive
                        ? AppFonts.lyricsActiveWeight
                        : AppFonts.lyricsInactiveWeight),
              color: textColor,
              shadows: isActive
                  ? [Shadow(color: Colors.white.withAlpha(75), blurRadius: 16)]
                  : null,
            ),
            child: SizedBox(width: double.infinity, child: Text(line.text)),
          ),
        ),
      ),
    );
  }

  double _resolveStationFrequency(RadioStation st) {
    final match = RegExp(r'(\d{2,3}(?:\.\d)?)').firstMatch(st.frequency);
    if (match != null) {
      final parsed = double.tryParse(match.group(1) ?? '');
      if (parsed != null && parsed >= 87.5 && parsed <= 108.5) {
        return double.parse(parsed.toStringAsFixed(1));
      }
    }
    // Deterministic odd-tenth FM frequency in [88.1 .. 107.9]
    int hash = 0;
    for (final code in st.id.codeUnits) {
      hash = (hash * 31 + code) & 0x7fffffff;
    }
    final step = hash % 99; // 0..98 -> 88.1 .. 107.7 in 0.2 steps
    return double.parse((88.1 + step * 0.2).toStringAsFixed(1));
  }

  Widget _buildFmTunerRadioView({
    Key? key,
    required BuildContext context,
    required WidgetRef ref,
    required RadioStation station,
    required RadioPlayerService playerService,
    required RadioPlayerState state,
    required bool isFav,
  }) {
    final allStations = ref.watch(allStationsProvider).valueOrNull ?? const [];
    final liveFmStations = allStations
        .where((s) => s.status.isPlayable && s.category != 'my_playlists')
        .toList();

    final stationFreq = _resolveStationFrequency(station);
    final shownFreq = (_dragFrequencyMhz ?? stationFreq).clamp(87.5, 108.5);
    final statusColor = state.status == PlayerStatus.error
        ? AppColors.error
        : (state.isPlaying
              ? const Color(0xFF10B981)
              : (state.isLoading || state.status == PlayerStatus.reconnecting
                    ? AppColors.neonHighlight
                    : AppColors.textSecondary));

    final statusLabel = state.status == PlayerStatus.error
        ? 'Offline / Error'
        : state.status == PlayerStatus.reconnecting
        ? 'Reconnecting...'
        : state.isLoading
        ? 'Buffering...'
        : (state.isPlaying ? 'LIVE' : 'Paused');

    return Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
      child: Column(
        children: [
          const Spacer(flex: 2),

          // Hero Frequency Number + MHz label
          Text(
            shownFreq.toStringAsFixed(1),
            style: TextStyle(
              fontSize: 68,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              letterSpacing: -1.5,
              height: 1.0,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'MHz',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w500,
              color: AppColors.textSecondary,
              letterSpacing: 1.2,
            ),
          ),

          const Spacer(flex: 2),

          // Rounded Station Card (matches reference BBC World Service card)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: AppColors.cardBackground.withAlpha(220),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: AppColors.cardBorder.withAlpha(180),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withAlpha(70),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    width: 54,
                    height: 54,
                    color: AppColors.secondaryBackground,
                    child: CachedNetworkImage(
                      imageUrl: station.logoUrl,
                      memCacheWidth: 160,
                      memCacheHeight: 160,
                      fit: BoxFit.cover,
                      placeholder: (_, __) => Icon(
                        Icons.radio,
                        color: AppColors.primaryPurple,
                        size: 28,
                      ),
                      errorWidget: (_, __, ___) => Icon(
                        Icons.radio,
                        color: AppColors.accentPurple,
                        size: 28,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        station.name,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: statusColor,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              station.tamilName.isNotEmpty
                                  ? '${station.tamilName} • $statusLabel'
                                  : statusLabel,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: AppColors.textSecondary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(
                    Icons.equalizer_rounded,
                    color: AppColors.neonHighlight,
                    size: 22,
                  ),
                  tooltip: 'Equalizer',
                  onPressed: () => _showEqualizerDialog(context),
                ),
              ],
            ),
          ),

          const Spacer(flex: 2),

          // Interactive Analog FM Tuner Dial Ruler with Center Red Needle
          _FmTunerDial(
            frequencyMhz: shownFreq,
            isDragging: _dragFrequencyMhz != null,
            onDragUpdate: (deltaPx) {
              // 54 px per 1.0 MHz
              final current = _dragFrequencyMhz ?? stationFreq;
              final next = (current - deltaPx / 54.0).clamp(87.5, 108.5);
              setState(() => _dragFrequencyMhz = next);
            },
            onDragEnd: () {
              final targetFreq = _dragFrequencyMhz;
              setState(() => _dragFrequencyMhz = null);
              if (targetFreq == null || liveFmStations.isEmpty) return;
              RadioStation closest = liveFmStations.first;
              double bestDiff = double.infinity;
              for (final candidate in liveFmStations) {
                final diff =
                    (_resolveStationFrequency(candidate) - targetFreq).abs();
                if (diff < bestDiff) {
                  bestDiff = diff;
                  closest = candidate;
                }
              }
              if (closest.id != station.id) {
                playerService.playStation(closest);
              }
            },
          ),

          const Spacer(flex: 2),

          // Clean 5-Button Transport Row (Sleep Moon | Prev | Big Purple Play/Pause | Next | Heart)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton(
                icon: Icon(
                  state.sleepTimerRemaining != null
                      ? Icons.bedtime_rounded
                      : Icons.bedtime_outlined,
                  color: state.sleepTimerRemaining != null
                      ? AppColors.neonHighlight
                      : AppColors.textSecondary,
                  size: 24,
                ),
                tooltip: 'Sleep Timer',
                onPressed: () => _showSleepTimerDialog(context, ref),
              ),
              IconButton(
                icon: const Icon(
                  Icons.fast_rewind_rounded,
                  color: Colors.white,
                  size: 34,
                ),
                tooltip: 'Previous Station',
                onPressed: () => playerService.previousStation(),
              ),
              Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: AppColors.primaryGradient,
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primaryPurple.withAlpha(135),
                      blurRadius: 22,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: state.isLoading ||
                        state.status == PlayerStatus.reconnecting
                    ? const Padding(
                        padding: EdgeInsets.all(20),
                        child: CircularProgressIndicator(
                          strokeWidth: 2.8,
                          valueColor:
                              AlwaysStoppedAnimation<Color>(Colors.white),
                        ),
                      )
                    : IconButton(
                        padding: EdgeInsets.zero,
                        icon: Icon(
                          state.isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 36,
                        ),
                        onPressed: () => playerService.togglePlayPause(),
                      ),
              ),
              IconButton(
                icon: const Icon(
                  Icons.fast_forward_rounded,
                  color: Colors.white,
                  size: 34,
                ),
                tooltip: 'Next Station',
                onPressed: () => playerService.nextStation(),
              ),
              IconButton(
                icon: Icon(
                  isFav ? Icons.favorite : Icons.favorite_border,
                  color: isFav ? AppColors.accentPurple : Colors.white,
                  size: 25,
                ),
                tooltip: 'Favorite',
                onPressed: () =>
                    ref.read(favoriteIdsProvider.notifier).toggle(station.id),
              ),
            ],
          ),

          const Spacer(flex: 1),
        ],
      ),
    );
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

class _MarqueeText extends StatefulWidget {
  final String text;
  final TextStyle style;

  const _MarqueeText({
    required this.text,
    required this.style,
  });

  @override
  State<_MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<_MarqueeText> {
  final ScrollController _scrollCtrl = ScrollController();
  int _loopGeneration = 0;

  @override
  void initState() {
    super.initState();
    _scheduleMarquee();
  }

  @override
  void didUpdateWidget(covariant _MarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text || oldWidget.style != widget.style) {
      _scheduleMarquee();
    }
  }

  @override
  void dispose() {
    _loopGeneration++;
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scheduleMarquee() {
    final gen = ++_loopGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || gen != _loopGeneration) return;
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.jumpTo(0.0);
      }
      _runMarqueeLoop(gen);
    });
  }

  Future<void> _runMarqueeLoop(int gen) async {
    while (mounted && gen == _loopGeneration) {
      await Future.delayed(const Duration(milliseconds: 1400));
      if (!mounted || gen != _loopGeneration || !_scrollCtrl.hasClients) return;
      final maxExtent = _scrollCtrl.position.maxScrollExtent;
      if (maxExtent <= 2.0) return;

      final durationMs = ((maxExtent / 36.0) * 1000).round().clamp(1200, 14000);
      try {
        await _scrollCtrl.animateTo(
          maxExtent,
          duration: Duration(milliseconds: durationMs),
          curve: Curves.linear,
        );
      } catch (_) {
        return;
      }

      await Future.delayed(const Duration(milliseconds: 1200));
      if (!mounted || gen != _loopGeneration || !_scrollCtrl.hasClients) return;

      try {
        await _scrollCtrl.animateTo(
          0.0,
          duration: const Duration(milliseconds: 700),
          curve: Curves.easeOutCubic,
        );
      } catch (_) {
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: widget.style),
          maxLines: 1,
          textDirection: Directionality.of(context),
        )..layout(maxWidth: double.infinity);

        final isOverflowing = painter.width > constraints.maxWidth - 2;
        if (!isOverflowing) {
          return Text(
            widget.text,
            textAlign: TextAlign.center,
            style: widget.style,
            maxLines: 1,
          );
        }

        return ShaderMask(
          shaderCallback: (bounds) => const LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              Colors.transparent,
              Colors.white,
              Colors.white,
              Colors.transparent,
            ],
            stops: [0.0, 0.04, 0.94, 1.0],
          ).createShader(bounds),
          blendMode: BlendMode.dstIn,
          child: SingleChildScrollView(
            controller: _scrollCtrl,
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              widget.text,
              style: widget.style,
              maxLines: 1,
            ),
          ),
        );
      },
    );
  }
}

class _FmTunerDial extends StatefulWidget {
  final double frequencyMhz;
  final bool isDragging;
  final ValueChanged<double> onDragUpdate;
  final VoidCallback onDragEnd;

  const _FmTunerDial({
    required this.frequencyMhz,
    required this.isDragging,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  @override
  State<_FmTunerDial> createState() => _FmTunerDialState();
}

class _FmTunerDialState extends State<_FmTunerDial>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late double _animatedFreq;
  double _startFreq = 98.3;
  double _targetFreq = 98.3;

  @override
  void initState() {
    super.initState();
    _animatedFreq = widget.frequencyMhz;
    _startFreq = widget.frequencyMhz;
    _targetFreq = widget.frequencyMhz;
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    )..addListener(() {
        final t = Curves.easeOutCubic.transform(_ctrl.value);
        setState(() {
          _animatedFreq = _startFreq + (_targetFreq - _startFreq) * t;
        });
      });
  }

  @override
  void didUpdateWidget(covariant _FmTunerDial oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.frequencyMhz - widget.frequencyMhz).abs() > 0.001) {
      if (widget.isDragging) {
        _ctrl.stop();
        _animatedFreq = widget.frequencyMhz;
        _targetFreq = widget.frequencyMhz;
      } else {
        _startFreq = _animatedFreq;
        _targetFreq = widget.frequencyMhz;
        _ctrl.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: (d) => widget.onDragUpdate(d.delta.dx),
      onHorizontalDragEnd: (_) => widget.onDragEnd(),
      child: SizedBox(
        height: 86,
        width: double.infinity,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: ShaderMask(
                shaderCallback: (bounds) => const LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    Colors.transparent,
                    Colors.white,
                    Colors.white,
                    Colors.transparent,
                  ],
                  stops: [0.0, 0.14, 0.86, 1.0],
                ).createShader(bounds),
                blendMode: BlendMode.dstIn,
                child: CustomPaint(
                  painter: _FmDialPainter(
                    centerFreqMhz: _animatedFreq,
                    majorTickColor: Colors.white.withAlpha(210),
                    minorTickColor: Colors.white.withAlpha(85),
                    labelColor: Colors.white.withAlpha(220),
                  ),
                ),
              ),
            ),
            // Center Red Tuner Needle
            Container(
              width: 3.5,
              height: 68,
              decoration: BoxDecoration(
                color: const Color(0xFFEF4444),
                borderRadius: BorderRadius.circular(2),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFFEF4444).withAlpha(150),
                    blurRadius: 8,
                    spreadRadius: 0.5,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FmDialPainter extends CustomPainter {
  final double centerFreqMhz;
  final Color majorTickColor;
  final Color minorTickColor;
  final Color labelColor;

  _FmDialPainter({
    required this.centerFreqMhz,
    required this.majorTickColor,
    required this.minorTickColor,
    required this.labelColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const pxPerMhz = 54.0;
    const stepMhz = 0.2;
    final centerX = size.width / 2;

    final visibleHalfMhz = (size.width / 2) / pxPerMhz + 1.0;
    final minTick =
        (((centerFreqMhz - visibleHalfMhz) / stepMhz).floor() * stepMhz);
    final maxTick =
        (((centerFreqMhz + visibleHalfMhz) / stepMhz).ceil() * stepMhz);

    final majorPaint = Paint()
      ..color = majorTickColor
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;

    final minorPaint = Paint()
      ..color = minorTickColor
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;

    for (double f = minTick; f <= maxTick + 0.001; f += stepMhz) {
      final rounded = (f * 10).round(); // tenths
      if (rounded < 870 || rounded > 1090) continue;

      final x = centerX + (f - centerFreqMhz) * pxPerMhz;
      if (x < -20 || x > size.width + 20) continue;

      final isMajor = rounded % 10 == 0;
      if (isMajor) {
        canvas.drawLine(
          Offset(x, 34),
          Offset(x, 70),
          majorPaint,
        );
        final tp = TextPainter(
          text: TextSpan(
            text: '${rounded ~/ 10}',
            style: TextStyle(
              color: labelColor,
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x - tp.width / 2, 8));
      } else {
        canvas.drawLine(
          Offset(x, 44),
          Offset(x, 62),
          minorPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _FmDialPainter oldDelegate) {
    return (oldDelegate.centerFreqMhz - centerFreqMhz).abs() > 0.001;
  }
}

/// Apple Music-style animated triple-dot indicator for instrumental breaks.
/// Smoothly expands at break start, waves and fills dots 1->2->3 across the
/// duration of the break, and pulses/collapses cleanly as the next lyric starts.
class _InstrumentalBreakDots extends StatefulWidget {
  final bool isActive;
  final bool isPassed;
  final bool isPlaying;
  final double progress;

  const _InstrumentalBreakDots({
    required this.isActive,
    required this.isPassed,
    required this.isPlaying,
    required this.progress,
  });

  @override
  State<_InstrumentalBreakDots> createState() => _InstrumentalBreakDotsState();
}

class _InstrumentalBreakDotsState extends State<_InstrumentalBreakDots>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1700),
    );
    if (widget.isActive && widget.isPlaying) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant _InstrumentalBreakDots oldWidget) {
    super.didUpdateWidget(oldWidget);
    final shouldAnimate = widget.isActive && widget.isPlaying;
    if (shouldAnimate && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!shouldAnimate && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final endingSoon = widget.isActive && widget.progress >= 0.86;
    return AnimatedPadding(
      duration: const Duration(milliseconds: 360),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.symmetric(vertical: widget.isActive ? 16 : 10),
      child: AnimatedScale(
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeOutBack,
        scale: widget.isActive ? (endingSoon ? 1.18 : 1.08) : 0.88,
        alignment: Alignment.centerLeft,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 340),
          curve: Curves.easeOut,
          opacity: widget.isActive
              ? 1.0
              : (widget.isPassed ? 0.25 : 0.48),
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final t = _controller.value * 2 * math.pi;
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(3, (i) {
                  // Sequential fill across start -> end of the instrumental break
                  final segFill =
                      ((widget.progress - i / 3.0) * 3.0).clamp(0.0, 1.0);
                  final wave = widget.isActive && widget.isPlaying
                      ? math.sin(t - i * 0.95)
                      : 0.0;
                  final dy = widget.isActive && widget.isPlaying
                      ? -3.4 * wave
                      : 0.0;
                  final scale = widget.isActive
                      ? 0.88 + (0.28 * segFill) + (0.14 * wave)
                      : 0.9;

                  final dotColor = widget.isActive
                      ? Color.lerp(
                          Colors.white.withAlpha(115),
                          endingSoon ? AppColors.neonHighlight : Colors.white,
                          segFill,
                        )!
                      : Colors.white;

                  return Transform.translate(
                    offset: Offset(0, dy),
                    child: Transform.scale(
                      scale: scale,
                      child: Container(
                        margin: const EdgeInsets.only(right: 10),
                        width: 8.5,
                        height: 8.5,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: dotColor,
                          boxShadow: widget.isActive && segFill > 0.15
                              ? [
                                  BoxShadow(
                                    color: dotColor.withAlpha(
                                      (120 * segFill).round(),
                                    ),
                                    blurRadius: 8 + (4 * segFill),
                                    spreadRadius: 0.6 * segFill,
                                  ),
                                ]
                              : null,
                        ),
                      ),
                    ),
                  );
                }),
              );
            },
          ),
        ),
      ),
    );
  }
}
