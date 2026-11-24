import 'material.dart';

/// Пороги задаются в логических пикселях доступного окна, а не по типу ОС.
abstract final class AdaptiveBreakpoints {
  static bool useRail(double width, double height) =>
      width >= 700 && height >= 500;
  static bool extendRail(double width, double height) =>
      width >= 1200 && height >= 650;
  static bool useColumns(double width, double height) =>
      width >= 900 && height >= 560;

  static double compactMapHeight(double height) =>
      (height * .52).clamp(220.0, 480.0);
}

class AdaptiveMapPage extends StatelessWidget {
  const AdaptiveMapPage({
    super.key,
    required this.title,
    required this.subtitle,
    required this.map,
    required this.details,
  });
  final String title;
  final String subtitle;
  final Widget map;
  final List<Widget> details;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final height = constraints.maxHeight;
      final padding = width < 360 ? 12.0 : 18.0;
      final header = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.headlineLarge),
          const SizedBox(height: 8),
          Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
        ],
      );

      if (AdaptiveBreakpoints.useColumns(width, height)) {
        return Padding(
          padding: EdgeInsets.all(padding),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    header,
                    const SizedBox(height: 16),
                    Expanded(child: map),
                  ],
                ),
              ),
              const SizedBox(width: 18),
              SizedBox(
                width: (width * .33).clamp(320.0, 400.0),
                child: ListView(padding: EdgeInsets.zero, children: details),
              ),
            ],
          ),
        );
      }

      return ListView(
        padding: EdgeInsets.fromLTRB(padding, 20, padding, 24),
        children: [
          header,
          const SizedBox(height: 16),
          SizedBox(
            height: AdaptiveBreakpoints.compactMapHeight(height),
            child: map,
          ),
          const SizedBox(height: 14),
          ...details,
        ],
      );
    },
  );
}

class AdaptiveDetailsPage extends StatelessWidget {
  const AdaptiveDetailsPage({
    super.key,
    required this.title,
    required this.subtitle,
    required this.primary,
    required this.secondary,
  });
  final String title;
  final String subtitle;
  final List<Widget> primary;
  final List<Widget> secondary;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final height = constraints.maxHeight;
      final padding = width < 360 ? 12.0 : 18.0;
      final header = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.headlineLarge),
          const SizedBox(height: 8),
          Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
        ],
      );
      if (AdaptiveBreakpoints.useColumns(width, height)) {
        return Padding(
          padding: EdgeInsets.all(padding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              const SizedBox(height: 18),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: ListView(
                        padding: EdgeInsets.zero,
                        children: primary,
                      ),
                    ),
                    const SizedBox(width: 18),
                    Expanded(
                      child: ListView(
                        padding: EdgeInsets.zero,
                        children: secondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      }
      return ListView(
        padding: EdgeInsets.fromLTRB(padding, 20, padding, 24),
        children: [
          header,
          const SizedBox(height: 18),
          ...primary,
          ...secondary,
        ],
      );
    },
  );
}
