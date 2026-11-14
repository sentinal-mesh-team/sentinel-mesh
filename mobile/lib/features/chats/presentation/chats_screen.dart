import 'package:material_ui/material_ui.dart';
import 'package:mobile/app/theme/app_colors.dart';
import 'package:mobile/app/theme/app_typography.dart';

class ChatsScreen extends StatelessWidget {
  const ChatsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      minimum: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        children: [
          Row(
            children: [
              Text(
                "Чаты",
                selectionColor: AppColors.lightText,
                style: AppTypography.textTheme.displayLarge,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
