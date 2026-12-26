import 'tv_services.dart';

/// What an LG TV says about itself. Null means that it did not say.
class WebosFacts {
  const WebosFacts({
    this.model,
    this.system,
    this.firmware,
    this.panelWidth,
    this.hasHdr,
    this.hasDolbyVision,
    this.hasDts,
  });

  /// The [config] goes further, but only the [properties] are among what LG promises to apps.
  factory WebosFacts.of({required TvAnswer config, required TvAnswer properties}) => WebosFacts(
    model: _read(config, 'tv.model.modelname') ?? _read(properties, 'modelName'),
    system: _read(config, 'tv.nyx.platformVersion') ?? _read(properties, 'sdkVersion'),
    firmware: _read(config, 'tv.nyx.firmwareVersion') ?? _read(properties, 'firmwareVersion'),
    panelWidth: switch ((_read<String>(config, 'tv.hw.panelResolution'), _read<String>(properties, 'UHD'))) {
      ('8K', _) => 7680,
      ('UD', _) || (null, 'true') => 3840,
      (null, null) => null,
      _ => 1920,
    },
    hasHdr: _read(config, 'tv.model.supportHDR'),
    hasDolbyVision: _read(config, 'tv.config.supportDolbyHDRContents'),
    // The year of a TV decides about it, and no update of webOS. This is what the TV tells players at its sockets.
    hasDts: _read<String>(config, 'tv.model.edidType')?.toLowerCase().contains('dts'),
  );

  static const _config = [
    'tv.model.modelname',
    'tv.nyx.platformVersion',
    'tv.nyx.firmwareVersion',
    'tv.hw.panelResolution',
    'tv.model.supportHDR',
    'tv.config.supportDolbyHDRContents',
    'tv.model.edidType',
  ];
  static const _properties = ['modelName', 'sdkVersion', 'firmwareVersion', 'UHD'];

  static Future<WebosFacts> ask(TvServices services) async {
    final (config, properties) = await (
      _askConfig(services),
      services.ask('com.webos.service.tv.systemproperty/getSystemInfo', {'keys': _properties}),
    ).wait;
    return WebosFacts.of(config: config, properties: properties ?? const {});
  }

  /// A question for each, side by side: with one name in it that no app may know, the TV refuses all of it.
  static Future<TvAnswer> _askConfig(TvServices services) async {
    final answers = await [
      for (final name in _config)
        services.ask('com.webos.service.config/getConfigs', {
          'configNames': [name],
        }),
    ].wait;
    return {
      for (final answer in answers)
        if (answer?['configs'] case final Map<Object?, Object?> config) ...config.cast(),
    };
  }

  final String? model;

  /// 11 for webOS 26.
  final String? system;
  final String? firmware;
  final int? panelWidth;
  final bool? hasHdr;
  final bool? hasDolbyVision;
  final bool? hasDts;

  /// Whether the TV has said what its screen can do.
  bool get isReported => panelWidth != null && hasHdr != null;

  static T? _read<T>(TvAnswer answer, String name) => switch (answer[name]) {
    '' => null,
    final T value => value,
    _ => null,
  };
}
