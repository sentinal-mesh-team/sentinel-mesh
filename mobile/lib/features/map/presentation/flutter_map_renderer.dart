import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../domain/models/identity.dart';
import '../../../domain/models/offline_map_package.dart';
import '../../../domain/repositories/offline_map_package_loader.dart';
import '../../../presentation/material.dart';
import 'map_renderer.dart';

/// flutter_map выполняет жесты, масштаб и маркеры. Сетевые тайлы не запрашиваются.
///
/// Два режима:
/// - [FlutterMapRenderer.new] — прототип P1.4: готовый каталог тайлов
///   `z/x/y.png` без манифеста;
/// - [FlutterMapRenderer.packaged] — пакет P1.7: распакованный каталог с
///   `manifest.json` и `tiles/`; загрузчик проверяет манифест, карта
///   применяет область, диапазон масштабов и офлайн-атрибуцию.
final class FlutterMapRenderer implements MapRenderer {
  const FlutterMapRenderer({this.localTileDirectory})
    : localMapPackageDirectory = null,
      packageLoader = null;

  const FlutterMapRenderer.packaged({
    required String packageDirectory,
    required OfflineMapPackageLoader loader,
  }) : localTileDirectory = null,
       localMapPackageDirectory = packageDirectory,
       packageLoader = loader;

  /// Каталог растровых тайлов прототипа `<каталог>/<z>/<x>/<y>.png`
  /// (XYZ без инверсии Y, PNG 256×256). Источник карт для MVP согласуется
  /// отдельно. `null` сохраняет режим «Карта без подложки».
  final String? localTileDirectory;

  /// Корень распакованного пакета: `manifest.json` и `tiles/`.
  final String? localMapPackageDirectory;

  /// Загрузчик пакета; внедряется явно для проверок отказов и задержек.
  final OfflineMapPackageLoader? packageLoader;

  /// flutter_map показывает состояние ошибки только при заданном
  /// errorImage: без него ошибочный тайл не помечается готовым к
  /// отображению. Содержимое подменяет заглушка из tileBuilder.
  static final ImageProvider _errorTileImage = MemoryImage(
    TileProvider.transparentImage,
  );

  @override
  Widget build(BuildContext context, MapScene scene) {
    final packageDirectory = localMapPackageDirectory;
    if (packageDirectory != null) {
      return _OfflinePackageScope(renderer: this, scene: scene);
    }
    return _buildDirect(context, scene);
  }

