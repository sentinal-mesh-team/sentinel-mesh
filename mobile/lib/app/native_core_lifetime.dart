import 'dart:async';

import 'package:flutter/widgets.dart';

/// Closes the native Go core only after the app dependencies (including the
/// network repository) finished their dispose work. A failing dispose must
/// not skip [closeBridge]: the callback reports the failure and the close
/// still happens once the release attempts are done.
final class NativeCoreLifetime extends StatefulWidget {
  const NativeCoreLifetime({
    required this.dependencies,
    required this.closeBridge,
    required this.child,
    this.onDisposeError,
    super.key,
  });

  final Future<void> Function() dependencies;
  final void Function() closeBridge;
  final void Function(Object error)? onDisposeError;
  final Widget child;

  @override
  State<NativeCoreLifetime> createState() => _NativeCoreLifetimeState();
}

class _NativeCoreLifetimeState extends State<NativeCoreLifetime> {
  Future<void>? _pending;

  @override
  void dispose() {
    _pending ??= () async {
      try {
        await widget.dependencies();
      } catch (error) {
        widget.onDisposeError?.call(error);
      }
      try {
        widget.closeBridge();
      } catch (error) {
        widget.onDisposeError?.call(error);
      }
    }();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
