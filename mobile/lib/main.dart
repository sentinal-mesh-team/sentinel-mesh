import 'app/sentinel_app.dart';
import 'presentation/material.dart';

export 'app/sentinel_app.dart' show MyApp;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyApp());
}
