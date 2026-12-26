// Бонусный товар по механике N+M: купи buyQuantity основного товара —
// получи bonusQuantity этого товара бесплатно (кол-во считается на клиенте,
// цену бонусной позиции — 0 или иначе — всё равно пересчитает сервер).
class BonusOffer {
  final String productMatchId; // id бонусного товара в этой точке
  final String title;
  final int buyQuantity;
  final int bonusQuantity;
  final bool oneTimePurchase; // акция срабатывает только один раз за заказ
  final String activitySettingId; // ActivitySetting с setting_type = N_PLUS_M
  final Map<String, WarehouseStock> stocks; // остатки бонусного товара

  const BonusOffer({
    required this.productMatchId,
    required this.title,
    required this.buyQuantity,
    required this.bonusQuantity,
    required this.oneTimePurchase,
    required this.activitySettingId,
    this.stocks = const {},
  });
}

class CatalogItem {
  final String id; // id product_match
  final String productId; // id самого продукта
  final String title; // название товара
  final String? brand; // бренд
  final String? photoUrl; // фото
  final String? unit; // единица измерения
  final double price; // цена
  final String? priceTypeName; // тип цены
  final String? activityName; // название акции если есть
  final String? activityMatchId; // для передачи в заказ
  final String? activitySettingId; // конкретная механика акции, для заказа
  final double? activityPrice; // акционная цена, если есть
  // Цены по типам: id типа цены → цена. price — цена выбранного типа
  final Map<String, double> prices;
  // false — в выбранном типе цены этого товара нет
  final bool hasPrice;
  // Остатки по складам: id склада → остаток. Товар может лежать на нескольких
  final Map<String, WarehouseStock> stocks;
  final BonusOffer? bonus; // механика N+M на этот товар, если есть
  final bool isBonus; // true — это бесплатная позиция, добавленная за акцию

  const CatalogItem({
    required this.id,
    required this.productId,
    required this.title,
    this.brand,
    this.photoUrl,
    this.unit,
    required this.price,
    this.priceTypeName,
    this.activityName,
    this.activityMatchId,
    this.activitySettingId,
    this.activityPrice,
    this.prices = const {},
    this.hasPrice = true,
    this.stocks = const {},
    this.bonus,
    this.isBonus = false,
  });

  // Есть ли акция на товар
  bool get hasActivity => activityName != null;

  // Заказ едет с одного склада, поэтому остатки складов не складываем,
  // а берём склад, где доступно больше всего
  WarehouseStock get _best => stocks.values.fold(
    const WarehouseStock(),
    (best, s) =>
        best.quantity <= 0 || s.available > best.available ? s : best,
  );

  double get stock => _best.quantity;
  double get available => _best.available; // доступно к заказу
  bool get inStock => stock > 0;

  // Тот же товар с ценой другого типа
  CatalogItem withPriceType(String priceTypeId) => CatalogItem(
    id: id,
    productId: productId,
    title: title,
    brand: brand,
    photoUrl: photoUrl,
    unit: unit,
    // Бонус бесплатный при любом типе цены
    price: isBonus ? price : prices[priceTypeId] ?? 0,
    hasPrice: isBonus || prices.containsKey(priceTypeId),
    prices: prices,
    priceTypeName: priceTypeName,
    activityName: activityName,
    activityMatchId: activityMatchId,
    activitySettingId: activitySettingId,
    activityPrice: activityPrice,
    stocks: stocks,
    bonus: bonus,
    isBonus: isBonus,
  );

  // Эффективная цена — акционная, если есть, иначе обычная
  double get effectivePrice => activityPrice ?? price;

  // Форматированная цена (с учётом акции)
  String get formattedPrice {
    if (isBonus) return 'бесплатно';
    if (!hasPrice && activityPrice == null) return 'Нет цены';
    return '${effectivePrice.toStringAsFixed(2)} ₸';
  }

  // Форматированная цена с единицей (с учётом акции)
  String get formattedPriceWithUnit {
    if (isBonus || (!hasPrice && activityPrice == null)) return formattedPrice;
    final unitStr = unit != null ? ' / $unit' : '';
    return '${effectivePrice.toStringAsFixed(2)} ₸$unitStr';
  }

  String get stockDisplay {
    if (stock <= 0) return 'Нет в наличии';
    if (available <= 0) return 'Зарезервировано';
    return '${available.toStringAsFixed(0)} ${unit ?? 'шт'}';
  }
}

// Остаток товара на одном складе
class WarehouseStock {
  final double quantity;
  final double reserved;

  const WarehouseStock({this.quantity = 0, this.reserved = 0});

  double get available => quantity - reserved;
}

// Товар в корзине — товар + количество
class CartItem {
  final CatalogItem item;
  final double quantity;

  const CartItem({required this.item, required this.quantity});

  // Сумма по позиции (с учётом акционной цены)
  double get total => item.effectivePrice * quantity;

  String get formattedTotal => '${total.toStringAsFixed(2)} ₸';

  CartItem copyWith({double? quantity}) {
    return CartItem(item: item, quantity: quantity ?? this.quantity);
  }
}

// Выбор склада для заказа. ok = false — нет склада, где хватает всего сразу.
// ok = true и warehouseId = null — остатки ни одного товара неизвестны
({bool ok, String? warehouseId}) pickWarehouse(List<CartItem> cart) {
  // Один товар может быть в корзине дважды: куплен и получен бонусом
  final needed = <String, double>{};
  final stocks = <String, Map<String, WarehouseStock>>{};
  for (final ci in cart) {
    if (ci.item.stocks.isEmpty) continue; // остаток неизвестен — решит сервер
    needed[ci.item.id] = (needed[ci.item.id] ?? 0) + ci.quantity;
    stocks[ci.item.id] = ci.item.stocks;
  }
  if (needed.isEmpty) return (ok: true, warehouseId: null);

  for (final warehouseId in stocks.values.first.keys) {
    final enough = needed.entries.every(
      (n) => (stocks[n.key]![warehouseId]?.available ?? 0) >= n.value,
    );
    if (enough) return (ok: true, warehouseId: warehouseId);
  }
  return (ok: false, warehouseId: null);
}
