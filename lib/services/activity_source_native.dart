import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import '../models/user_activity.dart';
import 'activity_candidate.dart';
import 'activity_artwork_native.dart';
import 'activity_discovery.dart';
import 'activity_ipc_native.dart';
import 'activity_pipe_windows.dart';
import 'windows_game_catalogue.dart';
import 'windows_music.dart';
import 'native_music_sample.dart';

/// Local-only discovery. Never executes desktop entries or launcher commands.
class DesktopActivitySource {
  DesktopActivitySource({this.ipcDirectory});

  /// Test overrides must still reside in the user's private runtime directory.
  final String? ipcDirectory;
  bool get supported => Platform.isLinux || Platform.isWindows;
  String? warning;
  ServerSocket? _server;
  String? _socketPath;
  String? _socketIdentity;
  final Set<Socket> _clients = {};
  final Map<Socket, ActivityCandidate> _rpc = {};
  final WindowsActivityPipe _windowsPipe = WindowsActivityPipe();
  final Map<Object, ActivityCandidate> _pipeRpc = {};
  List<ActivityCandidate> _catalogue = [];
  DateTime? _catalogueAt;
  List<ActivityCandidate> _windowsCatalogue = [];
  DateTime? _windowsCatalogueStartedAt;
  int _windowsCatalogueGeneration = 0;
  bool _windowsCatalogueLoading = false;
  bool _disposed = false;
  final _artwork = ActivityArtworkCache();
  final _windowsIcons = _WindowsActivityIcons();
  final _nativeMusic = NativeMusicRetention();
  final _linuxGameIcons = <String, Uint8List>{};
  Map<String, String> _linuxSteamExecutables = {};

  Future<List<ActivityCandidate>> scan(ActivitySettings settings) async {
    if (_disposed || !supported || !settings.detect) {
      _windowsIcons.clear();
      _nativeMusic.clear();
      _linuxSteamExecutables = {};
      _linuxGameIcons.clear();
      _clearWindowsCatalogue();
      await _closeRpc();
      return [];
    }
    if (settings.rpc && Platform.isLinux) {
      await _listenRpc();
    } else if (settings.rpc && Platform.isWindows) {
      try {
        await _windowsPipe.start(
          (connection) => _acceptConnection(
            connection,
            connection.input,
            connection.add,
            connection.destroy,
            executable: connection.executable,
          ),
        );
        warning = null;
      } catch (error) {
        warning = error is StateError
            ? error.message.toString()
            : 'Windows IPC could not start.';
      }
    } else {
      await _closeRpc();
      warning = null;
    }
    if (_catalogueAt == null ||
        DateTime.now().difference(_catalogueAt!) > const Duration(minutes: 5)) {
      _catalogue = await Isolate.run(loadLocalActivityCatalogue);
      _catalogueAt = DateTime.now();
    }
    if (Platform.isWindows) _refreshWindowsCatalogue();
    final catalogue = Platform.isWindows
        ? [..._catalogue, ..._windowsCatalogue]
        : _catalogue;
    final rules = settings.rules;
    // A closure created in this method can capture the same context as the RPC
    // filters below, including this source's non-sendable live ServerSocket.
    final windowsMusic = Platform.isWindows
        ? readWindowsMusic()
        : Future<NativeMusicSample>.value(const NativeMusicSample(null));
    var detected = await Isolate.run(
      ActivityProcessScan(catalogue, rules, _linuxSteamExecutables).call,
    );
    if (Platform.isWindows && !_disposed) {
      detected = _windowsIcons.decorate(detected);
    } else if (Platform.isLinux && !_disposed) {
      _linuxSteamExecutables = {
        for (final item in detected) ?item.steamAppId: item.id,
      };
      _linuxGameIcons.removeWhere(
        (id, _) => !detected.any((item) => item.id == id),
      );
      final focused = detected
          .where(
            (item) =>
                item.priority >= focusedActivityPriority &&
                sharedActivityKind(item, rules[item.id]) == ActivityKind.game &&
                allowsActivitySharing(item, rules[item.id]),
          )
          .firstOrNull;
      if (focused != null && !_linuxGameIcons.containsKey(focused.id)) {
        final icon = await _linuxRunningGameIcon(focused.id);
        if (icon != null && !_disposed) _linuxGameIcons[focused.id] = icon;
      }
      detected = [
        for (final item in detected)
          if (_linuxGameIcons[item.id] case final icon?)
            _withGameIcon(item, icon)
          else
            item,
      ];
    }
    final musicSample = Platform.isLinux
        ? await _linuxMusic(_artwork)
        : await windowsMusic;
    var music = _nativeMusic.apply(musicSample);
    if (music != null &&
        Platform.isWindows &&
        isSpotifyApplication(music.id.substring('music:windows:'.length))) {
      final process = detected
          .where((c) => isSpotifyApplication(c.id))
          .firstOrNull;
      if (process != null) {
        music = ActivityCandidate(
          id: process.id,
          name: music.name,
          kind: ActivityKind.music,
          details: music.details,
          iconBytes: music.iconBytes,
          playback: music.playback,
          priority: 100,
          mediaSession: true,
        );
      }
    }
    return [
      // Prefer the player's richer music record (artwork, pause and position)
      // over music-only RPC. Game RPC retains priority over background music.
      for (final activity in [
        ..._rpc.values,
        ..._pipeRpc.values,
      ].where((rpc) => !preferPlayerMusic(rpc, music)))
        ActivityCandidate(
          id: activity.id,
          name:
              detected.where((e) => e.id == activity.id).firstOrNull?.name ??
              activity.name,
          kind: activity.kind,
          details: activity.details,
          iconBytes: detected
              .where((e) => e.id == activity.id)
              .firstOrNull
              ?.iconBytes,
          steamAppId: detected
              .where((e) => e.id == activity.id)
              .firstOrNull
              ?.steamAppId,
          priority:
              detected
                  .where((e) => e.id == activity.id)
                  .firstOrNull
                  ?.priority ??
              0,
        ),
      ?music,
      ...detected.where(
        (e) =>
            e.id != music?.id &&
            ![..._rpc.values, ..._pipeRpc.values].any((rpc) => rpc.id == e.id),
      ),
    ];
  }

  Future<void> _listenRpc() async {
    if (_server != null) return;
    final runtime = ipcDirectory ?? Platform.environment['XDG_RUNTIME_DIR'];
    if (runtime == null || !runtime.startsWith('/run/user/')) {
      warning = 'Discord compatibility needs a private XDG runtime directory.';
      return;
    }
    final socketPath = '$runtime/discord-ipc-0';
    if (!await prepareActivitySocket(socketPath, runtime)) {
      warning =
          'Discord IPC is already in use. Close Discord and retry compatibility capture.';
      return;
    }
    try {
      _server = await ServerSocket.bind(
        InternetAddress(socketPath, type: InternetAddressType.unix),
        0,
      );
      _socketPath = socketPath;
      await Process.run('chmod', ['600', socketPath]);
      _socketIdentity = await activitySocketIdentity(socketPath);
      warning = null;
      _server!.listen(_accept);
    } catch (_) {
      warning = 'Could not open the local Discord compatibility socket.';
      await _closeRpc();
    }
  }

