import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'network_client.dart';
import 'network_ffi_models.dart';

typedef _NoArgNative = Int32 Function();
typedef _NoArgDart = int Function();
typedef _StartNative = Int32 Function(Pointer<Uint64>);
typedef _StartDart = int Function(Pointer<Uint64>);
typedef _EmitNative =
    Int32 Function(
      Uint64,
      Int32,
      Pointer<Uint8>,
      Int32,
      Pointer<Uint8>,
      Int32,
      Pointer<Uint8>,
      Int32,
    );
typedef _EmitDart =
    int Function(
      int,
      int,
      Pointer<Uint8>,
      int,
      Pointer<Uint8>,
      int,
      Pointer<Uint8>,
      int,
    );
typedef _PollNative =
    Int32 Function(
      Pointer<Uint64>,
      Pointer<Uint64>,
      Pointer<Int32>,
      Pointer<Pointer<Uint8>>,
      Pointer<Int32>,
      Pointer<Pointer<Uint8>>,
      Pointer<Int32>,
    );
typedef _PollDart =
    int Function(
      Pointer<Uint64>,
      Pointer<Uint64>,
      Pointer<Int32>,
      Pointer<Pointer<Uint8>>,
      Pointer<Int32>,
      Pointer<Pointer<Uint8>>,
      Pointer<Int32>,
    );
typedef _ResultNative = Int32 Function(Uint64, Uint64, Pointer<Uint8>, Int32);
typedef _ResultDart = int Function(int, int, Pointer<Uint8>, int);
typedef _TextNative = Int32 Function(Pointer<Pointer<Utf8>>);
typedef _TextDart = int Function(Pointer<Pointer<Utf8>>);
typedef _InitRoutesNative = Int32 Function(Pointer<Uint8>, Int32);
typedef _InitRoutesDart = int Function(Pointer<Uint8>, int);
typedef _FreeNative = Void Function(Pointer<Void>);
typedef _FreeDart = void Function(Pointer<Void>);

/// Typed Dart side of the Go network C ABI. Packet bytes stay opaque here.
final class NetworkBridge implements NetworkClient {
  NetworkBridge(DynamicLibrary library)
    : _library = library,
      _initialize = library.lookupFunction<_NoArgNative, _NoArgDart>(
        'NetworkInitialize',
      ),
      _start = library.lookupFunction<_StartNative, _StartDart>('NetworkStart'),
      _stop = library.lookupFunction<_NoArgNative, _NoArgDart>('NetworkStop'),
      _emit = library.lookupFunction<_EmitNative, _EmitDart>(
        'NetworkEmitEvent',
      ),
      _poll = library.lookupFunction<_PollNative, _PollDart>(
        'NetworkPollCommand',
      ),
      _result = library.lookupFunction<_ResultNative, _ResultDart>(
        'NetworkCommandResult',
      ),
      _neighbors = library.lookupFunction<_TextNative, _TextDart>(
        'NetworkNeighbors',
      ),
      _lastError = library.lookupFunction<_TextNative, _TextDart>(
        'NetworkLastError',
      ),
      _free = library.lookupFunction<_FreeNative, _FreeDart>('NetworkFree');

  final DynamicLibrary _library;
  final _NoArgDart _initialize;
  final _StartDart _start;
  final _NoArgDart _stop;
  final _EmitDart _emit;
  final _PollDart _poll;
  final _ResultDart _result;
  final _TextDart _neighbors;
  final _TextDart _lastError;
  final _FreeDart _free;

  /// Точка входа статических маршрутов необязательна в старых библиотеках,
  /// поэтому символ разрешается при первом вызове, а отсутствие символа
  /// остаётся видимым только этому вызывающему.
  _InitRoutesDart? _initializeWithRoutes;

  static const _initializeWithRoutesSymbol = 'NetworkInitializeWithRoutes';

  NetworkEngineState _state = NetworkEngineState.uninitialized;
  @override
  NetworkEngineState get state => _state;
  Timer? _timer;
  StreamController<TransportCommand>? _commands;

  static void _check(int code, String operation) {
    if (code != 0) throw NetworkFfiException(operation, code);
  }

  @override
  void initialize() {
    _check(_initialize(), 'initialize');
    if (_state == NetworkEngineState.uninitialized) {
      _state = NetworkEngineState.initialized;
    }
  }

  /// Создаёт Engine со статической таблицей маршрутов из JSON UTF-8
  /// конфигурации. Байты копируются Go до возврата вызова. Ненулевые коды
  /// следуют контракту статического ABI: -1 неверные аргументы или
  /// конфигурация, -2 БД не открыта, -3 движок уже существует, -6
  /// внутренняя ошибка. Успех переводит состояние в `initialized`, как и
  /// обычный `initialize`; отказ состояние не меняет.
  void initializeWithRoutes(String configuration) {
    final call =
        _initializeWithRoutes ??=
            _library.lookupFunction<_InitRoutesNative, _InitRoutesDart>(
              _initializeWithRoutesSymbol,
            );
    final bytes = utf8.encode(configuration);
    final pointer = bytes.isEmpty ? nullptr : malloc<Uint8>(bytes.length);
    if (pointer != nullptr) {
      pointer.asTypedList(bytes.length).setAll(0, bytes);
    }
    try {
      _check(call(pointer, bytes.length), 'initializeWithRoutes');
      if (_state == NetworkEngineState.uninitialized) {
        _state = NetworkEngineState.initialized;
      }
    } finally {
      if (pointer != nullptr) malloc.free(pointer);
    }
  }

