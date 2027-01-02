import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// All full in-canvas routes for MELUNE Pure PC Desktop (`MelunePcShell`).
/// Mirrors `melune-v280-wt/src/desktop/` 1:1 — every feature opens inside the
/// center rounded floating canvas (ZERO mobile bottom sheets!).
enum PcRouteKind {
  home,
  daily,
  fm,
  rankings,
  newSongs,
  library,
  local,
  cloud,
  recent,
  replay,
  playlist,
  album,
  artist,
  search,
  connect,
  plugins,
  pluginPage,
  settings,
}

enum PcInspectorTab { lyrics, queue, comments, similar }

enum PcPopoverKind {
  none,
  account,
  quality,
  audioFx,
  connect,
  searchSuggest,
  lyricsQuick,
}

@immutable
class PcRouteEntry {
  const PcRouteEntry(
    this.kind, {
    this.playlist,
    this.localPlaylist,
    this.album,
    this.artist,
    this.rankChart,
    this.searchQuery,
    this.pluginId,
    this.settingsCategory,
  });

  final PcRouteKind kind;
  final PlaylistSummary? playlist;
  final LocalCustomPlaylist? localPlaylist;
  final AlbumSummary? album;
  final ArtistSummary? artist;
  final RankChartSummary? rankChart;
  final String? searchQuery;
  final String? pluginId;
  final int? settingsCategory;

  String get identityKey => switch (kind) {
        PcRouteKind.playlist =>
          'playlist:${playlist?.globalCollectionId ?? playlist?.listId ?? localPlaylist?.id ?? rankChart?.rankId ?? ''}',
        PcRouteKind.album => 'album:${album?.albumId ?? ''}',
        PcRouteKind.artist => 'artist:${artist?.authorId ?? artist?.name ?? ''}',
        PcRouteKind.search => 'search:${searchQuery ?? ''}',
        PcRouteKind.pluginPage => 'plugin:${pluginId ?? ''}',
        _ => kind.name,
      };
}