  void _accept(Socket socket) {
    if (_clients.length >= 8 || _disposed) {
      socket.destroy();
      return;
    }
    _clients.add(socket);
    _acceptConnection(socket, socket, socket.add, socket.destroy);
  }

  void _acceptConnection(
    Object socket,
    Stream<List<int>> input,
    void Function(List<int>) write,
    void Function() destroy, {
    String? executable,
  }) {
    var buffer = <int>[];
    String? clientId;
    Timer? timeout;
    void finish() {
      timeout?.cancel();
      _clients.remove(socket);
      _rpc.remove(socket);
      _pipeRpc.remove(socket);
      destroy();
    }

    void send(int opcode, Object data) {
      final payload = utf8.encode(jsonEncode(data));
      final header = ByteData(8)
        ..setUint32(0, opcode, Endian.little)
        ..setUint32(4, payload.length, Endian.little);
      write([...header.buffer.asUint8List(), ...payload]);
    }

    timeout = Timer(const Duration(seconds: 10), finish);
    input.listen(
      (bytes) {
        if (buffer.length + bytes.length > 128 * 1024) {
          finish();
          return;
        }
        buffer.addAll(bytes);
        try {
          while (buffer.length >= 8) {
            final header = ByteData.sublistView(
              Uint8List.fromList(buffer.sublist(0, 8)),
            );
            final opcode = header.getUint32(0, Endian.little);
            final size = header.getUint32(4, Endian.little);
            if (size > 64 * 1024) {
              finish();
              return;
            }
            if (buffer.length < size + 8) break;
            final message = jsonDecode(
              utf8.decode(buffer.sublist(8, size + 8)),
            );
            buffer = buffer.sublist(size + 8);
            if (message is! Map) {
              finish();
              return;
            }
            if (opcode == 0) {
              final id = message['client_id'];
              if (message['v'] != 1 ||
                  id is! String ||
                  !RegExp(r'^\d{1,24}$').hasMatch(id)) {
                finish();
                return;
              }
              clientId = id;
              timeout?.cancel();
              send(1, {
                'cmd': 'DISPATCH',
                'evt': 'READY',
                'data': {
                  'v': 1,
                  'config': {'api_endpoint': '', 'environment': 'production'},
                  'user': {
                    'id': '0',
                    'username': 'SeND',
                    'discriminator': '0000',
                    'avatar': null,
                  },
                },
              });
            } else if (opcode == 3) {
              send(4, message);
            } else if (opcode == 2) {
              finish();
            } else if (opcode == 1 && clientId != null) {
              final args = message['args'];
              if (message['cmd'] == 'SET_ACTIVITY' && args is Map) {
                final activity = args['activity'];
                if (activity == null) {
                  _rpc.remove(socket);
                  _pipeRpc.remove(socket);
                } else if (activity is Map) {
                  final pid = args['pid'];
                  String? exe = executable;
                  if (Platform.isLinux && pid is int && pid > 0) {
                    try {
                      exe = Link('/proc/$pid/exe').resolveSymbolicLinksSync();
                    } catch (_) {}
                  }
                  final candidate = ActivityCandidate(
                    id: exe ?? 'rpc:$clientId',
                    name: exe == null
                        ? 'Application $clientId'
                        : normalizeActivityPath(exe).split('/').last,
                    kind: richPresenceKind(activity['type'], exe),
                    details: _boundedText(
                      [
                        activity['details'],
                        activity['state'],
                      ].whereType<String>().join(' — '),
                      256,
                    ),
                  );
                  if (socket is Socket) {
                    _rpc[socket] = candidate;
                  } else {
                    _pipeRpc[socket] = candidate;
                  }
                }
                // No join secrets, arbitrary URLs, Discord tokens or RPC controls.
                send(1, {
                  'cmd': 'SET_ACTIVITY',
                  'nonce': message['nonce'],
                  'data': null,
                });
              } else {
                send(1, {
                  'cmd': message['cmd'],
                  'nonce': message['nonce'],
                  'evt': 'ERROR',
                  'data': {
                    'code': 4000,
                    'message': 'Only activity presentation is supported',
                  },
                });
              }
            }
          }
        } catch (_) {
          finish();
        }
      },
      onDone: finish,
      onError: (_) => finish(),
    );
  }

  Future<void> _closeRpc() async {
    await _windowsPipe.close();
    _pipeRpc.clear();
    for (final socket in _clients.toList()) {
      socket.destroy();
    }
    _clients.clear();
    _rpc.clear();
    await _server?.close();
    _server = null;
    final path = _socketPath;
    final identity = _socketIdentity;
    _socketPath = null;
    _socketIdentity = null;
    if (path != null && identity != null) {
      try {
        if (await activitySocketIdentity(path) == identity) {
          await File(path).delete();
        }
      } catch (_) {}
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    _windowsIcons.clear();
    _clearWindowsCatalogue();
    await _closeRpc();
  }

  void _clearWindowsCatalogue() {
    _windowsCatalogueGeneration++;
    _windowsCatalogueStartedAt = null;
    _windowsCatalogue = [];
  }

  void _refreshWindowsCatalogue() {
    if (_windowsCatalogueLoading) return;
    final now = DateTime.now();
    final previous = _windowsCatalogueStartedAt;
    if (previous != null &&
        now.difference(previous) < const Duration(minutes: 5)) {
      return;
    }
    _windowsCatalogueStartedAt = now;
    _windowsCatalogueLoading = true;
    final generation = ++_windowsCatalogueGeneration;
    unawaited(_loadWindowsCatalogue(generation));
  }

  Future<void> _loadWindowsCatalogue(int generation) async {
    try {
      final entries = await Isolate.run(loadWindowsGameCatalogue);
      if (generation == _windowsCatalogueGeneration && !_disposed) {
        _windowsCatalogue = entries;
      }
    } catch (_) {
      // Continue using Steam and the last successful launcher catalogue.
    } finally {
      _windowsCatalogueLoading = false;
    }
  }
}

/// Icons are best-effort. A scan only uses already cached artwork and never
/// waits for the shell to extract icons from running executables.
class _WindowsActivityIcons {
  final _icons = <String, Uint8List?>{};
  bool _loading = false;
  int _generation = 0;
  Process? _process;