  /// Прототип P1.4 без манифеста.
  Widget _buildDirect(BuildContext context, MapScene scene) {
    final colors = Theme.of(context).colorScheme;
    final selection = scene.selection;
    final ownPoint = scene.ownPoint;
    final directory = localTileDirectory;
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: FlutterMap(
        key: ValueKey(
          ownPoint == null
              ? 'no-position'
              : '${ownPoint.latitude}:${ownPoint.longitude}:${ownPoint.measuredAt.microsecondsSinceEpoch}',
        ),
        options: MapOptions(
          initialCenter: LatLng(
            ownPoint?.latitude ?? 0,
            ownPoint?.longitude ?? 0,
          ),
          initialZoom: ownPoint == null ? 2 : 13.5,
          minZoom: 1,
          maxZoom: 17,
          onTap: (_, point) =>
              scene.onTap?.call(point.latitude, point.longitude),
        ),
        children: [
          ColoredBox(color: colors.surfaceContainerHighest),
          if (directory != null)
            TileLayer(
              key: ValueKey('local-tiles:$directory'),
              urlTemplate: '$directory/{z}/{x}/{y}.png',
              tileProvider: _CancellableFileTileProvider(),
              errorImage: _errorTileImage,
              tileBuilder: (context, tile, tileImage) =>
                  tileImage.loadError ? _unavailableTile(context) : tile,
            ),
          PolygonLayer(
            polygons: [
              if (selection != null)
                Polygon(
                  points: [
                    LatLng(selection.south, selection.west),
                    LatLng(selection.south, selection.east),
                    LatLng(selection.north, selection.east),
                    LatLng(selection.north, selection.west),
                  ],
                  color: colors.primary.withValues(alpha: .16),
                  borderColor: colors.primary,
                  borderStrokeWidth: 3,
                ),
            ],
          ),
          MarkerLayer(
            markers: [
              if (ownPoint != null)
                Marker(
                  point: LatLng(ownPoint.latitude, ownPoint.longitude),
                  width: 92,
                  height: 58,
                  child: _marker(
                    context,
                    'Вы',
                    colors.primary,
                    Icons.my_location,
                  ),
                ),
              for (final tracked in scene.participants)
                Marker(
                  point: LatLng(
                    tracked.point.latitude,
                    tracked.point.longitude,
                  ),
                  width: 112,
                  height: 62,
                  child: GestureDetector(
                    onTap: () => scene.onParticipantTap?.call(tracked),
                    child: _marker(
                      context,
                      tracked.participant.title,
                      tracked.participant.reachability == Reachability.stale
                          ? colors.outline
                          : colors.tertiary,
                      Icons.person_pin_circle,
                    ),
                  ),
                ),
              if (scene.firstCorner case (final latitude, final longitude))
                Marker(
                  point: LatLng(latitude, longitude),
                  width: 34,
                  height: 34,
                  child: Icon(Icons.adjust, color: colors.primary, size: 30),
                ),
            ],
          ),
          Positioned(
            left: 12,
            bottom: 12,
            child: _MapBadge(covered: directory != null),
          ),
        ],
      ),
    );
  }

  /// Карта готового пакета: камера по области манифеста, масштабы и
  /// офлайн-атрибуция из пакета.
  Widget _buildPackageMap(
    BuildContext context,
    MapScene scene,
    String packageDirectory,
    OfflineMapPackage package,
    MapController mapController,
  ) {
    final colors = Theme.of(context).colorScheme;
    final selection = scene.selection;
    final ownPoint = scene.ownPoint;
    final tilesDirectory = '$packageDirectory/tiles';
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: FlutterMap(
        // Ключ зависит только от каталога пакета: обновление геопозиции
        // меняет маркер, но не пересоздаёт карту и не сбрасывает камеру.
        key: ValueKey('offline-package:$packageDirectory'),
        mapController: mapController,
        options: MapOptions(
          initialCameraFit: CameraFit.bounds(
            bounds: LatLngBounds(
              LatLng(package.bounds.south, package.bounds.west),
              LatLng(package.bounds.north, package.bounds.east),
            ),
            padding: const EdgeInsets.all(24),
            maxZoom: package.maxZoom.toDouble(),
            minZoom: package.minZoom.toDouble(),
          ),
          minZoom: package.minZoom.toDouble(),
          maxZoom: package.maxZoom.toDouble(),
          onTap: (_, point) =>
              scene.onTap?.call(point.latitude, point.longitude),
        ),
        children: [
          ColoredBox(color: colors.surfaceContainerHighest),
          TileLayer(
            key: ValueKey('offline-package-tiles:$packageDirectory'),
            urlTemplate: '$tilesDirectory/{z}/{x}/{y}.png',
            tileProvider: _CancellableFileTileProvider(),
            errorImage: _errorTileImage,
            tileBuilder: (context, tile, tileImage) =>
                tileImage.loadError ? _unavailableTile(context) : tile,
            minNativeZoom: package.minZoom,
            maxNativeZoom: package.maxZoom,
          ),
          PolygonLayer(
            polygons: [
              if (selection != null)
                Polygon(
                  points: [
                    LatLng(selection.south, selection.west),
                    LatLng(selection.south, selection.east),
                    LatLng(selection.north, selection.east),
                    LatLng(selection.north, selection.west),
                  ],
                  color: colors.primary.withValues(alpha: .16),
                  borderColor: colors.primary,
                  borderStrokeWidth: 3,
                ),
            ],
          ),
          MarkerLayer(
            markers: [
              if (ownPoint != null)
                Marker(
                  point: LatLng(ownPoint.latitude, ownPoint.longitude),
                  width: 92,
                  height: 58,
                  child: _marker(
                    context,
                    'Вы',
                    colors.primary,
                    Icons.my_location,
                  ),
                ),
              for (final tracked in scene.participants)
                Marker(
                  point: LatLng(
                    tracked.point.latitude,
                    tracked.point.longitude,
                  ),
                  width: 112,
                  height: 62,
                  child: GestureDetector(
                    onTap: () => scene.onParticipantTap?.call(tracked),
                    child: _marker(
                      context,
                      tracked.participant.title,
                      tracked.participant.reachability == Reachability.stale
                          ? colors.outline
                          : colors.tertiary,
                      Icons.person_pin_circle,
                    ),
                  ),
                ),
              if (scene.firstCorner case (final latitude, final longitude))
                Marker(
                  point: LatLng(latitude, longitude),
                  width: 34,
                  height: 34,
                  child: Icon(Icons.adjust, color: colors.primary, size: 30),
                ),
            ],
          ),
          const Positioned(
            left: 12,
            bottom: 12,
            child: _MapBadge(covered: true),
          ),
          Positioned(
            right: 12,
            bottom: 12,
            child: _MapAttribution(package: package),
          ),
        ],
      ),
    );
  }

  /// Карта без подложки: маркеры, выделение и нажатия сохраняются,
  /// причина отказа видна понятным текстом.
  Widget _buildEmptyMap(
    BuildContext context,
    MapScene scene, {
    required String statusText,
    String? errorText,
  }) {
    final colors = Theme.of(context).colorScheme;
    final selection = scene.selection;
    final ownPoint = scene.ownPoint;
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: FlutterMap(
        key: const ValueKey('offline-package-empty'),
        options: MapOptions(
          initialCenter: LatLng(
            ownPoint?.latitude ?? 0,
            ownPoint?.longitude ?? 0,
          ),
          initialZoom: ownPoint == null ? 2 : 13.5,
          minZoom: 1,
          maxZoom: 17,
          onTap: (_, point) =>
              scene.onTap?.call(point.latitude, point.longitude),
        ),
        children: [
          ColoredBox(color: colors.surfaceContainerHighest),
          PolygonLayer(
            polygons: [
              if (selection != null)
                Polygon(
                  points: [
                    LatLng(selection.south, selection.west),
                    LatLng(selection.south, selection.east),
                    LatLng(selection.north, selection.east),
                    LatLng(selection.north, selection.west),
                  ],
                  color: colors.primary.withValues(alpha: .16),
                  borderColor: colors.primary,
                  borderStrokeWidth: 3,
                ),
            ],
          ),
          MarkerLayer(
            markers: [
              if (ownPoint != null)
                Marker(
                  point: LatLng(ownPoint.latitude, ownPoint.longitude),
                  width: 92,
                  height: 58,
                  child: _marker(
                    context,
                    'Вы',
                    colors.primary,
                    Icons.my_location,
                  ),
                ),
              for (final tracked in scene.participants)
                Marker(
                  point: LatLng(
                    tracked.point.latitude,
                    tracked.point.longitude,
                  ),
                  width: 112,
                  height: 62,
                  child: GestureDetector(
                    onTap: () => scene.onParticipantTap?.call(tracked),
                    child: _marker(
                      context,
                      tracked.participant.title,
                      tracked.participant.reachability == Reachability.stale
                          ? colors.outline
                          : colors.tertiary,
                      Icons.person_pin_circle,
                    ),
                  ),
                ),
              if (scene.firstCorner case (final latitude, final longitude))
                Marker(
                  point: LatLng(latitude, longitude),
                  width: 34,
                  height: 34,
                  child: Icon(Icons.adjust, color: colors.primary, size: 30),
                ),
            ],
          ),
          if (errorText != null)
            Positioned(
              top: 12,
              left: 12,
              right: 12,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.errorContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(9),
                    child: Text(
                      errorText,
                      softWrap: true,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: colors.onErrorContainer,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Positioned(left: 12, bottom: 12, child: _MapBadge(text: statusText)),
        ],
      ),
    );
  }

  Widget _unavailableTile(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(color: colors.errorContainer),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Text(
              'Подложка недоступна',
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: colors.onErrorContainer),
            ),
          ),
        ),
      ),
    );
  }

  Widget _marker(
    BuildContext context,
    String label,
    Color color,
    IconData icon,
  ) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, color: color, size: 34),
      DecoratedBox(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ),
      ),
    ],
  );
}

