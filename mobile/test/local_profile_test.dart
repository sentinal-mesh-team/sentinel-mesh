import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:mobile/app/sentinel_app.dart';
import 'package:mobile/domain/models/identity.dart';
import 'package:mobile/domain/models/local_profile.dart';
import 'package:mobile/domain/repositories/local_profile_repository.dart';
import 'package:mobile/presentation/material.dart';

final class TestProfileRepository implements LocalProfileRepository {
  LocalProfile profile = LocalProfile(id: NodeId('a' * 64), name: 'Мой узел');

  @override
  Future<LocalProfile> get() async => profile;

  @override
  Future<void> updateName(String name) async {
    profile = LocalProfile(id: profile.id, name: name);
  }
}

void main() {
  testWidgets(
    'профиль виден в настройках и сети, изменение имени обновляет оба экрана',
    (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied =
                (call.arguments as Map<Object?, Object?>)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final repository = TestProfileRepository();
      await tester.pumpWidget(MyApp(localProfileRepository: repository));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Настройки'));
      await tester.pumpAndSettle();
      expect(find.text('Мой узел'), findsOneWidget);
      expect(find.text('a' * 64), findsOneWidget);
      expect(find.text('Копировать NodeID'), findsOneWidget);
      await tester.tap(find.text('Копировать NodeID'));
      await tester.pumpAndSettle();
      expect(copied, 'a' * 64);

      await tester.enterText(find.byType(TextFormField).first, 'Новое имя');
      await tester.tap(find.text('Сохранить имя'));
      await tester.pumpAndSettle();
      expect(repository.profile.name, 'Новое имя');
      expect(find.text('Новое имя'), findsOneWidget);

      await tester.tap(find.text('Сеть'));
      await tester.pumpAndSettle();
      expect(find.text('Новое имя'), findsOneWidget);
      expect(find.text('a' * 64), findsOneWidget);
    },
  );
}
