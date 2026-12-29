import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:mobile/core/chat_bridge.dart';
import 'package:mobile/core/go_bridge.dart';
import 'package:mobile/core/network_ffi_models.dart';

Future<void> main(List<String> args) async {
  if (args.isNotEmpty && args.first == 'peer') {
    // Одноранговый узел применяет статическую таблицу только когда передан
    // файл-шаблон; заполнитель "@LOCAL@" заменяется настоящим NodeID
    // профиля, потому что идентичность существует лишь после открытия базы.
    await _runPeer(args[1], routesTemplate: args.length > 2 ? args[2] : null);
    return;
  }
  final directory = await Directory.systemTemp.createTemp(
    'sentinel-network-ffi-',
  );
  try {
    _invalidAbiArguments();
    final a = await _Peer.start('${directory.path}/a.db');
    final b = await _Peer.start('${directory.path}/b.db');
    try {
      final aProfile = await a.request({'op': 'profile'});
      final bProfile = await b.request({'op': 'profile'});
      _expect(aProfile['id'] != bProfile['id'], 'profiles share NodeID');
      final aSession = (await a.request({'op': 'start'}))['session'] as int;
      final bSession = (await b.request({'op': 'start'}))['session'] as int;
      final aStart = await a.nextCommand();
      final bStart = await b.nextCommand();
      _expect(
        aStart['type'] == 'start' && bStart['type'] == 'start',
        'missing start commands',
      );
      await a.complete(aStart);
      await b.complete(bStart);
      await a.request({
        'op': 'emit',
        'session': aSession,
        'type': 'connected',
        'connection': 'a-b',
      });
      await b.request({
        'op': 'emit',
        'session': bSession,
        'type': 'connected',
        'connection': 'b-a',
      });
      final aSend = await a.nextCommand();
      final bSend = await b.nextCommand();
      _expect(
        aSend['type'] == 'send' && bSend['type'] == 'send',
        'HELLO was not sent',
      );
      _expect(
        aSend['connection'] == 'a-b' && bSend['connection'] == 'b-a',
        'wrong connection',
      );
      await b.request({
        'op': 'emit',
        'session': bSession,
        'type': 'received',
        'connection': 'b-a',
        'data': aSend['data'],
      });
      await a.request({
        'op': 'emit',
        'session': aSession,
        'type': 'received',
        'connection': 'a-b',
        'data': bSend['data'],
      });
      await a.complete(aSend);
      await b.complete(bSend);
      await _waitUntil(() async {
        final aa = (await a.request({'op': 'neighbors'}))['neighbors'] as List;
        final bb = (await b.request({'op': 'neighbors'}))['neighbors'] as List;
        return aa.length == 1 &&
            bb.length == 1 &&
            (aa.single as Map)['nodeId'] == bProfile['id'] &&
            (bb.single as Map)['nodeId'] == aProfile['id'];
      });
      await _chatScenario(
        a: a,
        b: b,
        aSession: aSession,
        bSession: bSession,
        aProfile: aProfile,
        bProfile: bProfile,
      );
      final stale = await a.request({
        'op': 'emit',
        'session': aSession - 1,
        'type': 'disconnected',
        'connection': 'a-b',
        'expectError': true,
      });
      _expect(
        (stale['error'] as String).contains('-5'),
        'stale event accepted',
      );
      await a.request({
        'op': 'emit',
        'session': aSession,
        'type': 'received',
        'connection': 'a-b',
        'data': base64Encode([0x0a, 0xff]),
      });
      await _waitUntil(
        () async =>
            ((await a.request({'op': 'error'}))['error'] as String?)?.contains(
              'malformed',
            ) ??
            false,
      );
      await a.request({
        'op': 'emit',
        'session': aSession,
        'type': 'connected',
        'connection': 'a-b2',
      });
      final secondSend = await a.nextCommand();
      _expect(
        secondSend['type'] == 'send' && secondSend['connection'] == 'a-b2',
        'second link did not enqueue HELLO',
      );
      await a.complete(secondSend, error: 'radio failed');
      await _waitUntil(
        () async =>
            ((await a.request({'op': 'error'}))['error'] as String?)?.contains(
              'radio failed',
            ) ??
            false,
      );
      await a.request({
        'op': 'emit',
        'session': aSession,
        'type': 'received',
        'connection': 'a-b2',
        'data': bSend['data'],
      });
      await _waitUntil(
        () async =>
            ((await a.request({'op': 'neighbors'}))['neighbors'] as List)
                .length ==
            1,
      );
      await a.request({
        'op': 'emit',
        'session': aSession,
        'type': 'disconnected',
        'connection': 'a-b',
      });
      await _waitUntil(
        () async =>
            ((await a.request({'op': 'neighbors'}))['neighbors'] as List)
                .length ==
            1,
      );
      await a.request({
        'op': 'emit',
        'session': aSession,
        'type': 'disconnected',
        'connection': 'a-b2',
      });
      await _waitUntil(
        () async =>
            ((await a.request({'op': 'neighbors'}))['neighbors'] as List)
                .isEmpty,
      );
      await a.request({'op': 'stop'});
      await b.request({'op': 'stop'});
      final aStop = await a.nextCommand();
      final bStop = await b.nextCommand();
      _expect(
        aStop['type'] == 'stop' && bStop['type'] == 'stop',
        'missing stop commands',
      );
      await a.complete(aStop);
      await b.complete(bStop);
      await a.request({'op': 'stop'});
      final restart = (await a.request({'op': 'start'}))['session'] as int;
      _expect(restart > aSession, 'session did not advance');
      final restartCommand = await a.nextCommand();
      _expect(restartCommand['type'] == 'start', 'missing restart command');
      await a.complete(restartCommand);
      await a.request({'op': 'stop'});
      await a.complete(await a.nextCommand());
      // Chat history survives the reopen of the same database.
      await b.request({'op': 'reopen'});
      final bAfterReopen = await b.request({
        'op': 'chatMessages',
        'peer': aProfile['id'],
      });
      _expect(
        (bAfterReopen['messages'] as List).length == 2,
        'chat history lost after reopen',
      );
      stdout.writeln(
        'Two-process Dart FFI HELLO, neighbours, stale event, error and lifecycle passed.',
      );
    } finally {
      await a.close();
      await b.close();
    }
    await _pollingLifecycle('${directory.path}/polling.db');
    await _staticInitState(
      '${directory.path}/static-ok.db',
      '${directory.path}/static-fail.db',
    );
  } finally {
    await directory.delete(recursive: true);
  }
}

