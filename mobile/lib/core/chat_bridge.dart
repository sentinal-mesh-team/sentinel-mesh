import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'chat_ffi_models.dart';

typedef _ChatSendNative =
    Int32 Function(
      Pointer<Uint8>,
      Int32,
      Pointer<Utf8>,
      Int32,
      Pointer<Pointer<Utf8>>,
    );
typedef _ChatSendDart =
    int Function(
      Pointer<Uint8>,
      int,
      Pointer<Utf8>,
      int,
      Pointer<Pointer<Utf8>>,
    );
typedef _ChatRetryNative =
    Int32 Function(
      Pointer<Uint8>,
      Int32,
      Pointer<Uint8>,
      Int32,
      Pointer<Pointer<Utf8>>,
    );
typedef _ChatRetryDart =
    int Function(
      Pointer<Uint8>,
      int,
      Pointer<Uint8>,
      int,
      Pointer<Pointer<Utf8>>,
    );
typedef _ChatMessagesNative =
    Int32 Function(Pointer<Uint8>, Int32, Int64, Int32, Pointer<Pointer<Utf8>>);
typedef _ChatMessagesDart =
    int Function(Pointer<Uint8>, int, int, int, Pointer<Pointer<Utf8>>);
typedef _ChatConversationsNative =
    Int32 Function(Int64, Int32, Pointer<Pointer<Utf8>>);
typedef _ChatConversationsDart = int Function(int, int, Pointer<Pointer<Utf8>>);
typedef _FreeNative = Void Function(Pointer<Void>);
typedef _FreeDart = void Function(Pointer<Void>);

/// C ABI result codes of the chat functions.
final class ChatFfi {
  static const ok = 0;
  static const invalid = -1;
  static const uninitialized = -2;
  static const operationRejected = -3;
  static const internal = -6;
  static const notFound = -7;
}

/// A chat ABI call failed. The code meaning matches the C contract; the
/// message is a user-readable explanation of the local failure.
final class ChatFfiException implements Exception {
  ChatFfiException(this.operation, this.code);

  final String operation;
  final int code;

  String get message => switch (code) {
    ChatFfi.invalid => 'Некорректный запрос чата: $operation',
    ChatFfi.uninitialized => 'Локальное хранилище не открыто',
    ChatFfi.operationRejected => 'Операция недопустима для этого сообщения',
    ChatFfi.notFound => 'Сообщение для повтора не найдено',
    _ => 'Ошибка чата ($operation): код $code',
  };

  @override
  String toString() => message;
}

/// Raw chat boundary implemented by the FFI bridge and substituted in tests
/// of [GoChatRepository].
abstract interface class ChatApi {
  /// Stores one outgoing message before transport work. Returns the JSON
  /// state of the stored row; a non-zero code is a local failure.
  String send(String peerNodeId, String text);

  String retry(String peerNodeId, String messageId);

  ChatMessagesJson history(
    String peerNodeId, {
    required int beforeSeq,
    required int limit,
  });

  ChatConversationsJson conversations({
    required int beforeSeq,
    required int limit,
  });
}

final class ChatBridge implements ChatApi {
  ChatBridge(DynamicLibrary library)
    : _send = library.lookupFunction<_ChatSendNative, _ChatSendDart>(
        'ChatSend',
      ),
      _retry = library.lookupFunction<_ChatRetryNative, _ChatRetryDart>(
        'ChatRetry',
      ),
      _messages = library
          .lookupFunction<_ChatMessagesNative, _ChatMessagesDart>(
            'ChatMessages',
          ),
      _conversations = library
          .lookupFunction<_ChatConversationsNative, _ChatConversationsDart>(
            'ChatConversations',
          ),
      _free = library.lookupFunction<_FreeNative, _FreeDart>('NetworkFree');

  final _ChatSendDart _send;
  final _ChatRetryDart _retry;
  final _ChatMessagesDart _messages;
  final _ChatConversationsDart _conversations;
  final _FreeDart _free;

  @override
  String send(String peerNodeId, String text) {
    final peer = _peerBytes(peerNodeId);
    final nativeText = text.toNativeUtf8();
    final out = calloc<Pointer<Utf8>>();
    try {
      final code = _send(
        peer.pointer,
        peer.length,
        nativeText,
        utf8.encode(text).length,
        out,
      );
      return _read(code, 'ChatSend', out);
    } finally {
      peer.free();
      malloc.free(nativeText);
      calloc.free(out);
    }
  }

  @override
  String retry(String peerNodeId, String messageId) {
    final peer = _peerBytes(peerNodeId);
    final message = _messageBytes(messageId);
    final out = calloc<Pointer<Utf8>>();
    try {
      final code = _retry(
        peer.pointer,
        peer.length,
        message.pointer,
        message.length,
        out,
      );
      return _read(code, 'ChatRetry', out);
    } finally {
      peer.free();
      message.free();
      calloc.free(out);
    }
  }

  @override
  ChatMessagesJson history(
    String peerNodeId, {
    required int beforeSeq,
    required int limit,
  }) {
    final peer = _peerBytes(peerNodeId);
    final out = calloc<Pointer<Utf8>>();
    try {
      final code = _messages(peer.pointer, peer.length, beforeSeq, limit, out);
      final payload = _read(code, 'ChatMessages', out);
      return ChatMessagesJson.fromJson(
        jsonDecode(payload) as Map<String, dynamic>,
      );
    } finally {
      peer.free();
      calloc.free(out);
    }
  }

  @override
  ChatConversationsJson conversations({
    required int beforeSeq,
    required int limit,
  }) {
    final out = calloc<Pointer<Utf8>>();
    try {
      final code = _conversations(beforeSeq, limit, out);
      final payload = _read(code, 'ChatConversations', out);
      return ChatConversationsJson.fromJson(
        jsonDecode(payload) as Map<String, dynamic>,
      );
    } finally {
      calloc.free(out);
    }
  }

  String _read(int code, String operation, Pointer<Pointer<Utf8>> out) {
    if (code != ChatFfi.ok) throw ChatFfiException(operation, code);
    if (out.value == nullptr) {
      throw ChatFfiException(operation, ChatFfi.internal);
    }
    final value = out.value.toDartString();
    _free(out.value.cast<Void>());
    return value;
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

/// A peer is 32 binary bytes of the hex-encoded 64-character NodeID.
_NativeBytes _peerBytes(String hexNodeId) {
  final bytes = _hexDecode(hexNodeId);
  if (bytes.length != 32) {
    throw ArgumentError.value(hexNodeId, 'peerNodeId', 'expected 64 hex chars');
  }
  return _copyBytes(bytes);
}

_NativeBytes _messageBytes(String hexMessageId) {
  final bytes = _hexDecode(hexMessageId);
  if (bytes.length != 16) {
    throw ArgumentError.value(
      hexMessageId,
      'messageId',
      'expected 32 hex chars',
    );
  }
  return _copyBytes(bytes);
}

_NativeBytes _copyBytes(Uint8List bytes) {
  final pointer = malloc<Uint8>(bytes.length);
  pointer.asTypedList(bytes.length).setAll(0, bytes);
  return _NativeBytes(pointer, bytes.length);
}

Uint8List _hexDecode(String value) {
  final normalized = value.toLowerCase().replaceAll('-', '');
  if (normalized.length.isOdd) throw FormatException('odd hex length');
  final out = Uint8List(normalized.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(normalized.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}
