import 'package:material_ui/material_ui.dart';
import 'package:mobile/app/theme/app_colors.dart';
import 'package:mobile/app/theme/app_typography.dart';
import 'package:mobile/features/chats/models/chat_model.dart';

class ChatCard extends StatelessWidget {
  final ChatModel chat;
  const ChatCard({super.key, required this.chat});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      color: AppColors.lightSurface,
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      child: InkWell(
        onTap: () => {},
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              CircleAvatar(
                radius: 26,
                backgroundColor: AppColors.lightSurface,
                child: Icon(
                  chat.isGroup ? Icons.group : Icons.person,
                  color: AppColors.lightPrimaryContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            chat.title,
                            style: AppTypography.textTheme.titleLarge?.copyWith(
                              color: AppColors.lightText,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          TimeOfDay.fromDateTime(chat.lastMessageTime)
                              .format(context),
                          style: AppTypography.textTheme.bodySmall?.copyWith(
                            color: AppColors.lightTextSecondary,
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 6),

                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            chat.lastMessage,
                            style: AppTypography.textTheme.titleMedium
                                ?.copyWith(color: AppColors.darkTextSecondary),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),

                        if (chat.unreadCount > 0) ...[
                          const SizedBox(width: 8),
                          CircleAvatar(
                            radius: 12,
                            backgroundColor: AppColors.lightPrimary,
                            child: Text(
                              '${chat.unreadCount}',
                              style: AppTypography.textTheme.labelSmall
                                  ?.copyWith(color: AppColors.lightText),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