/// Direct chat over the real ABI: stored before SEND, ACK after the peer
/// commit, deduplication of a repeated DATA, manual retry with a lost ACK
/// and a late ACK that still confirms.
Future<void> _chatScenario({
  required _Peer a,
  required _Peer b,
  required int aSession,
  required int bSession,
  required Map<String, dynamic> aProfile,
  required Map<String, dynamic> bProfile,
}) async {
  // 1. Stored before the transport work: the row is pending with a reason
  //    once the SEND is enqueued.
  final first = await a.request({
    'op': 'chatSend',
    'peer': bProfile['id'],
    'text': 'привет, сосед!',
  });
  _expect(first['code'] == 0, 'chatSend failed: ${first['code']}');
  _expect(first['message']['status'] == 'pending', 'chat send not pending');
  final data1 = await a.nextCommand();
  _expect(
    data1['type'] == 'send' && data1['connection'] == 'a-b',
    'chat DATA was not enqueued on the identified link',
  );
  await b.request({
    'op': 'emit',
    'session': bSession,
    'type': 'received',
    'connection': 'b-a',
    'data': data1['data'],
  });
  await a.complete(data1);
  // 2. The peer committed the message and answered with an ACK command.
  final ack1 = await b.nextCommand();
  _expect(ack1['type'] == 'send', 'the peer produced no ACK command');
  await a.request({
    'op': 'emit',
    'session': aSession,
    'type': 'received',
    'connection': 'a-b',
    'data': ack1['data'],
  });
  await b.complete(ack1);
  await _waitUntil(() async {
    final history = await a.request({
      'op': 'chatMessages',
      'peer': bProfile['id'],
    });
    final messages = history['messages'] as List;
    return messages.length == 1 &&
        (messages.single as Map)['status'] == 'delivered';
  });
  final bHistory = await b.request({
    'op': 'chatMessages',
    'peer': aProfile['id'],
  });
  _expect(
    (bHistory['messages'] as List).length == 1 &&
        (bHistory['messages'].single as Map)['text'] == 'привет, сосед!',
    'the incoming message was not stored on the peer',
  );
  // 3. Retry of a delivered message returns it unchanged.
  final retriedDelivered = await a.request({
    'op': 'chatRetry',
    'peer': bProfile['id'],
    'message': first['message']['messageId'],
  });
  _expect(
    retriedDelivered['message']['status'] == 'delivered',
    'retry changed a delivered message',
  );
  // 4. Lost ACK: the second message is sent and retried, but the ACK is
  //    not forwarded yet. The peer must not store a duplicate row.
  final second = await a.request({
    'op': 'chatSend',
    'peer': bProfile['id'],
    'text': 'второе сообщение',
  });
  _expect(second['message']['status'] == 'pending', 'second send not pending');
  final data2 = await a.nextCommand();
  await b.request({
    'op': 'emit',
    'session': bSession,
    'type': 'received',
    'connection': 'b-a',
    'data': data2['data'],
  });
  await a.complete(data2);
  final ack2 = await b.nextCommand();
  final retry = await a.request({
    'op': 'chatRetry',
    'peer': bProfile['id'],
    'message': second['message']['messageId'],
  });
  _expect(retry['code'] == 0, 'manual retry failed');
  final data3 = await a.nextCommand();
  await b.request({
    'op': 'emit',
    'session': bSession,
    'type': 'received',
    'connection': 'b-a',
    'data': data3['data'],
  });
  await a.complete(data3);
  final ack3 = await b.nextCommand();
  await b.complete(ack2);
  await b.complete(ack3);
  // 5. The late ACKs arrive after the retries and still confirm exactly
  //    one message; the peer history keeps a single incoming row.
  await a.request({
    'op': 'emit',
    'session': aSession,
    'type': 'received',
    'connection': 'a-b',
    'data': ack2['data'],
  });
  await a.request({
    'op': 'emit',
    'session': aSession,
    'type': 'received',
    'connection': 'a-b',
    'data': ack3['data'],
  });
  await _waitUntil(() async {
    final history = await a.request({
      'op': 'chatMessages',
      'peer': bProfile['id'],
    });
    final messages = history['messages'] as List;
    final secondRow = messages.where(
      (m) => (m as Map)['messageId'] == second['message']['messageId'],
    );
    return messages.length == 2 &&
        secondRow.length == 1 &&
        secondRow.single['status'] == 'delivered';
  });
  final bFinal = await b.request({
    'op': 'chatMessages',
    'peer': aProfile['id'],
  });
  _expect(
    (bFinal['messages'] as List).length == 2,
    'a repeated DATA created a duplicate row',
  );
  // 6. Conversations list both dialogues of A (only one peer here).
  final conversations = await a.request({'op': 'chatConversations'});
  _expect(
    (conversations['conversations'] as List).length == 1,
    'unexpected conversation count',
  );
  // 7. Honest argument validation over the real ABI.
  final selfSend = await a.request({
    'op': 'chatSend',
    'peer': aProfile['id'],
    'text': 'себе',
  });
  _expect(selfSend['code'] == -3, 'self send was accepted');
  final spaces = await a.request({
    'op': 'chatSend',
    'peer': bProfile['id'],
    'text': '   ',
  });
  _expect(spaces['code'] == -1, 'spaces-only text was accepted');
  final zeroRetry = await a.request({
    'op': 'chatRetry',
    'peer': bProfile['id'],
    'message': '00' * 16,
  });
  _expect(zeroRetry['code'] == -1, 'zero message retry was accepted');
  final unknownRetry = await a.request({
    'op': 'chatRetry',
    'peer': bProfile['id'],
    'message': 'ab' * 16,
  });
  _expect(unknownRetry['code'] == -7, 'unknown retry was accepted');
  final badLimit = await a.request({
    'op': 'chatMessages',
    'peer': bProfile['id'],
    'limit': 0,
  });
  _expect(badLimit['code'] == -1, 'invalid limit was accepted');
  // 8. Cursor pagination over the real ABI returns every row exactly once
  //    without skipping rows between pages.
  final seenSeqs = <int>{};
  var cursor = 0;
  for (var round = 0; round < 5; round++) {
    final page = await a.request({
      'op': 'chatMessages',
      'peer': bProfile['id'],
      'beforeSeq': cursor,
      'limit': 1,
    });
    final messages = page['messages'] as List;
    for (final row in messages) {
      final seq = row['seq'] as int;
      _expect(!seenSeqs.contains(seq), 'cursor returned seq $seq twice');
      seenSeqs.add(seq);
    }
    final next = page['next'] as int?;
    if (next == null || next == 0) break;
    _expect(messages.isNotEmpty, 'cursor without rows hides history');
    cursor = next;
  }
  _expect(seenSeqs.length == 2, 'cursor pagination lost rows');
  // Cyrillic round trip is covered by the first message text.
}

