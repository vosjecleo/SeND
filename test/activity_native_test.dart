import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:crypto/crypto.dart';
import 'package:deltiecord/models/user_activity.dart';
import 'package:deltiecord/services/activity_candidate.dart';
import 'package:deltiecord/services/activity_discovery.dart';
import 'package:deltiecord/services/activity_artwork_native.dart';
import 'package:deltiecord/services/activity_ipc_native.dart';
import 'package:deltiecord/services/activity_source_native.dart';
import 'package:deltiecord/services/lastfm_auth.dart';
import 'package:deltiecord/services/native_music_sample.dart';

void main() {
  test(
    'Steam shortcut remains the fallback ahead of library artwork',
    () async {
      final steam = await Directory.systemTemp.createTemp('send-steam-icons-');
      addTearDown(() => steam.delete(recursive: true));
      final cache = await Directory(
        '${steam.path}/appcache/librarycache/730',
      ).create(recursive: true);
      final artwork = File('${cache.path}/header.jpg');
      await artwork.writeAsBytes(
        img.encodeJpg(img.Image(width: 20, height: 10)),
      );
      final shortcut = Uint8List.fromList([1, 2, 3]);
      final fallback = await loadSteamActivityIcon(
        steam.path,
        '730',
        shortcutIcon: shortcut,
      );
      expect(fallback, same(shortcut));
      expect(
        await loadSteamActivityIcon(steam.path, '123', shortcutIcon: shortcut),
        same(shortcut),
      );
      await artwork.writeAsBytes([0]);
      expect(
        await loadSteamActivityIcon(steam.path, '730', shortcutIcon: shortcut),
        same(shortcut),
      );
    },
  );

  test('running window icon preserves ARGB and rejects truncated pixels', () {
    final png = decodeActivityWindowIcon('1, 1, 2151686160');
    final pixel = img.decodePng(png!)!.getPixel(0, 0);
    expect([pixel.r, pixel.g, pixel.b, pixel.a], [64, 32, 16, 128]);
    expect(decodeActivityWindowIcon('2, 2, 4294967295'), isNull);
  });

  test(
    'native music survives a short probe failure but not a confirmed stop',
    () {
      final time = DateTime(2026);
      const track = ActivityCandidate(
        id: 'music:spotify',
        name: 'Song',
        kind: ActivityKind.music,
        mediaSession: true,
      );
      final retention = NativeMusicRetention();
      ActivityCandidate? missing(int seconds) => retention.apply(
        const NativeMusicSample.unavailable(),
        now: time.add(Duration(seconds: seconds)),
      );
      expect(retention.apply(const NativeMusicSample(track), now: time), track);
      expect(missing(5), track);
      expect(missing(14), track);
      expect(missing(15), isNull);
      expect(retention.apply(const NativeMusicSample(track), now: time), track);
      expect(retention.apply(const NativeMusicSample(null), now: time), isNull);
      expect(missing(5), isNull);
    },
  );

  test('Steam utilities and standalone overlays are opt-in, not automatic', () {
    const allow = ActivityRule(name: 'Overlay', kind: ActivityKind.application);
    for (final app in const [
      ActivityCandidate(
        id: 'game-looking',
        name: 'Engine',
        steamAppId: '431960',
        kind: ActivityKind.game,
      ),
      ActivityCandidate(
        id: r'C:\Steam\wallpaper_engine\wallpaper64.exe',
        name: 'Wallpaper Engine',
        kind: ActivityKind.application,
      ),
      ActivityCandidate(
        id: '/tmp/app',
        name: 'Simple Sight',
        kind: ActivityKind.game,
      ),
      ActivityCandidate(
        id: r'C:\Utility\CrosshairX.exe',
        name: 'Overlay',
        kind: ActivityKind.application,
      ),
      ActivityCandidate(
        id: '/runtime/proton',
        name: 'Compatibility tool',
        steamAppId: '1493710',
        kind: ActivityKind.game,
      ),
      ActivityCandidate(
        id: '/games/runtime',
        name: 'Proton Experimental',
        kind: ActivityKind.game,
      ),
    ]) {
      expect(allowsActivitySharing(app, null), isFalse, reason: app.name);
      expect(allowsActivitySharing(app, allow), isTrue);
    }
    expect(
      allowsActivitySharing(
        const ActivityCandidate(
          id: 'real-game',
          name: 'Game',
          kind: ActivityKind.game,
        ),
        null,
      ),
      isTrue,
    );
  });

  test(
    'Steam utilities are applications, with games still classified as games',
    () {
      expect(steamActivityKind('3256420'), ActivityKind.application);
      expect(steamActivityKind('431960'), ActivityKind.application);
      expect(steamActivityKind('1493710'), ActivityKind.application);
      expect(steamActivityKind('240'), ActivityKind.game);
    },
  );
  test('Windows installation matching is separator and case insensitive', () {
    const catalogue = [
      ActivityCandidate(
        id: 'C:/Steam/steamapps/common/BeamNG.drive/',
        name: 'BeamNG.drive',
        kind: ActivityKind.game,
      ),
    ];
    expect(
      matchRunningActivity(
        r'c:\steam\steamapps\common\beamng.drive\Bin64\BeamNG.drive.x64.exe',
        catalogue,
      )?.name,
      'BeamNG.drive',
    );
    expect(
      matchRunningActivity(r'C:\Other\BeamNG.drive.exe', catalogue),
      isNull,
    );
  });
  test(
    'Windows game recognition distinguishes clients from launchers and Java apps',
    () {
      const java = r'C:\Runtime\bin\javaw.exe';
      final games = classifyWindowsActivitySnapshot(
        [
          {'id': java, 'pid': 1, 'name': 'javaw', 'window': true},
          {'id': java, 'pid': 2, 'name': 'javaw', 'window': true},
          {'id': java, 'pid': 3, 'name': 'javaw', 'window': false},
          {'minecraftJavaPid': 1},
          {'minecraftJavaPid': 3},
          {'name': 'Minecraft.Windows', 'bedrock': true, 'window': true},
          {
            'id': r'C:\Other\Minecraft.Windows.exe',
            'name': 'Minecraft.Windows',
            'window': true,
          },
          {
            'id': r'C:\Xbox\MinecraftLauncher.exe',
            'name': 'MinecraftLauncher',
            'window': true,
            'bedrock': true,
          },
        ],
        [],
        {},
      );
      expect(
        games
            .where((item) => allowsActivitySharing(item, null))
            .map((item) => item.name),
        unorderedEquals([
          'Minecraft: Java Edition',
          'Minecraft: Bedrock Edition',
        ]),
      );
      expect(games.singleWhere((item) => item.id == java).kind, isNull);
    },
  );
  test('Windows catalogue matches extended drive paths and UNC aliases', () {
    final index = WindowsGameIndex(const [
      ActivityCandidate(
        id: 'D:/SteamLibrary/steamapps/common/WARDOGS/',
        name: 'WARDOGS',
        kind: ActivityKind.game,
        steamAppId: '1867240',
      ),
      ActivityCandidate(
        id: '//storage/Games/Title/',
        name: 'Title',
        kind: ActivityKind.game,
      ),
    ]);
    expect(
      index
          .match(
            r'\\?\D:\SteamLibrary\steamapps\common\WARDOGS\Binaries\Game.exe',
            window: false,
          )
          ?.name,
      'WARDOGS',
    );
    expect(
      index.match(r'\\?\UNC\storage\Games\Title\Game.exe', window: true)?.name,
      'Title',
    );
  });
  test('Windows foreground process is listed without MainWindowHandle', () {
    final games = classifyWindowsActivitySnapshot(
      [
        {'id': r'D:\Games\Unknown.exe', 'name': 'Unknown', 'foreground': true},
      ],
      [],
      {},
    );
    expect(games.single.name, 'Unknown');
    expect(games.single.kind, isNull);
  });
  test('Windows excludes SeND itself when it has foreground focus', () {
    const send = r'C:\Apps\SeND.exe';
    const game = r'D:\Games\Game.exe';
    final snapshot = classifyWindowsActivitySnapshot(
      [
        {'id': send, 'pid': 100, 'name': 'SeND', 'foreground': true},
        {'id': game, 'pid': 200, 'name': 'Game', 'window': true},
      ],
      [
        const ActivityCandidate(
          id: game,
          name: 'Game',
          kind: ActivityKind.game,
        ),
      ],
      const {send: ActivityRule(name: 'SeND', kind: ActivityKind.application)},
      ownPid: 100,
    );
    expect(snapshot.single.id, game);
    expect(snapshot.single.kind, ActivityKind.game);
  });
  test('standalone Windows apps can be approved without a visible window', () {
    const game = r'D:\Standalone\Example.exe';
    const saved = r'd:\standalone\EXAMPLE.exe';
    const rows = [
      {'id': game, 'name': 'Example'},
      {'id': r'C:\Windows\System32\example.exe', 'name': 'System app'},
    ];
    final unknown = classifyWindowsActivitySnapshot(rows, [], {}).single;
    expect(unknown.id, game);
    expect(unknown.manualDiscovery, isTrue);
    expect(allowsActivitySharing(unknown, null), isFalse);
    const rule = ActivityRule(name: 'Example', kind: ActivityKind.game);
    final known = classifyWindowsActivitySnapshot(rows, [], {
      saved: rule,
    }).single;
    expect(known.id, saved);
    expect(known.manualDiscovery, isFalse);
    expect(sharedActivityKind(known, rule), ActivityKind.game);
    expect(allowsActivitySharing(known, rule), isTrue);
  });
  test(
    'standalone Wine games resolve to a host executable, not Wine itself',
    () {
      final executable = wineProgramArgument([
        '/usr/bin/wine64',
        r'D:\Standalone\Game.exe',
        '--some-option',
      ]);
      expect(executable, 'D:/Standalone/Game.exe');
      expect(
        wineHostExecutable(
          executable!,
          cwd: '/tmp',
          driveRoot: (_) => '/mnt/games',
        ),
        '/mnt/games/Standalone/Game.exe',
      );
      expect(
        wineHostExecutable(
          r'Z:\home\me\Games\Other.exe',
          cwd: null,
          driveRoot: (_) => null,
        ),
        '/home/me/Games/Other.exe',
      );
      expect(
        wineHostExecutable(
          'Game.exe',
          cwd: '/home/me/game',
          driveRoot: (_) => null,
        ),
        '/home/me/game/Game.exe',
      );
      expect(
        wineHostExecutable(
          r'D:\Standalone\Game.exe',
          cwd: '/tmp',
          driveRoot: (_) => null,
        ),
        isNull,
      );
      expect(
        wineHostExecutable(
          r'D:\..\Game.exe',
          cwd: '/tmp',
          driveRoot: (_) => '/mnt/games',
        ),
        isNull,
      );
      expect(
        wineProgramArgument(['wine', 'winedevice.exe', 'Game.exe']),
        isNull,
      );
    },
  );
  test(
    'Linux lists unclassified processes but excludes its own process',
    () async {
      final child = await Process.start('sleep', ['30']);
      addTearDown(() async {
        child.kill();
        await child.exitCode;
      });
      final path = Link('/proc/${child.pid}/exe').resolveSymbolicLinksSync();
      final ownPath = Link('/proc/self/exe').resolveSymbolicLinksSync();
      final scan = await const ActivityProcessScan([], {}).call();
      expect(scan.any((item) => item.id == ownPath), isFalse);
      final local = scan.singleWhere((item) => item.id == path);
      expect(local.manualDiscovery, isTrue);
      expect(allowsActivitySharing(local, null), isFalse);
    },
    skip: !Platform.isLinux,
  );
  test('Windows snapshot keeps Steam and existing overrides without icons', () {
    const java = r'C:\Runtime\bin\javaw.exe';
    const optOut = ActivityRule(
      name: 'Java',
      kind: ActivityKind.game,
      allowed: false,
    );
    final games = classifyWindowsActivitySnapshot(
      [
        {'id': java, 'pid': 1, 'name': 'javaw', 'window': true},
        {'minecraftJavaPid': 1},
        {
          'id': r'C:\Steam\games\example\Example.exe',
          'name': 'Example',
          'window': true,
          'foreground': true,
        },
      ],
      const [
        ActivityCandidate(
          id: 'C:/Steam/games/example/',
          name: 'Example Game',
          kind: ActivityKind.game,
          steamAppId: '123',
        ),
      ],
      const {java: optOut},
    );
    expect(games.first.steamAppId, '123');
    expect(games.last.id, java);
    expect(allowsActivitySharing(games.last, optOut), isFalse);
  });
  test('publishes the focused program without letting utilities take over', () {
    const game = ActivityCandidate(
      id: 'cs2',
      name: 'Counter-Strike 2',
      kind: ActivityKind.game,
      priority: 60,
    );
    const focused = ActivityCandidate(
      id: 'editor',
      name: 'Editor',
      kind: ActivityKind.application,
      priority: focusedActivityPriority,
    );
    const wallpaper = ActivityCandidate(
      id: 'wallpaper64.exe',
      name: 'Wallpaper Engine',
      kind: ActivityKind.application,
      priority: focusedActivityPriority + 60,
    );
    expect(selectProgramActivity([wallpaper, game, focused], {}), focused);
    expect(
      selectProgramActivity(
        [wallpaper, game, focused],
        {},
        currentGameId: game.id,
      ),
      focused,
    );
    expect(selectProgramActivity([wallpaper, game], {}), game);
    expect(selectProgramActivity([wallpaper], {}), isNull);
    expect(
      selectProgramActivity(
        [wallpaper],
        {
          wallpaper.id: const ActivityRule(
            name: 'Wallpaper Engine',
            kind: ActivityKind.application,
          ),
        },
      ),
      wallpaper,
    );
  });
  test(
    'real game window outranks sibling processes; helper names excluded',
    () {
      final ranked = rankActivities(const [
        ActivityCandidate(
          id: 'helper',
          name: 'BeamNG.drive',
          steamAppId: '284160',
          priority: 20,
        ),
        ActivityCandidate(
          id: 'game',
          name: 'BeamNG.drive',
          steamAppId: '284160',
          priority: 160,
        ),
      ]);
      expect(ranked.single.id, 'game');
      expect(isActivityHelper(r'C:\Game\crashpad_handler.exe'), isTrue);
      expect(isActivityHelper(r'C:\Game\BeamNG.drive.x64.exe'), isFalse);
      expect(isActivityHelper('/usr/bin/wineserver'), isTrue);
    },
  );
  test('a running Proton game keeps its executable when SeND takes focus', () {
    const appId = '1174180';
    const game = ActivityCandidate(
      id: '/games/RDR2.exe',
      name: 'Red Dead Redemption 2',
      kind: ActivityKind.game,
      steamAppId: appId,
      priority: 20,
    );
    const launcher = ActivityCandidate(
      id: '/games/PlayRDR2.exe',
      name: 'Red Dead Redemption 2',
      kind: ActivityKind.game,
      steamAppId: appId,
      priority: 20,
    );
    expect(isSendActivityWindowClass('net.deltie.deltiecord'), isTrue);
    expect(isSendActivityWindowClass('deltiecord'), isTrue);
    expect(isSendActivityWindowClass('steam_app_1174180'), isFalse);
    expect(rankActivities([launcher, game]).single, launcher);
    final running = rankActivities(
      [launcher, game],
      previousSteamExecutables: {appId: game.id},
    );
    expect(selectProgramActivity(running, {}, currentGameId: game.id), game);
    expect(
      rankActivities([launcher], previousSteamExecutables: {appId: game.id}),
      [launcher],
    );
  });
  test(
    'repeated worker scans work while this source owns a live IPC socket',
    () async {
      final runtime = Platform.environment['XDG_RUNTIME_DIR'];
      if (runtime == null || !runtime.startsWith('/run/user/')) return;
      final directory = await Directory(
        runtime,
      ).createTemp('deltiecord-rpc-regression-');
      final source = DesktopActivitySource(ipcDirectory: directory.path);
      try {
        const settings = ActivitySettings(detect: true, rpc: true);
        await source.scan(settings);
        expect(source.warning, isNull);
        expect(
          await FileSystemEntity.type('${directory.path}/discord-ipc-0'),
          FileSystemEntityType.unixDomainSock,
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await source.scan(settings);
        expect(source.warning, isNull);
      } finally {
        await source.dispose();
        await directory.delete(recursive: true);
      }
    },
    skip: !Platform.isLinux,
  );

  test('MPRIS progress uses microseconds and never invents missing timing', () {
    final at = DateTime.now();
    final playback = playbackFromMpris(
      '42000000',
      '239830000',
      'Playing',
      now: at,
    )!;
    expect(playback.positionMs, 42000);
    expect(playback.durationMs, 239830);
    expect(playback.positionAt(at.add(const Duration(seconds: 3))), 45000);
    expect(playbackFromMpris('', '239830000', 'Playing'), isNull);
    expect(playbackFromMpris('0', '1', 'Playing'), isNull);
    final paused = playbackFromMpris(
      '42000000',
      '239830000',
      'Paused',
      now: at,
    )!;
    expect(paused.positionAt(at.add(const Duration(minutes: 1))), 42000);
  });
  test('player metadata enriches music RPC without displacing game RPC', () {
    const music = ActivityCandidate(
      id: 'music:player',
      name: 'Track',
      kind: ActivityKind.music,
    );
    const rpcMusic = ActivityCandidate(
      id: 'rpc',
      name: 'Player',
      kind: ActivityKind.music,
    );
    const rpcGame = ActivityCandidate(
      id: 'game',
      name: 'Game',
      kind: ActivityKind.game,
    );
    expect(preferPlayerMusic(rpcMusic, music), isTrue);
    expect(preferPlayerMusic(rpcGame, music), isFalse);
    expect(preferPlayerMusic(rpcMusic, null), isFalse);
  });
  test('Steam shortcut identity does not mean that Steam is the game', () {
    expect(steamShortcutAppId('steam steam://rungameid/240'), '240');
    expect(
      steamShortcutAppId('"/usr/bin/steam" steam://rungameid/413150'),
      '413150',
    );
    expect(steamShortcutAppId('steam'), isNull);
    const catalogue = [
      ActivityCandidate(
        id: '/games/Stardew Valley/',
        name: 'Stardew Valley',
        kind: ActivityKind.game,
      ),
      ActivityCandidate(
        id: '/games/Counter-Strike Source/',
        name: 'Counter-Strike: Source',
        kind: ActivityKind.game,
      ),
      ActivityCandidate(id: 'steam', name: 'Steam'),
    ];
    expect(matchRunningActivity('/usr/bin/steam', catalogue)!.name, 'Steam');
    expect(
      matchRunningActivity(
        '/games/Stardew Valley/StardewValley',
        catalogue,
      )!.kind,
      ActivityKind.game,
    );
    expect(
      matchRunningActivity(
        '/games/Counter-Strike Source/hl2_linux',
        catalogue,
      )!.name,
      'Counter-Strike: Source',
    );
    expect(
      matchRunningActivity('/games/Stardew Valley Other/game', catalogue),
      isNull,
    );
  });

  test(
    'artwork is bounded, normalized and refreshed when the local file changes',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'deltiecord-artwork-test-',
      );
      addTearDown(() => dir.delete(recursive: true));
      final cover = File('${dir.path}/cover.jpg');
      await cover.writeAsBytes(
        img.encodeJpg(img.Image(width: 800, height: 600)),
      );
      final cache = ActivityArtworkCache();
      final first = await cache.load(cover.uri.toString());
      expect(first, isNotNull);
      final decoded = img.decodePng(first!)!;
      expect(decoded.width, 384);
      expect(decoded.height, lessThanOrEqualTo(384));
      expect(identical(await cache.load(cover.uri.toString()), first), isTrue);
      await cover.writeAsBytes(
        img.encodePng(
          img.Image(width: 16, height: 16)
            ..clear(img.ColorRgba8(255, 0, 0, 255)),
        ),
      );
      expect(await cache.load(cover.uri.toString()), isNot(equals(first)));
      expect(
        normalizeActivityArtwork(
          Uint8List.fromList(utf8.encode('not an image')),
        ),
        isNull,
      );
      expect(
        normalizeActivityArtwork(
          Uint8List.fromList(img.encodePng(img.Image(width: 2049, height: 1))),
        ),
        isNull,
      );
      expect(await cache.load('http://127.0.0.1/private'), isNull);
      expect(await cache.load('https://127.0.0.1/private'), isNull);
    },
  );

  test(
    'IPC keeps active listeners and regular files, recovers stale sockets',
    () async {
      final dir = await Directory.systemTemp.createTemp('deltiecord-ipc-test-');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/discord-ipc-0';
      await File(path).writeAsString('not a socket');
      expect(await prepareActivitySocket(path, dir.path), isFalse);
      expect(await File(path).readAsString(), 'not a socket');
      await File(path).delete();
      final server = await ServerSocket.bind(
        InternetAddress(path, type: InternetAddressType.unix),
        0,
      );
      final sub = server.listen((s) => s.destroy());
      expect(await prepareActivitySocket(path, dir.path), isFalse);
      await sub.cancel();
      await server.close();
      expect(await prepareActivitySocket(path, dir.path), isTrue);
      expect(await FileSystemEntity.type(path), FileSystemEntityType.notFound);
    },
    skip: !Platform.isLinux,
  );

  test(
    'Last.fm browser link signs requests and takes identity from Last.fm',
    () async {
      final token = 'zQ7-' * 8; // Last.fm tokens are opaque, not hex digests.
      final requests = <Map<String, String>>[];
      final auth = LastFmAuth(
        apiKey: 'app-key',
        secret: 'app-secret',
        transport: (params) async {
          requests.add(params);
          return params['method'] == 'auth.getToken'
              ? {'token': token}
              : {
                  'session': {
                    'name': 'verified-name',
                    'key': 'unused-write-session',
                  },
                };
        },
      );
      expect(await auth.begin(), token);
      expect(auth.authorizationUrl(token).host, 'www.last.fm');
      expect(auth.authorizationUrl(token).queryParameters['token'], token);
      expect(await auth.finish(token), 'verified-name');
      expect(
        requests.first['api_sig'],
        md5
            .convert(utf8.encode('api_keyapp-keymethodauth.getTokenapp-secret'))
            .toString(),
      );
      final denied = LastFmAuth(
        apiKey: 'app-key',
        secret: 'secret',
        transport: (_) async => {'error': 14},
      );
      await expectLater(denied.finish(token), throwsA(isA<LastFmAuthError>()));
    },
  );

  test(
    'host smoke: current MPRIS WebP artwork and process identities',
    () async {
      final result = await Process.run('playerctl', [
        '--all-players',
        'metadata',
        '--format',
        '{{mpris:artUrl}}',
      ]);
      final url =
          Platform.environment['DELTIECORD_ARTWORK_SMOKE_URI'] ??
          result.stdout.toString().trim().split('\n').first;
      expect(url.startsWith('file:'), isTrue);
      expect(await ActivityArtworkCache().load(url), isNotNull);
      final catalogue = await loadLocalActivityCatalogue();
      for (final name in ['Stardew Valley', 'Counter-Strike: Source']) {
        final item = catalogue.firstWhere((e) => e.name == name);
        expect(item.id.endsWith('/'), isTrue);
        expect(item.kind, ActivityKind.game);
        expect(item.iconBytes, isNotNull);
      }
      final source = DesktopActivitySource();
      addTearDown(source.dispose);
      final activities = await source.scan(
        const ActivitySettings(detect: true),
      );
      expect(activities.where((e) => e.id.split('/').last == 'steam'), isEmpty);
      final music = activities.where((e) => e.kind == ActivityKind.music);
      if (music.isNotEmpty) expect(music.first.iconBytes, isNotNull);
    },
    skip: Platform.environment['DELTIECORD_ACTIVITY_HOST_SMOKE'] != '1',
  );

  test(
    'Minecraft detection requires its client main class, not a launcher',
    () {
      expect(
        isMinecraftClientArguments(['java', 'net.minecraft.client.main.Main']),
        isTrue,
      );
      expect(
        isMinecraftClientArguments([
          'java',
          'net.fabricmc.loader.impl.launch.knot.KnotClient',
        ]),
        isTrue,
      );
      expect(
        isMinecraftClientArguments(['java', '-jar', 'minecraft-launcher.jar']),
        isFalse,
      );
    },
  );

  test(
    'local icon lookup supports named raster files and scalable SVGs',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'send-icon-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/icons/hicolor/scalable/apps/blender.svg';
      await File(path).parent.create(recursive: true);
      await File(path).writeAsString('<svg/>');
      expect(findLocalActivityIcon('blender', [directory.path]), path);
      expect(findLocalActivityIcon('../secret', [directory.path]), isNull);
    },
  );

  test(
    'Minecraft asset index resolves existing icon without network access',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'send-minecraft-icon-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final hash = 'aa${List.filled(38, '0').join()}';
      final icon = File('${directory.path}/objects/aa/$hash');
      await icon.parent.create(recursive: true);
      await icon.writeAsBytes(
        File('assets/icons/tango/actions-list-add.png').readAsBytesSync(),
      );
      final index = File('${directory.path}/indexes/test.json');
      await index.parent.create(recursive: true);
      await index.writeAsString(
        jsonEncode({
          'objects': {
            'icons/icon_32x32.png': {'hash': hash},
          },
        }),
      );
      expect(await loadMinecraftActivityIcon(directory.path), isNotNull);
    },
  );
}