  void clear() {
    _generation++;
    _process?.kill();
    _icons.clear();
  }

  List<ActivityCandidate> decorate(List<ActivityCandidate> candidates) {
    if (!_loading) {
      final paths = candidates
          .where(_preferExecutableIcon)
          .map((item) => item.id)
          .where(
            (path) =>
                RegExp(r'^[a-z]:[/\\]', caseSensitive: false).hasMatch(path),
          )
          .toSet();
      _icons.removeWhere((path, _) => !paths.contains(path));
      final missing = paths
          .take(128)
          .where((path) => !_icons.containsKey(path))
          .take(8)
          .toList();
      if (missing.isNotEmpty) unawaited(_fetch(missing));
    }
    return candidates.map((item) {
      final icon = _preferExecutableIcon(item) ? _icons[item.id] : null;
      if (icon == null) return item;
      return _withGameIcon(item, icon);
    }).toList();
  }

  bool _preferExecutableIcon(ActivityCandidate item) =>
      item.iconBytes == null || item.kind == ActivityKind.game;

  Future<void> _fetch(List<String> paths) async {
    _loading = true;
    final generation = _generation;
    Timer? timer;
    try {
      final process = await Process.start(
        'powershell.exe',
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          r'''
Add-Type -AssemblyName System.Drawing
$paths = @(ConvertFrom-Json ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($env:SEND_ACTIVITY_ICON_PATHS))))
for ($i = 0; $i -lt $paths.Count; $i++) {
  $icon = $null; $bitmap = $null; $stream = $null
  try {
    $icon = [Drawing.Icon]::ExtractAssociatedIcon($paths[$i])
    if ($icon) {
      $bitmap = $icon.ToBitmap()
      $stream = New-Object IO.MemoryStream
      $bitmap.Save($stream, [Drawing.Imaging.ImageFormat]::Png)
      if ($stream.Length -le 65536) {
        @{index=$i; png=[Convert]::ToBase64String($stream.ToArray())} | ConvertTo-Json -Compress
      }
    }
  } catch {} finally {
    if ($stream) { $stream.Dispose() }
    if ($bitmap) { $bitmap.Dispose() }
    if ($icon) { $icon.Dispose() }
  }
}
''',
        ],
        environment: {
          'SEND_ACTIVITY_ICON_PATHS': base64Encode(
            utf8.encode(jsonEncode(paths)),
          ),
        },
      );
      _process = process;
      if (generation != _generation) process.kill();
      timer = Timer(const Duration(seconds: 5), () => process.kill());
      final errors = process.stderr.drain<void>();
      await for (final line
          in process.stdout
              .transform(const Utf8Decoder(allowMalformed: true))
              .transform(const LineSplitter())) {
        if (generation != _generation || line.length > 90 * 1024) continue;
        try {
          final row = jsonDecode(line);
          if (row is! Map) continue;
          final index = row['index'];
          final png = row['png'];
          if (index is int &&
              index >= 0 &&
              index < paths.length &&
              png is String) {
            _icons[paths[index]] = base64Decode(png);
          }
        } on FormatException {
          // Ignore an incomplete or invalid icon and keep scanning normally.
        }
      }
      await errors;
      await process.exitCode;
    } catch (_) {
      // An icon failure is not an activity-discovery failure.
    } finally {
      timer?.cancel();
      if (generation == _generation) {
        for (final path in paths) {
          _icons.putIfAbsent(path, () => null);
        }
      }
      _process = null;
      _loading = false;
    }
  }
}

String _boundedText(String value, int maximum) => value
    .replaceAll(RegExp(r'[\x00-\x1f]'), ' ')
    .substring(0, value.length.clamp(0, maximum));

Future<Uint8List?> _icon(String? path) async {
  if (path == null || !p.isAbsolute(path)) {
    return null;
  }
  try {
    final file = File(path);
    if (file.lengthSync() > 1024 * 1024) return null;
    var bytes = file.readAsBytesSync();
    if (path.toLowerCase().endsWith('.svg')) {
      // Stdin gives librsvg no filesystem base URL for linked resources. Only
      // installed local icons are considered; never execute desktop commands.
      final process = await Process.start('rsvg-convert', [
        '-w',
        '96',
        '-h',
        '96',
        '--keep-aspect-ratio',
      ]);
      final timer = Timer(const Duration(seconds: 2), () => process.kill());
      try {
        final errors = process.stderr.drain<void>();
        process.stdin.add(bytes);
        unawaited(process.stdin.close().catchError((_) {}));
        final output = BytesBuilder(copy: false);
        await for (final chunk in process.stdout) {
          if (output.length + chunk.length > 1024 * 1024) {
            process.kill();
            return null;
          }
          output.add(chunk);
        }
        await errors;
        if (await process.exitCode != 0) return null;
        bytes = output.takeBytes();
      } finally {
        timer.cancel();
        process.kill();
      }
    }
    final decoder = img.findDecoderForData(bytes);
    final info = decoder?.startDecode(bytes);
    if (info == null || info.width > 2048 || info.height > 2048) return null;
    final decoded = decoder?.decodeFrame(0);
    if (decoded == null || decoded.width > 2048 || decoded.height > 2048) {
      return null;
    }
    return Uint8List.fromList(
      img.encodePng(
        img.copyResize(decoded, width: 96, height: 96, maintainAspect: true),
      ),
    );
  } catch (_) {
    return null;
  }
}