/// Владеет асинхронным состоянием открытия пакета: чтение выполняется один
/// раз на каталог (не из каждого `build`), при смене каталога поздний
/// результат прежней загрузки отбрасывается, ошибки файловой системы и JSON
/// не выходят необработанными.
final class _OfflinePackageScope extends StatefulWidget {
  const _OfflinePackageScope({required this.renderer, required this.scene});

  final FlutterMapRenderer renderer;
  final MapScene scene;

  @override
  State<_OfflinePackageScope> createState() => _OfflinePackageScopeState();
}

final class _OfflinePackageScopeState extends State<_OfflinePackageScope> {
  final MapController _mapController = MapController();

  OfflineMapPackage? _package;
  OfflineMapPackageFailure? _failure;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _open(widget.renderer.localMapPackageDirectory!);
  }

  @override
  void didUpdateWidget(_OfflinePackageScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.renderer.localMapPackageDirectory !=
        oldWidget.renderer.localMapPackageDirectory) {
      _open(widget.renderer.localMapPackageDirectory!);
    }
  }

  void _open(String directory) {
    setState(() {
      _loading = true;
      _package = null;
      _failure = null;
    });
    widget.renderer.packageLoader!
        .load(directory)
        .then(
          (package) {
            // Поздний результат прежнего каталога не применяется.
            if (!mounted ||
                directory != widget.renderer.localMapPackageDirectory) {
              return;
            }
            setState(() {
              _package = package;
              _loading = false;
            });
          },
          onError: (Object error) {
            final failure = error is OfflineMapPackageFailure
                ? error
                : const OfflineMapPackageFailure(
                    OfflineMapPackageFailureKind.manifestCorrupted,
                    'Не удалось открыть пакет карты.',
                  );
            // Поздняя ошибка прежнего каталога не применяется.
            if (!mounted ||
                directory != widget.renderer.localMapPackageDirectory) {
              return;
            }
            setState(() {
              _failure = failure;
              _loading = false;
            });
          },
        );
  }

  @override
  Widget build(BuildContext context) {
    final package = _package;
    if (package != null) {
      return widget.renderer._buildPackageMap(
        context,
        widget.scene,
        widget.renderer.localMapPackageDirectory!,
        package,
        _mapController,
      );
    }
    if (_loading) {
      // Заглушка без FlutterMap: начальная камера готовой карты применится
      // при первой раскладке карты, а не в момент индикатора загрузки.
      return ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: const Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 10),
                Text('Открываем пакет карты…'),
              ],
            ),
          ),
        ),
      );
    }
    final failure = _failure;
    if (failure != null) {
      return widget.renderer._buildEmptyMap(
        context,
        widget.scene,
        statusText: 'Карта без подложки',
        errorText: failure.message,
      );
    }
    return widget.renderer._buildEmptyMap(
      context,
      widget.scene,
      statusText: 'Карта без подложки',
    );
  }
}