@immutable
class PcContextMenuItem {
  const PcContextMenuItem({
    required this.label,
    required this.icon,
    required this.onTap,
    this.destructive = false,
    this.dividerAfter = false,
    this.trailing,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool destructive;
  final bool dividerAfter;
  final String? trailing;
}

@immutable
class PcContextMenuRequest {
  const PcContextMenuRequest({
    required this.position,
    required this.items,
    this.headerTitle,
    this.headerSubtitle,
  });

  final Offset position;
  final List<PcContextMenuItem> items;
  final String? headerTitle;
  final String? headerSubtitle;
}

/// Pure PC Desktop workspace controller:
/// - Navigation history stack (back/forward + `Alt+Left/Right`)
/// - 4-tier responsive rules (`<1020`, `1020-1059`, `1060-1259`, `>=1260`)
/// - Persistent 3rd-column 4-tab inspector (`lyrics | queue | comments | similar`)
/// - Anchored Liquid Glass popovers & global right-click context menu
/// - Desktop Fullscreen Immersive Stage toggle
class PcWorkspaceState extends ChangeNotifier {
  final List<PcRouteEntry> _history = <PcRouteEntry>[
    const PcRouteEntry(PcRouteKind.home),
  ];
  int _historyIndex = 0;

  static const String _kInspectorOpenPref = 'melune_pc_inspector_open_v1';
  static const String _kDiscoverFoldPref = 'melune_pc_sidebar_discover_fold_v1';
  static const String _kMyMusicFoldPref = 'melune_pc_sidebar_mymusic_fold_v1';

  bool sidebarCollapsed = false;
  // Default collapsed for wide Apple Music macOS 2-column reading space & 0 idle KRC ticker cost
  bool inspectorOpen = false;
  PcInspectorTab inspectorTab = PcInspectorTab.lyrics;
  bool immersiveOpen = false;
  int playlistSidebarTab = 0; // 0 = 自建歌单, 1 = 收藏歌单
  bool playlistSortAlpha = false;
  bool discoverGroupCollapsed = false;
  bool myMusicGroupCollapsed = false;
  bool pluginsGroupCollapsed = false;
  bool commandPaletteOpen = false;

  /// Incremented on `Ctrl+L` or Locate Current Song click so active `PcSongTable` scrolls cleanly.
  final ValueNotifier<int> locateCurrentTrigger = ValueNotifier<int>(0);

  /// Fine-grained overlay notifier (`activePopover`, `contextMenu`, `commandPaletteOpen`)
  /// so clicking Dock/Titlebar popovers updates ONLY the overlay layer with 0% rebuild of the
  /// 3-column PC workspace (eliminating 300-800ms Windows click stalls!).
  final ValueNotifier<int> overlayRevision = ValueNotifier<int>(0);

  PcPopoverKind activePopover = PcPopoverKind.none;
  PcContextMenuRequest? contextMenu;

  void _bumpOverlays() {
    overlayRevision.value = overlayRevision.value + 1;
  }

  double _lastViewportWidth = 1360;
  bool _prefsHydrated = false;

  Future<void> hydrateDesktopPrefs() async {
    if (_prefsHydrated) return;
    _prefsHydrated = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedInspector = prefs.getBool(_kInspectorOpenPref);
      final savedDiscoverFold = prefs.getBool(_kDiscoverFoldPref);
      final savedMyMusicFold = prefs.getBool(_kMyMusicFoldPref);
      var changed = false;
      if (savedInspector != null && savedInspector != inspectorOpen) {
        inspectorOpen = savedInspector;
        changed = true;
      }
      if (savedDiscoverFold != null && savedDiscoverFold != discoverGroupCollapsed) {
        discoverGroupCollapsed = savedDiscoverFold;
        changed = true;
      }
      if (savedMyMusicFold != null && savedMyMusicFold != myMusicGroupCollapsed) {
        myMusicGroupCollapsed = savedMyMusicFold;
        changed = true;
      }
      if (changed) notifyListeners();
    } catch (_) {}
  }

  Future<void> _savePrefBool(String key, bool val) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, val);
    } catch (_) {}
  }

  void toggleDiscoverGroup() {
    discoverGroupCollapsed = !discoverGroupCollapsed;
    unawaited(_savePrefBool(_kDiscoverFoldPref, discoverGroupCollapsed));
    notifyListeners();
  }

  void toggleMyMusicGroup() {
    myMusicGroupCollapsed = !myMusicGroupCollapsed;
    unawaited(_savePrefBool(_kMyMusicFoldPref, myMusicGroupCollapsed));
    notifyListeners();
  }

  void togglePluginsGroup() {
    pluginsGroupCollapsed = !pluginsGroupCollapsed;
    notifyListeners();
  }

  void setCommandPaletteOpen(bool open) {
    if (commandPaletteOpen == open) return;
    if (open) {
      activePopover = PcPopoverKind.none;
      contextMenu = null;
    }
    commandPaletteOpen = open;
    _bumpOverlays();
  }

  void toggleCommandPalette() => setCommandPaletteOpen(!commandPaletteOpen);

  void requestLocateCurrentSong() {
    locateCurrentTrigger.value = locateCurrentTrigger.value + 1;
  }

  @override
  void dispose() {
    locateCurrentTrigger.dispose();
    overlayRevision.dispose();
    super.dispose();
  }

  PcRouteEntry get currentRoute => _history[_historyIndex];
  PcRouteKind get currentKind => currentRoute.kind;
  bool get canGoBack => _historyIndex > 0;
  bool get canGoForward => _historyIndex < _history.length - 1;

  void navigate(PcRouteEntry entry, {bool replace = false}) {
    closeOverlays();
    if (!replace && currentRoute.identityKey == entry.identityKey) {
      if (entry.kind == PcRouteKind.settings && entry.settingsCategory != null) {
        _history[_historyIndex] = entry;
        notifyListeners();
      }
      return;
    }
    if (replace) {
      _history[_historyIndex] = entry;
    } else {
      if (_historyIndex < _history.length - 1) {
        _history.removeRange(_historyIndex + 1, _history.length);
      }
      _history.add(entry);
      if (_history.length > 48) {
        _history.removeAt(0);
      }
      _historyIndex = _history.length - 1;
    }
    notifyListeners();
  }

  void goTo(PcRouteKind kind, {int? settingsCategory}) =>
      navigate(PcRouteEntry(kind, settingsCategory: settingsCategory));

  void openSearch(String query) =>
      navigate(PcRouteEntry(PcRouteKind.search, searchQuery: query.trim()));

  void openPlaylist(PlaylistSummary playlist) =>
      navigate(PcRouteEntry(PcRouteKind.playlist, playlist: playlist));

  void openLocalPlaylist(LocalCustomPlaylist playlist) =>
      navigate(PcRouteEntry(PcRouteKind.playlist, localPlaylist: playlist));

  void openRankChart(RankChartSummary chart) =>
      navigate(PcRouteEntry(PcRouteKind.playlist, rankChart: chart));

  void openAlbum(AlbumSummary album) =>
      navigate(PcRouteEntry(PcRouteKind.album, album: album));

  void openArtist(ArtistSummary artist) =>
      navigate(PcRouteEntry(PcRouteKind.artist, artist: artist));

  void openPluginPage(String pluginId) =>
      navigate(PcRouteEntry(PcRouteKind.pluginPage, pluginId: pluginId));

  bool goBack() {
    if (!canGoBack) return false;
    closeOverlays();
    _historyIndex--;
    notifyListeners();
    return true;
  }

  bool goForward() {
    if (!canGoForward) return false;
    closeOverlays();
    _historyIndex++;
    notifyListeners();
    return true;
  }

  void toggleSidebar() {
    sidebarCollapsed = !sidebarCollapsed;
    if (!sidebarCollapsed && _lastViewportWidth < 1260 && inspectorOpen) {
      inspectorOpen = false;
    }
    notifyListeners();
  }

  void toggleInspectorTab(PcInspectorTab tab) {
    if (inspectorOpen && inspectorTab == tab) {
      inspectorOpen = false;
    } else {
      inspectorTab = tab;
      inspectorOpen = true;
      if (_lastViewportWidth < 1260 && !sidebarCollapsed) {
        sidebarCollapsed = true;
      }
    }
    if (activePopover != PcPopoverKind.none) {
      activePopover = PcPopoverKind.none;
      _bumpOverlays();
    }
    unawaited(_savePrefBool(_kInspectorOpenPref, inspectorOpen));
    notifyListeners();
  }

  void selectInspectorTab(PcInspectorTab tab) {
    inspectorTab = tab;
    inspectorOpen = true;
    unawaited(_savePrefBool(_kInspectorOpenPref, true));
    notifyListeners();
  }

  void setInspectorOpen(bool open) {
    if (inspectorOpen == open) return;
    inspectorOpen = open;
    if (open && _lastViewportWidth < 1260 && !sidebarCollapsed) {
      sidebarCollapsed = true;
    }
    unawaited(_savePrefBool(_kInspectorOpenPref, inspectorOpen));
    notifyListeners();
  }

  void setPlaylistSidebarTab(int tab) {
    if (playlistSidebarTab == tab) return;
    playlistSidebarTab = tab;
    notifyListeners();
  }

  void togglePlaylistSortAlpha() {
    playlistSortAlpha = !playlistSortAlpha;
    notifyListeners();
  }

  void setImmersiveOpen(bool open) {
    if (immersiveOpen == open) return;
    closeOverlays();
    immersiveOpen = open;
    notifyListeners();
  }

  void togglePopover(PcPopoverKind kind) {
    contextMenu = null;
    commandPaletteOpen = false;
    activePopover = activePopover == kind ? PcPopoverKind.none : kind;
    _bumpOverlays();
  }

  void showContextMenu(PcContextMenuRequest req) {
    activePopover = PcPopoverKind.none;
    commandPaletteOpen = false;
    contextMenu = req;
    _bumpOverlays();
  }

  void closeOverlays() {
    var changed = false;
    if (activePopover != PcPopoverKind.none) {
      activePopover = PcPopoverKind.none;
      changed = true;
    }
    if (contextMenu != null) {
      contextMenu = null;
      changed = true;
    }
    if (commandPaletteOpen) {
      commandPaletteOpen = false;
      changed = true;
    }
    if (changed) _bumpOverlays();
  }

  /// Layered `Esc` dismissal: command palette -> context menu -> popover -> immersive stage -> right inspector.
  bool handleEscape() {
    if (commandPaletteOpen) {
      commandPaletteOpen = false;
      _bumpOverlays();
      return true;
    }
    if (contextMenu != null) {
      contextMenu = null;
      _bumpOverlays();
      return true;
    }
    if (activePopover != PcPopoverKind.none) {
      activePopover = PcPopoverKind.none;
      _bumpOverlays();
      return true;
    }
    if (immersiveOpen) {
      immersiveOpen = false;
      notifyListeners();
      return true;
    }
    if (inspectorOpen && _lastViewportWidth < 1260) {
      inspectorOpen = false;
      notifyListeners();
      return true;
    }
    return false;
  }

  /// 4-tier responsive rules matching original MELUNE PC `desktopState.ts`:
  /// - `< 1020`: auto-collapse sidebar & close inspector
  /// - `1020..1059`: close inspector
  /// - `1060..1259`: sidebar & inspector mutually exclusive
  /// - `>= 1260`: full 3-column workspace
  void syncViewportWidth(double width) {
    if ((width - _lastViewportWidth).abs() < 4) return;
    final prev = _lastViewportWidth;
    _lastViewportWidth = width;
    var changed = false;
    if (width < 1020) {
      if (!sidebarCollapsed) {
        sidebarCollapsed = true;
        changed = true;
      }
      if (inspectorOpen) {
        inspectorOpen = false;
        changed = true;
      }
    } else if (width < 1060) {
      if (inspectorOpen) {
        inspectorOpen = false;
        changed = true;
      }
    } else if (width < 1260) {
      if (!sidebarCollapsed && inspectorOpen) {
        inspectorOpen = false;
        changed = true;
      }
    } else if (prev < 1020 && width >= 1260) {
      sidebarCollapsed = false;
      changed = true;
    }
    if (changed) {
      WidgetsBinding.instance.addPostFrameCallback((_) => notifyListeners());
    }
  }
}