Future<void> _pollingLifecycle(String path) async {
  final bridge = GoBridge()..initialize(path);
  bridge.network.initialize();
  bridge.network.start();
  final start =
      (await bridge.network
              .watchCommands(interval: const Duration(milliseconds: 1))
              .take(1)
              .toList())
          .single;
  _expect(start.type == TransportCommandType.start, 'polling missed START');
  bridge.network.complete(start);
  bridge.network.stop();
  final stop =
      (await bridge.network
              .watchCommands(interval: const Duration(milliseconds: 1))
              .take(1)
              .toList())
          .single;
  _expect(stop.type == TransportCommandType.stop, 'polling missed STOP');
  bridge.network.complete(stop);
  bridge.network.stopPolling();
  bridge.close();
}

/// Статическая инициализация через настоящий ABI: успех переводит состояние
/// NetworkBridge в initialized, отказ оставляет uninitialized и не меняет
/// состояние bridge.
Future<void> _staticInitState(String okPath, String failPath) async {
  final ok = GoBridge()..initialize(okPath);
  try {
    final profile = ok.getLocalProfile();
    final peer = 'ff' * 32;
    ok.network.initializeWithRoutes(
      '{"version": 1, "localNodeId": "${profile.id}", '
      '"routes": [{"destination": "$peer", "nextHop": "$peer", "hopLimit": 1}]}',
    );
    _expect(
      ok.network.state == NetworkEngineState.initialized,
      'успешная статическая инициализация не обновила состояние моста',
    );
    // Повтор обычной инициализации сохраняет состояние и не меняет движок.
    ok.network.initialize();
    _expect(
      ok.network.state == NetworkEngineState.initialized,
      'повторный initialize потерял состояние initialized',
    );
  } finally {
    ok.close();
  }

  final fail = GoBridge()..initialize(failPath);
  try {
    var rejected = false;
    try {
      fail.network.initializeWithRoutes('{"version": 2}');
    } on NetworkFfiException catch (error) {
      rejected = error.code == -1;
    }
    _expect(rejected, 'неверная статическая конфигурация была принята');
    _expect(
      fail.network.state == NetworkEngineState.uninitialized,
      'неудачная статическая инициализация изменила состояние моста',
    );
    // Прямой режим после отказа конфигурации остаётся доступным.
    fail.network.initialize();
    _expect(
      fail.network.state == NetworkEngineState.initialized,
      'прямая инициализация после неудачной статической не выполнилась',
    );
  } finally {
    fail.close();
  }
}