Future<List<ActivityCandidate>> loadLocalActivityCatalogue() async {
  final homeDir = Platform.environment['HOME'] ?? '';
  final data = Platform.environment['XDG_DATA_HOME'] ?? '$homeDir/.local/share';
  final roots = [
    data,
    ...(Platform.environment['XDG_DATA_DIRS'] ?? '/usr/local/share:/usr/share')
        .split(':'),
  ];
  final entries = <ActivityCandidate>[];
  final steamShortcuts = <String, ActivityCandidate>{};
  for (final root in Platform.isLinux ? roots : <String>[]) {
    final directory = Directory('$root/applications');
    if (!directory.existsSync()) continue;
    for (final file
        in directory
            .listSync(followLinks: false)
            .whereType<File>()
            .take(3000)) {
      if (!file.path.endsWith('.desktop') || file.lengthSync() > 128 * 1024) {
        continue;
      }
      try {
        final fields = <String, String>{};
        var section = false;
        for (final line in file.readAsLinesSync()) {
          if (line.startsWith('[')) {
            section = line == '[Desktop Entry]';
            continue;
          }
          final at = line.indexOf('=');
          if (section && at > 0) {
            fields[line.substring(0, at)] = line.substring(at + 1);
          }
        }
        final exec = fields['Exec'] ?? '';
        final binary = RegExp(r'^\s*(?:"([^"]+)"|(\S+))').firstMatch(exec);
        if (binary == null ||
            fields['Name'] == null ||
            fields['Hidden'] == 'true') {
          continue;
        }
        final executable = binary.group(1) ?? binary.group(2)!;
        if (['env', 'sh', 'bash'].contains(executable)) continue;
        final categories = (fields['Categories'] ?? '').split(';');
        final iconPath = findLocalActivityIcon(fields['Icon'], roots);
        final entry = ActivityCandidate(
          id: executable,
          name: fields['Name']!,
          kind: categories.contains('Game') ? ActivityKind.game : null,
          iconBytes: await _icon(iconPath),
        );
        final steamId = steamShortcutAppId(exec);
        if (steamId != null) {
          steamShortcuts[steamId] = entry;
        } else {
          entries.add(entry);
        }
      } catch (_) {}
    }
  }
  // Join categorized shortcuts to the actual installation, never to Steam's
  // launcher process. Installed software is not proof of running activity.
  for (final steam in [
    if (Platform.isLinux) ...[
      '$homeDir/.local/share/Steam',
      '$homeDir/.steam/steam',
      '$homeDir/.var/app/com.valvesoftware.Steam/.local/share/Steam',
    ],
    if (Platform.isWindows) ..._windowsSteamRoots(),
  ]) {
    final libraries = <String>{steam};
    try {
      final vdf = File('$steam/steamapps/libraryfolders.vdf');
      if (vdf.lengthSync() < 1024 * 1024) {
        libraries.addAll(
          RegExp(r'"path"\s+"([^"]+)"')
              .allMatches(vdf.readAsStringSync())
              .map(
                (m) =>
                    normalizeActivityPath(m.group(1)!.replaceAll(r'\\', r'\')),
              ),
        );
      }
    } catch (_) {}
    for (final library in libraries) {
      final dir = Directory('$library/steamapps');
      if (!dir.existsSync()) continue;
      for (final manifest
          in dir
              .listSync(followLinks: false)
              .whereType<File>()
              .where((f) => RegExp(r'appmanifest_\d+\.acf$').hasMatch(f.path))
              .take(2000)) {
        try {
          if (manifest.lengthSync() > 128 * 1024) continue;
          final content = manifest.readAsStringSync();
          final appId = RegExp(
            r'"appid"\s+"(\d+)"',
          ).firstMatch(content)?.group(1);
          final shortcut = steamShortcuts[appId];
          final name = RegExp(
            r'"name"\s+"([^"]+)"',
          ).firstMatch(content)?.group(1);
          final install = RegExp(
            r'"installdir"\s+"([^"/]+)"',
          ).firstMatch(content)?.group(1);
          if (name != null && install != null && install != '..') {
            final directory = Directory('$library/steamapps/common/$install');
            final paths = <String>{};
            // Windows can report the library/junction path instead of the
            // resolved target. Accept both names for this installed game.
            if (Platform.isWindows) {
              paths.add(normalizeActivityPath(directory.path));
            }
            try {
              paths.add(
                normalizeActivityPath(directory.resolveSymbolicLinksSync()),
              );
            } on FileSystemException {
              if (paths.isEmpty) continue;
            }
            final iconBytes = await loadSteamActivityIcon(
              steam,
              appId,
              shortcutIcon: shortcut?.iconBytes,
            );
            for (final path in paths) {
              entries.add(
                ActivityCandidate(
                  id: '$path/',
                  name: name,
                  kind: steamActivityKind(appId),
                  steamAppId: appId,
                  iconBytes: iconBytes,
                ),
              );
            }
          }
        } catch (_) {}
      }
    }
  }
  return entries;
}

/// Resolve installed raster artwork without launching .desktop commands.
/// Search common icon themes as well as hicolor; many distributions put app
/// icons only in their selected theme or in a Flatpak export directory.
String? findLocalActivityIcon(String? name, List<String> roots) {
  if (name == null || name.isEmpty) return null;
  if (p.isAbsolute(name)) return File(name).existsSync() ? name : null;
  if (name.contains('/') || name.contains('\\') || name.contains('..')) {
    return null;
  }
  for (final root in roots) {
    final themes = <String>{'hicolor'};
    final icons = Directory('$root/icons');
    if (icons.existsSync()) {
      themes.addAll(
        icons
            .listSync(followLinks: false)
            .whereType<Directory>()
            .take(32)
            .map((directory) => p.basename(directory.path)),
      );
    }
    final filenames =
        name.endsWith('.png') || name.endsWith('.svg') || name.endsWith('.webp')
        ? [name]
        : ['$name.png', '$name.webp', '$name.svg'];
    for (final filename in filenames) {
      for (final theme in themes) {
        for (final size in [
          '256x256',
          '128x128',
          '96x96',
          '64x64',
          '48x48',
          '32x32',
          'scalable',
          'apps/48',
          'apps/64',
          'apps/128',
        ]) {
          for (final path in [
            '$root/icons/$theme/$size/apps/$filename',
            '$root/icons/$theme/$size/$filename',
          ]) {
            if (File(path).existsSync()) return path;
          }
        }
      }
      final pixmap = '$root/pixmaps/$filename';
      if (File(pixmap).existsSync()) return pixmap;
    }
  }
  return null;
}

List<String> _windowsSteamRoots() {
  final roots = <String>{
    '${Platform.environment['ProgramFiles(x86)'] ?? 'C:/Program Files (x86)'}/Steam',
    '${Platform.environment['ProgramFiles'] ?? 'C:/Program Files'}/Steam',
  };
  try {
    final query = Process.runSync('reg.exe', [
      'query',
      r'HKCU\Software\Valve\Steam',
      '/v',
      'SteamPath',
    ]);
    final path = RegExp(
      r'SteamPath\s+REG_SZ\s+(.+)',
    ).firstMatch('${query.stdout}')?.group(1)?.trim();
    if (path != null) roots.add(path);
  } catch (_) {}
  return roots.map(normalizeActivityPath).toList();
}

Future<Uint8List?> loadSteamActivityIcon(
  String steam,
  String? id, {
  Uint8List? shortcutIcon,
}) async {
  if (shortcutIcon != null) return shortcutIcon;
  if (id == null) return null;
  final cache = Directory('$steam/appcache/librarycache');
  if (!cache.existsSync()) return null;
  final paths = <String>[
    '$steam/appcache/librarycache/$id/icon.png',
    '$steam/appcache/librarycache/$id/${id}_icon.jpg',
    if (Directory('${cache.path}/$id').existsSync())
      ...Directory('${cache.path}/$id')
          .listSync(followLinks: false)
          .whereType<File>()
          .map((f) => f.path)
          .take(80),
    ...cache
        .listSync(followLinks: false)
        .whereType<File>()
        .where(
          (f) => f.path.split(Platform.pathSeparator).last.startsWith('${id}_'),
        )
        .map((f) => f.path)
        .take(30),
  ];
  int score(String path) {
    final name = normalizeActivityPath(path).split('/').last;
    if (name.contains('icon') || RegExp(r'^[a-f0-9]{40}\.').hasMatch(name)) {
      return 0;
    }
    return name == 'header.jpg' ? 1 : 2;
  }

  paths.sort((a, b) => score(a).compareTo(score(b)));
  for (final path in paths) {
    final bytes = await _icon(path);
    if (bytes != null) return bytes;
  }
  return null;
}

ActivityCandidate _withGameIcon(ActivityCandidate item, Uint8List icon) =>
    ActivityCandidate(
      id: item.id,
      name: item.name,
      kind: item.kind,
      iconBytes: icon,
      steamAppId: item.steamAppId,
      priority: item.priority,
      manualDiscovery: item.manualDiscovery,
    );

/// _NET_WM_ICON contains one or more width/height/ARGB pixel blocks.
Uint8List? decodeActivityWindowIcon(String property) {
  final values = <int>[];
  for (final match in RegExp(r'\d+').allMatches(property)) {
    if (values.length >= 75000) break;
    final value = int.tryParse(match.group(0)!);
    if (value == null || value > 0xffffffff) return null;
    values.add(value);
  }
  var best = -1;
  var distance = 100000;
  for (var i = 0; i + 2 <= values.length;) {
    final width = values[i];
    final height = values[i + 1];
    if (width <= 0 ||
        height <= 0 ||
        width > 512 ||
        height > 512 ||
        width * height > values.length - i - 2) {
      break;
    }
    final score = (width - 96).abs() + (height - 96).abs();
    if (score < distance) {
      best = i;
      distance = score;
    }
    i += 2 + width * height;
  }
  if (best < 0) return null;
  final width = values[best];
  final height = values[best + 1];
  final icon = img.Image(width: width, height: height, numChannels: 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final pixel = values[best + 2 + y * width + x];
      icon.setPixelRgba(
        x,
        y,
        (pixel >> 16) & 255,
        (pixel >> 8) & 255,
        pixel & 255,
        pixel >> 24,
      );
    }
  }
  return Uint8List.fromList(
    img.encodePng(
      img.copyResize(icon, width: 96, height: 96, maintainAspect: true),
    ),
  );
}

Future<String?> _activityXprop(List<String> args) async {
  if (Platform.environment['DISPLAY']?.isNotEmpty != true) return null;
  Process? process;
  try {
    final probe = await Process.start('xprop', args);
    process = probe;
    final output = await Future.wait<Object?>([
      probe.stdout.transform(utf8.decoder).join(),
      probe.stderr.drain<Object?>(),
      probe.exitCode,
    ]).timeout(const Duration(milliseconds: 350));
    return output[2] == 0 ? output[0] as String : null;
  } catch (_) {
    process?.kill();
    return null;
  }
}

Future<({String window, int pid})?> _activeX11GameWindow() async {
  final root = await _activityXprop(['-root', '_NET_ACTIVE_WINDOW']);
  final window = RegExp(r'0x[0-9a-fA-F]+').firstMatch(root ?? '')?.group(0);
  if (window == null || window == '0x0') return null;
  final properties = await _activityXprop(['-id', window, '_NET_WM_PID']);
  final rawPid = RegExp(r'=\s*(\d+)').firstMatch(properties ?? '')?.group(1);
  final pid = int.tryParse(rawPid ?? '');
  return pid == null || pid <= 0 ? null : (window: window, pid: pid);
}

Future<Uint8List?> _linuxRunningGameIcon(String executable) async {
  final active = await _activeX11GameWindow();
  if (active == null ||
      _resolvedLinuxPath('/proc/${active.pid}/exe') != executable) {
    return null;
  }
  final property = await _activityXprop([
    '-id',
    active.window,
    '-len',
    '300000',
    '-f',
    '_NET_WM_ICON',
    '32c',
    r' = $0+',
    '_NET_WM_ICON',
  ]);
  if (property == null || !property.contains('=')) return null;
  return decodeActivityWindowIcon(property.split('=').last);
}

class ActivityProcessScan {
  const ActivityProcessScan(
    this.catalogue,
    this.rules, [
    this.previousSteamExecutables = const {},
  ]);
  final List<ActivityCandidate> catalogue;
  final Map<String, ActivityRule> rules;
  final Map<String, String> previousSteamExecutables;
  Future<List<ActivityCandidate>> call() =>
      _runningApplications(catalogue, rules, previousSteamExecutables);
}

Future<List<ActivityCandidate>> _runningApplications(
  List<ActivityCandidate> catalogue,
  Map<String, ActivityRule> rules,
  Map<String, String> previousSteamExecutables,
) async {
  if (Platform.isWindows) return _windowsApplications(catalogue, rules);
  final result = <String, ActivityCandidate>{};
  final hyprland = await _hyprlandActiveWindow();
  final focusedPid = hyprland == null
      ? (await _activeX11GameWindow())?.pid
      : hyprland.isSend
      ? null
      : hyprland.pid;
  final ownUid = _linuxProcessUid('/proc/self');
  final ownProcess = '/proc/$pid';
  final ownExecutable = _resolvedLinuxPath('/proc/self/exe');
  for (final entry in Directory('/proc').listSync(followLinks: false)) {
    if (entry.path == ownProcess || !RegExp(r'/\d+$').hasMatch(entry.path)) {
      continue;
    }
    try {
      if (ownUid == null || _linuxProcessUid(entry.path) != ownUid) continue;
      var executable = Link('${entry.path}/exe').resolveSymbolicLinksSync();
      // Another instance of SeND is not an activity either.
      if (executable == ownExecutable ||
          isSendActivityWindowClass(p.basename(executable))) {
        continue;
      }
      var match = matchRunningActivity(executable, catalogue);
      final executableIcon = match?.steamAppId == null
          ? match?.iconBytes
          : null;
      if (executable.split('/').last == 'java') {
        final command = File('${entry.path}/cmdline').openSync();
        List<String> args;
        try {
          args = utf8
              .decode(command.readSync(65536), allowMalformed: true)
              .split('\u0000');
        } finally {
          command.closeSync();
        }
        if (isMinecraftClientArguments(args)) {
          final icon = catalogue
              .where((item) => item.name.toLowerCase() == 'minecraft')
              .firstOrNull
              ?.iconBytes;
          final assetIndex = args.indexOf('--assetsDir');
          final assets = assetIndex >= 0 && assetIndex + 1 < args.length
              ? args[assetIndex + 1]
              : '${Platform.environment['HOME']}/.minecraft/assets';
          match = ActivityCandidate(
            id: executable,
            name: 'Minecraft',
            kind: ActivityKind.game,
            iconBytes: icon ?? await loadMinecraftActivityIcon(assets),
          );
        }
      }
      // Read only this user's process metadata, locally. Steam's identity also
      // distinguishes GoldSrc games sharing hl.exe (e.g. Opposing Force).
      String environment = '';
      try {
        final env = File('${entry.path}/environ').openSync();
        try {
          environment = utf8.decode(env.readSync(65536), allowMalformed: true);
        } finally {
          env.closeSync();
        }
      } catch (_) {}
      final steamId = RegExp(
        r'(?:^|\x00)SteamAppId=([1-9]\d*)(?:\x00|$)',
      ).firstMatch(environment)?.group(1);
      final app = steamId == null
          ? null
          : catalogue.where((c) => c.steamAppId == steamId).firstOrNull;
      final runtimeName = p.basename(executable).toLowerCase();
      final wineRuntime = RegExp(
        r'^wine(?:64)?(?:-preloader|-staging)?$',
      ).hasMatch(runtimeName);
      if (wineRuntime || (app != null && runtimeName.endsWith('.exe'))) {
        final command = File('${entry.path}/cmdline').openSync();
        List<String> args;
        try {
          args = utf8
              .decode(command.readSync(65536), allowMalformed: true)
              .split('\u0000');
        } finally {
          command.closeSync();
        }
        final gameExe = wineProgramArgument(args);
        if (gameExe != null) {
          final cwd = _resolvedLinuxPath('${entry.path}/cwd');
          final home = Platform.environment['HOME'];
          final prefix =
              RegExp(
                r'(?:^|\x00)WINEPREFIX=(/[^\x00]+)',
              ).firstMatch(environment)?.group(1) ??
              (home == null ? null : '$home/.wine');
          String? mappedDrive(String letter) {
            if (prefix == null) return null;
            final path = _resolvedLinuxPath('$prefix/dosdevices/$letter:');
            return path ?? (letter == 'c' ? '$prefix/drive_c' : null);
          }

          final candidate = wineHostExecutable(
            gameExe,
            cwd: cwd ?? app?.id,
            driveRoot: mappedDrive,
          );
          final resolved =
              (candidate == null ? null : _resolvedLinuxPath(candidate)) ??
              (app != null && !p.isAbsolute(gameExe) && !gameExe.contains(':')
                  ? _resolvedLinuxPath(p.join(app.id, gameExe))
                  : null);
          if (resolved != null) {
            executable = resolved;
            match = app ?? matchRunningActivity(executable, catalogue);
          } else if (wineRuntime) {
            // No unambiguous host path: do not save a rule for a Wine loader
            // or share a drive-letter path that other prefixes can reuse.
            continue;
          }
        } else if (wineRuntime) {
          continue;
        }
      }
      if (app != null && match != null) match = app;
      final manualDiscovery =
          match?.kind == null && !rules.containsKey(executable);
      final base = executable.split('/').last.toLowerCase();
      // Old preview rules may have mistaken Steam for a game's shortcut.
      // A launcher alone is never proof that one of its games is running.
      if (isActivityHelper(executable)) continue;
      if ([
        'crash',
        'update',
        'uninstall',
        'setup',
        'steamwebhelper',
        'wineserver',
      ].any(base.contains)) {
        continue;
      }
      final priority =
          (entry.path == '/proc/$focusedPid' ? focusedActivityPriority : 0) +
          (match?.steamAppId == null ? 0 : 20);
      if ((result[executable]?.priority ?? -1) >= priority) continue;
      result[executable] = ActivityCandidate(
        id: executable,
        name: match?.name ?? p.basename(executable),
        kind: match?.kind,
        iconBytes: executableIcon ?? match?.iconBytes,
        steamAppId: match?.steamAppId,
        priority: priority,
        manualDiscovery: manualDiscovery,
      );
    } catch (_) {}
  }
  return rankActivities(
    result.values,
    previousSteamExecutables: previousSteamExecutables,
  );
}

Future<({int pid, bool isSend})?> _hyprlandActiveWindow() async {
  if (Platform.environment['HYPRLAND_INSTANCE_SIGNATURE']?.isNotEmpty != true) {
    return null;
  }
  Process? process;
  try {
    final probe = await Process.start('hyprctl', ['-j', 'activewindow']);
    process = probe;
    final output = await Future.wait<Object?>([
      probe.stdout.transform(utf8.decoder).join(),
      probe.stderr.drain<Object?>(),
      probe.exitCode,
    ]).timeout(const Duration(milliseconds: 500));
    if (output[2] != 0) return null;
    final window = jsonDecode(output[0]! as String);
    final pid = window is Map ? window['pid'] : null;
    if (window is! Map || pid is! int || pid <= 0) return null;
    final isSend = [
      window['class'],
      window['initialClass'],
    ].whereType<String>().any(isSendActivityWindowClass);
    return (pid: pid, isSend: isSend);
  } catch (_) {
    process?.kill();
    return null;
  }
}

String? _linuxProcessUid(String path) {
  try {
    return RegExp(
      r'^Uid:\s+(\d+)',
      multiLine: true,
    ).firstMatch(File('$path/status').readAsStringSync())?.group(1);
  } on FileSystemException {
    return null;
  }
}

String? _resolvedLinuxPath(String path) {
  try {
    return File(path).resolveSymbolicLinksSync();
  } on FileSystemException {
    return null;
  }
}

String? wineProgramArgument(Iterable<String> args) {
  for (final argument in args) {
    final path = normalizeActivityPath(
      argument.trim().replaceAll(RegExp(r'^"|"$'), ''),
    );
    final base = p.posix.basename(path).toLowerCase();
    if (!base.endsWith('.exe')) continue;
    // If the process names a Wine helper first, its later arguments do not
    // establish that another program is actually running in this process.
    if (isActivityHelper(path) ||
        const {
          'winedevice.exe',
          'wineboot.exe',
          'explorer.exe',
          'rundll32.exe',
          'svchost.exe',
          'plugplay.exe',
          'rpcss.exe',
          'cmd.exe',
          'conhost.exe',
          'winemenubuilder.exe',
          'start.exe',
        }.contains(base)) {
      return null;
    }
    return path;
  }
  return null;
}

String? wineHostExecutable(
  String argument, {
  required String? cwd,
  required String? Function(String letter) driveRoot,
}) {
  final path = normalizeActivityPath(argument);
  final drive = RegExp(r'^([A-Za-z]):/(.+)$').firstMatch(path);
  if (drive != null) {
    final letter = drive.group(1)!.toLowerCase();
    final root = driveRoot(letter) ?? (letter == 'z' ? '/' : null);
    if (root == null) return null;
    final result = p.posix.normalize(p.posix.join(root, drive.group(2)!));
    return p.posix.isWithin(root, result) ? result : null;
  }
  if (p.posix.isAbsolute(path) && !path.startsWith('//')) {
    return p.posix.normalize(path);
  }
  if (cwd == null || path.contains(':') || path.startsWith('//')) return null;
  return p.posix.normalize(p.posix.join(cwd, path));
}

bool isMinecraftClientArguments(List<String> args) => args.any(
  {
    'net.minecraft.client.main.Main',
    'net.fabricmc.loader.impl.launch.knot.KnotClient',
    'net.fabricmc.loader.launch.knot.KnotClient',
  }.contains,
);

Future<Uint8List?> loadMinecraftActivityIcon(String assets) async {
  if (!p.isAbsolute(assets)) return null;
  try {
    final indexes = Directory('$assets/indexes');
    if (!indexes.existsSync()) return null;
    final files =
        indexes
            .listSync(followLinks: false)
            .whereType<File>()
            .where((file) => file.path.endsWith('.json'))
            .take(32)
            .toList()
          ..sort(
            (a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
          );
    for (final file in files.take(4)) {
      if (file.lengthSync() > 8 * 1024 * 1024) continue;
      final index = jsonDecode(file.readAsStringSync());
      final objects = index is Map ? index['objects'] : null;
      if (objects is! Map) continue;
      for (final name in [
        'icons/icon_256x256.png',
        'icons/icon_32x32.png',
        'icons/icon_16x16.png',
      ]) {
        final entry = objects[name];
        final hash = entry is Map ? entry['hash'] : null;
        if (hash is! String || !RegExp(r'^[a-f0-9]{40}$').hasMatch(hash)) {
          continue;
        }
        final bytes = await _icon(
          '$assets/objects/${hash.substring(0, 2)}/$hash',
        );
        if (bytes != null) return bytes;
      }
    }
  } catch (_) {
    // Missing local artwork leaves the controller placeholder in place.
  }
  return null;
}

Future<List<ActivityCandidate>> _windowsApplications(
  List<ActivityCandidate> catalogue,
  Map<String, ActivityRule> rules,
) async {
  // Emit the process snapshot before optional Java classification. A slow
  // metadata provider must not discard the ordinary Steam/manual matches.
  final process = await Process.start('powershell.exe', [
    '-NoProfile',
    '-NonInteractive',
    '-Command',
    r'''
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Text;
using System.Runtime.InteropServices;
public class SendWindows {
  delegate bool WindowCallback(IntPtr window, IntPtr data);
  [DllImport("user32.dll")] static extern bool EnumWindows(WindowCallback callback, IntPtr data);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
  [DllImport("user32.dll")] static extern bool IsIconic(IntPtr window);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
  [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
  static extern bool QueryFullProcessImageNameW(IntPtr handle, uint flags, StringBuilder path, ref uint length);
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
  static extern int GetPackageFamilyName(IntPtr handle, ref uint length, StringBuilder name);
  public static HashSet<uint> VisibleWindowProcesses() {
    var processes = new HashSet<uint>();
    EnumWindows(delegate(IntPtr window, IntPtr data) {
      if (IsWindowVisible(window) || IsIconic(window)) {
        uint process;
        GetWindowThreadProcessId(window, out process);
        if (process != 0) processes.Add(process);
      }
      return true;
    }, IntPtr.Zero);
    return processes;
  }
  public static string ImagePath(uint pid) {
    var handle = OpenProcess(0x1000, false, pid);
    if (handle == IntPtr.Zero) return null;
    try {
      uint length = 32768;
      var path = new StringBuilder((int)length);
      return QueryFullProcessImageNameW(handle, 0, path, ref length) ? path.ToString() : null;
    } finally { CloseHandle(handle); }
  }
  public static bool IsBedrock(uint pid) {
    var handle = OpenProcess(0x1000, false, pid);
    if (handle == IntPtr.Zero) return false;
    try {
      uint length = 128;
      var family = new StringBuilder((int)length);
      return GetPackageFamilyName(handle, ref length, family) == 0 &&
        String.Equals(family.ToString(), "Microsoft.MinecraftUWP_8wekyb3d8bbwe", StringComparison.OrdinalIgnoreCase);
    } finally { CloseHandle(handle); }
  }
}
'@
[uint32]$foreground = 0
[void][SendWindows]::GetWindowThreadProcessId([SendWindows]::GetForegroundWindow(), [ref]$foreground)
$visibleProcesses = [SendWindows]::VisibleWindowProcesses()
$session = (Get-Process -Id $PID).SessionId
$javaProcesses = @()
Get-Process | Where-Object { $_.SessionId -eq $session } | Select-Object -First 2048 | ForEach-Object {
  try {
    $p = $null
    try { $p = $_.Path } catch {}
    if (!$p) { $p = [SendWindows]::ImagePath($_.Id) }
    $name = $_.ProcessName
    $isForeground = $_.Id -eq $foreground
    $window = $isForeground -or $visibleProcesses.Contains([uint32]$_.Id)
    if (!$window) {
      try { $window = $_.MainWindowHandle -ne 0 } catch {}
    }
    $bedrock = ($name -eq 'Minecraft.Windows') -and [SendWindows]::IsBedrock($_.Id)
    if ($p -or $bedrock) {
      $title = $null
      try { $title = $_.FileVersionInfo.ProductName } catch {}
      $row = @{id=$p; pid=$_.Id; name=$name; window=$window; foreground=$isForeground; title=$title; bedrock=$bedrock}
      $row | ConvertTo-Json -Compress
      if ($window -and ($name -in 'java', 'javaw')) {
        $javaProcesses += $_.Id
      }
    }
  } catch {}
}
[Console]::Out.Flush()
if ($javaProcesses.Count -gt 0) {
  $filter = ($javaProcesses | Select-Object -First 32 | ForEach-Object { "ProcessId = $_" }) -join ' OR '
  # Inspect only the visible Java processes above. Emit a PID and a boolean
  # match, never command lines (Minecraft arguments can contain credentials).
  Get-CimInstance -ClassName Win32_Process -Filter "($filter) AND (Name = 'java.exe' OR Name = 'javaw.exe')" -ErrorAction SilentlyContinue | ForEach-Object {
    $line = $_.CommandLine
    $client = $line -cmatch '(?:^|\s)"?(?:net\.minecraft\.client\.main\.Main|net\.fabricmc\.loader(?:\.impl)?\.launch\.knot\.KnotClient|org\.quiltmc\.loader\.impl\.launch\.knot\.KnotClient)"?(?=\s|$)'
    $modLauncher = ($line -cmatch '(?:^|\s)"?(?:cpw\.mods\.modlauncher\.Launcher|cpw\.mods\.bootstraplauncher\.BootstrapLauncher)"?(?=\s|$)') -and
      ($line -cmatch '(?:^|\s)"?--launchTarget"?\s+"?(?:forgeclient|neoforgeclient|fmlclient)"?(?=\s|$)')
    if ($client -or $modLauncher) {
      @{minecraftJavaPid=$_.ProcessId} | ConvertTo-Json -Compress
    }
  }
}
''',
  ]);
  final timer = Timer(const Duration(seconds: 8), () => process.kill());
  try {
    final errors = process.stderr.drain<void>();
    final rows = <Map<Object?, Object?>>[];
    await for (final line
        in process.stdout
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter())) {
      if (rows.length >= 2080 || line.length > 16 * 1024) continue;
      try {
        final row = jsonDecode(line);
        if (row is Map<String, dynamic>) rows.add(row);
      } on FormatException {
        // A terminated scan can leave one incomplete final row.
      }
    }
    await errors;
    await process.exitCode;
    return classifyWindowsActivitySnapshot(rows, catalogue, rules, ownPid: pid);
  } catch (_) {
    return [];
  } finally {
    timer.cancel();
  }
}

List<ActivityCandidate> classifyWindowsActivitySnapshot(
  List<Map<Object?, Object?>> rows,
  List<ActivityCandidate> catalogue,
  Map<String, ActivityRule> rules, {
  int? ownPid,
}) {
  final javaClients = rows
      .map((row) => row['minecraftJavaPid'])
      .whereType<int>()
      .toSet();
  final candidates = <ActivityCandidate>[];
  final games = WindowsGameIndex(catalogue);
  final ruleIds = {
    for (final key in rules.keys) windowsActivityPathKey(key): key,
  };
  for (final row in rows) {
    if (ownPid != null && row['pid'] == ownPid) continue;
    final path = row['id'];
    final name = row['name'];
    if (name is! String || name.isEmpty) continue;
    if (path is String && isActivityHelper(path)) continue;
    final window = row['window'] == true || row['foreground'] == true;
    final bedrock =
        row['bedrock'] == true && name.toLowerCase() == 'minecraft.windows';
    final java =
        window &&
        (name.toLowerCase() == 'java' || name.toLowerCase() == 'javaw') &&
        javaClients.contains(row['pid']);
    final id = bedrock
        ? 'windows-game:minecraft-bedrock'
        : java
        ? 'windows-game:minecraft-java'
        : path;
    if (id is! String || id.isEmpty) continue;
    final match = path is String ? games.match(path, window: window) : null;
    final ruleId = rules.containsKey(id)
        ? id
        : path is String
        ? ruleIds[windowsActivityPathKey(path)]
        : null;
    final manualDiscovery =
        !window && !bedrock && !java && match == null && ruleId == null;
    if (manualDiscovery &&
        (path is! String ||
            !path.toLowerCase().endsWith('.exe') ||
            RegExp(
              r'^[a-z]:/windows/',
            ).hasMatch(windowsActivityPathKey(path)))) {
      continue;
    }
    final title = row['title'];
    // Keep explicit executable rules effective if a formerly unknown game is
    // now recognized. Otherwise use a stable identity across client updates.
    final candidateId = ruleId ?? id;
    candidates.add(
      ActivityCandidate(
        id: candidateId,
        name: bedrock
            ? 'Minecraft: Bedrock Edition'
            : java
            ? 'Minecraft: Java Edition'
            : match?.name ??
                  (title is String && title.trim().isNotEmpty ? title : name),
        kind: bedrock || java
            ? ActivityKind.game
            : isSpotifyApplication(id)
            ? ActivityKind.application
            : match?.kind,
        steamAppId: bedrock || java ? null : match?.steamAppId,
        priority:
            (row['foreground'] == true ? focusedActivityPriority : 0) +
            (window ? 40 : 0) +
            (bedrock || java || match != null ? 20 : 0),
        iconBytes: match?.iconBytes,
        manualDiscovery: manualDiscovery,
      ),
    );
  }
  return rankActivities(candidates);
}

Future<NativeMusicSample> _linuxMusic(ActivityArtworkCache artwork) async {
  try {
    final process = await Process.start('playerctl', [
      '--all-players',
      'metadata',
      '--format',
      '{{status}}\t{{playerName}}\t{{artist}}\t{{title}}\t{{mpris:artUrl}}\t{{position}}\t{{mpris:length}}',
    ]);
    final timer = Timer(const Duration(seconds: 2), () => process.kill());
    final errors = process.stderr.transform(utf8.decoder).join();
    String output;
    try {
      output = await process.stdout.transform(utf8.decoder).join();
      final error = await errors;
      if (await process.exitCode != 0) {
        return error.trim() == 'No players found'
            ? const NativeMusicSample(null)
            : const NativeMusicSample.unavailable();
      }
    } finally {
      timer.cancel();
    }
    final lines = output.split('\n')
      ..sort(
        (a, b) => (a.startsWith('Playing\t') ? 0 : 1).compareTo(
          b.startsWith('Playing\t') ? 0 : 1,
        ),
      );
    for (final line in lines) {
      final fields = line.split('\t');
      if (fields.length >= 4 &&
          (fields[0] == 'Playing' || fields[0] == 'Paused') &&
          fields[3].isNotEmpty) {
        final sampledAt = DateTime.now();
        return NativeMusicSample(
          ActivityCandidate(
            id: 'music:${fields[1]}',
            name: _boundedText(fields[3], 128),
            kind: ActivityKind.music,
            details: _boundedText(fields[2], 256),
            mediaSession: true,
            iconBytes: fields.length > 4 ? await artwork.load(fields[4]) : null,
            playback: fields.length >= 7
                ? playbackFromMpris(
                    fields[5],
                    fields[6],
                    fields[0],
                    now: sampledAt,
                  )
                : null,
          ),
        );
      }
    }
  } catch (_) {
    return const NativeMusicSample.unavailable();
  }
  return const NativeMusicSample(null);
}

ActivityPlayback? playbackFromMpris(
  String position,
  String length,
  String state, {
  DateTime? now,
}) {
  final p = int.tryParse(position), d = int.tryParse(length);
  if (p == null || d == null || p < 0 || d < 1000 || d > 86400000000) {
    return null;
  }
  return ActivityPlayback(
    positionMs: (p ~/ 1000).clamp(0, d ~/ 1000),
    durationMs: d ~/ 1000,
    sampledAt: now ?? DateTime.now(),
    playing: state == 'Playing',
  );
}

bool preferPlayerMusic(ActivityCandidate rpc, ActivityCandidate? player) =>
    rpc.kind == ActivityKind.music && player != null;
