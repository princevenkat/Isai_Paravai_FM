import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;
import 'package:audio_service/audio_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/config/api_config.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/theme/app_fonts.dart';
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

  const _LyricLine({this.timeMs, required this.text});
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
  final ScrollController _playlistScrollController = ScrollController();
  final ScrollController _lyricsScrollController = ScrollController();
  int? _lastScrolledTrackIdx;
  bool _showLyrics = false;
  bool _lyricsLoading = false;
  String _loadedLyricsTrackId = '';
  int _lastActiveLyricIdx = -1;
  DateTime? _lastUserLyricsScrollAt;
  final Map<String, _TrackLyrics> _lyricsCache = {};
  final Map<String, List<GlobalKey>> _lyricLineKeys = {};

  @override
  void dispose() {
    _playlistScrollController.dispose();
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
        final rawLines = (json['lines'] as List<dynamic>? ?? []);
        final lines = rawLines
            .map(
              (e) => _LyricLine(
                timeMs: (e['timeMs'] as num?)?.toInt(),
                text: (e['text'] ?? '').toString(),
              ),
            )
            .where((l) => l.text.trim().isNotEmpty)
            .toList();
        _lyricsCache[trackId] = _TrackLyrics(
          hasLyrics: (json['hasLyrics'] == true) && lines.isNotEmpty,
          isSynced: json['isSynced'] == true,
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
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  void _autoScrollToCurrentTrack(int currentTrackIdx) {
    if (_lastScrolledTrackIdx == currentTrackIdx) return;
    _lastScrolledTrackIdx = currentTrackIdx;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_playlistScrollController.hasClients) return;
      if (currentTrackIdx < 0) return;
      final target = (currentTrackIdx * 52.0 - 52.0).clamp(
        0.0,
        _playlistScrollController.position.maxScrollExtent,
      );
      _playlistScrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    });
  }

  String _formatTrackSubtitle(MediaItem track, [String? stationName]) {
    // 1. Check if title has (From Movie) or [Movie]
    String? movieFromTitle;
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

    // 2. Album / Movie name
    final rawAlbum = (movieFromTitle != null && movieFromTitle.isNotEmpty)
        ? movieFromTitle
        : (track.album ?? '').trim();
    final isGenericPlaylist =
        rawAlbum.toLowerCase().contains('my_playlist') ||
        (stationName != null &&
            stationName.isNotEmpty &&
            rawAlbum.toLowerCase() == stationName.toLowerCase());

    final album =
        (!isGenericPlaylist &&
            rawAlbum.isNotEmpty &&
            rawAlbum.toLowerCase() != track.title.toLowerCase())
        ? rawAlbum
        : '';

    // 3. Artist name (filter out internal key "my_playlists", "my_playlist", or category slugs)
    var rawArtist = (track.artist ?? '');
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
      rawArtist = rawArtist.replaceAll(RegExp(slug, caseSensitive: false), '');
    }
    rawArtist = rawArtist
        .replaceAll(RegExp(r'^[•\-\.\s]+|[•\-\.\s]+$'), '')
        .trim();

    final artist =
        (rawArtist.isNotEmpty &&
            rawArtist.toLowerCase() != track.title.toLowerCase() &&
            rawArtist.toLowerCase() != album.toLowerCase() &&
            (stationName == null ||
                rawArtist.toLowerCase() != stationName.toLowerCase()))
        ? rawArtist
        : '';

    // 4. Return clean movie / album name or artist
    if (album.isNotEmpty && artist.isNotEmpty) {
      return '$album • $artist';
    } else if (album.isNotEmpty) {
      return album;
    } else if (artist.isNotEmpty) {
      return artist;
    }
    return '';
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
    final supportsLyricsBg =
        hasPlaylistBg ||
        station.category == 'my_playlists' ||
        ((currentItemBg?.extras?['lyricsUrl'] ?? '').toString().isNotEmpty);
    final displayArtworkBg =
        (currentItemBg?.artUri != null &&
            currentItemBg!.artUri.toString().isNotEmpty)
        ? currentItemBg.artUri.toString()
        : station.logoUrl;
    final showAmbientLyricsBackdrop =
        _showLyrics && supportsLyricsBg && displayArtworkBg.isNotEmpty;

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          Container(
            decoration: BoxDecoration(gradient: AppColors.backgroundGradient),
          ),
          if (showAmbientLyricsBackdrop)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 380),
                  opacity: showAmbientLyricsBackdrop ? 1.0 : 0.0,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ImageFiltered(
                        imageFilter: ImageFilter.blur(sigmaX: 48, sigmaY: 48),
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
                              Colors.black.withAlpha(165),
                              AppColors.mainBackground.withAlpha(145),
                              Colors.black.withAlpha(205),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          SafeArea(
            child: Column(
              children: [
                // Draggable Grab Handle & Top Bar (swipe down to minimize)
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
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Visual Drag Handle Pill
                      Center(
                        child: Container(
                          margin: const EdgeInsets.only(top: 8, bottom: 4),
                          width: 42,
                          height: 4.5,
                          decoration: BoxDecoration(
                            color: Colors.white.withAlpha(90),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),

                      // Top Bar
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 4,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            IconButton(
                              icon: const Icon(
                                Icons.keyboard_arrow_down_rounded,
                                size: 32,
                                color: Colors.white,
                              ),
                              onPressed: _dismissPlayer,
                            ),
                            Expanded(
                              child: Column(
                                children: [
                                  Text(
                                    'NOW PLAYING',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.textSecondary,
                                      letterSpacing: 1.2,
                                    ),
                                  ),
                                  Text(
                                    station.effectiveDisplayName,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (playerService.hasPlaylist)
                                  IconButton(
                                    icon: Badge(
                                      label: Text(
                                        '${playerService.playlistTracks.length}',
                                      ),
                                      backgroundColor: AppColors.neonHighlight,
                                      textColor: Colors.black,
                                      textStyle: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 10,
                                      ),
                                      child: const Icon(
                                        Icons.queue_music_rounded,
                                        color: Colors.white,
                                      ),
                                    ),
                                    tooltip: 'Playlist Queue',
                                    onPressed: () => _showPlaylistSheet(
                                      context,
                                      playerService,
                                    ),
                                  ),
                                IconButton(
                                  icon: Icon(
                                    Icons.timer_outlined,
                                    color: AppColors.neonHighlight,
                                  ),
                                  onPressed: () =>
                                      _showSleepTimerDialog(context, ref),
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.share_outlined,
                                    color: Colors.white,
                                  ),
                                  onPressed: () {
                                    final box =
                                        context.findRenderObject()
                                            as RenderBox?;
                                    final origin = box != null
                                        ? box.localToGlobal(Offset.zero) &
                                              box.size
                                        : null;
                                    final link = station.websiteUrl.isNotEmpty
                                        ? station.websiteUrl
                                        : AppStrings.playStoreUrl;
                                    Share.share(
                                      '📻 Listening to ${station.name} on ${BrandConfigService.instance.appFullName}!\n\n👉 Tune in: $link',
                                      subject: station.name,
                                      sharePositionOrigin: origin,
                                    );
                                  },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                // Player Content with Swipe-down Overscroll Detection
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final availableHeight = constraints.maxHeight;
                      // Modern Spotify/Apple Music rounded square artwork sizing
                      final artworkSize = math
                          .min(
                            availableHeight * 0.40,
                            constraints.maxWidth * 0.84,
                          )
                          .clamp(200.0, 320.0);

                      final currentItem = playerService.currentMediaItem;
                      final playlistTracks = playerService.playlistTracks;
                      final currentTrackIdx = playerService.currentTrackIndex;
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

                      if (hasPlaylist && currentTrackIdx >= 0) {
                        _autoScrollToCurrentTrack(currentTrackIdx);
                      }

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
                                  child: Padding(
                                    padding: const EdgeInsets.only(bottom: 24),
                                    child: Column(
                                      children: [
                                        const SizedBox(height: 16),

                                        // Modern Rounded Square Artwork
                                        Container(
                                          width: artworkSize,
                                          height: artworkSize,
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(
                                              24,
                                            ),
                                            boxShadow: [
                                              BoxShadow(
                                                color: AppColors.primaryPurple
                                                    .withAlpha(
                                                      state.isPlaying
                                                          ? 140
                                                          : 50,
                                                    ),
                                                blurRadius: state.isPlaying
                                                    ? 35
                                                    : 18,
                                                spreadRadius: state.isPlaying
                                                    ? 6
                                                    : 2,
                                                offset: const Offset(0, 10),
                                              ),
                                              if (state.isPlaying)
                                                BoxShadow(
                                                  color: AppColors.neonHighlight
                                                      .withAlpha(70),
                                                  blurRadius: 40,
                                                  spreadRadius: 3,
                                                  offset: const Offset(0, 4),
                                                ),
                                            ],
                                          ),
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(
                                              24,
                                            ),
                                            child: CachedNetworkImage(
                                              imageUrl: displayArtworkUrl,
                                              memCacheWidth: 800,
                                              memCacheHeight: 800,
                                              maxWidthDiskCache: 900,
                                              maxHeightDiskCache: 900,
                                              fit: BoxFit.cover,
                                              placeholder: (_, __) => Container(
                                                color: AppColors
                                                    .secondaryBackground,
                                                child: Icon(
                                                  Icons.music_note_rounded,
                                                  size: artworkSize * 0.35,
                                                  color:
                                                      AppColors.primaryPurple,
                                                ),
                                              ),
                                              errorWidget: (_, __, ___) =>
                                                  Container(
                                                    color: AppColors
                                                        .secondaryBackground,
                                                    child: Icon(
                                                      Icons.music_note_rounded,
                                                      size: artworkSize * 0.35,
                                                      color: AppColors
                                                          .accentPurple,
                                                    ),
                                                  ),
                                            ),
                                          ),
                                        ),

                                        const SizedBox(height: 20),

                                        // Track Title, Lyrics Pill & Favorite Button
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 26,
                                          ),
                                          child: Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.center,
                                            children: [
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      displayTitle,
                                                      style: const TextStyle(
                                                        fontSize: 21,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                        color: Colors.white,
                                                      ),
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                    ),
                                                    if (displaySubtitle
                                                        .isNotEmpty) ...[
                                                      const SizedBox(height: 4),
                                                      Text(
                                                        displaySubtitle,
                                                        style: TextStyle(
                                                          fontSize: 14,
                                                          color: AppColors
                                                              .textSecondary,
                                                          fontWeight:
                                                              FontWeight.w500,
                                                        ),
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                              ),
                                              if (supportsLyrics) ...[
                                                const SizedBox(width: 8),
                                                _buildLyricsEntryPill(
                                                  active: false,
                                                  onTap: () {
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
                                              IconButton(
                                                icon: Icon(
                                                  isFav
                                                      ? Icons.favorite
                                                      : Icons.favorite_border,
                                                  color: isFav
                                                      ? AppColors.accentPurple
                                                      : Colors.white,
                                                  size: 28,
                                                ),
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
                                        ),

                                        // "Next Up" preview banner when playing playlist (Image 2 style)
                                        if (hasPlaylist &&
                                            currentTrackIdx <
                                                playlistTracks.length - 1) ...[
                                          const SizedBox(height: 8),
                                          Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 28,
                                            ),
                                            child: Align(
                                              alignment: Alignment.centerLeft,
                                              child: Text(
                                                'Next: ${playlistTracks[currentTrackIdx + 1].title}',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: AppColors.neonHighlight
                                                      .withAlpha(210),
                                                  fontWeight: FontWeight.w600,
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          ),
                                        ],

                                        const SizedBox(height: 12),

                                        // Status message / Connection / Error banner
                                        _buildStatusBanner(context, ref, state),

                                        const SizedBox(height: 16),

                                        // Sleep timer remaining display (if active)
                                        if (state.sleepTimerRemaining != null)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              bottom: 6,
                                            ),
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 12,
                                                    vertical: 4,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: AppColors.cardBackground,
                                                borderRadius:
                                                    BorderRadius.circular(16),
                                                border: Border.all(
                                                  color:
                                                      AppColors.neonHighlight,
                                                ),
                                              ),
                                              child: Text(
                                                '${AppStrings.sleepTimer}: ${_formatDuration(state.sleepTimerRemaining!)}',
                                                style: TextStyle(
                                                  color:
                                                      AppColors.neonHighlight,
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ),
                                          ),

                                        // Dynamic Progress Bar (Spotify Style) or Live Radio Volume Slider
                                        _buildProgressOrVolumeSlider(
                                          player: player,
                                          state: state,
                                          playerService: playerService,
                                        ),

                                        const SizedBox(height: 8),

                                        // Main Controls (Queue, Prev, Large Play/Pause, Next, Equalizer)
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 20,
                                          ),
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.spaceEvenly,
                                            children: [
                                              // Playlist Queue or Badges
                                              if (hasPlaylist)
                                                IconButton(
                                                  icon: Icon(
                                                    Icons.queue_music_rounded,
                                                    color:
                                                        AppColors.neonHighlight,
                                                    size: 26,
                                                  ),
                                                  tooltip: 'Playlist Queue',
                                                  onPressed: () =>
                                                      _showPlaylistSheet(
                                                        context,
                                                        playerService,
                                                      ),
                                                )
                                              else
                                                LiveBadge(
                                                  status: station.status,
                                                ),

                                              // Previous Track / Station
                                              IconButton(
                                                icon: const Icon(
                                                  Icons.skip_previous_rounded,
                                                  color: Colors.white,
                                                  size: 38,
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

                                              // Play/Pause Glowing Button
                                              Container(
                                                width: 68,
                                                height: 68,
                                                decoration: BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  gradient:
                                                      AppColors.primaryGradient,
                                                  boxShadow: [
                                                    BoxShadow(
                                                      color: AppColors
                                                          .primaryPurple
                                                          .withAlpha(160),
                                                      blurRadius: 18,
                                                      spreadRadius: 3,
                                                    ),
                                                    if (state.isPlaying)
                                                      BoxShadow(
                                                        color: AppColors
                                                            .neonHighlight
                                                            .withAlpha(100),
                                                        blurRadius: 26,
                                                        spreadRadius: 5,
                                                      ),
                                                  ],
                                                ),
                                                child: state.isLoading
                                                    ? const Padding(
                                                        padding: EdgeInsets.all(
                                                          16.0,
                                                        ),
                                                        child: CircularProgressIndicator(
                                                          strokeWidth: 3,
                                                          valueColor:
                                                              AlwaysStoppedAnimation<
                                                                Color
                                                              >(Colors.white),
                                                        ),
                                                      )
                                                    : IconButton(
                                                        icon: Icon(
                                                          state.isPlaying
                                                              ? Icons
                                                                    .pause_rounded
                                                              : Icons
                                                                    .play_arrow_rounded,
                                                          color: Colors.white,
                                                          size: 40,
                                                        ),
                                                        onPressed: () =>
                                                            playerService
                                                                .togglePlayPause(),
                                                      ),
                                              ),

                                              // Next Station
                                              IconButton(
                                                icon: const Icon(
                                                  Icons.skip_next_rounded,
                                                  color: Colors.white,
                                                  size: 38,
                                                ),
                                                onPressed: () {
                                                  if (hasPlaylist) {
                                                    playerService.skipNext();
                                                  } else {
                                                    playerService.nextStation();
                                                  }
                                                },
                                              ),

                                              // Custom Audio Equalizer
                                              IconButton(
                                                icon: Icon(
                                                  Icons.equalizer_rounded,
                                                  color:
                                                      ref
                                                          .watch(
                                                            equalizerProvider,
                                                          )
                                                          .isEnabled
                                                      ? AppColors.neonHighlight
                                                      : Colors.white,
                                                  size: 28,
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

                                        // Interactive In-Screen Playlist Items (User can view, select, and play any song!)
                                        if (hasPlaylist) ...[
                                          const SizedBox(height: 22),
                                          Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 20,
                                            ),
                                            child: Container(
                                              decoration: BoxDecoration(
                                                color: AppColors.cardBackground
                                                    .withAlpha(200),
                                                borderRadius:
                                                    BorderRadius.circular(18),
                                                border: Border.all(
                                                  color: AppColors.cardBorder,
                                                ),
                                              ),
                                              padding: const EdgeInsets.all(16),
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    mainAxisAlignment:
                                                        MainAxisAlignment
                                                            .spaceBetween,
                                                    children: [
                                                      Expanded(
                                                        child: Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            Icon(
                                                              Icons
                                                                  .queue_music_rounded,
                                                              color: AppColors
                                                                  .neonHighlight,
                                                              size: 20,
                                                            ),
                                                            const SizedBox(
                                                              width: 8,
                                                            ),
                                                            Flexible(
                                                              child: Text(
                                                                'Playlist Tracks (${playlistTracks.length})',
                                                                style: const TextStyle(
                                                                  color: Colors
                                                                      .white,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .bold,
                                                                  fontSize:
                                                                      14.5,
                                                                ),
                                                                maxLines: 1,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis,
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                      Container(
                                                        padding:
                                                            const EdgeInsets.symmetric(
                                                              horizontal: 10,
                                                              vertical: 4,
                                                            ),
                                                        decoration: BoxDecoration(
                                                          color: AppColors
                                                              .primaryPurple
                                                              .withAlpha(90),
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                12,
                                                              ),
                                                        ),
                                                        child: Text(
                                                          'Track ${currentTrackIdx + 1} of ${playlistTracks.length}',
                                                          style: TextStyle(
                                                            color: AppColors
                                                                .neonHighlight,
                                                            fontSize: 11,
                                                            fontWeight:
                                                                FontWeight.bold,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                  const SizedBox(height: 10),
                                                  SizedBox(
                                                    height:
                                                        (playlistTracks.length *
                                                                54.0)
                                                            .clamp(
                                                              140.0,
                                                              300.0,
                                                            ),
                                                    child: RawScrollbar(
                                                      controller:
                                                          _playlistScrollController,
                                                      thumbVisibility: true,
                                                      trackVisibility: true,
                                                      interactive: true,
                                                      thickness: 4.5,
                                                      radius:
                                                          const Radius.circular(
                                                            8,
                                                          ),
                                                      thumbColor: AppColors
                                                          .neonHighlight
                                                          .withAlpha(200),
                                                      trackColor: Colors.white
                                                          .withAlpha(12),
                                                      trackBorderColor:
                                                          Colors.transparent,
                                                      child: ListView.separated(
                                                        controller:
                                                            _playlistScrollController,
                                                        physics:
                                                            const BouncingScrollPhysics(),
                                                        padding:
                                                            const EdgeInsets.only(
                                                              right: 8,
                                                            ),
                                                        itemCount:
                                                            playlistTracks
                                                                .length,
                                                        separatorBuilder:
                                                            (_, __) => Divider(
                                                              color: Colors
                                                                  .white
                                                                  .withAlpha(
                                                                    15,
                                                                  ),
                                                              height: 1,
                                                            ),
                                                        itemBuilder: (context, idx) {
                                                          final track =
                                                              playlistTracks[idx];
                                                          final isCurrent =
                                                              idx ==
                                                              currentTrackIdx;
                                                          return InkWell(
                                                            onTap: () {
                                                              playerService
                                                                  .skipToTrack(
                                                                    idx,
                                                                  );
                                                            },
                                                            borderRadius:
                                                                BorderRadius.circular(
                                                                  10,
                                                                ),
                                                            child: Container(
                                                              padding:
                                                                  const EdgeInsets.symmetric(
                                                                    vertical: 8,
                                                                    horizontal:
                                                                        8,
                                                                  ),
                                                              decoration: BoxDecoration(
                                                                color: isCurrent
                                                                    ? AppColors
                                                                          .primaryPurple
                                                                          .withAlpha(
                                                                            80,
                                                                          )
                                                                    : Colors
                                                                          .transparent,
                                                                borderRadius:
                                                                    BorderRadius.circular(
                                                                      10,
                                                                    ),
                                                              ),
                                                              child: Row(
                                                                children: [
                                                                  SizedBox(
                                                                    width: 28,
                                                                    child: Center(
                                                                      child:
                                                                          isCurrent &&
                                                                              state.isPlaying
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
                                                                                    : FontWeight.w500,
                                                                                fontSize: 13,
                                                                              ),
                                                                              textAlign: TextAlign.center,
                                                                            ),
                                                                    ),
                                                                  ),
                                                                  const SizedBox(
                                                                    width: 8,
                                                                  ),
                                                                  Expanded(
                                                                    child: Column(
                                                                      crossAxisAlignment:
                                                                          CrossAxisAlignment
                                                                              .start,
                                                                      mainAxisSize:
                                                                          MainAxisSize
                                                                              .min,
                                                                      children: [
                                                                        Text(
                                                                          track
                                                                              .title,
                                                                          style: TextStyle(
                                                                            color:
                                                                                isCurrent
                                                                                ? AppColors.neonHighlight
                                                                                : Colors.white,
                                                                            fontWeight:
                                                                                isCurrent
                                                                                ? FontWeight.bold
                                                                                : FontWeight.w600,
                                                                            fontSize:
                                                                                13.5,
                                                                          ),
                                                                          maxLines:
                                                                              1,
                                                                          overflow:
                                                                              TextOverflow.ellipsis,
                                                                        ),
                                                                        Builder(
                                                                          builder:
                                                                              (
                                                                                context,
                                                                              ) {
                                                                                final trackSub = _formatTrackSubtitle(
                                                                                  track,
                                                                                  station.name,
                                                                                );
                                                                                if (trackSub.isEmpty) {
                                                                                  return const SizedBox.shrink();
                                                                                }
                                                                                return Padding(
                                                                                  padding: const EdgeInsets.only(
                                                                                    top: 2,
                                                                                  ),
                                                                                  child: Text(
                                                                                    trackSub,
                                                                                    style: TextStyle(
                                                                                      color: AppColors.textSecondary,
                                                                                      fontSize: 11.5,
                                                                                    ),
                                                                                    maxLines: 1,
                                                                                    overflow: TextOverflow.ellipsis,
                                                                                  ),
                                                                                );
                                                                              },
                                                                        ),
                                                                      ],
                                                                    ),
                                                                  ),
                                                                  const SizedBox(
                                                                    width: 6,
                                                                  ),
                                                                  Icon(
                                                                    isCurrent
                                                                        ? (state.isPlaying
                                                                              ? Icons.pause_circle_filled_rounded
                                                                              : Icons.play_circle_filled_rounded)
                                                                        : Icons
                                                                              .play_arrow_rounded,
                                                                    color:
                                                                        isCurrent
                                                                        ? AppColors
                                                                              .neonHighlight
                                                                        : AppColors.textSecondary.withAlpha(
                                                                            160,
                                                                          ),
                                                                    size: 22,
                                                                  ),
                                                                ],
                                                              ),
                                                            ),
                                                          );
                                                        },
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ],

                                        const SizedBox(height: 24),
                                      ],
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
      builder: (context, posSnapshot) {
        final position = posSnapshot.data ?? Duration.zero;
        final duration = player?.duration ?? Duration.zero;
        final hasDuration = duration > Duration.zero;

        if (hasDuration) {
          return Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 16),
            child: Column(
              children: [
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: compact ? 3.0 : 3.5,
                    thumbShape: RoundSliderThumbShape(
                      enabledThumbRadius: compact ? 5 : 6,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 13,
                    ),
                    activeTrackColor: Colors.white,
                    inactiveTrackColor: Colors.white.withAlpha(55),
                    thumbColor: Colors.white,
                    overlayColor: Colors.white.withAlpha(30),
                  ),
                  child: Slider(
                    value: position.inMilliseconds.toDouble().clamp(
                      0.0,
                      duration.inMilliseconds.toDouble(),
                    ),
                    min: 0.0,
                    max: duration.inMilliseconds.toDouble(),
                    onChanged: (val) {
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
                          color: Colors.white.withAlpha(165),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        '-${_formatDuration(duration - position)}',
                        style: TextStyle(
                          fontSize: compact ? 11 : 12,
                          color: Colors.white.withAlpha(165),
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
        builder: (context, posSnap) {
          final posMs = (posSnap.data ?? Duration.zero).inMilliseconds;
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
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.white.withAlpha(55),
                          blurRadius: 16,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: state.isLoading
                        ? Padding(
                            padding: const EdgeInsets.all(15.0),
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                AppColors.mainBackground,
                              ),
                            ),
                          )
                        : IconButton(
                            icon: Icon(
                              state.isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              color: AppColors.mainBackground,
                              size: 34,
                            ),
                            onPressed: () => playerService.togglePlayPause(),
                          ),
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
    required VoidCallback? onTap,
  }) {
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

  String _formatDuration(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}