Future<void> _runPeer(String path, {String? routesTemplate}) async {
  _peerPath = path;
  var bridge = GoBridge();
  bridge.initialize(path);
  // Профиль открывается до сетевой инициализации: NodeID для статической
  // конфигурации существует только после открытия базы.
  final profile = bridge.getLocalProfile();
  if (routesTemplate == null) {
    bridge.network.initialize();
  } else {
    final configuration = File(routesTemplate).readAsStringSync().replaceAll(
      '"@LOCAL@"',
      '"${profile.id}"',
    );
    bridge.network.initializeWithRoutes(configuration);
  }
  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    final request = jsonDecode(line) as Map<String, dynamic>;
    try {
      Map<String, dynamic> response;
      switch (request['op'] as String) {
        case 'profile':
          final profile = bridge.getLocalProfile();
          response = {'id': profile.id, 'name': profile.name};
        case 'start':
          response = {'session': bridge.network.start()};
        case 'stop':
          bridge.network.stop();
          response = {};
        case 'poll':
          final command = bridge.network.pollCommand();
          response = {
            'command': command == null
                ? null
                : {
                    'type': command.type.name,
                    'session': command.session,
                    'id': command.id,
                    'connection': command.connection?.value,
                    'data': command.data == null
                        ? null
                        : base64Encode(command.data!),
                  },
          };
        case 'complete':
          bridge.network.complete(
            TransportCommand(
              type: TransportCommandType.values.byName(
                request['type'] as String,
              ),
              session: request['session'] as int,
              id: request['id'] as int,
            ),
            error: request['error'] as String?,
          );
          response = {};
        case 'emit':
          bridge.network.emit(
            request['session'] as int,
            TransportEvent(
              TransportEventType.values.byName(request['type'] as String),
              ConnectionId(request['connection'] as String),
              data: request['data'] == null
                  ? null
                  : Uint8List.fromList(base64Decode(request['data'] as String)),
              error: request['error'] as String?,
            ),
          );
          response = {};
        case 'neighbors':
          response = {
            'neighbors': bridge.network
                .neighbors()
                .map(
                  (n) => {
                    'nodeId': n.nodeId,
                    'name': n.name,
                    'connection': n.connection.value,
                    'lastSeen': n.lastSeen.millisecondsSinceEpoch,
                  },
                )
                .toList(),
          };
        case 'error':
          response = {'error': bridge.network.lastError()?.message};
        case 'chatSend':
          final chat = ChatBridge(bridge.library);
          try {
            final payload = chat.send(
              request['peer'] as String,
              request['text'] as String,
            );
            response = {
              'code': 0,
              'message': jsonDecode(payload) as Map<String, dynamic>,
            };
          } on ChatFfiException catch (error) {
            response = {'code': error.code};
          }
        case 'chatRetry':
          final chat = ChatBridge(bridge.library);
          try {
            final payload = chat.retry(
              request['peer'] as String,
              request['message'] as String,
            );
            response = {
              'code': 0,
              'message': jsonDecode(payload) as Map<String, dynamic>,
            };
          } on ChatFfiException catch (error) {
            response = {'code': error.code};
          }
        case 'chatMessages':
          final chat = ChatBridge(bridge.library);
          final peerId = request['peer'] as String;
          final beforeSeq = (request['beforeSeq'] ?? 0) as int;
          final limit = (request['limit'] ?? 50) as int;
          try {
            final page = chat.history(
              peerId,
              beforeSeq: beforeSeq,
              limit: limit,
            );
            response = {
              'code': 0,
              'messages': [
                for (final row in page.messages)
                  jsonDecode(row.encode()) as Map<String, dynamic>,
              ],
              'next': page.nextBeforeSeq,
            };
          } on ChatFfiException catch (error) {
            response = {'code': error.code};
          }
        case 'chatConversations':
          final chat = ChatBridge(bridge.library);
          final page = chat.conversations(
            beforeSeq: (request['beforeSeq'] ?? 0) as int,
            limit: (request['limit'] ?? 50) as int,
          );
          response = {
            'code': 0,
            'conversations': [
              for (final conversation in page.conversations)
                {
                  'peerNodeId': conversation.peerNodeId,
                  'lastSeq': conversation.lastSeq,
                },
            ],
            'next': page.nextBeforeSeq,
          };
        case 'reopen':
          bridge.close();
          bridge = GoBridge();
          bridge.initialize(_peerPath!);
          response = {};
        case 'close':
          bridge.close();
          stdout.writeln(jsonEncode({}));
          return;
        default:
          throw StateError('unknown request');
      }
      stdout.writeln(jsonEncode(response));
    } catch (error) {
      stdout.writeln(jsonEncode({'error': error.toString()}));
    }
  }
  bridge.close();
}

