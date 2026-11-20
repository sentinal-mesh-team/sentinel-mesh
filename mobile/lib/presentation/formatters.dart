import '../domain/models/identity.dart';
import '../domain/models/chat.dart';

String timeLabel(DateTime time) =>
    '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
String dayLabel(DateTime time, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(time.year, time.month, time.day);
  if (day == today) {
    return 'Сегодня';
  }
  if (day == today.subtract(const Duration(days: 1))) {
    return 'Вчера';
  }
  return '${time.day.toString().padLeft(2, '0')}.${time.month.toString().padLeft(2, '0')}.${time.year}';
}

String threadTime(DateTime time, DateTime now) =>
    dayLabel(time, now) == 'Сегодня' ? timeLabel(time) : dayLabel(time, now);
String ageLabel(DateTime time, DateTime now) {
  final age = now.difference(time);
  if (age.inSeconds < 10) {
    return 'только что';
  }
  if (age.inMinutes < 1) {
    return '${age.inSeconds} сек назад';
  }
  if (age.inHours < 1) {
    return '${age.inMinutes} мин назад';
  }
  if (age.inDays < 1) {
    return '${age.inHours} ч назад';
  }
  return '${age.inDays} дн назад';
}

String reachabilityLabel(Reachability value) => switch (value) {
  Reachability.direct => 'Рядом',
  Reachability.mesh => 'Обнаружен через mesh',
  Reachability.stale => 'Давно не обнаружен',
  Reachability.unknown => 'Связь пока не обнаружена',
};
String deliveryLabel(DeliveryStatus status) => switch (status) {
  DeliveryStatus.queued => 'в очереди',
  DeliveryStatus.delivered => 'доставлено',
  DeliveryStatus.received => 'получено',
};
