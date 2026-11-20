import '../presentation/material.dart';
import '../presentation/widgets.dart';
import '../domain/models/identity.dart';
import '../domain/models/location.dart';
import '../features/chats/presentation/chat_screen.dart';
import '../features/map/presentation/map_screen.dart';
import 'app_dependencies.dart';

Future<void> openChat(BuildContext context, Participant participant) async {
  try {
    await AppScope.of(context).chats.open(participant);
    if (!context.mounted) {
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ChatScreen(participant: participant),
        settings: RouteSettings(name: '/chats/${participant.id.value}'),
      ),
    );
  } catch (_) {
    if (context.mounted) {
      showMessage(context, 'Не удалось открыть чат');
    }
  }
}

void openPoint(BuildContext context, GeoPoint point) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Местоположение из сообщения')),
          body: ContentWidth(child: MapScreen(historicalPoint: point)),
        ),
        settings: RouteSettings(name: '/points/${point.id}'),
      ),
    );