String? _peerPath;

final class _Peer {
  _Peer(this.process, this.lines);
  final Process process;
  final StreamIterator<String> lines;

  static Future<_Peer> start(String db) async {
    final process = await Process.start(Platform.resolvedExecutable, [
      '--packages=.dart_tool/package_config.json',
      'tool/network_ffi_test.dart',
      'peer',
      db,
    ], environment: Platform.environment);
    unawaited(process.stderr.drain<void>());
    return _Peer(
      process,
      StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      ),
    );
  }

  Future<Map<String, dynamic>> request(Map<String, dynamic> message) async {
    process.stdin.writeln(jsonEncode(message));
    final ready = await lines.moveNext().timeout(const Duration(seconds: 5));
    if (!ready) throw StateError('peer exited unexpectedly');
    final response = jsonDecode(lines.current) as Map<String, dynamic>;
    if (response.containsKey('error') &&
        message['expectError'] != true &&
        message['op'] != 'error') {
      throw StateError('peer ${message['op']}: ${response['error']}');
    }
    return response;
  }

  Future<Map<String, dynamic>> nextCommand() async {
    Map<String, dynamic>? command;
    await _waitUntil(() async {
      command =
          (await request({'op': 'poll'}))['command'] as Map<String, dynamic>?;
      return command != null;
    });
    return command!;
  }

  Future<void> complete(Map<String, dynamic> command, {String? error}) async {
    final message = <String, dynamic>{
      'op': 'complete',
      'session': command['session'],
      'id': command['id'],
      'type': command['type'],
    };
    if (error != null) message['error'] = error;
    await request(message);
  }

  Future<void> close() async {
    await request({'op': 'close'});
    await process.stdin.close();
    await lines.cancel();
    final code = await process.exitCode.timeout(const Duration(seconds: 5));
    _expect(code == 0, 'peer exit $code');
  }
}

