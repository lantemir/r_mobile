import '../domain/catalog_item.dart';

class CatalogItemModel extends CatalogItem {
  const CatalogItemModel({
    required super.id,
    required super.productId,
    required super.title,
    super.brand,
    super.photoUrl,
    super.unit,
    required super.price,
    super.priceTypeName,
    super.activityName,
    super.activityMatchId,
    super.activitySettingId,
    super.activityPrice,
    super.prices,
    super.stocks,
    super.bonus,
    super.isBonus,
  });

  factory CatalogItemModel.fromJsonWithPrice(
    Map<String, dynamic> json, {
    Map<String, double> prices = const {},
    Map<String, WarehouseStock> stocks = const {},
    String? activityMatchId,
    String? activitySettingId,
    String? activityName,
    String? activityPrice,
    BonusOffer? bonus,
  }) {
    String? brandTitle;
    final brand = json['brand'];
    if (brand is Map) {
      brandTitle = brand['title'] as String?;
    }

    // Акционная цена приходит строкой из ActivityProduct.price (может быть null —
    // тогда акция есть, но цену не меняет, просто бейдж/промо)
    final double? parsedActivityPrice = activityPrice != null
        ? double.tryParse(activityPrice)
        : null;

    return CatalogItemModel(
      id: json['id'] as String,
      productId: json['id'] as String,
      title: json['title'] as String? ?? '',
      brand: brandTitle,
      photoUrl: null,
      unit: null,
      // Пока тип цены не выбран — любая цена; точную подставит withPriceType
      price: prices.values.firstOrNull ?? 0,
      prices: prices,
      priceTypeName: null,
      activityName: activityName,
      activityMatchId: activityMatchId,
      activitySettingId: activitySettingId,
      activityPrice: parsedActivityPrice,
      stocks: stocks,
      bonus: bonus,
    );
  }

  factory CatalogItemModel.fromJson(Map<String, dynamic> json) {
    final product = json['product'] as Map<String, dynamic>?;
    final brand = product?['brand'] as Map<String, dynamic>?;
    final unit = product?['unit'] as Map<String, dynamic>?;
    final priceType = json['price_type'] as Map<String, dynamic>?;

    final rawPrice = json['price'];
    double price = 0;
    if (rawPrice != null) {
      price = double.tryParse(rawPrice.toString()) ?? 0;
    }

    return CatalogItemModel(
      id: json['id'] as String,
      productId: product?['id'] as String? ?? json['id'] as String,
      title: product?['title'] as String? ?? '',
      brand: brand?['title'] as String?,
      photoUrl: product?['photo'] as String?,
      unit: unit?['title'] as String?,
      price: price,
      priceTypeName: priceType?['title'] as String?,
      activityName: null,
    );
  }
}
