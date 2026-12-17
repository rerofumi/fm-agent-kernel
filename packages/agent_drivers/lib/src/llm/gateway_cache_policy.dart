import 'model_family_catalog.dart';

/// OpenRouter / Nous Portal 共通の明示的プロンプトキャッシュ判定ポリシー ([D-602], [D-1907]).
abstract final class GatewayExplicitCachePolicy {
  /// OpenRouter / Nous Portal 共通のトップレベル `cache_control` 値。
  static const Map<String, dynamic> ephemeralCacheControl = <String, dynamic>{
    'type': 'ephemeral',
  };

  /// 指定されたゲートウェイモデル名にトップレベル `cache_control: {"type": "ephemeral"}` を
  /// 付与すべきかを判定する（ホワイトリスト方式）。
  static bool supportsTopLevelCacheControl(String modelName) {
    return ModelFamilyCatalog.supportsGatewayTopLevelCacheControl(modelName);
  }
}