Future<void> _waitUntil(Future<bool> Function() condition) async {
  final limit = DateTime.now().add(const Duration(seconds: 5));
  while (DateTime.now().isBefore(limit)) {
    if (await condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  throw StateError('timed out waiting for FFI condition');
}

void _expect(bool condition, String reason) {
  if (!condition) throw StateError(reason);
}

void _invalidAbiArguments() {
  final library = DynamicLibrary.open(
    Platform.environment['SENTINEL_CORE_LIBRARY']!,
  );
  final initRoutes = library.lookupFunction<
    Int32 Function(Pointer<Uint8>, Int32),
    int Function(Pointer<Uint8>, int)
  >('NetworkInitializeWithRoutes');
  _expect(
    initRoutes(nullptr, 0) == -1,
    'NetworkInitializeWithRoutes accepted an empty configuration',
  );
  _expect(
    initRoutes(nullptr, 5) == -1,
    'NetworkInitializeWithRoutes accepted a null pointer with a length',
  );
  _expect(
    initRoutes(nullptr, 16385) == -1,
    'NetworkInitializeWithRoutes accepted an oversized length',
  );
  final start = library
      .lookupFunction<
        Int32 Function(Pointer<Uint64>),
        int Function(Pointer<Uint64>)
      >('NetworkStart');
  final neighbors = library
      .lookupFunction<
        Int32 Function(Pointer<Pointer<Uint8>>),
        int Function(Pointer<Pointer<Uint8>>)
      >('NetworkNeighbors');
  final poll = library
      .lookupFunction<
        Int32 Function(
          Pointer<Uint64>,
          Pointer<Uint64>,
          Pointer<Int32>,
          Pointer<Pointer<Uint8>>,
          Pointer<Int32>,
          Pointer<Pointer<Uint8>>,
          Pointer<Int32>,
        ),
        int Function(
          Pointer<Uint64>,
          Pointer<Uint64>,
          Pointer<Int32>,
          Pointer<Pointer<Uint8>>,
          Pointer<Int32>,
          Pointer<Pointer<Uint8>>,
          Pointer<Int32>,
        )
      >('NetworkPollCommand');
  _expect(start(nullptr) == -1, 'NetworkStart accepted null output');
  _expect(neighbors(nullptr) == -1, 'NetworkNeighbors accepted null output');
  _expect(
    poll(nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr) == -1,
    'NetworkPollCommand accepted null outputs',
  );
  final emit = library
      .lookupFunction<
        Int32 Function(
          Uint64,
          Int32,
          Pointer<Uint8>,
          Int32,
          Pointer<Uint8>,
          Int32,
          Pointer<Uint8>,
          Int32,
        ),
        int Function(
          int,
          int,
          Pointer<Uint8>,
          int,
          Pointer<Uint8>,
          int,
          Pointer<Uint8>,
          int,
        )
      >('NetworkEmitEvent');
  final result = library
      .lookupFunction<
        Int32 Function(Uint64, Uint64, Pointer<Uint8>, Int32),
        int Function(int, int, Pointer<Uint8>, int)
      >('NetworkCommandResult');
  _expect(
    emit(1, 3, nullptr, 1, nullptr, 1, nullptr, 0) == -1,
    'NetworkEmitEvent accepted null connection',
  );
  _expect(
    result(1, 1, nullptr, 513) == -1,
    'NetworkCommandResult accepted oversized error',
  );
  final chatSend = library
      .lookupFunction<
        Int32 Function(
          Pointer<Uint8>,
          Int32,
          Pointer<Utf8>,
          Int32,
          Pointer<Pointer<Utf8>>,
        ),
        int Function(
          Pointer<Uint8>,
          int,
          Pointer<Utf8>,
          int,
          Pointer<Pointer<Utf8>>,
        )
      >('ChatSend');
  final chatMessages = library
      .lookupFunction<
        Int32 Function(
          Pointer<Uint8>,
          Int32,
          Int64,
          Int32,
          Pointer<Pointer<Utf8>>,
        ),
        int Function(Pointer<Uint8>, int, int, int, Pointer<Pointer<Utf8>>)
      >('ChatMessages');
  final chatConversations = library
      .lookupFunction<
        Int32 Function(Int64, Int32, Pointer<Pointer<Utf8>>),
        int Function(int, int, Pointer<Pointer<Utf8>>)
      >('ChatConversations');
  _expect(
    chatSend(nullptr, 32, nullptr, 0, nullptr) == -1,
    'ChatSend accepted null output',
  );
  _expect(
    chatMessages(nullptr, 32, 0, 50, nullptr) == -1,
    'ChatMessages accepted null output',
  );
  _expect(
    chatConversations(0, 50, nullptr) == -1,
    'ChatConversations accepted null output',
  );
}