class _MapBadge extends StatelessWidget {
  const _MapBadge({this.covered = true, this.text});

  final bool covered;

  /// Переопределяет текст статуса, например причина отказа пакета.
  final String? text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface.withValues(alpha: .92),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      child: Text(
        text ?? (covered ? 'Локальная подложка' : 'Карта без подложки'),
      ),
    ),
  );
}

/// Постоянная офлайн-атрибуция возле карты: длинный текст переносится,
/// лицензия видна текстом без сети.
class _MapAttribution extends StatelessWidget {
  const _MapAttribution({required this.package});

  final OfflineMapPackage package;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 280),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface.withValues(alpha: .92),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                package.attribution,
                softWrap: true,
                style: Theme.of(context).textTheme.labelSmall,
              ),
              Text(
                package.license,
                softWrap: true,
                style: Theme.of(
                  context,
                ).textTheme.labelSmall?.copyWith(color: colors.outline),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Файловый провайдер с поддержкой отмены flutter_map: при удалении тайла
/// или пересоздании слоя незавершённые запросы завершаются прозрачным
/// изображением и не выводят ошибки в глобальный обработчик Flutter.
/// Ошибки живых тайлов идут штатным путём flutter_map и показываются
/// заглушкой из tileBuilder.
final class _CancellableFileTileProvider extends TileProvider {
  @override
  bool get supportsCancelLoading => true;

  @override
  ImageProvider getImageWithCancelLoadingSupport(
    TileCoordinates coordinates,
    TileLayer options,
    Future<void> cancelLoading,
  ) => _CancellableFileImage(
    file: File(getTileUrl(coordinates, options)),
    cancelLoading: cancelLoading,
  );
}

final class _CancellableFileImage extends ImageProvider<_CancellableFileImage> {
  _CancellableFileImage({required this.file, required this.cancelLoading});

  final File file;
  final Future<void> cancelLoading;

  @override
  Future<_CancellableFileImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_CancellableFileImage>(this);

  @override
  ImageStreamCompleter loadImage(
    _CancellableFileImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _loadAsync(key, decode),
    scale: 1,
    debugLabel: key.file.path,
  );

  // Чтение и отмена завершаются в произвольном порядке. Отмена
  // фиксируется до запуска декодирования заглушки и детерминированно
  // побеждает позднюю ошибку чтения; проигравший декодер освобождается.
  Future<ui.Codec> _loadAsync(
    _CancellableFileImage key,
    ImageDecoderCallback decode,
  ) {
    var settled = false;
    var cancelled = false;
    final result = Completer<ui.Codec>();

    void settleCodec(ui.Codec codec) {
      if (settled) {
        codec.dispose();
        return;
      }
      settled = true;
      result.complete(codec);
    }

    Future<void> settleError(Object error, StackTrace stackTrace) async {
      // Отмена фиксируется своей микрозадачей, которая при удалении
      // тайла может быть запланирована раньше ошибки чтения: уступаем
      // очередь микрозадач, чтобы решение принималось по факту отмены.
      await Future<void>.delayed(Duration.zero);
      // Ошибка уже разрешённого или отменённого запроса не идёт в
      // комплетер: живой тайл получает ошибку штатным путём flutter_map,
      // а отменённый не имеет слушателей и обязан осесть без ошибки.
      if (settled || cancelled) return;
      settled = true;
      result.completeError(error, stackTrace);
    }

    // Живой тайл: штатная ошибка доходит до flutter_map и показывает
    // заглушку из tileBuilder.
    unawaited(
      _readAndDecode(key, decode).then(settleCodec, onError: settleError),
    );
    // Удалённый тайл: прозрачное изображение никогда не показывается.
    unawaited(
      cancelLoading.then((_) {
        cancelled = true;
        return _decodeTransparent(
          decode,
        ).then(settleCodec, onError: settleError);
      }),
    );
    return result.future;
  }

  Future<ui.Codec> _readAndDecode(
    _CancellableFileImage key,
    ImageDecoderCallback decode,
  ) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(
      await key.file.readAsBytes(),
    );
    return decode(buffer);
  }

  Future<ui.Codec> _decodeTransparent(ImageDecoderCallback decode) =>
      ui.ImmutableBuffer.fromUint8List(
        TileProvider.transparentImage,
      ).then((buffer) => decode(buffer));
}