  @override
  int start() {
    final session = calloc<Uint64>();
    try {
      _check(_start(session), 'start');
      _state = NetworkEngineState.running;
      return session.value;
    } finally {
      calloc.free(session);
    }
  }

  @override
  void stop() {
    _check(_stop(), 'stop');
    _state = NetworkEngineState.stopped;
  }

  @override
  void emit(int session, TransportEvent event) {
    final connection = _bytes(utf8.encode(event.connection.value));
    final data = _bytes(event.data ?? Uint8List(0));
    final error = _bytes(utf8.encode(event.error ?? ''));
    try {
      _check(
        _emit(
          session,
          event.type.index + 1,
          connection.pointer,
          connection.length,
          data.pointer,
          data.length,
          error.pointer,
          error.length,
        ),
        'emit',
      );
    } finally {
      connection.free();
      data.free();
      error.free();
    }
  }

  TransportCommand? pollCommand() {
    final session = calloc<Uint64>();
    final id = calloc<Uint64>();
    final kind = calloc<Int32>();
    final connection = calloc<Pointer<Uint8>>();
    final connectionLen = calloc<Int32>();
    final data = calloc<Pointer<Uint8>>();
    final dataLen = calloc<Int32>();
    try {
      final code = _poll(
        session,
        id,
        kind,
        connection,
        connectionLen,
        data,
        dataLen,
      );
      if (code == 1) return null;
      _check(code, 'poll command');
      final type = TransportCommandType.values[kind.value - 1];
      final connectionValue = connectionLen.value == 0
          ? null
          : ConnectionId(
              utf8.decode(connection.value.asTypedList(connectionLen.value)),
            );
      final bytes = dataLen.value == 0
          ? null
          : Uint8List.fromList(data.value.asTypedList(dataLen.value));
      return TransportCommand(
        type: type,
        session: session.value,
        id: id.value,
        connection: connectionValue,
        data: bytes,
      );
    } finally {
      if (connection.value != nullptr) _free(connection.value.cast<Void>());
      if (data.value != nullptr) _free(data.value.cast<Void>());
      calloc.free(session);
      calloc.free(id);
      calloc.free(kind);
      calloc.free(connection);
      calloc.free(connectionLen);
      calloc.free(data);
      calloc.free(dataLen);
    }
  }

  @override
  void complete(TransportCommand command, {String? error}) {
    final message = _bytes(utf8.encode(error ?? ''));
    try {
      _check(
        _result(command.session, command.id, message.pointer, message.length),
        'command result',
      );
    } finally {
      message.free();
    }
  }

  @override
  List<DirectNeighbor> neighbors() {
    final value = _readText(_neighbors, 'neighbors');
    final decoded = jsonDecode(value!) as List<dynamic>;
    return decoded
        .map((item) {
          final row = item as Map<String, dynamic>;
          return DirectNeighbor(
            nodeId: row['nodeId'] as String,
            name: row['name'] as String,
            connection: ConnectionId(row['connectionId'] as String),
            lastSeen: DateTime.fromMillisecondsSinceEpoch(
              row['lastSeenUnixMs'] as int,
              isUtc: true,
            ),
          );
        })
        .toList(growable: false);
  }

  @override
  NetworkError? lastError() {
    final message = _readText(_lastError, 'last error');
    return message == null ? null : NetworkError(message);
  }

  String? _readText(_TextDart call, String operation) {
    final out = calloc<Pointer<Utf8>>();
    try {
      _check(call(out), operation);
      return out.value == nullptr ? null : out.value.toDartString();
    } finally {
      if (out.value != nullptr) {
        _free(out.value.cast<Void>());
      }
      calloc.free(out);
    }
  }

  /// Polls without blocking the Dart event loop. The caller owns each command
  /// result and must call [complete] after the platform operation finishes.
  @override
  Stream<TransportCommand> watchCommands({
    Duration interval = const Duration(milliseconds: 50),
  }) {
    if (_commands != null) throw StateError('Command polling already active');
    if (interval <= Duration.zero) {
      throw ArgumentError.value(interval, 'interval');
    }
    late final StreamController<TransportCommand> controller;
    controller = StreamController<TransportCommand>(
      onListen: () {
        _timer = Timer.periodic(interval, (_) {
          try {
            for (var i = 0; i < 16; i++) {
              final command = pollCommand();
              if (command == null) break;
              controller.add(command);
            }
          } catch (error, stack) {
            controller.addError(error, stack);
            stopPolling();
          }
        });
      },
      onCancel: stopPolling,
    );
    _commands = controller;
    return controller.stream;
  }

  @override
  void stopPolling() {
    _timer?.cancel();
    _timer = null;
    final controller = _commands;
    _commands = null;
    if (controller != null) unawaited(controller.close());
  }
}

final class _NativeBytes {
  const _NativeBytes(this.pointer, this.length);
  final Pointer<Uint8> pointer;
  final int length;
  void free() {
    if (pointer != nullptr) malloc.free(pointer);
  }
}

_NativeBytes _bytes(List<int> value) {
  if (value.isEmpty) return _NativeBytes(nullptr, 0);
  final pointer = malloc<Uint8>(value.length);
  pointer.asTypedList(value.length).setAll(0, value);
  return _NativeBytes(pointer, value.length);
}