/// Pure PC palette tokens matching original MELUNE PC (`desktop-glass.css`) 1:1.
abstract final class PcPalette {
  static Color outerFrame(BuildContext context) =>
      _isDark(context) ? const Color(0xFF07080B) : const Color(0xFFECEFF6);

  static Color islandSurface(BuildContext context) =>
      _isDark(context) ? const Color(0xFF101218) : const Color(0xFFFFFFFF);

  static Color sidebarSurface(BuildContext context) =>
      _isDark(context) ? const Color(0xFF111319) : const Color(0xFFFAFBFD);

  static Color inspectorSurface(BuildContext context) =>
      _isDark(context) ? const Color(0xFF111319) : const Color(0xFFFAFBFD);

  static Color islandBorder(BuildContext context) =>
      _isDark(context) ? const Color(0x18FFFFFF) : const Color(0x120B0D14);

  static Color subtleCard(BuildContext context) =>
      _isDark(context) ? const Color(0x12FFFFFF) : const Color(0x0A0B0D14);

  static Color hoverFill(BuildContext context) =>
      _isDark(context) ? const Color(0x18FFFFFF) : const Color(0x0D0B0D14);

  static Color zebraRow(BuildContext context) =>
      _isDark(context) ? const Color(0x07FFFFFF) : const Color(0x050B0D14);

  static Color popoverBg(BuildContext context) =>
      _isDark(context) ? const Color(0xEB151822) : const Color(0xF4FFFFFF);

  static bool _isDark(BuildContext context) =>
      MediaQuery.platformBrightnessOf(context) == Brightness.dark &&
          _themeBrightness(context) == Brightness.dark ||
      _themeBrightness(context) == Brightness.dark;

  static Brightness _themeBrightness(BuildContext context) {
    final bg = DefaultTextStyle.of(context).style.color;
    if (bg != null) {
      return bg.computeLuminance() > 0.5 ? Brightness.dark : Brightness.light;
    }
    return MediaQuery.platformBrightnessOf(context);
  }
}
