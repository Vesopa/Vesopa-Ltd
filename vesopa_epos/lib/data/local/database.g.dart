// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'database.dart';

// ignore_for_file: type=lint
class $ProductsTable extends Products with TableInfo<$ProductsTable, Product> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ProductsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _pluIdMeta = const VerificationMeta('pluId');
  @override
  late final GeneratedColumn<int> pluId = GeneratedColumn<int>(
    'plu_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _departmentNameMeta = const VerificationMeta(
    'departmentName',
  );
  @override
  late final GeneratedColumn<String> departmentName = GeneratedColumn<String>(
    'department_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _groupNameMeta = const VerificationMeta(
    'groupName',
  );
  @override
  late final GeneratedColumn<String> groupName = GeneratedColumn<String>(
    'group_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _accountingCodeMeta = const VerificationMeta(
    'accountingCode',
  );
  @override
  late final GeneratedColumn<String> accountingCode = GeneratedColumn<String>(
    'accounting_code',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _priceMinorMeta = const VerificationMeta(
    'priceMinor',
  );
  @override
  late final GeneratedColumn<int> priceMinor = GeneratedColumn<int>(
    'price_minor',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _price2MinorMeta = const VerificationMeta(
    'price2Minor',
  );
  @override
  late final GeneratedColumn<int> price2Minor = GeneratedColumn<int>(
    'price2_minor',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _price3MinorMeta = const VerificationMeta(
    'price3Minor',
  );
  @override
  late final GeneratedColumn<int> price3Minor = GeneratedColumn<int>(
    'price3_minor',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _price4MinorMeta = const VerificationMeta(
    'price4Minor',
  );
  @override
  late final GeneratedColumn<int> price4Minor = GeneratedColumn<int>(
    'price4_minor',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _price5MinorMeta = const VerificationMeta(
    'price5Minor',
  );
  @override
  late final GeneratedColumn<int> price5Minor = GeneratedColumn<int>(
    'price5_minor',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _price6MinorMeta = const VerificationMeta(
    'price6Minor',
  );
  @override
  late final GeneratedColumn<int> price6Minor = GeneratedColumn<int>(
    'price6_minor',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _printCategoryMeta = const VerificationMeta(
    'printCategory',
  );
  @override
  late final GeneratedColumn<String> printCategory = GeneratedColumn<String>(
    'print_category',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _printCategoryOrderMeta =
      const VerificationMeta('printCategoryOrder');
  @override
  late final GeneratedColumn<int> printCategoryOrder = GeneratedColumn<int>(
    'print_category_order',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _allergensMeta = const VerificationMeta(
    'allergens',
  );
  @override
  late final GeneratedColumn<String> allergens = GeneratedColumn<String>(
    'allergens',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _renewsMembershipMeta = const VerificationMeta(
    'renewsMembership',
  );
  @override
  late final GeneratedColumn<bool> renewsMembership = GeneratedColumn<bool>(
    'renews_membership',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("renews_membership" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _taxPercentageMeta = const VerificationMeta(
    'taxPercentage',
  );
  @override
  late final GeneratedColumn<double> taxPercentage = GeneratedColumn<double>(
    'tax_percentage',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _stockQuantityMeta = const VerificationMeta(
    'stockQuantity',
  );
  @override
  late final GeneratedColumn<double> stockQuantity = GeneratedColumn<double>(
    'stock_quantity',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _buttonPositionMeta = const VerificationMeta(
    'buttonPosition',
  );
  @override
  late final GeneratedColumn<int> buttonPosition = GeneratedColumn<int>(
    'button_position',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _buttonColorMeta = const VerificationMeta(
    'buttonColor',
  );
  @override
  late final GeneratedColumn<String> buttonColor = GeneratedColumn<String>(
    'button_color',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _printerRoutesMeta = const VerificationMeta(
    'printerRoutes',
  );
  @override
  late final GeneratedColumn<String> printerRoutes = GeneratedColumn<String>(
    'printer_routes',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _printToReceiptMeta = const VerificationMeta(
    'printToReceipt',
  );
  @override
  late final GeneratedColumn<bool> printToReceipt = GeneratedColumn<bool>(
    'print_to_receipt',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("print_to_receipt" IN (0, 1))',
    ),
    defaultValue: const Constant(true),
  );
  static const VerificationMeta _emojiMeta = const VerificationMeta('emoji');
  @override
  late final GeneratedColumn<String> emoji = GeneratedColumn<String>(
    'emoji',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _imageUrlMeta = const VerificationMeta(
    'imageUrl',
  );
  @override
  late final GeneratedColumn<String> imageUrl = GeneratedColumn<String>(
    'image_url',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _isModifierMeta = const VerificationMeta(
    'isModifier',
  );
  @override
  late final GeneratedColumn<bool> isModifier = GeneratedColumn<bool>(
    'is_modifier',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("is_modifier" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _barcodeMeta = const VerificationMeta(
    'barcode',
  );
  @override
  late final GeneratedColumn<String> barcode = GeneratedColumn<String>(
    'barcode',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _packNameMeta = const VerificationMeta(
    'packName',
  );
  @override
  late final GeneratedColumn<String> packName = GeneratedColumn<String>(
    'pack_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _packUnitsMeta = const VerificationMeta(
    'packUnits',
  );
  @override
  late final GeneratedColumn<double> packUnits = GeneratedColumn<double>(
    'pack_units',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _extrasMeta = const VerificationMeta('extras');
  @override
  late final GeneratedColumn<String> extras = GeneratedColumn<String>(
    'extras',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    pluId,
    name,
    departmentName,
    groupName,
    accountingCode,
    priceMinor,
    price2Minor,
    price3Minor,
    price4Minor,
    price5Minor,
    price6Minor,
    printCategory,
    printCategoryOrder,
    allergens,
    renewsMembership,
    taxPercentage,
    stockQuantity,
    buttonPosition,
    buttonColor,
    printerRoutes,
    printToReceipt,
    emoji,
    imageUrl,
    isModifier,
    barcode,
    packName,
    packUnits,
    extras,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'products';
  @override
  VerificationContext validateIntegrity(
    Insertable<Product> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('plu_id')) {
      context.handle(
        _pluIdMeta,
        pluId.isAcceptableOrUnknown(data['plu_id']!, _pluIdMeta),
      );
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('department_name')) {
      context.handle(
        _departmentNameMeta,
        departmentName.isAcceptableOrUnknown(
          data['department_name']!,
          _departmentNameMeta,
        ),
      );
    }
    if (data.containsKey('group_name')) {
      context.handle(
        _groupNameMeta,
        groupName.isAcceptableOrUnknown(data['group_name']!, _groupNameMeta),
      );
    }
    if (data.containsKey('accounting_code')) {
      context.handle(
        _accountingCodeMeta,
        accountingCode.isAcceptableOrUnknown(
          data['accounting_code']!,
          _accountingCodeMeta,
        ),
      );
    }
    if (data.containsKey('price_minor')) {
      context.handle(
        _priceMinorMeta,
        priceMinor.isAcceptableOrUnknown(data['price_minor']!, _priceMinorMeta),
      );
    } else if (isInserting) {
      context.missing(_priceMinorMeta);
    }
    if (data.containsKey('price2_minor')) {
      context.handle(
        _price2MinorMeta,
        price2Minor.isAcceptableOrUnknown(
          data['price2_minor']!,
          _price2MinorMeta,
        ),
      );
    }
    if (data.containsKey('price3_minor')) {
      context.handle(
        _price3MinorMeta,
        price3Minor.isAcceptableOrUnknown(
          data['price3_minor']!,
          _price3MinorMeta,
        ),
      );
    }
    if (data.containsKey('price4_minor')) {
      context.handle(
        _price4MinorMeta,
        price4Minor.isAcceptableOrUnknown(
          data['price4_minor']!,
          _price4MinorMeta,
        ),
      );
    }
    if (data.containsKey('price5_minor')) {
      context.handle(
        _price5MinorMeta,
        price5Minor.isAcceptableOrUnknown(
          data['price5_minor']!,
          _price5MinorMeta,
        ),
      );
    }
    if (data.containsKey('price6_minor')) {
      context.handle(
        _price6MinorMeta,
        price6Minor.isAcceptableOrUnknown(
          data['price6_minor']!,
          _price6MinorMeta,
        ),
      );
    }
    if (data.containsKey('print_category')) {
      context.handle(
        _printCategoryMeta,
        printCategory.isAcceptableOrUnknown(
          data['print_category']!,
          _printCategoryMeta,
        ),
      );
    }
    if (data.containsKey('print_category_order')) {
      context.handle(
        _printCategoryOrderMeta,
        printCategoryOrder.isAcceptableOrUnknown(
          data['print_category_order']!,
          _printCategoryOrderMeta,
        ),
      );
    }
    if (data.containsKey('allergens')) {
      context.handle(
        _allergensMeta,
        allergens.isAcceptableOrUnknown(data['allergens']!, _allergensMeta),
      );
    }
    if (data.containsKey('renews_membership')) {
      context.handle(
        _renewsMembershipMeta,
        renewsMembership.isAcceptableOrUnknown(
          data['renews_membership']!,
          _renewsMembershipMeta,
        ),
      );
    }
    if (data.containsKey('tax_percentage')) {
      context.handle(
        _taxPercentageMeta,
        taxPercentage.isAcceptableOrUnknown(
          data['tax_percentage']!,
          _taxPercentageMeta,
        ),
      );
    }
    if (data.containsKey('stock_quantity')) {
      context.handle(
        _stockQuantityMeta,
        stockQuantity.isAcceptableOrUnknown(
          data['stock_quantity']!,
          _stockQuantityMeta,
        ),
      );
    }
    if (data.containsKey('button_position')) {
      context.handle(
        _buttonPositionMeta,
        buttonPosition.isAcceptableOrUnknown(
          data['button_position']!,
          _buttonPositionMeta,
        ),
      );
    }
    if (data.containsKey('button_color')) {
      context.handle(
        _buttonColorMeta,
        buttonColor.isAcceptableOrUnknown(
          data['button_color']!,
          _buttonColorMeta,
        ),
      );
    }
    if (data.containsKey('printer_routes')) {
      context.handle(
        _printerRoutesMeta,
        printerRoutes.isAcceptableOrUnknown(
          data['printer_routes']!,
          _printerRoutesMeta,
        ),
      );
    }
    if (data.containsKey('print_to_receipt')) {
      context.handle(
        _printToReceiptMeta,
        printToReceipt.isAcceptableOrUnknown(
          data['print_to_receipt']!,
          _printToReceiptMeta,
        ),
      );
    }
    if (data.containsKey('emoji')) {
      context.handle(
        _emojiMeta,
        emoji.isAcceptableOrUnknown(data['emoji']!, _emojiMeta),
      );
    }
    if (data.containsKey('image_url')) {
      context.handle(
        _imageUrlMeta,
        imageUrl.isAcceptableOrUnknown(data['image_url']!, _imageUrlMeta),
      );
    }
    if (data.containsKey('is_modifier')) {
      context.handle(
        _isModifierMeta,
        isModifier.isAcceptableOrUnknown(data['is_modifier']!, _isModifierMeta),
      );
    }
    if (data.containsKey('barcode')) {
      context.handle(
        _barcodeMeta,
        barcode.isAcceptableOrUnknown(data['barcode']!, _barcodeMeta),
      );
    }
    if (data.containsKey('pack_name')) {
      context.handle(
        _packNameMeta,
        packName.isAcceptableOrUnknown(data['pack_name']!, _packNameMeta),
      );
    }
    if (data.containsKey('pack_units')) {
      context.handle(
        _packUnitsMeta,
        packUnits.isAcceptableOrUnknown(data['pack_units']!, _packUnitsMeta),
      );
    }
    if (data.containsKey('extras')) {
      context.handle(
        _extrasMeta,
        extras.isAcceptableOrUnknown(data['extras']!, _extrasMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {pluId};
  @override
  Product map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Product(
      pluId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}plu_id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      departmentName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}department_name'],
      ),
      groupName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}group_name'],
      ),
      accountingCode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}accounting_code'],
      ),
      priceMinor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}price_minor'],
      )!,
      price2Minor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}price2_minor'],
      ),
      price3Minor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}price3_minor'],
      ),
      price4Minor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}price4_minor'],
      ),
      price5Minor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}price5_minor'],
      ),
      price6Minor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}price6_minor'],
      ),
      printCategory: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}print_category'],
      ),
      printCategoryOrder: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}print_category_order'],
      ),
      allergens: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}allergens'],
      ),
      renewsMembership: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}renews_membership'],
      )!,
      taxPercentage: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}tax_percentage'],
      )!,
      stockQuantity: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}stock_quantity'],
      )!,
      buttonPosition: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}button_position'],
      ),
      buttonColor: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}button_color'],
      ),
      printerRoutes: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}printer_routes'],
      ),
      printToReceipt: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}print_to_receipt'],
      )!,
      emoji: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}emoji'],
      ),
      imageUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}image_url'],
      ),
      isModifier: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}is_modifier'],
      )!,
      barcode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}barcode'],
      ),
      packName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}pack_name'],
      ),
      packUnits: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}pack_units'],
      ),
      extras: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}extras'],
      ),
    );
  }

  @override
  $ProductsTable createAlias(String alias) {
    return $ProductsTable(attachedDatabase, alias);
  }
}

class Product extends DataClass implements Insertable<Product> {
  final int pluId;
  final String name;
  final String? departmentName;
  final String? groupName;
  final String? accountingCode;

  /// Minor units (pence). Money is never stored as a double.
  ///
  /// This is Price 1 — the price a venue has always had. See
  /// `data/price_levels.dart`.
  final int priceMinor;

  /// Prices 2 to 6, or null where the venue has not set one.
  ///
  /// Null is "no special price at this level, charge Price 1" and not "free".
  /// The difference is money: a default of zero would mean a venue switching
  /// the till to Price 2 started giving away every product nobody had got round
  /// to filling in — silently, at the counter.
  final int? price2Minor;
  final int? price3Minor;
  final int? price4Minor;
  final int? price5Minor;
  final int? price6Minor;

  /// The printing category this product belongs to, and where that category
  /// prints.
  ///
  /// The *name and the order*, not an id: the till prints a heading and sorts
  /// by a number, and a foreign key would mean holding a second table to render
  /// a ticket. Null means the product is in no category — it prints last, under
  /// no heading, exactly as it did before categories existed. See
  /// `printing/print_categories.dart`.
  final String? printCategory;
  final int? printCategoryOrder;

  /// The allergens declared for this product, as a JSON array of codes.
  ///
  /// A snapshot of what the back office says, refreshed with the rest of the
  /// catalogue. It is here rather than fetched when a bill is drawn because
  /// the customer display has to be able to show it on a till whose network
  /// has gone — a declaration about food is not something to hide behind a
  /// working connection.
  ///
  /// NULL and '[]' mean different things and the difference is the point:
  /// NULL is "nobody has said", '[]' is "somebody looked and it contains none
  /// of the fourteen". See vesopa_server/src/allergens.js.
  final String? allergens;

  /// Whether paying for this product moves a member's expiry forward.
  ///
  /// "Set a check box on a product (Renews membership)." Any number of a
  /// venue's products may carry it -- a club sells full, concession, junior and
  /// social memberships, which is four products, four prices and one meaning.
  ///
  /// It replaces the single PLU named in the loyalty settings, which could
  /// express exactly one of those four. The old setting is carried forward by
  /// the back office's own migration, so a venue that named a PLU has that
  /// product flagged and behaves identically.
  ///
  /// False on every existing row and filled in on the next catalogue sync,
  /// which is the safe direction: a product that wrongly renewed a membership
  /// would move somebody's expiry a year for buying a pint.
  final bool renewsMembership;
  final double taxPercentage;
  final double stockQuantity;

  /// Where this product sits on the till grid. Null means "unassigned" — it
  /// still appears, just after the positioned ones.
  final int? buttonPosition;

  /// Overrides the department colour for this one button.
  final String? buttonColor;

  /// Which kitchen printers this item routes to, comma-separated station keys
  /// ("kp1,kp3"). Empty or null means it is not sent to a kitchen at all.
  ///
  /// A list rather than one station because a single dish routinely belongs to
  /// two of them — the grill cooks it and the pass plates it, and both need the
  /// ticket. Stored as text because the till only ever reads the whole set.
  final String? printerRoutes;

  /// Whether this item appears on the customer's receipt.
  ///
  /// Defaults to true, which is what all but a handful of items want. The
  /// exceptions are real though: a kitchen instruction rung up as a product
  /// ("allergy - table 4") belongs on the ticket and nowhere near the bill.
  final bool printToReceipt;

  /// An emoji shown large on the till button, and an optional uploaded image
  /// which takes precedence over the emoji when present.
  final String? emoji;
  final String? imageUrl;

  /// Whether this product may only be sold attached to another one.
  ///
  /// "No ice", "Extra shot", "Well done" — real products with real PLUs and
  /// sometimes a real price, but never a sale on their own. Ringing one onto an
  /// empty bill is always a mistake, and the till refuses it and says why.
  ///
  /// Not the same feature as `epos_modifier_groups`, which is a *question a
  /// product asks* when it is rung. This is the other half, and the venue
  /// described it exactly: pick a line already on the bill, then tap the thing
  /// you want to say about it. Nothing was asked, and it can be said about any
  /// product after the fact. Both exist; neither replaces the other.
  ///
  /// False for every existing row, which is true: before this, every product
  /// was sellable on its own.
  final bool isModifier;

  /// The barcode on the packet, or null.
  ///
  /// Nullable and not blank-by-default: "has no barcode" is a question worth
  /// being able to ask, and a blank string is an answer that cannot be
  /// distinguished from an empty one.
  ///
  /// Scanners are keyboards (see `data/swipe_cards.dart`), so this arrives the
  /// same way a loyalty card does — a run of characters and a Return. What
  /// tells them apart is the prefix: a code that matches none of the venue's
  /// card programmes is looked for here before the till says it does not
  /// recognise it.
  final String? barcode;

  /// The case this product is bought in -- "Pack of 24", "11g Keg" -- and
  /// how many units are in one, as the back office's Stock Control sets them.
  ///
  /// Only the Wastage key reads them, to take a count in cases or units
  /// (2026-09-24). Null on a product with no case size, and on every row
  /// until the next catalogue sync: a wastage then asks for units alone,
  /// which is exactly what it asked before.
  final String? packName;
  final double? packUnits;

  /// What the product form's newer steps say (1.9.1, 2026-10-01): short
  /// description, description, calories, may-contain traces, diet labels,
  /// sold by weight, supplier code and min/max stock. Kept as the server's
  /// own JSON in one column rather than ten, because the till only reads
  /// them to show the product wizard and to ask for a weight -- see
  /// `data/product_extras.dart`. Null until the next catalogue sync.
  final String? extras;
  const Product({
    required this.pluId,
    required this.name,
    this.departmentName,
    this.groupName,
    this.accountingCode,
    required this.priceMinor,
    this.price2Minor,
    this.price3Minor,
    this.price4Minor,
    this.price5Minor,
    this.price6Minor,
    this.printCategory,
    this.printCategoryOrder,
    this.allergens,
    required this.renewsMembership,
    required this.taxPercentage,
    required this.stockQuantity,
    this.buttonPosition,
    this.buttonColor,
    this.printerRoutes,
    required this.printToReceipt,
    this.emoji,
    this.imageUrl,
    required this.isModifier,
    this.barcode,
    this.packName,
    this.packUnits,
    this.extras,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['plu_id'] = Variable<int>(pluId);
    map['name'] = Variable<String>(name);
    if (!nullToAbsent || departmentName != null) {
      map['department_name'] = Variable<String>(departmentName);
    }
    if (!nullToAbsent || groupName != null) {
      map['group_name'] = Variable<String>(groupName);
    }
    if (!nullToAbsent || accountingCode != null) {
      map['accounting_code'] = Variable<String>(accountingCode);
    }
    map['price_minor'] = Variable<int>(priceMinor);
    if (!nullToAbsent || price2Minor != null) {
      map['price2_minor'] = Variable<int>(price2Minor);
    }
    if (!nullToAbsent || price3Minor != null) {
      map['price3_minor'] = Variable<int>(price3Minor);
    }
    if (!nullToAbsent || price4Minor != null) {
      map['price4_minor'] = Variable<int>(price4Minor);
    }
    if (!nullToAbsent || price5Minor != null) {
      map['price5_minor'] = Variable<int>(price5Minor);
    }
    if (!nullToAbsent || price6Minor != null) {
      map['price6_minor'] = Variable<int>(price6Minor);
    }
    if (!nullToAbsent || printCategory != null) {
      map['print_category'] = Variable<String>(printCategory);
    }
    if (!nullToAbsent || printCategoryOrder != null) {
      map['print_category_order'] = Variable<int>(printCategoryOrder);
    }
    if (!nullToAbsent || allergens != null) {
      map['allergens'] = Variable<String>(allergens);
    }
    map['renews_membership'] = Variable<bool>(renewsMembership);
    map['tax_percentage'] = Variable<double>(taxPercentage);
    map['stock_quantity'] = Variable<double>(stockQuantity);
    if (!nullToAbsent || buttonPosition != null) {
      map['button_position'] = Variable<int>(buttonPosition);
    }
    if (!nullToAbsent || buttonColor != null) {
      map['button_color'] = Variable<String>(buttonColor);
    }
    if (!nullToAbsent || printerRoutes != null) {
      map['printer_routes'] = Variable<String>(printerRoutes);
    }
    map['print_to_receipt'] = Variable<bool>(printToReceipt);
    if (!nullToAbsent || emoji != null) {
      map['emoji'] = Variable<String>(emoji);
    }
    if (!nullToAbsent || imageUrl != null) {
      map['image_url'] = Variable<String>(imageUrl);
    }
    map['is_modifier'] = Variable<bool>(isModifier);
    if (!nullToAbsent || barcode != null) {
      map['barcode'] = Variable<String>(barcode);
    }
    if (!nullToAbsent || packName != null) {
      map['pack_name'] = Variable<String>(packName);
    }
    if (!nullToAbsent || packUnits != null) {
      map['pack_units'] = Variable<double>(packUnits);
    }
    if (!nullToAbsent || extras != null) {
      map['extras'] = Variable<String>(extras);
    }
    return map;
  }

  ProductsCompanion toCompanion(bool nullToAbsent) {
    return ProductsCompanion(
      pluId: Value(pluId),
      name: Value(name),
      departmentName: departmentName == null && nullToAbsent
          ? const Value.absent()
          : Value(departmentName),
      groupName: groupName == null && nullToAbsent
          ? const Value.absent()
          : Value(groupName),
      accountingCode: accountingCode == null && nullToAbsent
          ? const Value.absent()
          : Value(accountingCode),
      priceMinor: Value(priceMinor),
      price2Minor: price2Minor == null && nullToAbsent
          ? const Value.absent()
          : Value(price2Minor),
      price3Minor: price3Minor == null && nullToAbsent
          ? const Value.absent()
          : Value(price3Minor),
      price4Minor: price4Minor == null && nullToAbsent
          ? const Value.absent()
          : Value(price4Minor),
      price5Minor: price5Minor == null && nullToAbsent
          ? const Value.absent()
          : Value(price5Minor),
      price6Minor: price6Minor == null && nullToAbsent
          ? const Value.absent()
          : Value(price6Minor),
      printCategory: printCategory == null && nullToAbsent
          ? const Value.absent()
          : Value(printCategory),
      printCategoryOrder: printCategoryOrder == null && nullToAbsent
          ? const Value.absent()
          : Value(printCategoryOrder),
      allergens: allergens == null && nullToAbsent
          ? const Value.absent()
          : Value(allergens),
      renewsMembership: Value(renewsMembership),
      taxPercentage: Value(taxPercentage),
      stockQuantity: Value(stockQuantity),
      buttonPosition: buttonPosition == null && nullToAbsent
          ? const Value.absent()
          : Value(buttonPosition),
      buttonColor: buttonColor == null && nullToAbsent
          ? const Value.absent()
          : Value(buttonColor),
      printerRoutes: printerRoutes == null && nullToAbsent
          ? const Value.absent()
          : Value(printerRoutes),
      printToReceipt: Value(printToReceipt),
      emoji: emoji == null && nullToAbsent
          ? const Value.absent()
          : Value(emoji),
      imageUrl: imageUrl == null && nullToAbsent
          ? const Value.absent()
          : Value(imageUrl),
      isModifier: Value(isModifier),
      barcode: barcode == null && nullToAbsent
          ? const Value.absent()
          : Value(barcode),
      packName: packName == null && nullToAbsent
          ? const Value.absent()
          : Value(packName),
      packUnits: packUnits == null && nullToAbsent
          ? const Value.absent()
          : Value(packUnits),
      extras: extras == null && nullToAbsent
          ? const Value.absent()
          : Value(extras),
    );
  }

  factory Product.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Product(
      pluId: serializer.fromJson<int>(json['pluId']),
      name: serializer.fromJson<String>(json['name']),
      departmentName: serializer.fromJson<String?>(json['departmentName']),
      groupName: serializer.fromJson<String?>(json['groupName']),
      accountingCode: serializer.fromJson<String?>(json['accountingCode']),
      priceMinor: serializer.fromJson<int>(json['priceMinor']),
      price2Minor: serializer.fromJson<int?>(json['price2Minor']),
      price3Minor: serializer.fromJson<int?>(json['price3Minor']),
      price4Minor: serializer.fromJson<int?>(json['price4Minor']),
      price5Minor: serializer.fromJson<int?>(json['price5Minor']),
      price6Minor: serializer.fromJson<int?>(json['price6Minor']),
      printCategory: serializer.fromJson<String?>(json['printCategory']),
      printCategoryOrder: serializer.fromJson<int?>(json['printCategoryOrder']),
      allergens: serializer.fromJson<String?>(json['allergens']),
      renewsMembership: serializer.fromJson<bool>(json['renewsMembership']),
      taxPercentage: serializer.fromJson<double>(json['taxPercentage']),
      stockQuantity: serializer.fromJson<double>(json['stockQuantity']),
      buttonPosition: serializer.fromJson<int?>(json['buttonPosition']),
      buttonColor: serializer.fromJson<String?>(json['buttonColor']),
      printerRoutes: serializer.fromJson<String?>(json['printerRoutes']),
      printToReceipt: serializer.fromJson<bool>(json['printToReceipt']),
      emoji: serializer.fromJson<String?>(json['emoji']),
      imageUrl: serializer.fromJson<String?>(json['imageUrl']),
      isModifier: serializer.fromJson<bool>(json['isModifier']),
      barcode: serializer.fromJson<String?>(json['barcode']),
      packName: serializer.fromJson<String?>(json['packName']),
      packUnits: serializer.fromJson<double?>(json['packUnits']),
      extras: serializer.fromJson<String?>(json['extras']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'pluId': serializer.toJson<int>(pluId),
      'name': serializer.toJson<String>(name),
      'departmentName': serializer.toJson<String?>(departmentName),
      'groupName': serializer.toJson<String?>(groupName),
      'accountingCode': serializer.toJson<String?>(accountingCode),
      'priceMinor': serializer.toJson<int>(priceMinor),
      'price2Minor': serializer.toJson<int?>(price2Minor),
      'price3Minor': serializer.toJson<int?>(price3Minor),
      'price4Minor': serializer.toJson<int?>(price4Minor),
      'price5Minor': serializer.toJson<int?>(price5Minor),
      'price6Minor': serializer.toJson<int?>(price6Minor),
      'printCategory': serializer.toJson<String?>(printCategory),
      'printCategoryOrder': serializer.toJson<int?>(printCategoryOrder),
      'allergens': serializer.toJson<String?>(allergens),
      'renewsMembership': serializer.toJson<bool>(renewsMembership),
      'taxPercentage': serializer.toJson<double>(taxPercentage),
      'stockQuantity': serializer.toJson<double>(stockQuantity),
      'buttonPosition': serializer.toJson<int?>(buttonPosition),
      'buttonColor': serializer.toJson<String?>(buttonColor),
      'printerRoutes': serializer.toJson<String?>(printerRoutes),
      'printToReceipt': serializer.toJson<bool>(printToReceipt),
      'emoji': serializer.toJson<String?>(emoji),
      'imageUrl': serializer.toJson<String?>(imageUrl),
      'isModifier': serializer.toJson<bool>(isModifier),
      'barcode': serializer.toJson<String?>(barcode),
      'packName': serializer.toJson<String?>(packName),
      'packUnits': serializer.toJson<double?>(packUnits),
      'extras': serializer.toJson<String?>(extras),
    };
  }

  Product copyWith({
    int? pluId,
    String? name,
    Value<String?> departmentName = const Value.absent(),
    Value<String?> groupName = const Value.absent(),
    Value<String?> accountingCode = const Value.absent(),
    int? priceMinor,
    Value<int?> price2Minor = const Value.absent(),
    Value<int?> price3Minor = const Value.absent(),
    Value<int?> price4Minor = const Value.absent(),
    Value<int?> price5Minor = const Value.absent(),
    Value<int?> price6Minor = const Value.absent(),
    Value<String?> printCategory = const Value.absent(),
    Value<int?> printCategoryOrder = const Value.absent(),
    Value<String?> allergens = const Value.absent(),
    bool? renewsMembership,
    double? taxPercentage,
    double? stockQuantity,
    Value<int?> buttonPosition = const Value.absent(),
    Value<String?> buttonColor = const Value.absent(),
    Value<String?> printerRoutes = const Value.absent(),
    bool? printToReceipt,
    Value<String?> emoji = const Value.absent(),
    Value<String?> imageUrl = const Value.absent(),
    bool? isModifier,
    Value<String?> barcode = const Value.absent(),
    Value<String?> packName = const Value.absent(),
    Value<double?> packUnits = const Value.absent(),
    Value<String?> extras = const Value.absent(),
  }) => Product(
    pluId: pluId ?? this.pluId,
    name: name ?? this.name,
    departmentName: departmentName.present
        ? departmentName.value
        : this.departmentName,
    groupName: groupName.present ? groupName.value : this.groupName,
    accountingCode: accountingCode.present
        ? accountingCode.value
        : this.accountingCode,
    priceMinor: priceMinor ?? this.priceMinor,
    price2Minor: price2Minor.present ? price2Minor.value : this.price2Minor,
    price3Minor: price3Minor.present ? price3Minor.value : this.price3Minor,
    price4Minor: price4Minor.present ? price4Minor.value : this.price4Minor,
    price5Minor: price5Minor.present ? price5Minor.value : this.price5Minor,
    price6Minor: price6Minor.present ? price6Minor.value : this.price6Minor,
    printCategory: printCategory.present
        ? printCategory.value
        : this.printCategory,
    printCategoryOrder: printCategoryOrder.present
        ? printCategoryOrder.value
        : this.printCategoryOrder,
    allergens: allergens.present ? allergens.value : this.allergens,
    renewsMembership: renewsMembership ?? this.renewsMembership,
    taxPercentage: taxPercentage ?? this.taxPercentage,
    stockQuantity: stockQuantity ?? this.stockQuantity,
    buttonPosition: buttonPosition.present
        ? buttonPosition.value
        : this.buttonPosition,
    buttonColor: buttonColor.present ? buttonColor.value : this.buttonColor,
    printerRoutes: printerRoutes.present
        ? printerRoutes.value
        : this.printerRoutes,
    printToReceipt: printToReceipt ?? this.printToReceipt,
    emoji: emoji.present ? emoji.value : this.emoji,
    imageUrl: imageUrl.present ? imageUrl.value : this.imageUrl,
    isModifier: isModifier ?? this.isModifier,
    barcode: barcode.present ? barcode.value : this.barcode,
    packName: packName.present ? packName.value : this.packName,
    packUnits: packUnits.present ? packUnits.value : this.packUnits,
    extras: extras.present ? extras.value : this.extras,
  );
  Product copyWithCompanion(ProductsCompanion data) {
    return Product(
      pluId: data.pluId.present ? data.pluId.value : this.pluId,
      name: data.name.present ? data.name.value : this.name,
      departmentName: data.departmentName.present
          ? data.departmentName.value
          : this.departmentName,
      groupName: data.groupName.present ? data.groupName.value : this.groupName,
      accountingCode: data.accountingCode.present
          ? data.accountingCode.value
          : this.accountingCode,
      priceMinor: data.priceMinor.present
          ? data.priceMinor.value
          : this.priceMinor,
      price2Minor: data.price2Minor.present
          ? data.price2Minor.value
          : this.price2Minor,
      price3Minor: data.price3Minor.present
          ? data.price3Minor.value
          : this.price3Minor,
      price4Minor: data.price4Minor.present
          ? data.price4Minor.value
          : this.price4Minor,
      price5Minor: data.price5Minor.present
          ? data.price5Minor.value
          : this.price5Minor,
      price6Minor: data.price6Minor.present
          ? data.price6Minor.value
          : this.price6Minor,
      printCategory: data.printCategory.present
          ? data.printCategory.value
          : this.printCategory,
      printCategoryOrder: data.printCategoryOrder.present
          ? data.printCategoryOrder.value
          : this.printCategoryOrder,
      allergens: data.allergens.present ? data.allergens.value : this.allergens,
      renewsMembership: data.renewsMembership.present
          ? data.renewsMembership.value
          : this.renewsMembership,
      taxPercentage: data.taxPercentage.present
          ? data.taxPercentage.value
          : this.taxPercentage,
      stockQuantity: data.stockQuantity.present
          ? data.stockQuantity.value
          : this.stockQuantity,
      buttonPosition: data.buttonPosition.present
          ? data.buttonPosition.value
          : this.buttonPosition,
      buttonColor: data.buttonColor.present
          ? data.buttonColor.value
          : this.buttonColor,
      printerRoutes: data.printerRoutes.present
          ? data.printerRoutes.value
          : this.printerRoutes,
      printToReceipt: data.printToReceipt.present
          ? data.printToReceipt.value
          : this.printToReceipt,
      emoji: data.emoji.present ? data.emoji.value : this.emoji,
      imageUrl: data.imageUrl.present ? data.imageUrl.value : this.imageUrl,
      isModifier: data.isModifier.present
          ? data.isModifier.value
          : this.isModifier,
      barcode: data.barcode.present ? data.barcode.value : this.barcode,
      packName: data.packName.present ? data.packName.value : this.packName,
      packUnits: data.packUnits.present ? data.packUnits.value : this.packUnits,
      extras: data.extras.present ? data.extras.value : this.extras,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Product(')
          ..write('pluId: $pluId, ')
          ..write('name: $name, ')
          ..write('departmentName: $departmentName, ')
          ..write('groupName: $groupName, ')
          ..write('accountingCode: $accountingCode, ')
          ..write('priceMinor: $priceMinor, ')
          ..write('price2Minor: $price2Minor, ')
          ..write('price3Minor: $price3Minor, ')
          ..write('price4Minor: $price4Minor, ')
          ..write('price5Minor: $price5Minor, ')
          ..write('price6Minor: $price6Minor, ')
          ..write('printCategory: $printCategory, ')
          ..write('printCategoryOrder: $printCategoryOrder, ')
          ..write('allergens: $allergens, ')
          ..write('renewsMembership: $renewsMembership, ')
          ..write('taxPercentage: $taxPercentage, ')
          ..write('stockQuantity: $stockQuantity, ')
          ..write('buttonPosition: $buttonPosition, ')
          ..write('buttonColor: $buttonColor, ')
          ..write('printerRoutes: $printerRoutes, ')
          ..write('printToReceipt: $printToReceipt, ')
          ..write('emoji: $emoji, ')
          ..write('imageUrl: $imageUrl, ')
          ..write('isModifier: $isModifier, ')
          ..write('barcode: $barcode, ')
          ..write('packName: $packName, ')
          ..write('packUnits: $packUnits, ')
          ..write('extras: $extras')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
    pluId,
    name,
    departmentName,
    groupName,
    accountingCode,
    priceMinor,
    price2Minor,
    price3Minor,
    price4Minor,
    price5Minor,
    price6Minor,
    printCategory,
    printCategoryOrder,
    allergens,
    renewsMembership,
    taxPercentage,
    stockQuantity,
    buttonPosition,
    buttonColor,
    printerRoutes,
    printToReceipt,
    emoji,
    imageUrl,
    isModifier,
    barcode,
    packName,
    packUnits,
    extras,
  ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Product &&
          other.pluId == this.pluId &&
          other.name == this.name &&
          other.departmentName == this.departmentName &&
          other.groupName == this.groupName &&
          other.accountingCode == this.accountingCode &&
          other.priceMinor == this.priceMinor &&
          other.price2Minor == this.price2Minor &&
          other.price3Minor == this.price3Minor &&
          other.price4Minor == this.price4Minor &&
          other.price5Minor == this.price5Minor &&
          other.price6Minor == this.price6Minor &&
          other.printCategory == this.printCategory &&
          other.printCategoryOrder == this.printCategoryOrder &&
          other.allergens == this.allergens &&
          other.renewsMembership == this.renewsMembership &&
          other.taxPercentage == this.taxPercentage &&
          other.stockQuantity == this.stockQuantity &&
          other.buttonPosition == this.buttonPosition &&
          other.buttonColor == this.buttonColor &&
          other.printerRoutes == this.printerRoutes &&
          other.printToReceipt == this.printToReceipt &&
          other.emoji == this.emoji &&
          other.imageUrl == this.imageUrl &&
          other.isModifier == this.isModifier &&
          other.barcode == this.barcode &&
          other.packName == this.packName &&
          other.packUnits == this.packUnits &&
          other.extras == this.extras);
}

class ProductsCompanion extends UpdateCompanion<Product> {
  final Value<int> pluId;
  final Value<String> name;
  final Value<String?> departmentName;
  final Value<String?> groupName;
  final Value<String?> accountingCode;
  final Value<int> priceMinor;
  final Value<int?> price2Minor;
  final Value<int?> price3Minor;
  final Value<int?> price4Minor;
  final Value<int?> price5Minor;
  final Value<int?> price6Minor;
  final Value<String?> printCategory;
  final Value<int?> printCategoryOrder;
  final Value<String?> allergens;
  final Value<bool> renewsMembership;
  final Value<double> taxPercentage;
  final Value<double> stockQuantity;
  final Value<int?> buttonPosition;
  final Value<String?> buttonColor;
  final Value<String?> printerRoutes;
  final Value<bool> printToReceipt;
  final Value<String?> emoji;
  final Value<String?> imageUrl;
  final Value<bool> isModifier;
  final Value<String?> barcode;
  final Value<String?> packName;
  final Value<double?> packUnits;
  final Value<String?> extras;
  const ProductsCompanion({
    this.pluId = const Value.absent(),
    this.name = const Value.absent(),
    this.departmentName = const Value.absent(),
    this.groupName = const Value.absent(),
    this.accountingCode = const Value.absent(),
    this.priceMinor = const Value.absent(),
    this.price2Minor = const Value.absent(),
    this.price3Minor = const Value.absent(),
    this.price4Minor = const Value.absent(),
    this.price5Minor = const Value.absent(),
    this.price6Minor = const Value.absent(),
    this.printCategory = const Value.absent(),
    this.printCategoryOrder = const Value.absent(),
    this.allergens = const Value.absent(),
    this.renewsMembership = const Value.absent(),
    this.taxPercentage = const Value.absent(),
    this.stockQuantity = const Value.absent(),
    this.buttonPosition = const Value.absent(),
    this.buttonColor = const Value.absent(),
    this.printerRoutes = const Value.absent(),
    this.printToReceipt = const Value.absent(),
    this.emoji = const Value.absent(),
    this.imageUrl = const Value.absent(),
    this.isModifier = const Value.absent(),
    this.barcode = const Value.absent(),
    this.packName = const Value.absent(),
    this.packUnits = const Value.absent(),
    this.extras = const Value.absent(),
  });
  ProductsCompanion.insert({
    this.pluId = const Value.absent(),
    required String name,
    this.departmentName = const Value.absent(),
    this.groupName = const Value.absent(),
    this.accountingCode = const Value.absent(),
    required int priceMinor,
    this.price2Minor = const Value.absent(),
    this.price3Minor = const Value.absent(),
    this.price4Minor = const Value.absent(),
    this.price5Minor = const Value.absent(),
    this.price6Minor = const Value.absent(),
    this.printCategory = const Value.absent(),
    this.printCategoryOrder = const Value.absent(),
    this.allergens = const Value.absent(),
    this.renewsMembership = const Value.absent(),
    this.taxPercentage = const Value.absent(),
    this.stockQuantity = const Value.absent(),
    this.buttonPosition = const Value.absent(),
    this.buttonColor = const Value.absent(),
    this.printerRoutes = const Value.absent(),
    this.printToReceipt = const Value.absent(),
    this.emoji = const Value.absent(),
    this.imageUrl = const Value.absent(),
    this.isModifier = const Value.absent(),
    this.barcode = const Value.absent(),
    this.packName = const Value.absent(),
    this.packUnits = const Value.absent(),
    this.extras = const Value.absent(),
  }) : name = Value(name),
       priceMinor = Value(priceMinor);
  static Insertable<Product> custom({
    Expression<int>? pluId,
    Expression<String>? name,
    Expression<String>? departmentName,
    Expression<String>? groupName,
    Expression<String>? accountingCode,
    Expression<int>? priceMinor,
    Expression<int>? price2Minor,
    Expression<int>? price3Minor,
    Expression<int>? price4Minor,
    Expression<int>? price5Minor,
    Expression<int>? price6Minor,
    Expression<String>? printCategory,
    Expression<int>? printCategoryOrder,
    Expression<String>? allergens,
    Expression<bool>? renewsMembership,
    Expression<double>? taxPercentage,
    Expression<double>? stockQuantity,
    Expression<int>? buttonPosition,
    Expression<String>? buttonColor,
    Expression<String>? printerRoutes,
    Expression<bool>? printToReceipt,
    Expression<String>? emoji,
    Expression<String>? imageUrl,
    Expression<bool>? isModifier,
    Expression<String>? barcode,
    Expression<String>? packName,
    Expression<double>? packUnits,
    Expression<String>? extras,
  }) {
    return RawValuesInsertable({
      if (pluId != null) 'plu_id': pluId,
      if (name != null) 'name': name,
      if (departmentName != null) 'department_name': departmentName,
      if (groupName != null) 'group_name': groupName,
      if (accountingCode != null) 'accounting_code': accountingCode,
      if (priceMinor != null) 'price_minor': priceMinor,
      if (price2Minor != null) 'price2_minor': price2Minor,
      if (price3Minor != null) 'price3_minor': price3Minor,
      if (price4Minor != null) 'price4_minor': price4Minor,
      if (price5Minor != null) 'price5_minor': price5Minor,
      if (price6Minor != null) 'price6_minor': price6Minor,
      if (printCategory != null) 'print_category': printCategory,
      if (printCategoryOrder != null)
        'print_category_order': printCategoryOrder,
      if (allergens != null) 'allergens': allergens,
      if (renewsMembership != null) 'renews_membership': renewsMembership,
      if (taxPercentage != null) 'tax_percentage': taxPercentage,
      if (stockQuantity != null) 'stock_quantity': stockQuantity,
      if (buttonPosition != null) 'button_position': buttonPosition,
      if (buttonColor != null) 'button_color': buttonColor,
      if (printerRoutes != null) 'printer_routes': printerRoutes,
      if (printToReceipt != null) 'print_to_receipt': printToReceipt,
      if (emoji != null) 'emoji': emoji,
      if (imageUrl != null) 'image_url': imageUrl,
      if (isModifier != null) 'is_modifier': isModifier,
      if (barcode != null) 'barcode': barcode,
      if (packName != null) 'pack_name': packName,
      if (packUnits != null) 'pack_units': packUnits,
      if (extras != null) 'extras': extras,
    });
  }

  ProductsCompanion copyWith({
    Value<int>? pluId,
    Value<String>? name,
    Value<String?>? departmentName,
    Value<String?>? groupName,
    Value<String?>? accountingCode,
    Value<int>? priceMinor,
    Value<int?>? price2Minor,
    Value<int?>? price3Minor,
    Value<int?>? price4Minor,
    Value<int?>? price5Minor,
    Value<int?>? price6Minor,
    Value<String?>? printCategory,
    Value<int?>? printCategoryOrder,
    Value<String?>? allergens,
    Value<bool>? renewsMembership,
    Value<double>? taxPercentage,
    Value<double>? stockQuantity,
    Value<int?>? buttonPosition,
    Value<String?>? buttonColor,
    Value<String?>? printerRoutes,
    Value<bool>? printToReceipt,
    Value<String?>? emoji,
    Value<String?>? imageUrl,
    Value<bool>? isModifier,
    Value<String?>? barcode,
    Value<String?>? packName,
    Value<double?>? packUnits,
    Value<String?>? extras,
  }) {
    return ProductsCompanion(
      pluId: pluId ?? this.pluId,
      name: name ?? this.name,
      departmentName: departmentName ?? this.departmentName,
      groupName: groupName ?? this.groupName,
      accountingCode: accountingCode ?? this.accountingCode,
      priceMinor: priceMinor ?? this.priceMinor,
      price2Minor: price2Minor ?? this.price2Minor,
      price3Minor: price3Minor ?? this.price3Minor,
      price4Minor: price4Minor ?? this.price4Minor,
      price5Minor: price5Minor ?? this.price5Minor,
      price6Minor: price6Minor ?? this.price6Minor,
      printCategory: printCategory ?? this.printCategory,
      printCategoryOrder: printCategoryOrder ?? this.printCategoryOrder,
      allergens: allergens ?? this.allergens,
      renewsMembership: renewsMembership ?? this.renewsMembership,
      taxPercentage: taxPercentage ?? this.taxPercentage,
      stockQuantity: stockQuantity ?? this.stockQuantity,
      buttonPosition: buttonPosition ?? this.buttonPosition,
      buttonColor: buttonColor ?? this.buttonColor,
      printerRoutes: printerRoutes ?? this.printerRoutes,
      printToReceipt: printToReceipt ?? this.printToReceipt,
      emoji: emoji ?? this.emoji,
      imageUrl: imageUrl ?? this.imageUrl,
      isModifier: isModifier ?? this.isModifier,
      barcode: barcode ?? this.barcode,
      packName: packName ?? this.packName,
      packUnits: packUnits ?? this.packUnits,
      extras: extras ?? this.extras,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (pluId.present) {
      map['plu_id'] = Variable<int>(pluId.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (departmentName.present) {
      map['department_name'] = Variable<String>(departmentName.value);
    }
    if (groupName.present) {
      map['group_name'] = Variable<String>(groupName.value);
    }
    if (accountingCode.present) {
      map['accounting_code'] = Variable<String>(accountingCode.value);
    }
    if (priceMinor.present) {
      map['price_minor'] = Variable<int>(priceMinor.value);
    }
    if (price2Minor.present) {
      map['price2_minor'] = Variable<int>(price2Minor.value);
    }
    if (price3Minor.present) {
      map['price3_minor'] = Variable<int>(price3Minor.value);
    }
    if (price4Minor.present) {
      map['price4_minor'] = Variable<int>(price4Minor.value);
    }
    if (price5Minor.present) {
      map['price5_minor'] = Variable<int>(price5Minor.value);
    }
    if (price6Minor.present) {
      map['price6_minor'] = Variable<int>(price6Minor.value);
    }
    if (printCategory.present) {
      map['print_category'] = Variable<String>(printCategory.value);
    }
    if (printCategoryOrder.present) {
      map['print_category_order'] = Variable<int>(printCategoryOrder.value);
    }
    if (allergens.present) {
      map['allergens'] = Variable<String>(allergens.value);
    }
    if (renewsMembership.present) {
      map['renews_membership'] = Variable<bool>(renewsMembership.value);
    }
    if (taxPercentage.present) {
      map['tax_percentage'] = Variable<double>(taxPercentage.value);
    }
    if (stockQuantity.present) {
      map['stock_quantity'] = Variable<double>(stockQuantity.value);
    }
    if (buttonPosition.present) {
      map['button_position'] = Variable<int>(buttonPosition.value);
    }
    if (buttonColor.present) {
      map['button_color'] = Variable<String>(buttonColor.value);
    }
    if (printerRoutes.present) {
      map['printer_routes'] = Variable<String>(printerRoutes.value);
    }
    if (printToReceipt.present) {
      map['print_to_receipt'] = Variable<bool>(printToReceipt.value);
    }
    if (emoji.present) {
      map['emoji'] = Variable<String>(emoji.value);
    }
    if (imageUrl.present) {
      map['image_url'] = Variable<String>(imageUrl.value);
    }
    if (isModifier.present) {
      map['is_modifier'] = Variable<bool>(isModifier.value);
    }
    if (barcode.present) {
      map['barcode'] = Variable<String>(barcode.value);
    }
    if (packName.present) {
      map['pack_name'] = Variable<String>(packName.value);
    }
    if (packUnits.present) {
      map['pack_units'] = Variable<double>(packUnits.value);
    }
    if (extras.present) {
      map['extras'] = Variable<String>(extras.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ProductsCompanion(')
          ..write('pluId: $pluId, ')
          ..write('name: $name, ')
          ..write('departmentName: $departmentName, ')
          ..write('groupName: $groupName, ')
          ..write('accountingCode: $accountingCode, ')
          ..write('priceMinor: $priceMinor, ')
          ..write('price2Minor: $price2Minor, ')
          ..write('price3Minor: $price3Minor, ')
          ..write('price4Minor: $price4Minor, ')
          ..write('price5Minor: $price5Minor, ')
          ..write('price6Minor: $price6Minor, ')
          ..write('printCategory: $printCategory, ')
          ..write('printCategoryOrder: $printCategoryOrder, ')
          ..write('allergens: $allergens, ')
          ..write('renewsMembership: $renewsMembership, ')
          ..write('taxPercentage: $taxPercentage, ')
          ..write('stockQuantity: $stockQuantity, ')
          ..write('buttonPosition: $buttonPosition, ')
          ..write('buttonColor: $buttonColor, ')
          ..write('printerRoutes: $printerRoutes, ')
          ..write('printToReceipt: $printToReceipt, ')
          ..write('emoji: $emoji, ')
          ..write('imageUrl: $imageUrl, ')
          ..write('isModifier: $isModifier, ')
          ..write('barcode: $barcode, ')
          ..write('packName: $packName, ')
          ..write('packUnits: $packUnits, ')
          ..write('extras: $extras')
          ..write(')'))
        .toString();
  }
}

class $OrdersTable extends Orders with TableInfo<$OrdersTable, Order> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $OrdersTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('open'),
  );
  static const VerificationMeta _tableNumberMeta = const VerificationMeta(
    'tableNumber',
  );
  @override
  late final GeneratedColumn<int> tableNumber = GeneratedColumn<int>(
    'table_number',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _roomIdMeta = const VerificationMeta('roomId');
  @override
  late final GeneratedColumn<int> roomId = GeneratedColumn<int>(
    'room_id',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _clerkPinMeta = const VerificationMeta(
    'clerkPin',
  );
  @override
  late final GeneratedColumn<String> clerkPin = GeneratedColumn<String>(
    'clerk_pin',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _heldByMeta = const VerificationMeta('heldBy');
  @override
  late final GeneratedColumn<String> heldBy = GeneratedColumn<String>(
    'held_by',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _staffIdMeta = const VerificationMeta(
    'staffId',
  );
  @override
  late final GeneratedColumn<int> staffId = GeneratedColumn<int>(
    'staff_id',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _staffNameMeta = const VerificationMeta(
    'staffName',
  );
  @override
  late final GeneratedColumn<String> staffName = GeneratedColumn<String>(
    'staff_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _sessionIdMeta = const VerificationMeta(
    'sessionId',
  );
  @override
  late final GeneratedColumn<String> sessionId = GeneratedColumn<String>(
    'session_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _customerIdMeta = const VerificationMeta(
    'customerId',
  );
  @override
  late final GeneratedColumn<String> customerId = GeneratedColumn<String>(
    'customer_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _splitFromOrderIdMeta = const VerificationMeta(
    'splitFromOrderId',
  );
  @override
  late final GeneratedColumn<String> splitFromOrderId = GeneratedColumn<String>(
    'split_from_order_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _subtotalMinorMeta = const VerificationMeta(
    'subtotalMinor',
  );
  @override
  late final GeneratedColumn<int> subtotalMinor = GeneratedColumn<int>(
    'subtotal_minor',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _manualDiscountMinorMeta =
      const VerificationMeta('manualDiscountMinor');
  @override
  late final GeneratedColumn<int> manualDiscountMinor = GeneratedColumn<int>(
    'manual_discount_minor',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _discountMinorMeta = const VerificationMeta(
    'discountMinor',
  );
  @override
  late final GeneratedColumn<int> discountMinor = GeneratedColumn<int>(
    'discount_minor',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _taxMinorMeta = const VerificationMeta(
    'taxMinor',
  );
  @override
  late final GeneratedColumn<int> taxMinor = GeneratedColumn<int>(
    'tax_minor',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _totalMinorMeta = const VerificationMeta(
    'totalMinor',
  );
  @override
  late final GeneratedColumn<int> totalMinor = GeneratedColumn<int>(
    'total_minor',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _gratuityBpMeta = const VerificationMeta(
    'gratuityBp',
  );
  @override
  late final GeneratedColumn<int> gratuityBp = GeneratedColumn<int>(
    'gratuity_bp',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _coversMeta = const VerificationMeta('covers');
  @override
  late final GeneratedColumn<int> covers = GeneratedColumn<int>(
    'covers',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _notesMeta = const VerificationMeta('notes');
  @override
  late final GeneratedColumn<String> notes = GeneratedColumn<String>(
    'notes',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _customerNameMeta = const VerificationMeta(
    'customerName',
  );
  @override
  late final GeneratedColumn<String> customerName = GeneratedColumn<String>(
    'customer_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _customerDiscountTypeMeta =
      const VerificationMeta('customerDiscountType');
  @override
  late final GeneratedColumn<String> customerDiscountType =
      GeneratedColumn<String>(
        'customer_discount_type',
        aliasedName,
        false,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
        defaultValue: const Constant('none'),
      );
  static const VerificationMeta _customerDiscountValueMeta =
      const VerificationMeta('customerDiscountValue');
  @override
  late final GeneratedColumn<int> customerDiscountValue = GeneratedColumn<int>(
    'customer_discount_value',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _customerPhoneMeta = const VerificationMeta(
    'customerPhone',
  );
  @override
  late final GeneratedColumn<String> customerPhone = GeneratedColumn<String>(
    'customer_phone',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _customerEmailMeta = const VerificationMeta(
    'customerEmail',
  );
  @override
  late final GeneratedColumn<String> customerEmail = GeneratedColumn<String>(
    'customer_email',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _customerCardNumberMeta =
      const VerificationMeta('customerCardNumber');
  @override
  late final GeneratedColumn<String> customerCardNumber =
      GeneratedColumn<String>(
        'customer_card_number',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _customerPointsMeta = const VerificationMeta(
    'customerPoints',
  );
  @override
  late final GeneratedColumn<int> customerPoints = GeneratedColumn<int>(
    'customer_points',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _customerSchemeMeta = const VerificationMeta(
    'customerScheme',
  );
  @override
  late final GeneratedColumn<String> customerScheme = GeneratedColumn<String>(
    'customer_scheme',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _customerMemberNoMeta = const VerificationMeta(
    'customerMemberNo',
  );
  @override
  late final GeneratedColumn<String> customerMemberNo = GeneratedColumn<String>(
    'customer_member_no',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _trainingMeta = const VerificationMeta(
    'training',
  );
  @override
  late final GeneratedColumn<bool> training = GeneratedColumn<bool>(
    'training',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("training" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  static const VerificationMeta _closedAtMeta = const VerificationMeta(
    'closedAt',
  );
  @override
  late final GeneratedColumn<DateTime> closedAt = GeneratedColumn<DateTime>(
    'closed_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _syncedAtMeta = const VerificationMeta(
    'syncedAt',
  );
  @override
  late final GeneratedColumn<DateTime> syncedAt = GeneratedColumn<DateTime>(
    'synced_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    status,
    tableNumber,
    roomId,
    clerkPin,
    heldBy,
    staffId,
    staffName,
    sessionId,
    customerId,
    splitFromOrderId,
    subtotalMinor,
    manualDiscountMinor,
    discountMinor,
    taxMinor,
    totalMinor,
    gratuityBp,
    covers,
    notes,
    customerName,
    customerDiscountType,
    customerDiscountValue,
    customerPhone,
    customerEmail,
    customerCardNumber,
    customerPoints,
    customerScheme,
    customerMemberNo,
    training,
    createdAt,
    closedAt,
    syncedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'orders';
  @override
  VerificationContext validateIntegrity(
    Insertable<Order> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    }
    if (data.containsKey('table_number')) {
      context.handle(
        _tableNumberMeta,
        tableNumber.isAcceptableOrUnknown(
          data['table_number']!,
          _tableNumberMeta,
        ),
      );
    }
    if (data.containsKey('room_id')) {
      context.handle(
        _roomIdMeta,
        roomId.isAcceptableOrUnknown(data['room_id']!, _roomIdMeta),
      );
    }
    if (data.containsKey('clerk_pin')) {
      context.handle(
        _clerkPinMeta,
        clerkPin.isAcceptableOrUnknown(data['clerk_pin']!, _clerkPinMeta),
      );
    }
    if (data.containsKey('held_by')) {
      context.handle(
        _heldByMeta,
        heldBy.isAcceptableOrUnknown(data['held_by']!, _heldByMeta),
      );
    }
    if (data.containsKey('staff_id')) {
      context.handle(
        _staffIdMeta,
        staffId.isAcceptableOrUnknown(data['staff_id']!, _staffIdMeta),
      );
    }
    if (data.containsKey('staff_name')) {
      context.handle(
        _staffNameMeta,
        staffName.isAcceptableOrUnknown(data['staff_name']!, _staffNameMeta),
      );
    }
    if (data.containsKey('session_id')) {
      context.handle(
        _sessionIdMeta,
        sessionId.isAcceptableOrUnknown(data['session_id']!, _sessionIdMeta),
      );
    }
    if (data.containsKey('customer_id')) {
      context.handle(
        _customerIdMeta,
        customerId.isAcceptableOrUnknown(data['customer_id']!, _customerIdMeta),
      );
    }
    if (data.containsKey('split_from_order_id')) {
      context.handle(
        _splitFromOrderIdMeta,
        splitFromOrderId.isAcceptableOrUnknown(
          data['split_from_order_id']!,
          _splitFromOrderIdMeta,
        ),
      );
    }
    if (data.containsKey('subtotal_minor')) {
      context.handle(
        _subtotalMinorMeta,
        subtotalMinor.isAcceptableOrUnknown(
          data['subtotal_minor']!,
          _subtotalMinorMeta,
        ),
      );
    }
    if (data.containsKey('manual_discount_minor')) {
      context.handle(
        _manualDiscountMinorMeta,
        manualDiscountMinor.isAcceptableOrUnknown(
          data['manual_discount_minor']!,
          _manualDiscountMinorMeta,
        ),
      );
    }
    if (data.containsKey('discount_minor')) {
      context.handle(
        _discountMinorMeta,
        discountMinor.isAcceptableOrUnknown(
          data['discount_minor']!,
          _discountMinorMeta,
        ),
      );
    }
    if (data.containsKey('tax_minor')) {
      context.handle(
        _taxMinorMeta,
        taxMinor.isAcceptableOrUnknown(data['tax_minor']!, _taxMinorMeta),
      );
    }
    if (data.containsKey('total_minor')) {
      context.handle(
        _totalMinorMeta,
        totalMinor.isAcceptableOrUnknown(data['total_minor']!, _totalMinorMeta),
      );
    }
    if (data.containsKey('gratuity_bp')) {
      context.handle(
        _gratuityBpMeta,
        gratuityBp.isAcceptableOrUnknown(data['gratuity_bp']!, _gratuityBpMeta),
      );
    }
    if (data.containsKey('covers')) {
      context.handle(
        _coversMeta,
        covers.isAcceptableOrUnknown(data['covers']!, _coversMeta),
      );
    }
    if (data.containsKey('notes')) {
      context.handle(
        _notesMeta,
        notes.isAcceptableOrUnknown(data['notes']!, _notesMeta),
      );
    }
    if (data.containsKey('customer_name')) {
      context.handle(
        _customerNameMeta,
        customerName.isAcceptableOrUnknown(
          data['customer_name']!,
          _customerNameMeta,
        ),
      );
    }
    if (data.containsKey('customer_discount_type')) {
      context.handle(
        _customerDiscountTypeMeta,
        customerDiscountType.isAcceptableOrUnknown(
          data['customer_discount_type']!,
          _customerDiscountTypeMeta,
        ),
      );
    }
    if (data.containsKey('customer_discount_value')) {
      context.handle(
        _customerDiscountValueMeta,
        customerDiscountValue.isAcceptableOrUnknown(
          data['customer_discount_value']!,
          _customerDiscountValueMeta,
        ),
      );
    }
    if (data.containsKey('customer_phone')) {
      context.handle(
        _customerPhoneMeta,
        customerPhone.isAcceptableOrUnknown(
          data['customer_phone']!,
          _customerPhoneMeta,
        ),
      );
    }
    if (data.containsKey('customer_email')) {
      context.handle(
        _customerEmailMeta,
        customerEmail.isAcceptableOrUnknown(
          data['customer_email']!,
          _customerEmailMeta,
        ),
      );
    }
    if (data.containsKey('customer_card_number')) {
      context.handle(
        _customerCardNumberMeta,
        customerCardNumber.isAcceptableOrUnknown(
          data['customer_card_number']!,
          _customerCardNumberMeta,
        ),
      );
    }
    if (data.containsKey('customer_points')) {
      context.handle(
        _customerPointsMeta,
        customerPoints.isAcceptableOrUnknown(
          data['customer_points']!,
          _customerPointsMeta,
        ),
      );
    }
    if (data.containsKey('customer_scheme')) {
      context.handle(
        _customerSchemeMeta,
        customerScheme.isAcceptableOrUnknown(
          data['customer_scheme']!,
          _customerSchemeMeta,
        ),
      );
    }
    if (data.containsKey('customer_member_no')) {
      context.handle(
        _customerMemberNoMeta,
        customerMemberNo.isAcceptableOrUnknown(
          data['customer_member_no']!,
          _customerMemberNoMeta,
        ),
      );
    }
    if (data.containsKey('training')) {
      context.handle(
        _trainingMeta,
        training.isAcceptableOrUnknown(data['training']!, _trainingMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    if (data.containsKey('closed_at')) {
      context.handle(
        _closedAtMeta,
        closedAt.isAcceptableOrUnknown(data['closed_at']!, _closedAtMeta),
      );
    }
    if (data.containsKey('synced_at')) {
      context.handle(
        _syncedAtMeta,
        syncedAt.isAcceptableOrUnknown(data['synced_at']!, _syncedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Order map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Order(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      tableNumber: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}table_number'],
      ),
      roomId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}room_id'],
      ),
      clerkPin: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}clerk_pin'],
      ),
      heldBy: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}held_by'],
      ),
      staffId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}staff_id'],
      ),
      staffName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}staff_name'],
      ),
      sessionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}session_id'],
      ),
      customerId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}customer_id'],
      ),
      splitFromOrderId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}split_from_order_id'],
      ),
      subtotalMinor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}subtotal_minor'],
      )!,
      manualDiscountMinor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}manual_discount_minor'],
      )!,
      discountMinor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}discount_minor'],
      )!,
      taxMinor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}tax_minor'],
      )!,
      totalMinor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}total_minor'],
      )!,
      gratuityBp: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}gratuity_bp'],
      )!,
      covers: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}covers'],
      ),
      notes: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}notes'],
      ),
      customerName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}customer_name'],
      ),
      customerDiscountType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}customer_discount_type'],
      )!,
      customerDiscountValue: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}customer_discount_value'],
      )!,
      customerPhone: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}customer_phone'],
      ),
      customerEmail: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}customer_email'],
      ),
      customerCardNumber: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}customer_card_number'],
      ),
      customerPoints: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}customer_points'],
      ),
      customerScheme: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}customer_scheme'],
      ),
      customerMemberNo: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}customer_member_no'],
      ),
      training: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}training'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      closedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}closed_at'],
      ),
      syncedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}synced_at'],
      ),
    );
  }

  @override
  $OrdersTable createAlias(String alias) {
    return $OrdersTable(attachedDatabase, alias);
  }
}

class Order extends DataClass implements Insertable<Order> {
  /// UUID, generated on the terminal. Doubles as the server-side idempotency
  /// key so a retried push can never book the same sale twice.
  final String id;

  /// open | closed | void | parked (saved to a table)
  final String status;
  final int? tableNumber;

  /// Which room that table is in, from the back office's floor plan.
  ///
  /// A table number is only unique *within* a room — the floor plan has said so
  /// since schema_fix_table_uq.sql, whose whole point was letting a venue have a
  /// Table 1 on the Main Floor and a Table 1 on the Terrace. The order did not
  /// know about rooms, so both of those tables shared one bill: sitting a party
  /// at the second one recalled the first one's food.
  ///
  /// Null for a counter sale, for a bill on no table, and for every order taken
  /// before this column existed — a venue with one room is unaffected either
  /// way, which is why it is nullable rather than backfilled.
  final int? roomId;
  final String? clerkPin;

  /// The other terminal holding this bill, or null when it is this one's.
  ///
  /// A venue with two tills shares its open bills through the back office, and
  /// every terminal mirrors the others' into this table so the table plan, the
  /// picker and the open-bills strip all draw the whole room without any of
  /// them being taught about a second source of bills.
  ///
  /// This column is what keeps the mirror honest. A row with it set is somebody
  /// else's bill: it is drawn, and it cannot be rung up on or settled here
  /// until it has been claimed — at which point the server moves it and this
  /// goes null. Without it, two clerks could take payment for one table.
  ///
  /// It also stops the push loop. The sync pushes bills where this is null and
  /// nothing else, so a mirrored bill is never sent back to the server as
  /// though this terminal had authored it.
  ///
  /// Null on every bill taken before shared tables existed, which is exactly
  /// right: they were all this terminal's.
  final String? heldBy;

  /// Who settled the sale. Stamped at settlement rather than at open, for the
  /// same reason [sessionId] is: a bill parked across a shift change belongs to
  /// whoever actually took the money for it.
  ///
  /// The name is stored alongside the id because a receipt reprinted next year
  /// should still say who served it, even if that person has since been removed
  /// from the staff list.
  final int? staffId;
  final String? staffName;

  /// The trading period this sale belongs to. Fixed at settlement so a Z
  /// report can never be changed by a later sale.
  final String? sessionId;
  final String? customerId;

  /// Set when this order was split off another; both halves keep the link so
  /// the original bill can still be reconstructed.
  final String? splitFromOrderId;
  final int subtotalMinor;

  /// What the clerk keyed in by hand. Held separately from [discountMinor],
  /// which is the total including automatic mix & match savings — if the two
  /// shared a column, every recalculation would fold the deal saving back in on
  /// top of itself and the discount would grow without limit.
  final int manualDiscountMinor;

  /// Manual discount plus any mix & match savings. This is what the receipt and
  /// the reports show.
  final int discountMinor;
  final int taxMinor;
  final int totalMinor;

  /// The service charge put on the bill at the Pay screen, in tenths of a
  /// percent as TenderSettings has it (125 = 12.5%), or 0 for none (1.16.66).
  ///
  /// It used to live only on the Pay screen, so the stored total left it out:
  /// the bill closed on the payment that reached the total without it, every
  /// later payment queued the sale again and was refused as a duplicate, and
  /// the service charge never reached the back office (bug hunt 2026-12-10,
  /// id 13). Now it is on the order, inside [totalMinor], and sent with the
  /// sale as `service_minor`.
  final int gratuityBp;

  /// Number of diners. Shown as "Covers" on the action bar.
  final int? covers;
  final String? notes;
  final String? customerName;

  /// The attached customer's standing discount, copied onto the order so it can
  /// fold into the total. 'none' | 'percent' | 'amount'; value is whole percent
  /// or pence depending on the type.
  final String customerDiscountType;
  final int customerDiscountValue;

  /// The attached customer's contact details, copied onto the order.
  ///
  /// Denormalised for the same reason [customerName] and the discount are, and
  /// for one more that is specific to these: **the till has nowhere to look
  /// them up.** Customers are server-backed (`/till/customers`), the server
  /// offers search and create and nothing by id, and none of it is cached
  /// locally — so a bill saved to a table at seven o'clock has no way to say
  /// who it is for at nine, on a line that may by then be down.
  ///
  /// Copying also gets the semantics right. A bill records the customer as they
  /// were when the sale was made; a number changed next month does not
  /// retrospectively change who was standing at the counter.
  ///
  /// Points are deliberately *not* here. A balance moves, and a figure frozen
  /// onto a parked bill would be quoted back to a customer as though it were
  /// current. It is shown only where the till has it live.
  final String? customerPhone;
  final String? customerEmail;
  final String? customerCardNumber;

  /// What this member had saved up when they were put on the bill.
  ///
  /// "Can we add the customer's name and points to the customer display
  /// screen." The screen facing the customer reads a file this till writes and
  /// has no network of its own, so the figure has to travel with the bill.
  ///
  /// Copied down with the name for the same reason the phone number and the
  /// card number are: the till has nowhere to look it up again. A bill can be
  /// parked on a table and picked up on a second terminal an hour later, and
  /// the local customers table is empty — every lookup on this till goes
  /// straight to the back office.
  ///
  /// A snapshot, and honestly so: it is the balance BEFORE this sale, because
  /// the points for this sale are not earned until it settles.
  final int? customerPoints;

  /// The attached member's loyalty scheme, as JSON, or null for none.
  ///
  /// Copied down for the reason everything else about the customer is: a bill
  /// parked at seven has to price itself at nine, on a line that may by then be
  /// down, and the scheme decides its discount (which departments, which
  /// hours) and its price level. See data/loyalty_schemes.dart.
  final String? customerScheme;

  /// Their membership number, the card without its prefix ("00001"), for the
  /// check and the receipt.
  final String? customerMemberNo;

  /// A practice bill, rung up by a training account.
  ///
  /// "Sales made in Training Mode should not be sent to the back office and
  /// should not count towards the sales figures on the till." Set when the bill
  /// is opened (a training account is signed on) and never changed after it
  /// has anything on it, because everything about the bill follows from it:
  /// it is never queued for the server, never shared with another till, never
  /// sent to the kitchen, takes no card payment, prints as TRAINING, and is
  /// left out of the X and Z. See `data/training_mode.dart`.
  ///
  /// False on every bill already on the till, which is the truth: none of them
  /// were practice.
  final bool training;
  final DateTime createdAt;
  final DateTime? closedAt;
  final DateTime? syncedAt;
  const Order({
    required this.id,
    required this.status,
    this.tableNumber,
    this.roomId,
    this.clerkPin,
    this.heldBy,
    this.staffId,
    this.staffName,
    this.sessionId,
    this.customerId,
    this.splitFromOrderId,
    required this.subtotalMinor,
    required this.manualDiscountMinor,
    required this.discountMinor,
    required this.taxMinor,
    required this.totalMinor,
    required this.gratuityBp,
    this.covers,
    this.notes,
    this.customerName,
    required this.customerDiscountType,
    required this.customerDiscountValue,
    this.customerPhone,
    this.customerEmail,
    this.customerCardNumber,
    this.customerPoints,
    this.customerScheme,
    this.customerMemberNo,
    required this.training,
    required this.createdAt,
    this.closedAt,
    this.syncedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['status'] = Variable<String>(status);
    if (!nullToAbsent || tableNumber != null) {
      map['table_number'] = Variable<int>(tableNumber);
    }
    if (!nullToAbsent || roomId != null) {
      map['room_id'] = Variable<int>(roomId);
    }
    if (!nullToAbsent || clerkPin != null) {
      map['clerk_pin'] = Variable<String>(clerkPin);
    }
    if (!nullToAbsent || heldBy != null) {
      map['held_by'] = Variable<String>(heldBy);
    }
    if (!nullToAbsent || staffId != null) {
      map['staff_id'] = Variable<int>(staffId);
    }
    if (!nullToAbsent || staffName != null) {
      map['staff_name'] = Variable<String>(staffName);
    }
    if (!nullToAbsent || sessionId != null) {
      map['session_id'] = Variable<String>(sessionId);
    }
    if (!nullToAbsent || customerId != null) {
      map['customer_id'] = Variable<String>(customerId);
    }
    if (!nullToAbsent || splitFromOrderId != null) {
      map['split_from_order_id'] = Variable<String>(splitFromOrderId);
    }
    map['subtotal_minor'] = Variable<int>(subtotalMinor);
    map['manual_discount_minor'] = Variable<int>(manualDiscountMinor);
    map['discount_minor'] = Variable<int>(discountMinor);
    map['tax_minor'] = Variable<int>(taxMinor);
    map['total_minor'] = Variable<int>(totalMinor);
    map['gratuity_bp'] = Variable<int>(gratuityBp);
    if (!nullToAbsent || covers != null) {
      map['covers'] = Variable<int>(covers);
    }
    if (!nullToAbsent || notes != null) {
      map['notes'] = Variable<String>(notes);
    }
    if (!nullToAbsent || customerName != null) {
      map['customer_name'] = Variable<String>(customerName);
    }
    map['customer_discount_type'] = Variable<String>(customerDiscountType);
    map['customer_discount_value'] = Variable<int>(customerDiscountValue);
    if (!nullToAbsent || customerPhone != null) {
      map['customer_phone'] = Variable<String>(customerPhone);
    }
    if (!nullToAbsent || customerEmail != null) {
      map['customer_email'] = Variable<String>(customerEmail);
    }
    if (!nullToAbsent || customerCardNumber != null) {
      map['customer_card_number'] = Variable<String>(customerCardNumber);
    }
    if (!nullToAbsent || customerPoints != null) {
      map['customer_points'] = Variable<int>(customerPoints);
    }
    if (!nullToAbsent || customerScheme != null) {
      map['customer_scheme'] = Variable<String>(customerScheme);
    }
    if (!nullToAbsent || customerMemberNo != null) {
      map['customer_member_no'] = Variable<String>(customerMemberNo);
    }
    map['training'] = Variable<bool>(training);
    map['created_at'] = Variable<DateTime>(createdAt);
    if (!nullToAbsent || closedAt != null) {
      map['closed_at'] = Variable<DateTime>(closedAt);
    }
    if (!nullToAbsent || syncedAt != null) {
      map['synced_at'] = Variable<DateTime>(syncedAt);
    }
    return map;
  }

  OrdersCompanion toCompanion(bool nullToAbsent) {
    return OrdersCompanion(
      id: Value(id),
      status: Value(status),
      tableNumber: tableNumber == null && nullToAbsent
          ? const Value.absent()
          : Value(tableNumber),
      roomId: roomId == null && nullToAbsent
          ? const Value.absent()
          : Value(roomId),
      clerkPin: clerkPin == null && nullToAbsent
          ? const Value.absent()
          : Value(clerkPin),
      heldBy: heldBy == null && nullToAbsent
          ? const Value.absent()
          : Value(heldBy),
      staffId: staffId == null && nullToAbsent
          ? const Value.absent()
          : Value(staffId),
      staffName: staffName == null && nullToAbsent
          ? const Value.absent()
          : Value(staffName),
      sessionId: sessionId == null && nullToAbsent
          ? const Value.absent()
          : Value(sessionId),
      customerId: customerId == null && nullToAbsent
          ? const Value.absent()
          : Value(customerId),
      splitFromOrderId: splitFromOrderId == null && nullToAbsent
          ? const Value.absent()
          : Value(splitFromOrderId),
      subtotalMinor: Value(subtotalMinor),
      manualDiscountMinor: Value(manualDiscountMinor),
      discountMinor: Value(discountMinor),
      taxMinor: Value(taxMinor),
      totalMinor: Value(totalMinor),
      gratuityBp: Value(gratuityBp),
      covers: covers == null && nullToAbsent
          ? const Value.absent()
          : Value(covers),
      notes: notes == null && nullToAbsent
          ? const Value.absent()
          : Value(notes),
      customerName: customerName == null && nullToAbsent
          ? const Value.absent()
          : Value(customerName),
      customerDiscountType: Value(customerDiscountType),
      customerDiscountValue: Value(customerDiscountValue),
      customerPhone: customerPhone == null && nullToAbsent
          ? const Value.absent()
          : Value(customerPhone),
      customerEmail: customerEmail == null && nullToAbsent
          ? const Value.absent()
          : Value(customerEmail),
      customerCardNumber: customerCardNumber == null && nullToAbsent
          ? const Value.absent()
          : Value(customerCardNumber),
      customerPoints: customerPoints == null && nullToAbsent
          ? const Value.absent()
          : Value(customerPoints),
      customerScheme: customerScheme == null && nullToAbsent
          ? const Value.absent()
          : Value(customerScheme),
      customerMemberNo: customerMemberNo == null && nullToAbsent
          ? const Value.absent()
          : Value(customerMemberNo),
      training: Value(training),
      createdAt: Value(createdAt),
      closedAt: closedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(closedAt),
      syncedAt: syncedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(syncedAt),
    );
  }

  factory Order.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Order(
      id: serializer.fromJson<String>(json['id']),
      status: serializer.fromJson<String>(json['status']),
      tableNumber: serializer.fromJson<int?>(json['tableNumber']),
      roomId: serializer.fromJson<int?>(json['roomId']),
      clerkPin: serializer.fromJson<String?>(json['clerkPin']),
      heldBy: serializer.fromJson<String?>(json['heldBy']),
      staffId: serializer.fromJson<int?>(json['staffId']),
      staffName: serializer.fromJson<String?>(json['staffName']),
      sessionId: serializer.fromJson<String?>(json['sessionId']),
      customerId: serializer.fromJson<String?>(json['customerId']),
      splitFromOrderId: serializer.fromJson<String?>(json['splitFromOrderId']),
      subtotalMinor: serializer.fromJson<int>(json['subtotalMinor']),
      manualDiscountMinor: serializer.fromJson<int>(
        json['manualDiscountMinor'],
      ),
      discountMinor: serializer.fromJson<int>(json['discountMinor']),
      taxMinor: serializer.fromJson<int>(json['taxMinor']),
      totalMinor: serializer.fromJson<int>(json['totalMinor']),
      gratuityBp: serializer.fromJson<int>(json['gratuityBp']),
      covers: serializer.fromJson<int?>(json['covers']),
      notes: serializer.fromJson<String?>(json['notes']),
      customerName: serializer.fromJson<String?>(json['customerName']),
      customerDiscountType: serializer.fromJson<String>(
        json['customerDiscountType'],
      ),
      customerDiscountValue: serializer.fromJson<int>(
        json['customerDiscountValue'],
      ),
      customerPhone: serializer.fromJson<String?>(json['customerPhone']),
      customerEmail: serializer.fromJson<String?>(json['customerEmail']),
      customerCardNumber: serializer.fromJson<String?>(
        json['customerCardNumber'],
      ),
      customerPoints: serializer.fromJson<int?>(json['customerPoints']),
      customerScheme: serializer.fromJson<String?>(json['customerScheme']),
      customerMemberNo: serializer.fromJson<String?>(json['customerMemberNo']),
      training: serializer.fromJson<bool>(json['training']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      closedAt: serializer.fromJson<DateTime?>(json['closedAt']),
      syncedAt: serializer.fromJson<DateTime?>(json['syncedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'status': serializer.toJson<String>(status),
      'tableNumber': serializer.toJson<int?>(tableNumber),
      'roomId': serializer.toJson<int?>(roomId),
      'clerkPin': serializer.toJson<String?>(clerkPin),
      'heldBy': serializer.toJson<String?>(heldBy),
      'staffId': serializer.toJson<int?>(staffId),
      'staffName': serializer.toJson<String?>(staffName),
      'sessionId': serializer.toJson<String?>(sessionId),
      'customerId': serializer.toJson<String?>(customerId),
      'splitFromOrderId': serializer.toJson<String?>(splitFromOrderId),
      'subtotalMinor': serializer.toJson<int>(subtotalMinor),
      'manualDiscountMinor': serializer.toJson<int>(manualDiscountMinor),
      'discountMinor': serializer.toJson<int>(discountMinor),
      'taxMinor': serializer.toJson<int>(taxMinor),
      'totalMinor': serializer.toJson<int>(totalMinor),
      'gratuityBp': serializer.toJson<int>(gratuityBp),
      'covers': serializer.toJson<int?>(covers),
      'notes': serializer.toJson<String?>(notes),
      'customerName': serializer.toJson<String?>(customerName),
      'customerDiscountType': serializer.toJson<String>(customerDiscountType),
      'customerDiscountValue': serializer.toJson<int>(customerDiscountValue),
      'customerPhone': serializer.toJson<String?>(customerPhone),
      'customerEmail': serializer.toJson<String?>(customerEmail),
      'customerCardNumber': serializer.toJson<String?>(customerCardNumber),
      'customerPoints': serializer.toJson<int?>(customerPoints),
      'customerScheme': serializer.toJson<String?>(customerScheme),
      'customerMemberNo': serializer.toJson<String?>(customerMemberNo),
      'training': serializer.toJson<bool>(training),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'closedAt': serializer.toJson<DateTime?>(closedAt),
      'syncedAt': serializer.toJson<DateTime?>(syncedAt),
    };
  }

  Order copyWith({
    String? id,
    String? status,
    Value<int?> tableNumber = const Value.absent(),
    Value<int?> roomId = const Value.absent(),
    Value<String?> clerkPin = const Value.absent(),
    Value<String?> heldBy = const Value.absent(),
    Value<int?> staffId = const Value.absent(),
    Value<String?> staffName = const Value.absent(),
    Value<String?> sessionId = const Value.absent(),
    Value<String?> customerId = const Value.absent(),
    Value<String?> splitFromOrderId = const Value.absent(),
    int? subtotalMinor,
    int? manualDiscountMinor,
    int? discountMinor,
    int? taxMinor,
    int? totalMinor,
    int? gratuityBp,
    Value<int?> covers = const Value.absent(),
    Value<String?> notes = const Value.absent(),
    Value<String?> customerName = const Value.absent(),
    String? customerDiscountType,
    int? customerDiscountValue,
    Value<String?> customerPhone = const Value.absent(),
    Value<String?> customerEmail = const Value.absent(),
    Value<String?> customerCardNumber = const Value.absent(),
    Value<int?> customerPoints = const Value.absent(),
    Value<String?> customerScheme = const Value.absent(),
    Value<String?> customerMemberNo = const Value.absent(),
    bool? training,
    DateTime? createdAt,
    Value<DateTime?> closedAt = const Value.absent(),
    Value<DateTime?> syncedAt = const Value.absent(),
  }) => Order(
    id: id ?? this.id,
    status: status ?? this.status,
    tableNumber: tableNumber.present ? tableNumber.value : this.tableNumber,
    roomId: roomId.present ? roomId.value : this.roomId,
    clerkPin: clerkPin.present ? clerkPin.value : this.clerkPin,
    heldBy: heldBy.present ? heldBy.value : this.heldBy,
    staffId: staffId.present ? staffId.value : this.staffId,
    staffName: staffName.present ? staffName.value : this.staffName,
    sessionId: sessionId.present ? sessionId.value : this.sessionId,
    customerId: customerId.present ? customerId.value : this.customerId,
    splitFromOrderId: splitFromOrderId.present
        ? splitFromOrderId.value
        : this.splitFromOrderId,
    subtotalMinor: subtotalMinor ?? this.subtotalMinor,
    manualDiscountMinor: manualDiscountMinor ?? this.manualDiscountMinor,
    discountMinor: discountMinor ?? this.discountMinor,
    taxMinor: taxMinor ?? this.taxMinor,
    totalMinor: totalMinor ?? this.totalMinor,
    gratuityBp: gratuityBp ?? this.gratuityBp,
    covers: covers.present ? covers.value : this.covers,
    notes: notes.present ? notes.value : this.notes,
    customerName: customerName.present ? customerName.value : this.customerName,
    customerDiscountType: customerDiscountType ?? this.customerDiscountType,
    customerDiscountValue: customerDiscountValue ?? this.customerDiscountValue,
    customerPhone: customerPhone.present
        ? customerPhone.value
        : this.customerPhone,
    customerEmail: customerEmail.present
        ? customerEmail.value
        : this.customerEmail,
    customerCardNumber: customerCardNumber.present
        ? customerCardNumber.value
        : this.customerCardNumber,
    customerPoints: customerPoints.present
        ? customerPoints.value
        : this.customerPoints,
    customerScheme: customerScheme.present
        ? customerScheme.value
        : this.customerScheme,
    customerMemberNo: customerMemberNo.present
        ? customerMemberNo.value
        : this.customerMemberNo,
    training: training ?? this.training,
    createdAt: createdAt ?? this.createdAt,
    closedAt: closedAt.present ? closedAt.value : this.closedAt,
    syncedAt: syncedAt.present ? syncedAt.value : this.syncedAt,
  );
  Order copyWithCompanion(OrdersCompanion data) {
    return Order(
      id: data.id.present ? data.id.value : this.id,
      status: data.status.present ? data.status.value : this.status,
      tableNumber: data.tableNumber.present
          ? data.tableNumber.value
          : this.tableNumber,
      roomId: data.roomId.present ? data.roomId.value : this.roomId,
      clerkPin: data.clerkPin.present ? data.clerkPin.value : this.clerkPin,
      heldBy: data.heldBy.present ? data.heldBy.value : this.heldBy,
      staffId: data.staffId.present ? data.staffId.value : this.staffId,
      staffName: data.staffName.present ? data.staffName.value : this.staffName,
      sessionId: data.sessionId.present ? data.sessionId.value : this.sessionId,
      customerId: data.customerId.present
          ? data.customerId.value
          : this.customerId,
      splitFromOrderId: data.splitFromOrderId.present
          ? data.splitFromOrderId.value
          : this.splitFromOrderId,
      subtotalMinor: data.subtotalMinor.present
          ? data.subtotalMinor.value
          : this.subtotalMinor,
      manualDiscountMinor: data.manualDiscountMinor.present
          ? data.manualDiscountMinor.value
          : this.manualDiscountMinor,
      discountMinor: data.discountMinor.present
          ? data.discountMinor.value
          : this.discountMinor,
      taxMinor: data.taxMinor.present ? data.taxMinor.value : this.taxMinor,
      totalMinor: data.totalMinor.present
          ? data.totalMinor.value
          : this.totalMinor,
      gratuityBp: data.gratuityBp.present
          ? data.gratuityBp.value
          : this.gratuityBp,
      covers: data.covers.present ? data.covers.value : this.covers,
      notes: data.notes.present ? data.notes.value : this.notes,
      customerName: data.customerName.present
          ? data.customerName.value
          : this.customerName,
      customerDiscountType: data.customerDiscountType.present
          ? data.customerDiscountType.value
          : this.customerDiscountType,
      customerDiscountValue: data.customerDiscountValue.present
          ? data.customerDiscountValue.value
          : this.customerDiscountValue,
      customerPhone: data.customerPhone.present
          ? data.customerPhone.value
          : this.customerPhone,
      customerEmail: data.customerEmail.present
          ? data.customerEmail.value
          : this.customerEmail,
      customerCardNumber: data.customerCardNumber.present
          ? data.customerCardNumber.value
          : this.customerCardNumber,
      customerPoints: data.customerPoints.present
          ? data.customerPoints.value
          : this.customerPoints,
      customerScheme: data.customerScheme.present
          ? data.customerScheme.value
          : this.customerScheme,
      customerMemberNo: data.customerMemberNo.present
          ? data.customerMemberNo.value
          : this.customerMemberNo,
      training: data.training.present ? data.training.value : this.training,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      closedAt: data.closedAt.present ? data.closedAt.value : this.closedAt,
      syncedAt: data.syncedAt.present ? data.syncedAt.value : this.syncedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Order(')
          ..write('id: $id, ')
          ..write('status: $status, ')
          ..write('tableNumber: $tableNumber, ')
          ..write('roomId: $roomId, ')
          ..write('clerkPin: $clerkPin, ')
          ..write('heldBy: $heldBy, ')
          ..write('staffId: $staffId, ')
          ..write('staffName: $staffName, ')
          ..write('sessionId: $sessionId, ')
          ..write('customerId: $customerId, ')
          ..write('splitFromOrderId: $splitFromOrderId, ')
          ..write('subtotalMinor: $subtotalMinor, ')
          ..write('manualDiscountMinor: $manualDiscountMinor, ')
          ..write('discountMinor: $discountMinor, ')
          ..write('taxMinor: $taxMinor, ')
          ..write('totalMinor: $totalMinor, ')
          ..write('gratuityBp: $gratuityBp, ')
          ..write('covers: $covers, ')
          ..write('notes: $notes, ')
          ..write('customerName: $customerName, ')
          ..write('customerDiscountType: $customerDiscountType, ')
          ..write('customerDiscountValue: $customerDiscountValue, ')
          ..write('customerPhone: $customerPhone, ')
          ..write('customerEmail: $customerEmail, ')
          ..write('customerCardNumber: $customerCardNumber, ')
          ..write('customerPoints: $customerPoints, ')
          ..write('customerScheme: $customerScheme, ')
          ..write('customerMemberNo: $customerMemberNo, ')
          ..write('training: $training, ')
          ..write('createdAt: $createdAt, ')
          ..write('closedAt: $closedAt, ')
          ..write('syncedAt: $syncedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
    id,
    status,
    tableNumber,
    roomId,
    clerkPin,
    heldBy,
    staffId,
    staffName,
    sessionId,
    customerId,
    splitFromOrderId,
    subtotalMinor,
    manualDiscountMinor,
    discountMinor,
    taxMinor,
    totalMinor,
    gratuityBp,
    covers,
    notes,
    customerName,
    customerDiscountType,
    customerDiscountValue,
    customerPhone,
    customerEmail,
    customerCardNumber,
    customerPoints,
    customerScheme,
    customerMemberNo,
    training,
    createdAt,
    closedAt,
    syncedAt,
  ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Order &&
          other.id == this.id &&
          other.status == this.status &&
          other.tableNumber == this.tableNumber &&
          other.roomId == this.roomId &&
          other.clerkPin == this.clerkPin &&
          other.heldBy == this.heldBy &&
          other.staffId == this.staffId &&
          other.staffName == this.staffName &&
          other.sessionId == this.sessionId &&
          other.customerId == this.customerId &&
          other.splitFromOrderId == this.splitFromOrderId &&
          other.subtotalMinor == this.subtotalMinor &&
          other.manualDiscountMinor == this.manualDiscountMinor &&
          other.discountMinor == this.discountMinor &&
          other.taxMinor == this.taxMinor &&
          other.totalMinor == this.totalMinor &&
          other.gratuityBp == this.gratuityBp &&
          other.covers == this.covers &&
          other.notes == this.notes &&
          other.customerName == this.customerName &&
          other.customerDiscountType == this.customerDiscountType &&
          other.customerDiscountValue == this.customerDiscountValue &&
          other.customerPhone == this.customerPhone &&
          other.customerEmail == this.customerEmail &&
          other.customerCardNumber == this.customerCardNumber &&
          other.customerPoints == this.customerPoints &&
          other.customerScheme == this.customerScheme &&
          other.customerMemberNo == this.customerMemberNo &&
          other.training == this.training &&
          other.createdAt == this.createdAt &&
          other.closedAt == this.closedAt &&
          other.syncedAt == this.syncedAt);
}

class OrdersCompanion extends UpdateCompanion<Order> {
  final Value<String> id;
  final Value<String> status;
  final Value<int?> tableNumber;
  final Value<int?> roomId;
  final Value<String?> clerkPin;
  final Value<String?> heldBy;
  final Value<int?> staffId;
  final Value<String?> staffName;
  final Value<String?> sessionId;
  final Value<String?> customerId;
  final Value<String?> splitFromOrderId;
  final Value<int> subtotalMinor;
  final Value<int> manualDiscountMinor;
  final Value<int> discountMinor;
  final Value<int> taxMinor;
  final Value<int> totalMinor;
  final Value<int> gratuityBp;
  final Value<int?> covers;
  final Value<String?> notes;
  final Value<String?> customerName;
  final Value<String> customerDiscountType;
  final Value<int> customerDiscountValue;
  final Value<String?> customerPhone;
  final Value<String?> customerEmail;
  final Value<String?> customerCardNumber;
  final Value<int?> customerPoints;
  final Value<String?> customerScheme;
  final Value<String?> customerMemberNo;
  final Value<bool> training;
  final Value<DateTime> createdAt;
  final Value<DateTime?> closedAt;
  final Value<DateTime?> syncedAt;
  final Value<int> rowid;
  const OrdersCompanion({
    this.id = const Value.absent(),
    this.status = const Value.absent(),
    this.tableNumber = const Value.absent(),
    this.roomId = const Value.absent(),
    this.clerkPin = const Value.absent(),
    this.heldBy = const Value.absent(),
    this.staffId = const Value.absent(),
    this.staffName = const Value.absent(),
    this.sessionId = const Value.absent(),
    this.customerId = const Value.absent(),
    this.splitFromOrderId = const Value.absent(),
    this.subtotalMinor = const Value.absent(),
    this.manualDiscountMinor = const Value.absent(),
    this.discountMinor = const Value.absent(),
    this.taxMinor = const Value.absent(),
    this.totalMinor = const Value.absent(),
    this.gratuityBp = const Value.absent(),
    this.covers = const Value.absent(),
    this.notes = const Value.absent(),
    this.customerName = const Value.absent(),
    this.customerDiscountType = const Value.absent(),
    this.customerDiscountValue = const Value.absent(),
    this.customerPhone = const Value.absent(),
    this.customerEmail = const Value.absent(),
    this.customerCardNumber = const Value.absent(),
    this.customerPoints = const Value.absent(),
    this.customerScheme = const Value.absent(),
    this.customerMemberNo = const Value.absent(),
    this.training = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.closedAt = const Value.absent(),
    this.syncedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  OrdersCompanion.insert({
    required String id,
    this.status = const Value.absent(),
    this.tableNumber = const Value.absent(),
    this.roomId = const Value.absent(),
    this.clerkPin = const Value.absent(),
    this.heldBy = const Value.absent(),
    this.staffId = const Value.absent(),
    this.staffName = const Value.absent(),
    this.sessionId = const Value.absent(),
    this.customerId = const Value.absent(),
    this.splitFromOrderId = const Value.absent(),
    this.subtotalMinor = const Value.absent(),
    this.manualDiscountMinor = const Value.absent(),
    this.discountMinor = const Value.absent(),
    this.taxMinor = const Value.absent(),
    this.totalMinor = const Value.absent(),
    this.gratuityBp = const Value.absent(),
    this.covers = const Value.absent(),
    this.notes = const Value.absent(),
    this.customerName = const Value.absent(),
    this.customerDiscountType = const Value.absent(),
    this.customerDiscountValue = const Value.absent(),
    this.customerPhone = const Value.absent(),
    this.customerEmail = const Value.absent(),
    this.customerCardNumber = const Value.absent(),
    this.customerPoints = const Value.absent(),
    this.customerScheme = const Value.absent(),
    this.customerMemberNo = const Value.absent(),
    this.training = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.closedAt = const Value.absent(),
    this.syncedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id);
  static Insertable<Order> custom({
    Expression<String>? id,
    Expression<String>? status,
    Expression<int>? tableNumber,
    Expression<int>? roomId,
    Expression<String>? clerkPin,
    Expression<String>? heldBy,
    Expression<int>? staffId,
    Expression<String>? staffName,
    Expression<String>? sessionId,
    Expression<String>? customerId,
    Expression<String>? splitFromOrderId,
    Expression<int>? subtotalMinor,
    Expression<int>? manualDiscountMinor,
    Expression<int>? discountMinor,
    Expression<int>? taxMinor,
    Expression<int>? totalMinor,
    Expression<int>? gratuityBp,
    Expression<int>? covers,
    Expression<String>? notes,
    Expression<String>? customerName,
    Expression<String>? customerDiscountType,
    Expression<int>? customerDiscountValue,
    Expression<String>? customerPhone,
    Expression<String>? customerEmail,
    Expression<String>? customerCardNumber,
    Expression<int>? customerPoints,
    Expression<String>? customerScheme,
    Expression<String>? customerMemberNo,
    Expression<bool>? training,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? closedAt,
    Expression<DateTime>? syncedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (status != null) 'status': status,
      if (tableNumber != null) 'table_number': tableNumber,
      if (roomId != null) 'room_id': roomId,
      if (clerkPin != null) 'clerk_pin': clerkPin,
      if (heldBy != null) 'held_by': heldBy,
      if (staffId != null) 'staff_id': staffId,
      if (staffName != null) 'staff_name': staffName,
      if (sessionId != null) 'session_id': sessionId,
      if (customerId != null) 'customer_id': customerId,
      if (splitFromOrderId != null) 'split_from_order_id': splitFromOrderId,
      if (subtotalMinor != null) 'subtotal_minor': subtotalMinor,
      if (manualDiscountMinor != null)
        'manual_discount_minor': manualDiscountMinor,
      if (discountMinor != null) 'discount_minor': discountMinor,
      if (taxMinor != null) 'tax_minor': taxMinor,
      if (totalMinor != null) 'total_minor': totalMinor,
      if (gratuityBp != null) 'gratuity_bp': gratuityBp,
      if (covers != null) 'covers': covers,
      if (notes != null) 'notes': notes,
      if (customerName != null) 'customer_name': customerName,
      if (customerDiscountType != null)
        'customer_discount_type': customerDiscountType,
      if (customerDiscountValue != null)
        'customer_discount_value': customerDiscountValue,
      if (customerPhone != null) 'customer_phone': customerPhone,
      if (customerEmail != null) 'customer_email': customerEmail,
      if (customerCardNumber != null)
        'customer_card_number': customerCardNumber,
      if (customerPoints != null) 'customer_points': customerPoints,
      if (customerScheme != null) 'customer_scheme': customerScheme,
      if (customerMemberNo != null) 'customer_member_no': customerMemberNo,
      if (training != null) 'training': training,
      if (createdAt != null) 'created_at': createdAt,
      if (closedAt != null) 'closed_at': closedAt,
      if (syncedAt != null) 'synced_at': syncedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  OrdersCompanion copyWith({
    Value<String>? id,
    Value<String>? status,
    Value<int?>? tableNumber,
    Value<int?>? roomId,
    Value<String?>? clerkPin,
    Value<String?>? heldBy,
    Value<int?>? staffId,
    Value<String?>? staffName,
    Value<String?>? sessionId,
    Value<String?>? customerId,
    Value<String?>? splitFromOrderId,
    Value<int>? subtotalMinor,
    Value<int>? manualDiscountMinor,
    Value<int>? discountMinor,
    Value<int>? taxMinor,
    Value<int>? totalMinor,
    Value<int>? gratuityBp,
    Value<int?>? covers,
    Value<String?>? notes,
    Value<String?>? customerName,
    Value<String>? customerDiscountType,
    Value<int>? customerDiscountValue,
    Value<String?>? customerPhone,
    Value<String?>? customerEmail,
    Value<String?>? customerCardNumber,
    Value<int?>? customerPoints,
    Value<String?>? customerScheme,
    Value<String?>? customerMemberNo,
    Value<bool>? training,
    Value<DateTime>? createdAt,
    Value<DateTime?>? closedAt,
    Value<DateTime?>? syncedAt,
    Value<int>? rowid,
  }) {
    return OrdersCompanion(
      id: id ?? this.id,
      status: status ?? this.status,
      tableNumber: tableNumber ?? this.tableNumber,
      roomId: roomId ?? this.roomId,
      clerkPin: clerkPin ?? this.clerkPin,
      heldBy: heldBy ?? this.heldBy,
      staffId: staffId ?? this.staffId,
      staffName: staffName ?? this.staffName,
      sessionId: sessionId ?? this.sessionId,
      customerId: customerId ?? this.customerId,
      splitFromOrderId: splitFromOrderId ?? this.splitFromOrderId,
      subtotalMinor: subtotalMinor ?? this.subtotalMinor,
      manualDiscountMinor: manualDiscountMinor ?? this.manualDiscountMinor,
      discountMinor: discountMinor ?? this.discountMinor,
      taxMinor: taxMinor ?? this.taxMinor,
      totalMinor: totalMinor ?? this.totalMinor,
      gratuityBp: gratuityBp ?? this.gratuityBp,
      covers: covers ?? this.covers,
      notes: notes ?? this.notes,
      customerName: customerName ?? this.customerName,
      customerDiscountType: customerDiscountType ?? this.customerDiscountType,
      customerDiscountValue:
          customerDiscountValue ?? this.customerDiscountValue,
      customerPhone: customerPhone ?? this.customerPhone,
      customerEmail: customerEmail ?? this.customerEmail,
      customerCardNumber: customerCardNumber ?? this.customerCardNumber,
      customerPoints: customerPoints ?? this.customerPoints,
      customerScheme: customerScheme ?? this.customerScheme,
      customerMemberNo: customerMemberNo ?? this.customerMemberNo,
      training: training ?? this.training,
      createdAt: createdAt ?? this.createdAt,
      closedAt: closedAt ?? this.closedAt,
      syncedAt: syncedAt ?? this.syncedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (tableNumber.present) {
      map['table_number'] = Variable<int>(tableNumber.value);
    }
    if (roomId.present) {
      map['room_id'] = Variable<int>(roomId.value);
    }
    if (clerkPin.present) {
      map['clerk_pin'] = Variable<String>(clerkPin.value);
    }
    if (heldBy.present) {
      map['held_by'] = Variable<String>(heldBy.value);
    }
    if (staffId.present) {
      map['staff_id'] = Variable<int>(staffId.value);
    }
    if (staffName.present) {
      map['staff_name'] = Variable<String>(staffName.value);
    }
    if (sessionId.present) {
      map['session_id'] = Variable<String>(sessionId.value);
    }
    if (customerId.present) {
      map['customer_id'] = Variable<String>(customerId.value);
    }
    if (splitFromOrderId.present) {
      map['split_from_order_id'] = Variable<String>(splitFromOrderId.value);
    }
    if (subtotalMinor.present) {
      map['subtotal_minor'] = Variable<int>(subtotalMinor.value);
    }
    if (manualDiscountMinor.present) {
      map['manual_discount_minor'] = Variable<int>(manualDiscountMinor.value);
    }
    if (discountMinor.present) {
      map['discount_minor'] = Variable<int>(discountMinor.value);
    }
    if (taxMinor.present) {
      map['tax_minor'] = Variable<int>(taxMinor.value);
    }
    if (totalMinor.present) {
      map['total_minor'] = Variable<int>(totalMinor.value);
    }
    if (gratuityBp.present) {
      map['gratuity_bp'] = Variable<int>(gratuityBp.value);
    }
    if (covers.present) {
      map['covers'] = Variable<int>(covers.value);
    }
    if (notes.present) {
      map['notes'] = Variable<String>(notes.value);
    }
    if (customerName.present) {
      map['customer_name'] = Variable<String>(customerName.value);
    }
    if (customerDiscountType.present) {
      map['customer_discount_type'] = Variable<String>(
        customerDiscountType.value,
      );
    }
    if (customerDiscountValue.present) {
      map['customer_discount_value'] = Variable<int>(
        customerDiscountValue.value,
      );
    }
    if (customerPhone.present) {
      map['customer_phone'] = Variable<String>(customerPhone.value);
    }
    if (customerEmail.present) {
      map['customer_email'] = Variable<String>(customerEmail.value);
    }
    if (customerCardNumber.present) {
      map['customer_card_number'] = Variable<String>(customerCardNumber.value);
    }
    if (customerPoints.present) {
      map['customer_points'] = Variable<int>(customerPoints.value);
    }
    if (customerScheme.present) {
      map['customer_scheme'] = Variable<String>(customerScheme.value);
    }
    if (customerMemberNo.present) {
      map['customer_member_no'] = Variable<String>(customerMemberNo.value);
    }
    if (training.present) {
      map['training'] = Variable<bool>(training.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (closedAt.present) {
      map['closed_at'] = Variable<DateTime>(closedAt.value);
    }
    if (syncedAt.present) {
      map['synced_at'] = Variable<DateTime>(syncedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('OrdersCompanion(')
          ..write('id: $id, ')
          ..write('status: $status, ')
          ..write('tableNumber: $tableNumber, ')
          ..write('roomId: $roomId, ')
          ..write('clerkPin: $clerkPin, ')
          ..write('heldBy: $heldBy, ')
          ..write('staffId: $staffId, ')
          ..write('staffName: $staffName, ')
          ..write('sessionId: $sessionId, ')
          ..write('customerId: $customerId, ')
          ..write('splitFromOrderId: $splitFromOrderId, ')
          ..write('subtotalMinor: $subtotalMinor, ')
          ..write('manualDiscountMinor: $manualDiscountMinor, ')
          ..write('discountMinor: $discountMinor, ')
          ..write('taxMinor: $taxMinor, ')
          ..write('totalMinor: $totalMinor, ')
          ..write('gratuityBp: $gratuityBp, ')
          ..write('covers: $covers, ')
          ..write('notes: $notes, ')
          ..write('customerName: $customerName, ')
          ..write('customerDiscountType: $customerDiscountType, ')
          ..write('customerDiscountValue: $customerDiscountValue, ')
          ..write('customerPhone: $customerPhone, ')
          ..write('customerEmail: $customerEmail, ')
          ..write('customerCardNumber: $customerCardNumber, ')
          ..write('customerPoints: $customerPoints, ')
          ..write('customerScheme: $customerScheme, ')
          ..write('customerMemberNo: $customerMemberNo, ')
          ..write('training: $training, ')
          ..write('createdAt: $createdAt, ')
          ..write('closedAt: $closedAt, ')
          ..write('syncedAt: $syncedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $OrderLinesTable extends OrderLines
    with TableInfo<$OrderLinesTable, OrderLine> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $OrderLinesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _orderIdMeta = const VerificationMeta(
    'orderId',
  );
  @override
  late final GeneratedColumn<String> orderId = GeneratedColumn<String>(
    'order_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES orders (id)',
    ),
  );
  static const VerificationMeta _pluIdMeta = const VerificationMeta('pluId');
  @override
  late final GeneratedColumn<int> pluId = GeneratedColumn<int>(
    'plu_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _quantityMeta = const VerificationMeta(
    'quantity',
  );
  @override
  late final GeneratedColumn<double> quantity = GeneratedColumn<double>(
    'quantity',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _unitPriceMinorMeta = const VerificationMeta(
    'unitPriceMinor',
  );
  @override
  late final GeneratedColumn<int> unitPriceMinor = GeneratedColumn<int>(
    'unit_price_minor',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _taxPercentageMeta = const VerificationMeta(
    'taxPercentage',
  );
  @override
  late final GeneratedColumn<double> taxPercentage = GeneratedColumn<double>(
    'tax_percentage',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _notesMeta = const VerificationMeta('notes');
  @override
  late final GeneratedColumn<String> notes = GeneratedColumn<String>(
    'notes',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _lineDiscountMinorMeta = const VerificationMeta(
    'lineDiscountMinor',
  );
  @override
  late final GeneratedColumn<int> lineDiscountMinor = GeneratedColumn<int>(
    'line_discount_minor',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _addedByMeta = const VerificationMeta(
    'addedBy',
  );
  @override
  late final GeneratedColumn<String> addedBy = GeneratedColumn<String>(
    'added_by',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _addedAtMeta = const VerificationMeta(
    'addedAt',
  );
  @override
  late final GeneratedColumn<DateTime> addedAt = GeneratedColumn<DateTime>(
    'added_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _parentLineIdMeta = const VerificationMeta(
    'parentLineId',
  );
  @override
  late final GeneratedColumn<String> parentLineId = GeneratedColumn<String>(
    'parent_line_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _kitchenPrintedAtMeta = const VerificationMeta(
    'kitchenPrintedAt',
  );
  @override
  late final GeneratedColumn<DateTime> kitchenPrintedAt =
      GeneratedColumn<DateTime>(
        'kitchen_printed_at',
        aliasedName,
        true,
        type: DriftSqlType.dateTime,
        requiredDuringInsert: false,
      );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    orderId,
    pluId,
    name,
    quantity,
    unitPriceMinor,
    taxPercentage,
    notes,
    lineDiscountMinor,
    addedBy,
    addedAt,
    parentLineId,
    kitchenPrintedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'order_lines';
  @override
  VerificationContext validateIntegrity(
    Insertable<OrderLine> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('order_id')) {
      context.handle(
        _orderIdMeta,
        orderId.isAcceptableOrUnknown(data['order_id']!, _orderIdMeta),
      );
    } else if (isInserting) {
      context.missing(_orderIdMeta);
    }
    if (data.containsKey('plu_id')) {
      context.handle(
        _pluIdMeta,
        pluId.isAcceptableOrUnknown(data['plu_id']!, _pluIdMeta),
      );
    } else if (isInserting) {
      context.missing(_pluIdMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('quantity')) {
      context.handle(
        _quantityMeta,
        quantity.isAcceptableOrUnknown(data['quantity']!, _quantityMeta),
      );
    }
    if (data.containsKey('unit_price_minor')) {
      context.handle(
        _unitPriceMinorMeta,
        unitPriceMinor.isAcceptableOrUnknown(
          data['unit_price_minor']!,
          _unitPriceMinorMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_unitPriceMinorMeta);
    }
    if (data.containsKey('tax_percentage')) {
      context.handle(
        _taxPercentageMeta,
        taxPercentage.isAcceptableOrUnknown(
          data['tax_percentage']!,
          _taxPercentageMeta,
        ),
      );
    }
    if (data.containsKey('notes')) {
      context.handle(
        _notesMeta,
        notes.isAcceptableOrUnknown(data['notes']!, _notesMeta),
      );
    }
    if (data.containsKey('line_discount_minor')) {
      context.handle(
        _lineDiscountMinorMeta,
        lineDiscountMinor.isAcceptableOrUnknown(
          data['line_discount_minor']!,
          _lineDiscountMinorMeta,
        ),
      );
    }
    if (data.containsKey('added_by')) {
      context.handle(
        _addedByMeta,
        addedBy.isAcceptableOrUnknown(data['added_by']!, _addedByMeta),
      );
    }
    if (data.containsKey('added_at')) {
      context.handle(
        _addedAtMeta,
        addedAt.isAcceptableOrUnknown(data['added_at']!, _addedAtMeta),
      );
    }
    if (data.containsKey('parent_line_id')) {
      context.handle(
        _parentLineIdMeta,
        parentLineId.isAcceptableOrUnknown(
          data['parent_line_id']!,
          _parentLineIdMeta,
        ),
      );
    }
    if (data.containsKey('kitchen_printed_at')) {
      context.handle(
        _kitchenPrintedAtMeta,
        kitchenPrintedAt.isAcceptableOrUnknown(
          data['kitchen_printed_at']!,
          _kitchenPrintedAtMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  OrderLine map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return OrderLine(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      orderId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}order_id'],
      )!,
      pluId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}plu_id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      quantity: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}quantity'],
      )!,
      unitPriceMinor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}unit_price_minor'],
      )!,
      taxPercentage: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}tax_percentage'],
      )!,
      notes: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}notes'],
      ),
      lineDiscountMinor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}line_discount_minor'],
      )!,
      addedBy: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}added_by'],
      ),
      addedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}added_at'],
      ),
      parentLineId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}parent_line_id'],
      ),
      kitchenPrintedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}kitchen_printed_at'],
      ),
    );
  }

  @override
  $OrderLinesTable createAlias(String alias) {
    return $OrderLinesTable(attachedDatabase, alias);
  }
}

class OrderLine extends DataClass implements Insertable<OrderLine> {
  final String id;
  final String orderId;
  final int pluId;
  final String name;
  final double quantity;
  final int unitPriceMinor;
  final double taxPercentage;
  final String? notes;

  /// A discount on this single line, keyed in by the clerk, in pence off the
  /// line total. Separate from the order-level discount.
  final int lineDiscountMinor;

  /// Who put this item on the bill, and when.
  ///
  /// A bill parked on a table and added to across a shift has no single author,
  /// so "who rang this up?" cannot be answered at the order level. The check
  /// view groups by these two and prints a `Sam · 19:42` header above each run
  /// of items.
  ///
  /// Nullable: lines already in the database, and any rung up before staff
  /// sign-on was switched on at the venue, simply have no attribution and are
  /// shown without a header.
  final String? addedBy;
  final DateTime? addedAt;

  /// The line this one modifies, or null when it is an item in its own right.
  ///
  /// A modifier chosen on the till — "Dash Coke" under a double gin — is a real
  /// order line with this set, not a note on the parent. That is deliberate,
  /// and it is what makes the rest of the till work unchanged: a modifier that
  /// costs 50p prices itself, carries its own VAT, routes to its own printer if
  /// the venue wants it to, and lands in the Z report as what was actually
  /// sold. Storing the choices as text on the parent would have meant
  /// re-implementing every one of those.
  ///
  /// Nesting is therefore a display concern — the check, the receipt and the
  /// kitchen ticket indent these under their parent — and nothing else has to
  /// know they are different.
  ///
  /// Voiding or removing a parent takes its children with it; see
  /// OrderRepository.
  final String? parentLineId;

  /// When this line was last sent to a kitchen printer, or null if it never
  /// has been.
  ///
  /// This is what stops a table being re-fired every time it is saved. A bill
  /// added to four times across a service would otherwise hand the kitchen the
  /// first course four times, and a kitchen that has learned to ignore
  /// duplicate tickets is a kitchen that will eventually ignore a real one.
  final DateTime? kitchenPrintedAt;
  const OrderLine({
    required this.id,
    required this.orderId,
    required this.pluId,
    required this.name,
    required this.quantity,
    required this.unitPriceMinor,
    required this.taxPercentage,
    this.notes,
    required this.lineDiscountMinor,
    this.addedBy,
    this.addedAt,
    this.parentLineId,
    this.kitchenPrintedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['order_id'] = Variable<String>(orderId);
    map['plu_id'] = Variable<int>(pluId);
    map['name'] = Variable<String>(name);
    map['quantity'] = Variable<double>(quantity);
    map['unit_price_minor'] = Variable<int>(unitPriceMinor);
    map['tax_percentage'] = Variable<double>(taxPercentage);
    if (!nullToAbsent || notes != null) {
      map['notes'] = Variable<String>(notes);
    }
    map['line_discount_minor'] = Variable<int>(lineDiscountMinor);
    if (!nullToAbsent || addedBy != null) {
      map['added_by'] = Variable<String>(addedBy);
    }
    if (!nullToAbsent || addedAt != null) {
      map['added_at'] = Variable<DateTime>(addedAt);
    }
    if (!nullToAbsent || parentLineId != null) {
      map['parent_line_id'] = Variable<String>(parentLineId);
    }
    if (!nullToAbsent || kitchenPrintedAt != null) {
      map['kitchen_printed_at'] = Variable<DateTime>(kitchenPrintedAt);
    }
    return map;
  }

  OrderLinesCompanion toCompanion(bool nullToAbsent) {
    return OrderLinesCompanion(
      id: Value(id),
      orderId: Value(orderId),
      pluId: Value(pluId),
      name: Value(name),
      quantity: Value(quantity),
      unitPriceMinor: Value(unitPriceMinor),
      taxPercentage: Value(taxPercentage),
      notes: notes == null && nullToAbsent
          ? const Value.absent()
          : Value(notes),
      lineDiscountMinor: Value(lineDiscountMinor),
      addedBy: addedBy == null && nullToAbsent
          ? const Value.absent()
          : Value(addedBy),
      addedAt: addedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(addedAt),
      parentLineId: parentLineId == null && nullToAbsent
          ? const Value.absent()
          : Value(parentLineId),
      kitchenPrintedAt: kitchenPrintedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(kitchenPrintedAt),
    );
  }

  factory OrderLine.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return OrderLine(
      id: serializer.fromJson<String>(json['id']),
      orderId: serializer.fromJson<String>(json['orderId']),
      pluId: serializer.fromJson<int>(json['pluId']),
      name: serializer.fromJson<String>(json['name']),
      quantity: serializer.fromJson<double>(json['quantity']),
      unitPriceMinor: serializer.fromJson<int>(json['unitPriceMinor']),
      taxPercentage: serializer.fromJson<double>(json['taxPercentage']),
      notes: serializer.fromJson<String?>(json['notes']),
      lineDiscountMinor: serializer.fromJson<int>(json['lineDiscountMinor']),
      addedBy: serializer.fromJson<String?>(json['addedBy']),
      addedAt: serializer.fromJson<DateTime?>(json['addedAt']),
      parentLineId: serializer.fromJson<String?>(json['parentLineId']),
      kitchenPrintedAt: serializer.fromJson<DateTime?>(
        json['kitchenPrintedAt'],
      ),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'orderId': serializer.toJson<String>(orderId),
      'pluId': serializer.toJson<int>(pluId),
      'name': serializer.toJson<String>(name),
      'quantity': serializer.toJson<double>(quantity),
      'unitPriceMinor': serializer.toJson<int>(unitPriceMinor),
      'taxPercentage': serializer.toJson<double>(taxPercentage),
      'notes': serializer.toJson<String?>(notes),
      'lineDiscountMinor': serializer.toJson<int>(lineDiscountMinor),
      'addedBy': serializer.toJson<String?>(addedBy),
      'addedAt': serializer.toJson<DateTime?>(addedAt),
      'parentLineId': serializer.toJson<String?>(parentLineId),
      'kitchenPrintedAt': serializer.toJson<DateTime?>(kitchenPrintedAt),
    };
  }

  OrderLine copyWith({
    String? id,
    String? orderId,
    int? pluId,
    String? name,
    double? quantity,
    int? unitPriceMinor,
    double? taxPercentage,
    Value<String?> notes = const Value.absent(),
    int? lineDiscountMinor,
    Value<String?> addedBy = const Value.absent(),
    Value<DateTime?> addedAt = const Value.absent(),
    Value<String?> parentLineId = const Value.absent(),
    Value<DateTime?> kitchenPrintedAt = const Value.absent(),
  }) => OrderLine(
    id: id ?? this.id,
    orderId: orderId ?? this.orderId,
    pluId: pluId ?? this.pluId,
    name: name ?? this.name,
    quantity: quantity ?? this.quantity,
    unitPriceMinor: unitPriceMinor ?? this.unitPriceMinor,
    taxPercentage: taxPercentage ?? this.taxPercentage,
    notes: notes.present ? notes.value : this.notes,
    lineDiscountMinor: lineDiscountMinor ?? this.lineDiscountMinor,
    addedBy: addedBy.present ? addedBy.value : this.addedBy,
    addedAt: addedAt.present ? addedAt.value : this.addedAt,
    parentLineId: parentLineId.present ? parentLineId.value : this.parentLineId,
    kitchenPrintedAt: kitchenPrintedAt.present
        ? kitchenPrintedAt.value
        : this.kitchenPrintedAt,
  );
  OrderLine copyWithCompanion(OrderLinesCompanion data) {
    return OrderLine(
      id: data.id.present ? data.id.value : this.id,
      orderId: data.orderId.present ? data.orderId.value : this.orderId,
      pluId: data.pluId.present ? data.pluId.value : this.pluId,
      name: data.name.present ? data.name.value : this.name,
      quantity: data.quantity.present ? data.quantity.value : this.quantity,
      unitPriceMinor: data.unitPriceMinor.present
          ? data.unitPriceMinor.value
          : this.unitPriceMinor,
      taxPercentage: data.taxPercentage.present
          ? data.taxPercentage.value
          : this.taxPercentage,
      notes: data.notes.present ? data.notes.value : this.notes,
      lineDiscountMinor: data.lineDiscountMinor.present
          ? data.lineDiscountMinor.value
          : this.lineDiscountMinor,
      addedBy: data.addedBy.present ? data.addedBy.value : this.addedBy,
      addedAt: data.addedAt.present ? data.addedAt.value : this.addedAt,
      parentLineId: data.parentLineId.present
          ? data.parentLineId.value
          : this.parentLineId,
      kitchenPrintedAt: data.kitchenPrintedAt.present
          ? data.kitchenPrintedAt.value
          : this.kitchenPrintedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('OrderLine(')
          ..write('id: $id, ')
          ..write('orderId: $orderId, ')
          ..write('pluId: $pluId, ')
          ..write('name: $name, ')
          ..write('quantity: $quantity, ')
          ..write('unitPriceMinor: $unitPriceMinor, ')
          ..write('taxPercentage: $taxPercentage, ')
          ..write('notes: $notes, ')
          ..write('lineDiscountMinor: $lineDiscountMinor, ')
          ..write('addedBy: $addedBy, ')
          ..write('addedAt: $addedAt, ')
          ..write('parentLineId: $parentLineId, ')
          ..write('kitchenPrintedAt: $kitchenPrintedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    orderId,
    pluId,
    name,
    quantity,
    unitPriceMinor,
    taxPercentage,
    notes,
    lineDiscountMinor,
    addedBy,
    addedAt,
    parentLineId,
    kitchenPrintedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is OrderLine &&
          other.id == this.id &&
          other.orderId == this.orderId &&
          other.pluId == this.pluId &&
          other.name == this.name &&
          other.quantity == this.quantity &&
          other.unitPriceMinor == this.unitPriceMinor &&
          other.taxPercentage == this.taxPercentage &&
          other.notes == this.notes &&
          other.lineDiscountMinor == this.lineDiscountMinor &&
          other.addedBy == this.addedBy &&
          other.addedAt == this.addedAt &&
          other.parentLineId == this.parentLineId &&
          other.kitchenPrintedAt == this.kitchenPrintedAt);
}

class OrderLinesCompanion extends UpdateCompanion<OrderLine> {
  final Value<String> id;
  final Value<String> orderId;
  final Value<int> pluId;
  final Value<String> name;
  final Value<double> quantity;
  final Value<int> unitPriceMinor;
  final Value<double> taxPercentage;
  final Value<String?> notes;
  final Value<int> lineDiscountMinor;
  final Value<String?> addedBy;
  final Value<DateTime?> addedAt;
  final Value<String?> parentLineId;
  final Value<DateTime?> kitchenPrintedAt;
  final Value<int> rowid;
  const OrderLinesCompanion({
    this.id = const Value.absent(),
    this.orderId = const Value.absent(),
    this.pluId = const Value.absent(),
    this.name = const Value.absent(),
    this.quantity = const Value.absent(),
    this.unitPriceMinor = const Value.absent(),
    this.taxPercentage = const Value.absent(),
    this.notes = const Value.absent(),
    this.lineDiscountMinor = const Value.absent(),
    this.addedBy = const Value.absent(),
    this.addedAt = const Value.absent(),
    this.parentLineId = const Value.absent(),
    this.kitchenPrintedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  OrderLinesCompanion.insert({
    required String id,
    required String orderId,
    required int pluId,
    required String name,
    this.quantity = const Value.absent(),
    required int unitPriceMinor,
    this.taxPercentage = const Value.absent(),
    this.notes = const Value.absent(),
    this.lineDiscountMinor = const Value.absent(),
    this.addedBy = const Value.absent(),
    this.addedAt = const Value.absent(),
    this.parentLineId = const Value.absent(),
    this.kitchenPrintedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       orderId = Value(orderId),
       pluId = Value(pluId),
       name = Value(name),
       unitPriceMinor = Value(unitPriceMinor);
  static Insertable<OrderLine> custom({
    Expression<String>? id,
    Expression<String>? orderId,
    Expression<int>? pluId,
    Expression<String>? name,
    Expression<double>? quantity,
    Expression<int>? unitPriceMinor,
    Expression<double>? taxPercentage,
    Expression<String>? notes,
    Expression<int>? lineDiscountMinor,
    Expression<String>? addedBy,
    Expression<DateTime>? addedAt,
    Expression<String>? parentLineId,
    Expression<DateTime>? kitchenPrintedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (orderId != null) 'order_id': orderId,
      if (pluId != null) 'plu_id': pluId,
      if (name != null) 'name': name,
      if (quantity != null) 'quantity': quantity,
      if (unitPriceMinor != null) 'unit_price_minor': unitPriceMinor,
      if (taxPercentage != null) 'tax_percentage': taxPercentage,
      if (notes != null) 'notes': notes,
      if (lineDiscountMinor != null) 'line_discount_minor': lineDiscountMinor,
      if (addedBy != null) 'added_by': addedBy,
      if (addedAt != null) 'added_at': addedAt,
      if (parentLineId != null) 'parent_line_id': parentLineId,
      if (kitchenPrintedAt != null) 'kitchen_printed_at': kitchenPrintedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  OrderLinesCompanion copyWith({
    Value<String>? id,
    Value<String>? orderId,
    Value<int>? pluId,
    Value<String>? name,
    Value<double>? quantity,
    Value<int>? unitPriceMinor,
    Value<double>? taxPercentage,
    Value<String?>? notes,
    Value<int>? lineDiscountMinor,
    Value<String?>? addedBy,
    Value<DateTime?>? addedAt,
    Value<String?>? parentLineId,
    Value<DateTime?>? kitchenPrintedAt,
    Value<int>? rowid,
  }) {
    return OrderLinesCompanion(
      id: id ?? this.id,
      orderId: orderId ?? this.orderId,
      pluId: pluId ?? this.pluId,
      name: name ?? this.name,
      quantity: quantity ?? this.quantity,
      unitPriceMinor: unitPriceMinor ?? this.unitPriceMinor,
      taxPercentage: taxPercentage ?? this.taxPercentage,
      notes: notes ?? this.notes,
      lineDiscountMinor: lineDiscountMinor ?? this.lineDiscountMinor,
      addedBy: addedBy ?? this.addedBy,
      addedAt: addedAt ?? this.addedAt,
      parentLineId: parentLineId ?? this.parentLineId,
      kitchenPrintedAt: kitchenPrintedAt ?? this.kitchenPrintedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (orderId.present) {
      map['order_id'] = Variable<String>(orderId.value);
    }
    if (pluId.present) {
      map['plu_id'] = Variable<int>(pluId.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (quantity.present) {
      map['quantity'] = Variable<double>(quantity.value);
    }
    if (unitPriceMinor.present) {
      map['unit_price_minor'] = Variable<int>(unitPriceMinor.value);
    }
    if (taxPercentage.present) {
      map['tax_percentage'] = Variable<double>(taxPercentage.value);
    }
    if (notes.present) {
      map['notes'] = Variable<String>(notes.value);
    }
    if (lineDiscountMinor.present) {
      map['line_discount_minor'] = Variable<int>(lineDiscountMinor.value);
    }
    if (addedBy.present) {
      map['added_by'] = Variable<String>(addedBy.value);
    }
    if (addedAt.present) {
      map['added_at'] = Variable<DateTime>(addedAt.value);
    }
    if (parentLineId.present) {
      map['parent_line_id'] = Variable<String>(parentLineId.value);
    }
    if (kitchenPrintedAt.present) {
      map['kitchen_printed_at'] = Variable<DateTime>(kitchenPrintedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('OrderLinesCompanion(')
          ..write('id: $id, ')
          ..write('orderId: $orderId, ')
          ..write('pluId: $pluId, ')
          ..write('name: $name, ')
          ..write('quantity: $quantity, ')
          ..write('unitPriceMinor: $unitPriceMinor, ')
          ..write('taxPercentage: $taxPercentage, ')
          ..write('notes: $notes, ')
          ..write('lineDiscountMinor: $lineDiscountMinor, ')
          ..write('addedBy: $addedBy, ')
          ..write('addedAt: $addedAt, ')
          ..write('parentLineId: $parentLineId, ')
          ..write('kitchenPrintedAt: $kitchenPrintedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $PaymentsTable extends Payments with TableInfo<$PaymentsTable, Payment> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PaymentsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _orderIdMeta = const VerificationMeta(
    'orderId',
  );
  @override
  late final GeneratedColumn<String> orderId = GeneratedColumn<String>(
    'order_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES orders (id)',
    ),
  );
  static const VerificationMeta _methodMeta = const VerificationMeta('method');
  @override
  late final GeneratedColumn<String> method = GeneratedColumn<String>(
    'method',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _amountMinorMeta = const VerificationMeta(
    'amountMinor',
  );
  @override
  late final GeneratedColumn<int> amountMinor = GeneratedColumn<int>(
    'amount_minor',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _takenAtMeta = const VerificationMeta(
    'takenAt',
  );
  @override
  late final GeneratedColumn<DateTime> takenAt = GeneratedColumn<DateTime>(
    'taken_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  static const VerificationMeta _cashBreakdownMeta = const VerificationMeta(
    'cashBreakdown',
  );
  @override
  late final GeneratedColumn<String> cashBreakdown = GeneratedColumn<String>(
    'cash_breakdown',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _referenceMeta = const VerificationMeta(
    'reference',
  );
  @override
  late final GeneratedColumn<String> reference = GeneratedColumn<String>(
    'reference',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _cashbackMinorMeta = const VerificationMeta(
    'cashbackMinor',
  );
  @override
  late final GeneratedColumn<int> cashbackMinor = GeneratedColumn<int>(
    'cashback_minor',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _gratuityMinorMeta = const VerificationMeta(
    'gratuityMinor',
  );
  @override
  late final GeneratedColumn<int> gratuityMinor = GeneratedColumn<int>(
    'gratuity_minor',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _entryModeMeta = const VerificationMeta(
    'entryMode',
  );
  @override
  late final GeneratedColumn<String> entryMode = GeneratedColumn<String>(
    'entry_mode',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _lineIdsMeta = const VerificationMeta(
    'lineIds',
  );
  @override
  late final GeneratedColumn<String> lineIds = GeneratedColumn<String>(
    'line_ids',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    orderId,
    method,
    amountMinor,
    takenAt,
    cashBreakdown,
    reference,
    cashbackMinor,
    gratuityMinor,
    entryMode,
    lineIds,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'payments';
  @override
  VerificationContext validateIntegrity(
    Insertable<Payment> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('order_id')) {
      context.handle(
        _orderIdMeta,
        orderId.isAcceptableOrUnknown(data['order_id']!, _orderIdMeta),
      );
    } else if (isInserting) {
      context.missing(_orderIdMeta);
    }
    if (data.containsKey('method')) {
      context.handle(
        _methodMeta,
        method.isAcceptableOrUnknown(data['method']!, _methodMeta),
      );
    } else if (isInserting) {
      context.missing(_methodMeta);
    }
    if (data.containsKey('amount_minor')) {
      context.handle(
        _amountMinorMeta,
        amountMinor.isAcceptableOrUnknown(
          data['amount_minor']!,
          _amountMinorMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_amountMinorMeta);
    }
    if (data.containsKey('taken_at')) {
      context.handle(
        _takenAtMeta,
        takenAt.isAcceptableOrUnknown(data['taken_at']!, _takenAtMeta),
      );
    }
    if (data.containsKey('cash_breakdown')) {
      context.handle(
        _cashBreakdownMeta,
        cashBreakdown.isAcceptableOrUnknown(
          data['cash_breakdown']!,
          _cashBreakdownMeta,
        ),
      );
    }
    if (data.containsKey('reference')) {
      context.handle(
        _referenceMeta,
        reference.isAcceptableOrUnknown(data['reference']!, _referenceMeta),
      );
    }
    if (data.containsKey('cashback_minor')) {
      context.handle(
        _cashbackMinorMeta,
        cashbackMinor.isAcceptableOrUnknown(
          data['cashback_minor']!,
          _cashbackMinorMeta,
        ),
      );
    }
    if (data.containsKey('gratuity_minor')) {
      context.handle(
        _gratuityMinorMeta,
        gratuityMinor.isAcceptableOrUnknown(
          data['gratuity_minor']!,
          _gratuityMinorMeta,
        ),
      );
    }
    if (data.containsKey('entry_mode')) {
      context.handle(
        _entryModeMeta,
        entryMode.isAcceptableOrUnknown(data['entry_mode']!, _entryModeMeta),
      );
    }
    if (data.containsKey('line_ids')) {
      context.handle(
        _lineIdsMeta,
        lineIds.isAcceptableOrUnknown(data['line_ids']!, _lineIdsMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Payment map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Payment(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      orderId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}order_id'],
      )!,
      method: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}method'],
      )!,
      amountMinor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}amount_minor'],
      )!,
      takenAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}taken_at'],
      )!,
      cashBreakdown: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}cash_breakdown'],
      ),
      reference: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}reference'],
      ),
      cashbackMinor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}cashback_minor'],
      )!,
      gratuityMinor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}gratuity_minor'],
      )!,
      entryMode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}entry_mode'],
      ),
      lineIds: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}line_ids'],
      ),
    );
  }

  @override
  $PaymentsTable createAlias(String alias) {
    return $PaymentsTable(attachedDatabase, alias);
  }
}

class Payment extends DataClass implements Insertable<Payment> {
  final String id;
  final String orderId;

  /// cash | card | voucher
  final String method;
  final int amountMinor;
  final DateTime takenAt;

  /// The notes and coins actually handed over, when the clerk counted them in
  /// on the cash keys — e.g. `2000x2,500x1` for two twenties and a five.
  ///
  /// Kept as a compact string rather than a related table: it is written once,
  /// read back only to reprint the same receipt, and never queried across
  /// sales. Null for card, and for cash simply keyed as an amount.
  final String? cashBreakdown;

  /// The acquirer's own id for this payment — Dojo's `paymentIntentId`.
  ///
  /// Without it a card sale cannot be tied back to the acquirer at all: no
  /// matched refund, no way for a Dojo webhook to find the sale it is talking
  /// about, and nothing to quote when a customer disputes a charge. Null for
  /// cash and for anything taken on a platform that does not issue one.
  final String? reference;

  /// Cashback handed over with this payment, in pence. The card machine adds
  /// it on top of the sale and the drawer is short by it; since 1.8.0.0 it is
  /// kept here and sent up, so the back office's Cashback report has it.
  final int cashbackMinor;

  /// The tip inside [amountMinor], so the takings report can separate what the
  /// business earned from what belongs to the staff.
  final int gratuityMinor;

  /// How the card was captured: `terminal` | `manual` | `hosted` | `native`.
  ///
  /// A keyed card carries different interchange and different liability from
  /// one dipped in a reader, so the two must not be reported as the same thing.
  /// Null for cash.
  final String? entryMode;

  /// The bill's lines this payment paid for, comma-separated, when it was one
  /// share of a bill split by item (1.16.57). A line divided into units is
  /// named by unit (`<line id>#2`, see split_portions.dart).
  ///
  /// Kept so the split screen, opened again on this bill, here or on another
  /// till, leaves those items out: Pontardawe RFC, 2026-11-23, a Hooker and a
  /// Pint of Lemonade paid for and still offered to split. Null for a payment
  /// that was not for named items (the whole bill, an equal share, an amount).
  final String? lineIds;
  const Payment({
    required this.id,
    required this.orderId,
    required this.method,
    required this.amountMinor,
    required this.takenAt,
    this.cashBreakdown,
    this.reference,
    required this.cashbackMinor,
    required this.gratuityMinor,
    this.entryMode,
    this.lineIds,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['order_id'] = Variable<String>(orderId);
    map['method'] = Variable<String>(method);
    map['amount_minor'] = Variable<int>(amountMinor);
    map['taken_at'] = Variable<DateTime>(takenAt);
    if (!nullToAbsent || cashBreakdown != null) {
      map['cash_breakdown'] = Variable<String>(cashBreakdown);
    }
    if (!nullToAbsent || reference != null) {
      map['reference'] = Variable<String>(reference);
    }
    map['cashback_minor'] = Variable<int>(cashbackMinor);
    map['gratuity_minor'] = Variable<int>(gratuityMinor);
    if (!nullToAbsent || entryMode != null) {
      map['entry_mode'] = Variable<String>(entryMode);
    }
    if (!nullToAbsent || lineIds != null) {
      map['line_ids'] = Variable<String>(lineIds);
    }
    return map;
  }

  PaymentsCompanion toCompanion(bool nullToAbsent) {
    return PaymentsCompanion(
      id: Value(id),
      orderId: Value(orderId),
      method: Value(method),
      amountMinor: Value(amountMinor),
      takenAt: Value(takenAt),
      cashBreakdown: cashBreakdown == null && nullToAbsent
          ? const Value.absent()
          : Value(cashBreakdown),
      reference: reference == null && nullToAbsent
          ? const Value.absent()
          : Value(reference),
      cashbackMinor: Value(cashbackMinor),
      gratuityMinor: Value(gratuityMinor),
      entryMode: entryMode == null && nullToAbsent
          ? const Value.absent()
          : Value(entryMode),
      lineIds: lineIds == null && nullToAbsent
          ? const Value.absent()
          : Value(lineIds),
    );
  }

  factory Payment.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Payment(
      id: serializer.fromJson<String>(json['id']),
      orderId: serializer.fromJson<String>(json['orderId']),
      method: serializer.fromJson<String>(json['method']),
      amountMinor: serializer.fromJson<int>(json['amountMinor']),
      takenAt: serializer.fromJson<DateTime>(json['takenAt']),
      cashBreakdown: serializer.fromJson<String?>(json['cashBreakdown']),
      reference: serializer.fromJson<String?>(json['reference']),
      cashbackMinor: serializer.fromJson<int>(json['cashbackMinor']),
      gratuityMinor: serializer.fromJson<int>(json['gratuityMinor']),
      entryMode: serializer.fromJson<String?>(json['entryMode']),
      lineIds: serializer.fromJson<String?>(json['lineIds']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'orderId': serializer.toJson<String>(orderId),
      'method': serializer.toJson<String>(method),
      'amountMinor': serializer.toJson<int>(amountMinor),
      'takenAt': serializer.toJson<DateTime>(takenAt),
      'cashBreakdown': serializer.toJson<String?>(cashBreakdown),
      'reference': serializer.toJson<String?>(reference),
      'cashbackMinor': serializer.toJson<int>(cashbackMinor),
      'gratuityMinor': serializer.toJson<int>(gratuityMinor),
      'entryMode': serializer.toJson<String?>(entryMode),
      'lineIds': serializer.toJson<String?>(lineIds),
    };
  }

  Payment copyWith({
    String? id,
    String? orderId,
    String? method,
    int? amountMinor,
    DateTime? takenAt,
    Value<String?> cashBreakdown = const Value.absent(),
    Value<String?> reference = const Value.absent(),
    int? cashbackMinor,
    int? gratuityMinor,
    Value<String?> entryMode = const Value.absent(),
    Value<String?> lineIds = const Value.absent(),
  }) => Payment(
    id: id ?? this.id,
    orderId: orderId ?? this.orderId,
    method: method ?? this.method,
    amountMinor: amountMinor ?? this.amountMinor,
    takenAt: takenAt ?? this.takenAt,
    cashBreakdown: cashBreakdown.present
        ? cashBreakdown.value
        : this.cashBreakdown,
    reference: reference.present ? reference.value : this.reference,
    cashbackMinor: cashbackMinor ?? this.cashbackMinor,
    gratuityMinor: gratuityMinor ?? this.gratuityMinor,
    entryMode: entryMode.present ? entryMode.value : this.entryMode,
    lineIds: lineIds.present ? lineIds.value : this.lineIds,
  );
  Payment copyWithCompanion(PaymentsCompanion data) {
    return Payment(
      id: data.id.present ? data.id.value : this.id,
      orderId: data.orderId.present ? data.orderId.value : this.orderId,
      method: data.method.present ? data.method.value : this.method,
      amountMinor: data.amountMinor.present
          ? data.amountMinor.value
          : this.amountMinor,
      takenAt: data.takenAt.present ? data.takenAt.value : this.takenAt,
      cashBreakdown: data.cashBreakdown.present
          ? data.cashBreakdown.value
          : this.cashBreakdown,
      reference: data.reference.present ? data.reference.value : this.reference,
      cashbackMinor: data.cashbackMinor.present
          ? data.cashbackMinor.value
          : this.cashbackMinor,
      gratuityMinor: data.gratuityMinor.present
          ? data.gratuityMinor.value
          : this.gratuityMinor,
      entryMode: data.entryMode.present ? data.entryMode.value : this.entryMode,
      lineIds: data.lineIds.present ? data.lineIds.value : this.lineIds,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Payment(')
          ..write('id: $id, ')
          ..write('orderId: $orderId, ')
          ..write('method: $method, ')
          ..write('amountMinor: $amountMinor, ')
          ..write('takenAt: $takenAt, ')
          ..write('cashBreakdown: $cashBreakdown, ')
          ..write('reference: $reference, ')
          ..write('cashbackMinor: $cashbackMinor, ')
          ..write('gratuityMinor: $gratuityMinor, ')
          ..write('entryMode: $entryMode, ')
          ..write('lineIds: $lineIds')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    orderId,
    method,
    amountMinor,
    takenAt,
    cashBreakdown,
    reference,
    cashbackMinor,
    gratuityMinor,
    entryMode,
    lineIds,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Payment &&
          other.id == this.id &&
          other.orderId == this.orderId &&
          other.method == this.method &&
          other.amountMinor == this.amountMinor &&
          other.takenAt == this.takenAt &&
          other.cashBreakdown == this.cashBreakdown &&
          other.reference == this.reference &&
          other.cashbackMinor == this.cashbackMinor &&
          other.gratuityMinor == this.gratuityMinor &&
          other.entryMode == this.entryMode &&
          other.lineIds == this.lineIds);
}

class PaymentsCompanion extends UpdateCompanion<Payment> {
  final Value<String> id;
  final Value<String> orderId;
  final Value<String> method;
  final Value<int> amountMinor;
  final Value<DateTime> takenAt;
  final Value<String?> cashBreakdown;
  final Value<String?> reference;
  final Value<int> cashbackMinor;
  final Value<int> gratuityMinor;
  final Value<String?> entryMode;
  final Value<String?> lineIds;
  final Value<int> rowid;
  const PaymentsCompanion({
    this.id = const Value.absent(),
    this.orderId = const Value.absent(),
    this.method = const Value.absent(),
    this.amountMinor = const Value.absent(),
    this.takenAt = const Value.absent(),
    this.cashBreakdown = const Value.absent(),
    this.reference = const Value.absent(),
    this.cashbackMinor = const Value.absent(),
    this.gratuityMinor = const Value.absent(),
    this.entryMode = const Value.absent(),
    this.lineIds = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PaymentsCompanion.insert({
    required String id,
    required String orderId,
    required String method,
    required int amountMinor,
    this.takenAt = const Value.absent(),
    this.cashBreakdown = const Value.absent(),
    this.reference = const Value.absent(),
    this.cashbackMinor = const Value.absent(),
    this.gratuityMinor = const Value.absent(),
    this.entryMode = const Value.absent(),
    this.lineIds = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       orderId = Value(orderId),
       method = Value(method),
       amountMinor = Value(amountMinor);
  static Insertable<Payment> custom({
    Expression<String>? id,
    Expression<String>? orderId,
    Expression<String>? method,
    Expression<int>? amountMinor,
    Expression<DateTime>? takenAt,
    Expression<String>? cashBreakdown,
    Expression<String>? reference,
    Expression<int>? cashbackMinor,
    Expression<int>? gratuityMinor,
    Expression<String>? entryMode,
    Expression<String>? lineIds,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (orderId != null) 'order_id': orderId,
      if (method != null) 'method': method,
      if (amountMinor != null) 'amount_minor': amountMinor,
      if (takenAt != null) 'taken_at': takenAt,
      if (cashBreakdown != null) 'cash_breakdown': cashBreakdown,
      if (reference != null) 'reference': reference,
      if (cashbackMinor != null) 'cashback_minor': cashbackMinor,
      if (gratuityMinor != null) 'gratuity_minor': gratuityMinor,
      if (entryMode != null) 'entry_mode': entryMode,
      if (lineIds != null) 'line_ids': lineIds,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PaymentsCompanion copyWith({
    Value<String>? id,
    Value<String>? orderId,
    Value<String>? method,
    Value<int>? amountMinor,
    Value<DateTime>? takenAt,
    Value<String?>? cashBreakdown,
    Value<String?>? reference,
    Value<int>? cashbackMinor,
    Value<int>? gratuityMinor,
    Value<String?>? entryMode,
    Value<String?>? lineIds,
    Value<int>? rowid,
  }) {
    return PaymentsCompanion(
      id: id ?? this.id,
      orderId: orderId ?? this.orderId,
      method: method ?? this.method,
      amountMinor: amountMinor ?? this.amountMinor,
      takenAt: takenAt ?? this.takenAt,
      cashBreakdown: cashBreakdown ?? this.cashBreakdown,
      reference: reference ?? this.reference,
      cashbackMinor: cashbackMinor ?? this.cashbackMinor,
      gratuityMinor: gratuityMinor ?? this.gratuityMinor,
      entryMode: entryMode ?? this.entryMode,
      lineIds: lineIds ?? this.lineIds,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (orderId.present) {
      map['order_id'] = Variable<String>(orderId.value);
    }
    if (method.present) {
      map['method'] = Variable<String>(method.value);
    }
    if (amountMinor.present) {
      map['amount_minor'] = Variable<int>(amountMinor.value);
    }
    if (takenAt.present) {
      map['taken_at'] = Variable<DateTime>(takenAt.value);
    }
    if (cashBreakdown.present) {
      map['cash_breakdown'] = Variable<String>(cashBreakdown.value);
    }
    if (reference.present) {
      map['reference'] = Variable<String>(reference.value);
    }
    if (cashbackMinor.present) {
      map['cashback_minor'] = Variable<int>(cashbackMinor.value);
    }
    if (gratuityMinor.present) {
      map['gratuity_minor'] = Variable<int>(gratuityMinor.value);
    }
    if (entryMode.present) {
      map['entry_mode'] = Variable<String>(entryMode.value);
    }
    if (lineIds.present) {
      map['line_ids'] = Variable<String>(lineIds.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PaymentsCompanion(')
          ..write('id: $id, ')
          ..write('orderId: $orderId, ')
          ..write('method: $method, ')
          ..write('amountMinor: $amountMinor, ')
          ..write('takenAt: $takenAt, ')
          ..write('cashBreakdown: $cashBreakdown, ')
          ..write('reference: $reference, ')
          ..write('cashbackMinor: $cashbackMinor, ')
          ..write('gratuityMinor: $gratuityMinor, ')
          ..write('entryMode: $entryMode, ')
          ..write('lineIds: $lineIds, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $OutboxEntriesTable extends OutboxEntries
    with TableInfo<$OutboxEntriesTable, OutboxEntry> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $OutboxEntriesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _entityMeta = const VerificationMeta('entity');
  @override
  late final GeneratedColumn<String> entity = GeneratedColumn<String>(
    'entity',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _entityIdMeta = const VerificationMeta(
    'entityId',
  );
  @override
  late final GeneratedColumn<String> entityId = GeneratedColumn<String>(
    'entity_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _payloadMeta = const VerificationMeta(
    'payload',
  );
  @override
  late final GeneratedColumn<String> payload = GeneratedColumn<String>(
    'payload',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _attemptsMeta = const VerificationMeta(
    'attempts',
  );
  @override
  late final GeneratedColumn<int> attempts = GeneratedColumn<int>(
    'attempts',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _lastErrorMeta = const VerificationMeta(
    'lastError',
  );
  @override
  late final GeneratedColumn<String> lastError = GeneratedColumn<String>(
    'last_error',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    entity,
    entityId,
    payload,
    attempts,
    lastError,
    createdAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'outbox_entries';
  @override
  VerificationContext validateIntegrity(
    Insertable<OutboxEntry> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('entity')) {
      context.handle(
        _entityMeta,
        entity.isAcceptableOrUnknown(data['entity']!, _entityMeta),
      );
    } else if (isInserting) {
      context.missing(_entityMeta);
    }
    if (data.containsKey('entity_id')) {
      context.handle(
        _entityIdMeta,
        entityId.isAcceptableOrUnknown(data['entity_id']!, _entityIdMeta),
      );
    } else if (isInserting) {
      context.missing(_entityIdMeta);
    }
    if (data.containsKey('payload')) {
      context.handle(
        _payloadMeta,
        payload.isAcceptableOrUnknown(data['payload']!, _payloadMeta),
      );
    } else if (isInserting) {
      context.missing(_payloadMeta);
    }
    if (data.containsKey('attempts')) {
      context.handle(
        _attemptsMeta,
        attempts.isAcceptableOrUnknown(data['attempts']!, _attemptsMeta),
      );
    }
    if (data.containsKey('last_error')) {
      context.handle(
        _lastErrorMeta,
        lastError.isAcceptableOrUnknown(data['last_error']!, _lastErrorMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  OutboxEntry map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return OutboxEntry(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      entity: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}entity'],
      )!,
      entityId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}entity_id'],
      )!,
      payload: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload'],
      )!,
      attempts: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}attempts'],
      )!,
      lastError: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}last_error'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
    );
  }

  @override
  $OutboxEntriesTable createAlias(String alias) {
    return $OutboxEntriesTable(attachedDatabase, alias);
  }
}

class OutboxEntry extends DataClass implements Insertable<OutboxEntry> {
  final String id;

  /// order | payment
  final String entity;
  final String entityId;
  final String payload;
  final int attempts;
  final String? lastError;
  final DateTime createdAt;
  const OutboxEntry({
    required this.id,
    required this.entity,
    required this.entityId,
    required this.payload,
    required this.attempts,
    this.lastError,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['entity'] = Variable<String>(entity);
    map['entity_id'] = Variable<String>(entityId);
    map['payload'] = Variable<String>(payload);
    map['attempts'] = Variable<int>(attempts);
    if (!nullToAbsent || lastError != null) {
      map['last_error'] = Variable<String>(lastError);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  OutboxEntriesCompanion toCompanion(bool nullToAbsent) {
    return OutboxEntriesCompanion(
      id: Value(id),
      entity: Value(entity),
      entityId: Value(entityId),
      payload: Value(payload),
      attempts: Value(attempts),
      lastError: lastError == null && nullToAbsent
          ? const Value.absent()
          : Value(lastError),
      createdAt: Value(createdAt),
    );
  }

  factory OutboxEntry.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return OutboxEntry(
      id: serializer.fromJson<String>(json['id']),
      entity: serializer.fromJson<String>(json['entity']),
      entityId: serializer.fromJson<String>(json['entityId']),
      payload: serializer.fromJson<String>(json['payload']),
      attempts: serializer.fromJson<int>(json['attempts']),
      lastError: serializer.fromJson<String?>(json['lastError']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'entity': serializer.toJson<String>(entity),
      'entityId': serializer.toJson<String>(entityId),
      'payload': serializer.toJson<String>(payload),
      'attempts': serializer.toJson<int>(attempts),
      'lastError': serializer.toJson<String?>(lastError),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  OutboxEntry copyWith({
    String? id,
    String? entity,
    String? entityId,
    String? payload,
    int? attempts,
    Value<String?> lastError = const Value.absent(),
    DateTime? createdAt,
  }) => OutboxEntry(
    id: id ?? this.id,
    entity: entity ?? this.entity,
    entityId: entityId ?? this.entityId,
    payload: payload ?? this.payload,
    attempts: attempts ?? this.attempts,
    lastError: lastError.present ? lastError.value : this.lastError,
    createdAt: createdAt ?? this.createdAt,
  );
  OutboxEntry copyWithCompanion(OutboxEntriesCompanion data) {
    return OutboxEntry(
      id: data.id.present ? data.id.value : this.id,
      entity: data.entity.present ? data.entity.value : this.entity,
      entityId: data.entityId.present ? data.entityId.value : this.entityId,
      payload: data.payload.present ? data.payload.value : this.payload,
      attempts: data.attempts.present ? data.attempts.value : this.attempts,
      lastError: data.lastError.present ? data.lastError.value : this.lastError,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('OutboxEntry(')
          ..write('id: $id, ')
          ..write('entity: $entity, ')
          ..write('entityId: $entityId, ')
          ..write('payload: $payload, ')
          ..write('attempts: $attempts, ')
          ..write('lastError: $lastError, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    entity,
    entityId,
    payload,
    attempts,
    lastError,
    createdAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is OutboxEntry &&
          other.id == this.id &&
          other.entity == this.entity &&
          other.entityId == this.entityId &&
          other.payload == this.payload &&
          other.attempts == this.attempts &&
          other.lastError == this.lastError &&
          other.createdAt == this.createdAt);
}

class OutboxEntriesCompanion extends UpdateCompanion<OutboxEntry> {
  final Value<String> id;
  final Value<String> entity;
  final Value<String> entityId;
  final Value<String> payload;
  final Value<int> attempts;
  final Value<String?> lastError;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const OutboxEntriesCompanion({
    this.id = const Value.absent(),
    this.entity = const Value.absent(),
    this.entityId = const Value.absent(),
    this.payload = const Value.absent(),
    this.attempts = const Value.absent(),
    this.lastError = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  OutboxEntriesCompanion.insert({
    required String id,
    required String entity,
    required String entityId,
    required String payload,
    this.attempts = const Value.absent(),
    this.lastError = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       entity = Value(entity),
       entityId = Value(entityId),
       payload = Value(payload);
  static Insertable<OutboxEntry> custom({
    Expression<String>? id,
    Expression<String>? entity,
    Expression<String>? entityId,
    Expression<String>? payload,
    Expression<int>? attempts,
    Expression<String>? lastError,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (entity != null) 'entity': entity,
      if (entityId != null) 'entity_id': entityId,
      if (payload != null) 'payload': payload,
      if (attempts != null) 'attempts': attempts,
      if (lastError != null) 'last_error': lastError,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  OutboxEntriesCompanion copyWith({
    Value<String>? id,
    Value<String>? entity,
    Value<String>? entityId,
    Value<String>? payload,
    Value<int>? attempts,
    Value<String?>? lastError,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return OutboxEntriesCompanion(
      id: id ?? this.id,
      entity: entity ?? this.entity,
      entityId: entityId ?? this.entityId,
      payload: payload ?? this.payload,
      attempts: attempts ?? this.attempts,
      lastError: lastError ?? this.lastError,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (entity.present) {
      map['entity'] = Variable<String>(entity.value);
    }
    if (entityId.present) {
      map['entity_id'] = Variable<String>(entityId.value);
    }
    if (payload.present) {
      map['payload'] = Variable<String>(payload.value);
    }
    if (attempts.present) {
      map['attempts'] = Variable<int>(attempts.value);
    }
    if (lastError.present) {
      map['last_error'] = Variable<String>(lastError.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('OutboxEntriesCompanion(')
          ..write('id: $id, ')
          ..write('entity: $entity, ')
          ..write('entityId: $entityId, ')
          ..write('payload: $payload, ')
          ..write('attempts: $attempts, ')
          ..write('lastError: $lastError, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $TillSessionsTable extends TillSessions
    with TableInfo<$TillSessionsTable, TillSession> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $TillSessionsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _openedAtMeta = const VerificationMeta(
    'openedAt',
  );
  @override
  late final GeneratedColumn<DateTime> openedAt = GeneratedColumn<DateTime>(
    'opened_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  static const VerificationMeta _closedAtMeta = const VerificationMeta(
    'closedAt',
  );
  @override
  late final GeneratedColumn<DateTime> closedAt = GeneratedColumn<DateTime>(
    'closed_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _zNumberMeta = const VerificationMeta(
    'zNumber',
  );
  @override
  late final GeneratedColumn<int> zNumber = GeneratedColumn<int>(
    'z_number',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _openingFloatMinorMeta = const VerificationMeta(
    'openingFloatMinor',
  );
  @override
  late final GeneratedColumn<int> openingFloatMinor = GeneratedColumn<int>(
    'opening_float_minor',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    openedAt,
    closedAt,
    zNumber,
    openingFloatMinor,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'till_sessions';
  @override
  VerificationContext validateIntegrity(
    Insertable<TillSession> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('opened_at')) {
      context.handle(
        _openedAtMeta,
        openedAt.isAcceptableOrUnknown(data['opened_at']!, _openedAtMeta),
      );
    }
    if (data.containsKey('closed_at')) {
      context.handle(
        _closedAtMeta,
        closedAt.isAcceptableOrUnknown(data['closed_at']!, _closedAtMeta),
      );
    }
    if (data.containsKey('z_number')) {
      context.handle(
        _zNumberMeta,
        zNumber.isAcceptableOrUnknown(data['z_number']!, _zNumberMeta),
      );
    }
    if (data.containsKey('opening_float_minor')) {
      context.handle(
        _openingFloatMinorMeta,
        openingFloatMinor.isAcceptableOrUnknown(
          data['opening_float_minor']!,
          _openingFloatMinorMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  TillSession map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return TillSession(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      openedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}opened_at'],
      )!,
      closedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}closed_at'],
      ),
      zNumber: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}z_number'],
      ),
      openingFloatMinor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}opening_float_minor'],
      )!,
    );
  }

  @override
  $TillSessionsTable createAlias(String alias) {
    return $TillSessionsTable(attachedDatabase, alias);
  }
}

class TillSession extends DataClass implements Insertable<TillSession> {
  final String id;
  final DateTime openedAt;
  final DateTime? closedAt;

  /// Sequential Z number, assigned when the session is closed.
  final int? zNumber;

  /// Cash counted into the drawer at open.
  final int openingFloatMinor;
  const TillSession({
    required this.id,
    required this.openedAt,
    this.closedAt,
    this.zNumber,
    required this.openingFloatMinor,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['opened_at'] = Variable<DateTime>(openedAt);
    if (!nullToAbsent || closedAt != null) {
      map['closed_at'] = Variable<DateTime>(closedAt);
    }
    if (!nullToAbsent || zNumber != null) {
      map['z_number'] = Variable<int>(zNumber);
    }
    map['opening_float_minor'] = Variable<int>(openingFloatMinor);
    return map;
  }

  TillSessionsCompanion toCompanion(bool nullToAbsent) {
    return TillSessionsCompanion(
      id: Value(id),
      openedAt: Value(openedAt),
      closedAt: closedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(closedAt),
      zNumber: zNumber == null && nullToAbsent
          ? const Value.absent()
          : Value(zNumber),
      openingFloatMinor: Value(openingFloatMinor),
    );
  }

  factory TillSession.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return TillSession(
      id: serializer.fromJson<String>(json['id']),
      openedAt: serializer.fromJson<DateTime>(json['openedAt']),
      closedAt: serializer.fromJson<DateTime?>(json['closedAt']),
      zNumber: serializer.fromJson<int?>(json['zNumber']),
      openingFloatMinor: serializer.fromJson<int>(json['openingFloatMinor']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'openedAt': serializer.toJson<DateTime>(openedAt),
      'closedAt': serializer.toJson<DateTime?>(closedAt),
      'zNumber': serializer.toJson<int?>(zNumber),
      'openingFloatMinor': serializer.toJson<int>(openingFloatMinor),
    };
  }

  TillSession copyWith({
    String? id,
    DateTime? openedAt,
    Value<DateTime?> closedAt = const Value.absent(),
    Value<int?> zNumber = const Value.absent(),
    int? openingFloatMinor,
  }) => TillSession(
    id: id ?? this.id,
    openedAt: openedAt ?? this.openedAt,
    closedAt: closedAt.present ? closedAt.value : this.closedAt,
    zNumber: zNumber.present ? zNumber.value : this.zNumber,
    openingFloatMinor: openingFloatMinor ?? this.openingFloatMinor,
  );
  TillSession copyWithCompanion(TillSessionsCompanion data) {
    return TillSession(
      id: data.id.present ? data.id.value : this.id,
      openedAt: data.openedAt.present ? data.openedAt.value : this.openedAt,
      closedAt: data.closedAt.present ? data.closedAt.value : this.closedAt,
      zNumber: data.zNumber.present ? data.zNumber.value : this.zNumber,
      openingFloatMinor: data.openingFloatMinor.present
          ? data.openingFloatMinor.value
          : this.openingFloatMinor,
    );
  }

  @override
  String toString() {
    return (StringBuffer('TillSession(')
          ..write('id: $id, ')
          ..write('openedAt: $openedAt, ')
          ..write('closedAt: $closedAt, ')
          ..write('zNumber: $zNumber, ')
          ..write('openingFloatMinor: $openingFloatMinor')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, openedAt, closedAt, zNumber, openingFloatMinor);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TillSession &&
          other.id == this.id &&
          other.openedAt == this.openedAt &&
          other.closedAt == this.closedAt &&
          other.zNumber == this.zNumber &&
          other.openingFloatMinor == this.openingFloatMinor);
}

class TillSessionsCompanion extends UpdateCompanion<TillSession> {
  final Value<String> id;
  final Value<DateTime> openedAt;
  final Value<DateTime?> closedAt;
  final Value<int?> zNumber;
  final Value<int> openingFloatMinor;
  final Value<int> rowid;
  const TillSessionsCompanion({
    this.id = const Value.absent(),
    this.openedAt = const Value.absent(),
    this.closedAt = const Value.absent(),
    this.zNumber = const Value.absent(),
    this.openingFloatMinor = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  TillSessionsCompanion.insert({
    required String id,
    this.openedAt = const Value.absent(),
    this.closedAt = const Value.absent(),
    this.zNumber = const Value.absent(),
    this.openingFloatMinor = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id);
  static Insertable<TillSession> custom({
    Expression<String>? id,
    Expression<DateTime>? openedAt,
    Expression<DateTime>? closedAt,
    Expression<int>? zNumber,
    Expression<int>? openingFloatMinor,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (openedAt != null) 'opened_at': openedAt,
      if (closedAt != null) 'closed_at': closedAt,
      if (zNumber != null) 'z_number': zNumber,
      if (openingFloatMinor != null) 'opening_float_minor': openingFloatMinor,
      if (rowid != null) 'rowid': rowid,
    });
  }

  TillSessionsCompanion copyWith({
    Value<String>? id,
    Value<DateTime>? openedAt,
    Value<DateTime?>? closedAt,
    Value<int?>? zNumber,
    Value<int>? openingFloatMinor,
    Value<int>? rowid,
  }) {
    return TillSessionsCompanion(
      id: id ?? this.id,
      openedAt: openedAt ?? this.openedAt,
      closedAt: closedAt ?? this.closedAt,
      zNumber: zNumber ?? this.zNumber,
      openingFloatMinor: openingFloatMinor ?? this.openingFloatMinor,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (openedAt.present) {
      map['opened_at'] = Variable<DateTime>(openedAt.value);
    }
    if (closedAt.present) {
      map['closed_at'] = Variable<DateTime>(closedAt.value);
    }
    if (zNumber.present) {
      map['z_number'] = Variable<int>(zNumber.value);
    }
    if (openingFloatMinor.present) {
      map['opening_float_minor'] = Variable<int>(openingFloatMinor.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TillSessionsCompanion(')
          ..write('id: $id, ')
          ..write('openedAt: $openedAt, ')
          ..write('closedAt: $closedAt, ')
          ..write('zNumber: $zNumber, ')
          ..write('openingFloatMinor: $openingFloatMinor, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $TillEventsTable extends TillEvents
    with TableInfo<$TillEventsTable, TillEvent> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $TillEventsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sessionIdMeta = const VerificationMeta(
    'sessionId',
  );
  @override
  late final GeneratedColumn<String> sessionId = GeneratedColumn<String>(
    'session_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _amountMinorMeta = const VerificationMeta(
    'amountMinor',
  );
  @override
  late final GeneratedColumn<int> amountMinor = GeneratedColumn<int>(
    'amount_minor',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _noteMeta = const VerificationMeta('note');
  @override
  late final GeneratedColumn<String> note = GeneratedColumn<String>(
    'note',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _staffNameMeta = const VerificationMeta(
    'staffName',
  );
  @override
  late final GeneratedColumn<String> staffName = GeneratedColumn<String>(
    'staff_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _atMeta = const VerificationMeta('at');
  @override
  late final GeneratedColumn<DateTime> at = GeneratedColumn<DateTime>(
    'at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  static const VerificationMeta _reasonMeta = const VerificationMeta('reason');
  @override
  late final GeneratedColumn<String> reason = GeneratedColumn<String>(
    'reason',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _pluIdMeta = const VerificationMeta('pluId');
  @override
  late final GeneratedColumn<int> pluId = GeneratedColumn<int>(
    'plu_id',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _quantityMeta = const VerificationMeta(
    'quantity',
  );
  @override
  late final GeneratedColumn<double> quantity = GeneratedColumn<double>(
    'quantity',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _cashMinorMeta = const VerificationMeta(
    'cashMinor',
  );
  @override
  late final GeneratedColumn<int> cashMinor = GeneratedColumn<int>(
    'cash_minor',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    sessionId,
    kind,
    amountMinor,
    note,
    staffName,
    at,
    reason,
    pluId,
    quantity,
    cashMinor,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'till_events';
  @override
  VerificationContext validateIntegrity(
    Insertable<TillEvent> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('session_id')) {
      context.handle(
        _sessionIdMeta,
        sessionId.isAcceptableOrUnknown(data['session_id']!, _sessionIdMeta),
      );
    } else if (isInserting) {
      context.missing(_sessionIdMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('amount_minor')) {
      context.handle(
        _amountMinorMeta,
        amountMinor.isAcceptableOrUnknown(
          data['amount_minor']!,
          _amountMinorMeta,
        ),
      );
    }
    if (data.containsKey('note')) {
      context.handle(
        _noteMeta,
        note.isAcceptableOrUnknown(data['note']!, _noteMeta),
      );
    }
    if (data.containsKey('staff_name')) {
      context.handle(
        _staffNameMeta,
        staffName.isAcceptableOrUnknown(data['staff_name']!, _staffNameMeta),
      );
    }
    if (data.containsKey('at')) {
      context.handle(_atMeta, at.isAcceptableOrUnknown(data['at']!, _atMeta));
    }
    if (data.containsKey('reason')) {
      context.handle(
        _reasonMeta,
        reason.isAcceptableOrUnknown(data['reason']!, _reasonMeta),
      );
    }
    if (data.containsKey('plu_id')) {
      context.handle(
        _pluIdMeta,
        pluId.isAcceptableOrUnknown(data['plu_id']!, _pluIdMeta),
      );
    }
    if (data.containsKey('quantity')) {
      context.handle(
        _quantityMeta,
        quantity.isAcceptableOrUnknown(data['quantity']!, _quantityMeta),
      );
    }
    if (data.containsKey('cash_minor')) {
      context.handle(
        _cashMinorMeta,
        cashMinor.isAcceptableOrUnknown(data['cash_minor']!, _cashMinorMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  TillEvent map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return TillEvent(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      sessionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}session_id'],
      )!,
      kind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      amountMinor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}amount_minor'],
      )!,
      note: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}note'],
      ),
      staffName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}staff_name'],
      ),
      at: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}at'],
      )!,
      reason: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}reason'],
      ),
      pluId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}plu_id'],
      ),
      quantity: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}quantity'],
      ),
      cashMinor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}cash_minor'],
      )!,
    );
  }

  @override
  $TillEventsTable createAlias(String alias) {
    return $TillEventsTable(attachedDatabase, alias);
  }
}

class TillEvent extends DataClass implements Insertable<TillEvent> {
  final String id;

  /// The trading period this belongs to, so a Z can total its own and no more.
  final String sessionId;

  /// void | no_sale | refund | expense | paid_in | wastage
  final String kind;

  /// What it was worth, in pence. Zero for a no-sale, which has a count and no
  /// value — and that is exactly what the report shows.
  final int amountMinor;

  /// Why, where the clerk was asked. The void reason, typically.
  final String? note;

  /// Who did it. The other half of what makes these lines worth reading.
  final String? staffName;
  final DateTime at;

  /// Why, from the venue's own list, where [note] carries what: "Window
  /// cleaner" is the note on an expense and "Sundries" its reason. Since
  /// 1.8.0.0, when these events started going up to the back office and
  /// being reported on.
  final String? reason;

  /// For a wastage: which product, and how many units. Null for everything
  /// else. The server takes the units off the shelf; the till keeps no count.
  final int? pluId;
  final double? quantity;

  /// For a refund: how much of it was handed back in cash from the drawer, as
  /// opposed to onto a card or a gift card (2026-10-26). The Z takes this off
  /// the cash expected, so a drawer that paid a refund is not called short.
  final int cashMinor;
  const TillEvent({
    required this.id,
    required this.sessionId,
    required this.kind,
    required this.amountMinor,
    this.note,
    this.staffName,
    required this.at,
    this.reason,
    this.pluId,
    this.quantity,
    required this.cashMinor,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['session_id'] = Variable<String>(sessionId);
    map['kind'] = Variable<String>(kind);
    map['amount_minor'] = Variable<int>(amountMinor);
    if (!nullToAbsent || note != null) {
      map['note'] = Variable<String>(note);
    }
    if (!nullToAbsent || staffName != null) {
      map['staff_name'] = Variable<String>(staffName);
    }
    map['at'] = Variable<DateTime>(at);
    if (!nullToAbsent || reason != null) {
      map['reason'] = Variable<String>(reason);
    }
    if (!nullToAbsent || pluId != null) {
      map['plu_id'] = Variable<int>(pluId);
    }
    if (!nullToAbsent || quantity != null) {
      map['quantity'] = Variable<double>(quantity);
    }
    map['cash_minor'] = Variable<int>(cashMinor);
    return map;
  }

  TillEventsCompanion toCompanion(bool nullToAbsent) {
    return TillEventsCompanion(
      id: Value(id),
      sessionId: Value(sessionId),
      kind: Value(kind),
      amountMinor: Value(amountMinor),
      note: note == null && nullToAbsent ? const Value.absent() : Value(note),
      staffName: staffName == null && nullToAbsent
          ? const Value.absent()
          : Value(staffName),
      at: Value(at),
      reason: reason == null && nullToAbsent
          ? const Value.absent()
          : Value(reason),
      pluId: pluId == null && nullToAbsent
          ? const Value.absent()
          : Value(pluId),
      quantity: quantity == null && nullToAbsent
          ? const Value.absent()
          : Value(quantity),
      cashMinor: Value(cashMinor),
    );
  }

  factory TillEvent.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return TillEvent(
      id: serializer.fromJson<String>(json['id']),
      sessionId: serializer.fromJson<String>(json['sessionId']),
      kind: serializer.fromJson<String>(json['kind']),
      amountMinor: serializer.fromJson<int>(json['amountMinor']),
      note: serializer.fromJson<String?>(json['note']),
      staffName: serializer.fromJson<String?>(json['staffName']),
      at: serializer.fromJson<DateTime>(json['at']),
      reason: serializer.fromJson<String?>(json['reason']),
      pluId: serializer.fromJson<int?>(json['pluId']),
      quantity: serializer.fromJson<double?>(json['quantity']),
      cashMinor: serializer.fromJson<int>(json['cashMinor']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'sessionId': serializer.toJson<String>(sessionId),
      'kind': serializer.toJson<String>(kind),
      'amountMinor': serializer.toJson<int>(amountMinor),
      'note': serializer.toJson<String?>(note),
      'staffName': serializer.toJson<String?>(staffName),
      'at': serializer.toJson<DateTime>(at),
      'reason': serializer.toJson<String?>(reason),
      'pluId': serializer.toJson<int?>(pluId),
      'quantity': serializer.toJson<double?>(quantity),
      'cashMinor': serializer.toJson<int>(cashMinor),
    };
  }

  TillEvent copyWith({
    String? id,
    String? sessionId,
    String? kind,
    int? amountMinor,
    Value<String?> note = const Value.absent(),
    Value<String?> staffName = const Value.absent(),
    DateTime? at,
    Value<String?> reason = const Value.absent(),
    Value<int?> pluId = const Value.absent(),
    Value<double?> quantity = const Value.absent(),
    int? cashMinor,
  }) => TillEvent(
    id: id ?? this.id,
    sessionId: sessionId ?? this.sessionId,
    kind: kind ?? this.kind,
    amountMinor: amountMinor ?? this.amountMinor,
    note: note.present ? note.value : this.note,
    staffName: staffName.present ? staffName.value : this.staffName,
    at: at ?? this.at,
    reason: reason.present ? reason.value : this.reason,
    pluId: pluId.present ? pluId.value : this.pluId,
    quantity: quantity.present ? quantity.value : this.quantity,
    cashMinor: cashMinor ?? this.cashMinor,
  );
  TillEvent copyWithCompanion(TillEventsCompanion data) {
    return TillEvent(
      id: data.id.present ? data.id.value : this.id,
      sessionId: data.sessionId.present ? data.sessionId.value : this.sessionId,
      kind: data.kind.present ? data.kind.value : this.kind,
      amountMinor: data.amountMinor.present
          ? data.amountMinor.value
          : this.amountMinor,
      note: data.note.present ? data.note.value : this.note,
      staffName: data.staffName.present ? data.staffName.value : this.staffName,
      at: data.at.present ? data.at.value : this.at,
      reason: data.reason.present ? data.reason.value : this.reason,
      pluId: data.pluId.present ? data.pluId.value : this.pluId,
      quantity: data.quantity.present ? data.quantity.value : this.quantity,
      cashMinor: data.cashMinor.present ? data.cashMinor.value : this.cashMinor,
    );
  }

  @override
  String toString() {
    return (StringBuffer('TillEvent(')
          ..write('id: $id, ')
          ..write('sessionId: $sessionId, ')
          ..write('kind: $kind, ')
          ..write('amountMinor: $amountMinor, ')
          ..write('note: $note, ')
          ..write('staffName: $staffName, ')
          ..write('at: $at, ')
          ..write('reason: $reason, ')
          ..write('pluId: $pluId, ')
          ..write('quantity: $quantity, ')
          ..write('cashMinor: $cashMinor')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    sessionId,
    kind,
    amountMinor,
    note,
    staffName,
    at,
    reason,
    pluId,
    quantity,
    cashMinor,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TillEvent &&
          other.id == this.id &&
          other.sessionId == this.sessionId &&
          other.kind == this.kind &&
          other.amountMinor == this.amountMinor &&
          other.note == this.note &&
          other.staffName == this.staffName &&
          other.at == this.at &&
          other.reason == this.reason &&
          other.pluId == this.pluId &&
          other.quantity == this.quantity &&
          other.cashMinor == this.cashMinor);
}

class TillEventsCompanion extends UpdateCompanion<TillEvent> {
  final Value<String> id;
  final Value<String> sessionId;
  final Value<String> kind;
  final Value<int> amountMinor;
  final Value<String?> note;
  final Value<String?> staffName;
  final Value<DateTime> at;
  final Value<String?> reason;
  final Value<int?> pluId;
  final Value<double?> quantity;
  final Value<int> cashMinor;
  final Value<int> rowid;
  const TillEventsCompanion({
    this.id = const Value.absent(),
    this.sessionId = const Value.absent(),
    this.kind = const Value.absent(),
    this.amountMinor = const Value.absent(),
    this.note = const Value.absent(),
    this.staffName = const Value.absent(),
    this.at = const Value.absent(),
    this.reason = const Value.absent(),
    this.pluId = const Value.absent(),
    this.quantity = const Value.absent(),
    this.cashMinor = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  TillEventsCompanion.insert({
    required String id,
    required String sessionId,
    required String kind,
    this.amountMinor = const Value.absent(),
    this.note = const Value.absent(),
    this.staffName = const Value.absent(),
    this.at = const Value.absent(),
    this.reason = const Value.absent(),
    this.pluId = const Value.absent(),
    this.quantity = const Value.absent(),
    this.cashMinor = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       sessionId = Value(sessionId),
       kind = Value(kind);
  static Insertable<TillEvent> custom({
    Expression<String>? id,
    Expression<String>? sessionId,
    Expression<String>? kind,
    Expression<int>? amountMinor,
    Expression<String>? note,
    Expression<String>? staffName,
    Expression<DateTime>? at,
    Expression<String>? reason,
    Expression<int>? pluId,
    Expression<double>? quantity,
    Expression<int>? cashMinor,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (sessionId != null) 'session_id': sessionId,
      if (kind != null) 'kind': kind,
      if (amountMinor != null) 'amount_minor': amountMinor,
      if (note != null) 'note': note,
      if (staffName != null) 'staff_name': staffName,
      if (at != null) 'at': at,
      if (reason != null) 'reason': reason,
      if (pluId != null) 'plu_id': pluId,
      if (quantity != null) 'quantity': quantity,
      if (cashMinor != null) 'cash_minor': cashMinor,
      if (rowid != null) 'rowid': rowid,
    });
  }

  TillEventsCompanion copyWith({
    Value<String>? id,
    Value<String>? sessionId,
    Value<String>? kind,
    Value<int>? amountMinor,
    Value<String?>? note,
    Value<String?>? staffName,
    Value<DateTime>? at,
    Value<String?>? reason,
    Value<int?>? pluId,
    Value<double?>? quantity,
    Value<int>? cashMinor,
    Value<int>? rowid,
  }) {
    return TillEventsCompanion(
      id: id ?? this.id,
      sessionId: sessionId ?? this.sessionId,
      kind: kind ?? this.kind,
      amountMinor: amountMinor ?? this.amountMinor,
      note: note ?? this.note,
      staffName: staffName ?? this.staffName,
      at: at ?? this.at,
      reason: reason ?? this.reason,
      pluId: pluId ?? this.pluId,
      quantity: quantity ?? this.quantity,
      cashMinor: cashMinor ?? this.cashMinor,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (sessionId.present) {
      map['session_id'] = Variable<String>(sessionId.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (amountMinor.present) {
      map['amount_minor'] = Variable<int>(amountMinor.value);
    }
    if (note.present) {
      map['note'] = Variable<String>(note.value);
    }
    if (staffName.present) {
      map['staff_name'] = Variable<String>(staffName.value);
    }
    if (at.present) {
      map['at'] = Variable<DateTime>(at.value);
    }
    if (reason.present) {
      map['reason'] = Variable<String>(reason.value);
    }
    if (pluId.present) {
      map['plu_id'] = Variable<int>(pluId.value);
    }
    if (quantity.present) {
      map['quantity'] = Variable<double>(quantity.value);
    }
    if (cashMinor.present) {
      map['cash_minor'] = Variable<int>(cashMinor.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TillEventsCompanion(')
          ..write('id: $id, ')
          ..write('sessionId: $sessionId, ')
          ..write('kind: $kind, ')
          ..write('amountMinor: $amountMinor, ')
          ..write('note: $note, ')
          ..write('staffName: $staffName, ')
          ..write('at: $at, ')
          ..write('reason: $reason, ')
          ..write('pluId: $pluId, ')
          ..write('quantity: $quantity, ')
          ..write('cashMinor: $cashMinor, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $DiningTablesTable extends DiningTables
    with TableInfo<$DiningTablesTable, DiningTable> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DiningTablesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _numberMeta = const VerificationMeta('number');
  @override
  late final GeneratedColumn<int> number = GeneratedColumn<int>(
    'number',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _labelMeta = const VerificationMeta('label');
  @override
  late final GeneratedColumn<String> label = GeneratedColumn<String>(
    'label',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [number, label];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'dining_tables';
  @override
  VerificationContext validateIntegrity(
    Insertable<DiningTable> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('number')) {
      context.handle(
        _numberMeta,
        number.isAcceptableOrUnknown(data['number']!, _numberMeta),
      );
    }
    if (data.containsKey('label')) {
      context.handle(
        _labelMeta,
        label.isAcceptableOrUnknown(data['label']!, _labelMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {number};
  @override
  DiningTable map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DiningTable(
      number: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}number'],
      )!,
      label: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}label'],
      ),
    );
  }

  @override
  $DiningTablesTable createAlias(String alias) {
    return $DiningTablesTable(attachedDatabase, alias);
  }
}

class DiningTable extends DataClass implements Insertable<DiningTable> {
  final int number;
  final String? label;
  const DiningTable({required this.number, this.label});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['number'] = Variable<int>(number);
    if (!nullToAbsent || label != null) {
      map['label'] = Variable<String>(label);
    }
    return map;
  }

  DiningTablesCompanion toCompanion(bool nullToAbsent) {
    return DiningTablesCompanion(
      number: Value(number),
      label: label == null && nullToAbsent
          ? const Value.absent()
          : Value(label),
    );
  }

  factory DiningTable.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DiningTable(
      number: serializer.fromJson<int>(json['number']),
      label: serializer.fromJson<String?>(json['label']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'number': serializer.toJson<int>(number),
      'label': serializer.toJson<String?>(label),
    };
  }

  DiningTable copyWith({
    int? number,
    Value<String?> label = const Value.absent(),
  }) => DiningTable(
    number: number ?? this.number,
    label: label.present ? label.value : this.label,
  );
  DiningTable copyWithCompanion(DiningTablesCompanion data) {
    return DiningTable(
      number: data.number.present ? data.number.value : this.number,
      label: data.label.present ? data.label.value : this.label,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DiningTable(')
          ..write('number: $number, ')
          ..write('label: $label')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(number, label);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DiningTable &&
          other.number == this.number &&
          other.label == this.label);
}

class DiningTablesCompanion extends UpdateCompanion<DiningTable> {
  final Value<int> number;
  final Value<String?> label;
  const DiningTablesCompanion({
    this.number = const Value.absent(),
    this.label = const Value.absent(),
  });
  DiningTablesCompanion.insert({
    this.number = const Value.absent(),
    this.label = const Value.absent(),
  });
  static Insertable<DiningTable> custom({
    Expression<int>? number,
    Expression<String>? label,
  }) {
    return RawValuesInsertable({
      if (number != null) 'number': number,
      if (label != null) 'label': label,
    });
  }

  DiningTablesCompanion copyWith({Value<int>? number, Value<String?>? label}) {
    return DiningTablesCompanion(
      number: number ?? this.number,
      label: label ?? this.label,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (number.present) {
      map['number'] = Variable<int>(number.value);
    }
    if (label.present) {
      map['label'] = Variable<String>(label.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DiningTablesCompanion(')
          ..write('number: $number, ')
          ..write('label: $label')
          ..write(')'))
        .toString();
  }
}

class $CustomersTable extends Customers
    with TableInfo<$CustomersTable, Customer> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CustomersTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _phoneMeta = const VerificationMeta('phone');
  @override
  late final GeneratedColumn<String> phone = GeneratedColumn<String>(
    'phone',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _emailMeta = const VerificationMeta('email');
  @override
  late final GeneratedColumn<String> email = GeneratedColumn<String>(
    'email',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _cardNumberMeta = const VerificationMeta(
    'cardNumber',
  );
  @override
  late final GeneratedColumn<String> cardNumber = GeneratedColumn<String>(
    'card_number',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _pointsBalanceMeta = const VerificationMeta(
    'pointsBalance',
  );
  @override
  late final GeneratedColumn<int> pointsBalance = GeneratedColumn<int>(
    'points_balance',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _membershipExpiryMeta = const VerificationMeta(
    'membershipExpiry',
  );
  @override
  late final GeneratedColumn<DateTime> membershipExpiry =
      GeneratedColumn<DateTime>(
        'membership_expiry',
        aliasedName,
        true,
        type: DriftSqlType.dateTime,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _syncedAtMeta = const VerificationMeta(
    'syncedAt',
  );
  @override
  late final GeneratedColumn<DateTime> syncedAt = GeneratedColumn<DateTime>(
    'synced_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    name,
    phone,
    email,
    cardNumber,
    pointsBalance,
    membershipExpiry,
    syncedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'customers';
  @override
  VerificationContext validateIntegrity(
    Insertable<Customer> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('phone')) {
      context.handle(
        _phoneMeta,
        phone.isAcceptableOrUnknown(data['phone']!, _phoneMeta),
      );
    }
    if (data.containsKey('email')) {
      context.handle(
        _emailMeta,
        email.isAcceptableOrUnknown(data['email']!, _emailMeta),
      );
    }
    if (data.containsKey('card_number')) {
      context.handle(
        _cardNumberMeta,
        cardNumber.isAcceptableOrUnknown(data['card_number']!, _cardNumberMeta),
      );
    }
    if (data.containsKey('points_balance')) {
      context.handle(
        _pointsBalanceMeta,
        pointsBalance.isAcceptableOrUnknown(
          data['points_balance']!,
          _pointsBalanceMeta,
        ),
      );
    }
    if (data.containsKey('membership_expiry')) {
      context.handle(
        _membershipExpiryMeta,
        membershipExpiry.isAcceptableOrUnknown(
          data['membership_expiry']!,
          _membershipExpiryMeta,
        ),
      );
    }
    if (data.containsKey('synced_at')) {
      context.handle(
        _syncedAtMeta,
        syncedAt.isAcceptableOrUnknown(data['synced_at']!, _syncedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Customer map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Customer(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      phone: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}phone'],
      ),
      email: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}email'],
      ),
      cardNumber: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}card_number'],
      ),
      pointsBalance: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}points_balance'],
      )!,
      membershipExpiry: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}membership_expiry'],
      ),
      syncedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}synced_at'],
      ),
    );
  }

  @override
  $CustomersTable createAlias(String alias) {
    return $CustomersTable(attachedDatabase, alias);
  }
}

class Customer extends DataClass implements Insertable<Customer> {
  final String id;
  final String name;
  final String? phone;
  final String? email;

  /// Card/fob number swiped at the till.
  final String? cardNumber;
  final int pointsBalance;
  final DateTime? membershipExpiry;
  final DateTime? syncedAt;
  const Customer({
    required this.id,
    required this.name,
    this.phone,
    this.email,
    this.cardNumber,
    required this.pointsBalance,
    this.membershipExpiry,
    this.syncedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    if (!nullToAbsent || phone != null) {
      map['phone'] = Variable<String>(phone);
    }
    if (!nullToAbsent || email != null) {
      map['email'] = Variable<String>(email);
    }
    if (!nullToAbsent || cardNumber != null) {
      map['card_number'] = Variable<String>(cardNumber);
    }
    map['points_balance'] = Variable<int>(pointsBalance);
    if (!nullToAbsent || membershipExpiry != null) {
      map['membership_expiry'] = Variable<DateTime>(membershipExpiry);
    }
    if (!nullToAbsent || syncedAt != null) {
      map['synced_at'] = Variable<DateTime>(syncedAt);
    }
    return map;
  }

  CustomersCompanion toCompanion(bool nullToAbsent) {
    return CustomersCompanion(
      id: Value(id),
      name: Value(name),
      phone: phone == null && nullToAbsent
          ? const Value.absent()
          : Value(phone),
      email: email == null && nullToAbsent
          ? const Value.absent()
          : Value(email),
      cardNumber: cardNumber == null && nullToAbsent
          ? const Value.absent()
          : Value(cardNumber),
      pointsBalance: Value(pointsBalance),
      membershipExpiry: membershipExpiry == null && nullToAbsent
          ? const Value.absent()
          : Value(membershipExpiry),
      syncedAt: syncedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(syncedAt),
    );
  }

  factory Customer.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Customer(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      phone: serializer.fromJson<String?>(json['phone']),
      email: serializer.fromJson<String?>(json['email']),
      cardNumber: serializer.fromJson<String?>(json['cardNumber']),
      pointsBalance: serializer.fromJson<int>(json['pointsBalance']),
      membershipExpiry: serializer.fromJson<DateTime?>(
        json['membershipExpiry'],
      ),
      syncedAt: serializer.fromJson<DateTime?>(json['syncedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'phone': serializer.toJson<String?>(phone),
      'email': serializer.toJson<String?>(email),
      'cardNumber': serializer.toJson<String?>(cardNumber),
      'pointsBalance': serializer.toJson<int>(pointsBalance),
      'membershipExpiry': serializer.toJson<DateTime?>(membershipExpiry),
      'syncedAt': serializer.toJson<DateTime?>(syncedAt),
    };
  }

  Customer copyWith({
    String? id,
    String? name,
    Value<String?> phone = const Value.absent(),
    Value<String?> email = const Value.absent(),
    Value<String?> cardNumber = const Value.absent(),
    int? pointsBalance,
    Value<DateTime?> membershipExpiry = const Value.absent(),
    Value<DateTime?> syncedAt = const Value.absent(),
  }) => Customer(
    id: id ?? this.id,
    name: name ?? this.name,
    phone: phone.present ? phone.value : this.phone,
    email: email.present ? email.value : this.email,
    cardNumber: cardNumber.present ? cardNumber.value : this.cardNumber,
    pointsBalance: pointsBalance ?? this.pointsBalance,
    membershipExpiry: membershipExpiry.present
        ? membershipExpiry.value
        : this.membershipExpiry,
    syncedAt: syncedAt.present ? syncedAt.value : this.syncedAt,
  );
  Customer copyWithCompanion(CustomersCompanion data) {
    return Customer(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      phone: data.phone.present ? data.phone.value : this.phone,
      email: data.email.present ? data.email.value : this.email,
      cardNumber: data.cardNumber.present
          ? data.cardNumber.value
          : this.cardNumber,
      pointsBalance: data.pointsBalance.present
          ? data.pointsBalance.value
          : this.pointsBalance,
      membershipExpiry: data.membershipExpiry.present
          ? data.membershipExpiry.value
          : this.membershipExpiry,
      syncedAt: data.syncedAt.present ? data.syncedAt.value : this.syncedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Customer(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('phone: $phone, ')
          ..write('email: $email, ')
          ..write('cardNumber: $cardNumber, ')
          ..write('pointsBalance: $pointsBalance, ')
          ..write('membershipExpiry: $membershipExpiry, ')
          ..write('syncedAt: $syncedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    phone,
    email,
    cardNumber,
    pointsBalance,
    membershipExpiry,
    syncedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Customer &&
          other.id == this.id &&
          other.name == this.name &&
          other.phone == this.phone &&
          other.email == this.email &&
          other.cardNumber == this.cardNumber &&
          other.pointsBalance == this.pointsBalance &&
          other.membershipExpiry == this.membershipExpiry &&
          other.syncedAt == this.syncedAt);
}

class CustomersCompanion extends UpdateCompanion<Customer> {
  final Value<String> id;
  final Value<String> name;
  final Value<String?> phone;
  final Value<String?> email;
  final Value<String?> cardNumber;
  final Value<int> pointsBalance;
  final Value<DateTime?> membershipExpiry;
  final Value<DateTime?> syncedAt;
  final Value<int> rowid;
  const CustomersCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.phone = const Value.absent(),
    this.email = const Value.absent(),
    this.cardNumber = const Value.absent(),
    this.pointsBalance = const Value.absent(),
    this.membershipExpiry = const Value.absent(),
    this.syncedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CustomersCompanion.insert({
    required String id,
    required String name,
    this.phone = const Value.absent(),
    this.email = const Value.absent(),
    this.cardNumber = const Value.absent(),
    this.pointsBalance = const Value.absent(),
    this.membershipExpiry = const Value.absent(),
    this.syncedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name);
  static Insertable<Customer> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? phone,
    Expression<String>? email,
    Expression<String>? cardNumber,
    Expression<int>? pointsBalance,
    Expression<DateTime>? membershipExpiry,
    Expression<DateTime>? syncedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (phone != null) 'phone': phone,
      if (email != null) 'email': email,
      if (cardNumber != null) 'card_number': cardNumber,
      if (pointsBalance != null) 'points_balance': pointsBalance,
      if (membershipExpiry != null) 'membership_expiry': membershipExpiry,
      if (syncedAt != null) 'synced_at': syncedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CustomersCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<String?>? phone,
    Value<String?>? email,
    Value<String?>? cardNumber,
    Value<int>? pointsBalance,
    Value<DateTime?>? membershipExpiry,
    Value<DateTime?>? syncedAt,
    Value<int>? rowid,
  }) {
    return CustomersCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      phone: phone ?? this.phone,
      email: email ?? this.email,
      cardNumber: cardNumber ?? this.cardNumber,
      pointsBalance: pointsBalance ?? this.pointsBalance,
      membershipExpiry: membershipExpiry ?? this.membershipExpiry,
      syncedAt: syncedAt ?? this.syncedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (phone.present) {
      map['phone'] = Variable<String>(phone.value);
    }
    if (email.present) {
      map['email'] = Variable<String>(email.value);
    }
    if (cardNumber.present) {
      map['card_number'] = Variable<String>(cardNumber.value);
    }
    if (pointsBalance.present) {
      map['points_balance'] = Variable<int>(pointsBalance.value);
    }
    if (membershipExpiry.present) {
      map['membership_expiry'] = Variable<DateTime>(membershipExpiry.value);
    }
    if (syncedAt.present) {
      map['synced_at'] = Variable<DateTime>(syncedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CustomersCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('phone: $phone, ')
          ..write('email: $email, ')
          ..write('cardNumber: $cardNumber, ')
          ..write('pointsBalance: $pointsBalance, ')
          ..write('membershipExpiry: $membershipExpiry, ')
          ..write('syncedAt: $syncedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $LoyaltyEntriesTable extends LoyaltyEntries
    with TableInfo<$LoyaltyEntriesTable, LoyaltyEntry> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LoyaltyEntriesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _customerIdMeta = const VerificationMeta(
    'customerId',
  );
  @override
  late final GeneratedColumn<String> customerId = GeneratedColumn<String>(
    'customer_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES customers (id)',
    ),
  );
  static const VerificationMeta _orderIdMeta = const VerificationMeta(
    'orderId',
  );
  @override
  late final GeneratedColumn<String> orderId = GeneratedColumn<String>(
    'order_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _pointsMeta = const VerificationMeta('points');
  @override
  late final GeneratedColumn<int> points = GeneratedColumn<int>(
    'points',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _reasonMeta = const VerificationMeta('reason');
  @override
  late final GeneratedColumn<String> reason = GeneratedColumn<String>(
    'reason',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    customerId,
    orderId,
    points,
    reason,
    createdAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'loyalty_entries';
  @override
  VerificationContext validateIntegrity(
    Insertable<LoyaltyEntry> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('customer_id')) {
      context.handle(
        _customerIdMeta,
        customerId.isAcceptableOrUnknown(data['customer_id']!, _customerIdMeta),
      );
    } else if (isInserting) {
      context.missing(_customerIdMeta);
    }
    if (data.containsKey('order_id')) {
      context.handle(
        _orderIdMeta,
        orderId.isAcceptableOrUnknown(data['order_id']!, _orderIdMeta),
      );
    }
    if (data.containsKey('points')) {
      context.handle(
        _pointsMeta,
        points.isAcceptableOrUnknown(data['points']!, _pointsMeta),
      );
    } else if (isInserting) {
      context.missing(_pointsMeta);
    }
    if (data.containsKey('reason')) {
      context.handle(
        _reasonMeta,
        reason.isAcceptableOrUnknown(data['reason']!, _reasonMeta),
      );
    } else if (isInserting) {
      context.missing(_reasonMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  LoyaltyEntry map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LoyaltyEntry(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      customerId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}customer_id'],
      )!,
      orderId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}order_id'],
      ),
      points: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}points'],
      )!,
      reason: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}reason'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
    );
  }

  @override
  $LoyaltyEntriesTable createAlias(String alias) {
    return $LoyaltyEntriesTable(attachedDatabase, alias);
  }
}

class LoyaltyEntry extends DataClass implements Insertable<LoyaltyEntry> {
  final String id;
  final String customerId;
  final String? orderId;

  /// Positive when earned, negative when redeemed.
  final int points;
  final String reason;
  final DateTime createdAt;
  const LoyaltyEntry({
    required this.id,
    required this.customerId,
    this.orderId,
    required this.points,
    required this.reason,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['customer_id'] = Variable<String>(customerId);
    if (!nullToAbsent || orderId != null) {
      map['order_id'] = Variable<String>(orderId);
    }
    map['points'] = Variable<int>(points);
    map['reason'] = Variable<String>(reason);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  LoyaltyEntriesCompanion toCompanion(bool nullToAbsent) {
    return LoyaltyEntriesCompanion(
      id: Value(id),
      customerId: Value(customerId),
      orderId: orderId == null && nullToAbsent
          ? const Value.absent()
          : Value(orderId),
      points: Value(points),
      reason: Value(reason),
      createdAt: Value(createdAt),
    );
  }

  factory LoyaltyEntry.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LoyaltyEntry(
      id: serializer.fromJson<String>(json['id']),
      customerId: serializer.fromJson<String>(json['customerId']),
      orderId: serializer.fromJson<String?>(json['orderId']),
      points: serializer.fromJson<int>(json['points']),
      reason: serializer.fromJson<String>(json['reason']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'customerId': serializer.toJson<String>(customerId),
      'orderId': serializer.toJson<String?>(orderId),
      'points': serializer.toJson<int>(points),
      'reason': serializer.toJson<String>(reason),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  LoyaltyEntry copyWith({
    String? id,
    String? customerId,
    Value<String?> orderId = const Value.absent(),
    int? points,
    String? reason,
    DateTime? createdAt,
  }) => LoyaltyEntry(
    id: id ?? this.id,
    customerId: customerId ?? this.customerId,
    orderId: orderId.present ? orderId.value : this.orderId,
    points: points ?? this.points,
    reason: reason ?? this.reason,
    createdAt: createdAt ?? this.createdAt,
  );
  LoyaltyEntry copyWithCompanion(LoyaltyEntriesCompanion data) {
    return LoyaltyEntry(
      id: data.id.present ? data.id.value : this.id,
      customerId: data.customerId.present
          ? data.customerId.value
          : this.customerId,
      orderId: data.orderId.present ? data.orderId.value : this.orderId,
      points: data.points.present ? data.points.value : this.points,
      reason: data.reason.present ? data.reason.value : this.reason,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LoyaltyEntry(')
          ..write('id: $id, ')
          ..write('customerId: $customerId, ')
          ..write('orderId: $orderId, ')
          ..write('points: $points, ')
          ..write('reason: $reason, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, customerId, orderId, points, reason, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LoyaltyEntry &&
          other.id == this.id &&
          other.customerId == this.customerId &&
          other.orderId == this.orderId &&
          other.points == this.points &&
          other.reason == this.reason &&
          other.createdAt == this.createdAt);
}

class LoyaltyEntriesCompanion extends UpdateCompanion<LoyaltyEntry> {
  final Value<String> id;
  final Value<String> customerId;
  final Value<String?> orderId;
  final Value<int> points;
  final Value<String> reason;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const LoyaltyEntriesCompanion({
    this.id = const Value.absent(),
    this.customerId = const Value.absent(),
    this.orderId = const Value.absent(),
    this.points = const Value.absent(),
    this.reason = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LoyaltyEntriesCompanion.insert({
    required String id,
    required String customerId,
    this.orderId = const Value.absent(),
    required int points,
    required String reason,
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       customerId = Value(customerId),
       points = Value(points),
       reason = Value(reason);
  static Insertable<LoyaltyEntry> custom({
    Expression<String>? id,
    Expression<String>? customerId,
    Expression<String>? orderId,
    Expression<int>? points,
    Expression<String>? reason,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (customerId != null) 'customer_id': customerId,
      if (orderId != null) 'order_id': orderId,
      if (points != null) 'points': points,
      if (reason != null) 'reason': reason,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LoyaltyEntriesCompanion copyWith({
    Value<String>? id,
    Value<String>? customerId,
    Value<String?>? orderId,
    Value<int>? points,
    Value<String>? reason,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return LoyaltyEntriesCompanion(
      id: id ?? this.id,
      customerId: customerId ?? this.customerId,
      orderId: orderId ?? this.orderId,
      points: points ?? this.points,
      reason: reason ?? this.reason,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (customerId.present) {
      map['customer_id'] = Variable<String>(customerId.value);
    }
    if (orderId.present) {
      map['order_id'] = Variable<String>(orderId.value);
    }
    if (points.present) {
      map['points'] = Variable<int>(points.value);
    }
    if (reason.present) {
      map['reason'] = Variable<String>(reason.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LoyaltyEntriesCompanion(')
          ..write('id: $id, ')
          ..write('customerId: $customerId, ')
          ..write('orderId: $orderId, ')
          ..write('points: $points, ')
          ..write('reason: $reason, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $MixMatchDealsTable extends MixMatchDeals
    with TableInfo<$MixMatchDealsTable, MixMatchDeal> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $MixMatchDealsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _triggerQtyMeta = const VerificationMeta(
    'triggerQty',
  );
  @override
  late final GeneratedColumn<int> triggerQty = GeneratedColumn<int>(
    'trigger_qty',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(2),
  );
  static const VerificationMeta _dealPriceMinorMeta = const VerificationMeta(
    'dealPriceMinor',
  );
  @override
  late final GeneratedColumn<int> dealPriceMinor = GeneratedColumn<int>(
    'deal_price_minor',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _activeMeta = const VerificationMeta('active');
  @override
  late final GeneratedColumn<bool> active = GeneratedColumn<bool>(
    'active',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("active" IN (0, 1))',
    ),
    defaultValue: const Constant(true),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    name,
    triggerQty,
    dealPriceMinor,
    active,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'mix_match_deals';
  @override
  VerificationContext validateIntegrity(
    Insertable<MixMatchDeal> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('trigger_qty')) {
      context.handle(
        _triggerQtyMeta,
        triggerQty.isAcceptableOrUnknown(data['trigger_qty']!, _triggerQtyMeta),
      );
    }
    if (data.containsKey('deal_price_minor')) {
      context.handle(
        _dealPriceMinorMeta,
        dealPriceMinor.isAcceptableOrUnknown(
          data['deal_price_minor']!,
          _dealPriceMinorMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_dealPriceMinorMeta);
    }
    if (data.containsKey('active')) {
      context.handle(
        _activeMeta,
        active.isAcceptableOrUnknown(data['active']!, _activeMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  MixMatchDeal map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return MixMatchDeal(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      triggerQty: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}trigger_qty'],
      )!,
      dealPriceMinor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}deal_price_minor'],
      )!,
      active: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}active'],
      )!,
    );
  }

  @override
  $MixMatchDealsTable createAlias(String alias) {
    return $MixMatchDealsTable(attachedDatabase, alias);
  }
}

class MixMatchDeal extends DataClass implements Insertable<MixMatchDeal> {
  final int id;
  final String name;
  final int triggerQty;
  final int dealPriceMinor;
  final bool active;
  const MixMatchDeal({
    required this.id,
    required this.name,
    required this.triggerQty,
    required this.dealPriceMinor,
    required this.active,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['name'] = Variable<String>(name);
    map['trigger_qty'] = Variable<int>(triggerQty);
    map['deal_price_minor'] = Variable<int>(dealPriceMinor);
    map['active'] = Variable<bool>(active);
    return map;
  }

  MixMatchDealsCompanion toCompanion(bool nullToAbsent) {
    return MixMatchDealsCompanion(
      id: Value(id),
      name: Value(name),
      triggerQty: Value(triggerQty),
      dealPriceMinor: Value(dealPriceMinor),
      active: Value(active),
    );
  }

  factory MixMatchDeal.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return MixMatchDeal(
      id: serializer.fromJson<int>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      triggerQty: serializer.fromJson<int>(json['triggerQty']),
      dealPriceMinor: serializer.fromJson<int>(json['dealPriceMinor']),
      active: serializer.fromJson<bool>(json['active']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'name': serializer.toJson<String>(name),
      'triggerQty': serializer.toJson<int>(triggerQty),
      'dealPriceMinor': serializer.toJson<int>(dealPriceMinor),
      'active': serializer.toJson<bool>(active),
    };
  }

  MixMatchDeal copyWith({
    int? id,
    String? name,
    int? triggerQty,
    int? dealPriceMinor,
    bool? active,
  }) => MixMatchDeal(
    id: id ?? this.id,
    name: name ?? this.name,
    triggerQty: triggerQty ?? this.triggerQty,
    dealPriceMinor: dealPriceMinor ?? this.dealPriceMinor,
    active: active ?? this.active,
  );
  MixMatchDeal copyWithCompanion(MixMatchDealsCompanion data) {
    return MixMatchDeal(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      triggerQty: data.triggerQty.present
          ? data.triggerQty.value
          : this.triggerQty,
      dealPriceMinor: data.dealPriceMinor.present
          ? data.dealPriceMinor.value
          : this.dealPriceMinor,
      active: data.active.present ? data.active.value : this.active,
    );
  }

  @override
  String toString() {
    return (StringBuffer('MixMatchDeal(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('triggerQty: $triggerQty, ')
          ..write('dealPriceMinor: $dealPriceMinor, ')
          ..write('active: $active')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, name, triggerQty, dealPriceMinor, active);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is MixMatchDeal &&
          other.id == this.id &&
          other.name == this.name &&
          other.triggerQty == this.triggerQty &&
          other.dealPriceMinor == this.dealPriceMinor &&
          other.active == this.active);
}

class MixMatchDealsCompanion extends UpdateCompanion<MixMatchDeal> {
  final Value<int> id;
  final Value<String> name;
  final Value<int> triggerQty;
  final Value<int> dealPriceMinor;
  final Value<bool> active;
  const MixMatchDealsCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.triggerQty = const Value.absent(),
    this.dealPriceMinor = const Value.absent(),
    this.active = const Value.absent(),
  });
  MixMatchDealsCompanion.insert({
    this.id = const Value.absent(),
    required String name,
    this.triggerQty = const Value.absent(),
    required int dealPriceMinor,
    this.active = const Value.absent(),
  }) : name = Value(name),
       dealPriceMinor = Value(dealPriceMinor);
  static Insertable<MixMatchDeal> custom({
    Expression<int>? id,
    Expression<String>? name,
    Expression<int>? triggerQty,
    Expression<int>? dealPriceMinor,
    Expression<bool>? active,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (triggerQty != null) 'trigger_qty': triggerQty,
      if (dealPriceMinor != null) 'deal_price_minor': dealPriceMinor,
      if (active != null) 'active': active,
    });
  }

  MixMatchDealsCompanion copyWith({
    Value<int>? id,
    Value<String>? name,
    Value<int>? triggerQty,
    Value<int>? dealPriceMinor,
    Value<bool>? active,
  }) {
    return MixMatchDealsCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      triggerQty: triggerQty ?? this.triggerQty,
      dealPriceMinor: dealPriceMinor ?? this.dealPriceMinor,
      active: active ?? this.active,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (triggerQty.present) {
      map['trigger_qty'] = Variable<int>(triggerQty.value);
    }
    if (dealPriceMinor.present) {
      map['deal_price_minor'] = Variable<int>(dealPriceMinor.value);
    }
    if (active.present) {
      map['active'] = Variable<bool>(active.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MixMatchDealsCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('triggerQty: $triggerQty, ')
          ..write('dealPriceMinor: $dealPriceMinor, ')
          ..write('active: $active')
          ..write(')'))
        .toString();
  }
}

class $MixMatchProductsTable extends MixMatchProducts
    with TableInfo<$MixMatchProductsTable, MixMatchProduct> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $MixMatchProductsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _dealIdMeta = const VerificationMeta('dealId');
  @override
  late final GeneratedColumn<int> dealId = GeneratedColumn<int>(
    'deal_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _pluIdMeta = const VerificationMeta('pluId');
  @override
  late final GeneratedColumn<int> pluId = GeneratedColumn<int>(
    'plu_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [dealId, pluId];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'mix_match_products';
  @override
  VerificationContext validateIntegrity(
    Insertable<MixMatchProduct> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('deal_id')) {
      context.handle(
        _dealIdMeta,
        dealId.isAcceptableOrUnknown(data['deal_id']!, _dealIdMeta),
      );
    } else if (isInserting) {
      context.missing(_dealIdMeta);
    }
    if (data.containsKey('plu_id')) {
      context.handle(
        _pluIdMeta,
        pluId.isAcceptableOrUnknown(data['plu_id']!, _pluIdMeta),
      );
    } else if (isInserting) {
      context.missing(_pluIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {dealId, pluId};
  @override
  MixMatchProduct map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return MixMatchProduct(
      dealId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}deal_id'],
      )!,
      pluId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}plu_id'],
      )!,
    );
  }

  @override
  $MixMatchProductsTable createAlias(String alias) {
    return $MixMatchProductsTable(attachedDatabase, alias);
  }
}

class MixMatchProduct extends DataClass implements Insertable<MixMatchProduct> {
  final int dealId;
  final int pluId;
  const MixMatchProduct({required this.dealId, required this.pluId});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['deal_id'] = Variable<int>(dealId);
    map['plu_id'] = Variable<int>(pluId);
    return map;
  }

  MixMatchProductsCompanion toCompanion(bool nullToAbsent) {
    return MixMatchProductsCompanion(
      dealId: Value(dealId),
      pluId: Value(pluId),
    );
  }

  factory MixMatchProduct.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return MixMatchProduct(
      dealId: serializer.fromJson<int>(json['dealId']),
      pluId: serializer.fromJson<int>(json['pluId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'dealId': serializer.toJson<int>(dealId),
      'pluId': serializer.toJson<int>(pluId),
    };
  }

  MixMatchProduct copyWith({int? dealId, int? pluId}) => MixMatchProduct(
    dealId: dealId ?? this.dealId,
    pluId: pluId ?? this.pluId,
  );
  MixMatchProduct copyWithCompanion(MixMatchProductsCompanion data) {
    return MixMatchProduct(
      dealId: data.dealId.present ? data.dealId.value : this.dealId,
      pluId: data.pluId.present ? data.pluId.value : this.pluId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('MixMatchProduct(')
          ..write('dealId: $dealId, ')
          ..write('pluId: $pluId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(dealId, pluId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is MixMatchProduct &&
          other.dealId == this.dealId &&
          other.pluId == this.pluId);
}

class MixMatchProductsCompanion extends UpdateCompanion<MixMatchProduct> {
  final Value<int> dealId;
  final Value<int> pluId;
  final Value<int> rowid;
  const MixMatchProductsCompanion({
    this.dealId = const Value.absent(),
    this.pluId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  MixMatchProductsCompanion.insert({
    required int dealId,
    required int pluId,
    this.rowid = const Value.absent(),
  }) : dealId = Value(dealId),
       pluId = Value(pluId);
  static Insertable<MixMatchProduct> custom({
    Expression<int>? dealId,
    Expression<int>? pluId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (dealId != null) 'deal_id': dealId,
      if (pluId != null) 'plu_id': pluId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  MixMatchProductsCompanion copyWith({
    Value<int>? dealId,
    Value<int>? pluId,
    Value<int>? rowid,
  }) {
    return MixMatchProductsCompanion(
      dealId: dealId ?? this.dealId,
      pluId: pluId ?? this.pluId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (dealId.present) {
      map['deal_id'] = Variable<int>(dealId.value);
    }
    if (pluId.present) {
      map['plu_id'] = Variable<int>(pluId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MixMatchProductsCompanion(')
          ..write('dealId: $dealId, ')
          ..write('pluId: $pluId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $DepartmentsTable extends Departments
    with TableInfo<$DepartmentsTable, Department> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DepartmentsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _emojiMeta = const VerificationMeta('emoji');
  @override
  late final GeneratedColumn<String> emoji = GeneratedColumn<String>(
    'emoji',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _imageUrlMeta = const VerificationMeta(
    'imageUrl',
  );
  @override
  late final GeneratedColumn<String> imageUrl = GeneratedColumn<String>(
    'image_url',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _buttonColorMeta = const VerificationMeta(
    'buttonColor',
  );
  @override
  late final GeneratedColumn<String> buttonColor = GeneratedColumn<String>(
    'button_color',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _sortOrderMeta = const VerificationMeta(
    'sortOrder',
  );
  @override
  late final GeneratedColumn<int> sortOrder = GeneratedColumn<int>(
    'sort_order',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  @override
  List<GeneratedColumn> get $columns => [
    name,
    emoji,
    imageUrl,
    buttonColor,
    sortOrder,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'departments';
  @override
  VerificationContext validateIntegrity(
    Insertable<Department> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('emoji')) {
      context.handle(
        _emojiMeta,
        emoji.isAcceptableOrUnknown(data['emoji']!, _emojiMeta),
      );
    }
    if (data.containsKey('image_url')) {
      context.handle(
        _imageUrlMeta,
        imageUrl.isAcceptableOrUnknown(data['image_url']!, _imageUrlMeta),
      );
    }
    if (data.containsKey('button_color')) {
      context.handle(
        _buttonColorMeta,
        buttonColor.isAcceptableOrUnknown(
          data['button_color']!,
          _buttonColorMeta,
        ),
      );
    }
    if (data.containsKey('sort_order')) {
      context.handle(
        _sortOrderMeta,
        sortOrder.isAcceptableOrUnknown(data['sort_order']!, _sortOrderMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {name};
  @override
  Department map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Department(
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      emoji: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}emoji'],
      ),
      imageUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}image_url'],
      ),
      buttonColor: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}button_color'],
      ),
      sortOrder: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}sort_order'],
      )!,
    );
  }

  @override
  $DepartmentsTable createAlias(String alias) {
    return $DepartmentsTable(attachedDatabase, alias);
  }
}

class Department extends DataClass implements Insertable<Department> {
  final String name;
  final String? emoji;
  final String? imageUrl;

  /// Overrides the till's built-in per-name colour.
  final String? buttonColor;
  final int sortOrder;
  const Department({
    required this.name,
    this.emoji,
    this.imageUrl,
    this.buttonColor,
    required this.sortOrder,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['name'] = Variable<String>(name);
    if (!nullToAbsent || emoji != null) {
      map['emoji'] = Variable<String>(emoji);
    }
    if (!nullToAbsent || imageUrl != null) {
      map['image_url'] = Variable<String>(imageUrl);
    }
    if (!nullToAbsent || buttonColor != null) {
      map['button_color'] = Variable<String>(buttonColor);
    }
    map['sort_order'] = Variable<int>(sortOrder);
    return map;
  }

  DepartmentsCompanion toCompanion(bool nullToAbsent) {
    return DepartmentsCompanion(
      name: Value(name),
      emoji: emoji == null && nullToAbsent
          ? const Value.absent()
          : Value(emoji),
      imageUrl: imageUrl == null && nullToAbsent
          ? const Value.absent()
          : Value(imageUrl),
      buttonColor: buttonColor == null && nullToAbsent
          ? const Value.absent()
          : Value(buttonColor),
      sortOrder: Value(sortOrder),
    );
  }

  factory Department.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Department(
      name: serializer.fromJson<String>(json['name']),
      emoji: serializer.fromJson<String?>(json['emoji']),
      imageUrl: serializer.fromJson<String?>(json['imageUrl']),
      buttonColor: serializer.fromJson<String?>(json['buttonColor']),
      sortOrder: serializer.fromJson<int>(json['sortOrder']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'name': serializer.toJson<String>(name),
      'emoji': serializer.toJson<String?>(emoji),
      'imageUrl': serializer.toJson<String?>(imageUrl),
      'buttonColor': serializer.toJson<String?>(buttonColor),
      'sortOrder': serializer.toJson<int>(sortOrder),
    };
  }

  Department copyWith({
    String? name,
    Value<String?> emoji = const Value.absent(),
    Value<String?> imageUrl = const Value.absent(),
    Value<String?> buttonColor = const Value.absent(),
    int? sortOrder,
  }) => Department(
    name: name ?? this.name,
    emoji: emoji.present ? emoji.value : this.emoji,
    imageUrl: imageUrl.present ? imageUrl.value : this.imageUrl,
    buttonColor: buttonColor.present ? buttonColor.value : this.buttonColor,
    sortOrder: sortOrder ?? this.sortOrder,
  );
  Department copyWithCompanion(DepartmentsCompanion data) {
    return Department(
      name: data.name.present ? data.name.value : this.name,
      emoji: data.emoji.present ? data.emoji.value : this.emoji,
      imageUrl: data.imageUrl.present ? data.imageUrl.value : this.imageUrl,
      buttonColor: data.buttonColor.present
          ? data.buttonColor.value
          : this.buttonColor,
      sortOrder: data.sortOrder.present ? data.sortOrder.value : this.sortOrder,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Department(')
          ..write('name: $name, ')
          ..write('emoji: $emoji, ')
          ..write('imageUrl: $imageUrl, ')
          ..write('buttonColor: $buttonColor, ')
          ..write('sortOrder: $sortOrder')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(name, emoji, imageUrl, buttonColor, sortOrder);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Department &&
          other.name == this.name &&
          other.emoji == this.emoji &&
          other.imageUrl == this.imageUrl &&
          other.buttonColor == this.buttonColor &&
          other.sortOrder == this.sortOrder);
}

class DepartmentsCompanion extends UpdateCompanion<Department> {
  final Value<String> name;
  final Value<String?> emoji;
  final Value<String?> imageUrl;
  final Value<String?> buttonColor;
  final Value<int> sortOrder;
  final Value<int> rowid;
  const DepartmentsCompanion({
    this.name = const Value.absent(),
    this.emoji = const Value.absent(),
    this.imageUrl = const Value.absent(),
    this.buttonColor = const Value.absent(),
    this.sortOrder = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  DepartmentsCompanion.insert({
    required String name,
    this.emoji = const Value.absent(),
    this.imageUrl = const Value.absent(),
    this.buttonColor = const Value.absent(),
    this.sortOrder = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : name = Value(name);
  static Insertable<Department> custom({
    Expression<String>? name,
    Expression<String>? emoji,
    Expression<String>? imageUrl,
    Expression<String>? buttonColor,
    Expression<int>? sortOrder,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (name != null) 'name': name,
      if (emoji != null) 'emoji': emoji,
      if (imageUrl != null) 'image_url': imageUrl,
      if (buttonColor != null) 'button_color': buttonColor,
      if (sortOrder != null) 'sort_order': sortOrder,
      if (rowid != null) 'rowid': rowid,
    });
  }

  DepartmentsCompanion copyWith({
    Value<String>? name,
    Value<String?>? emoji,
    Value<String?>? imageUrl,
    Value<String?>? buttonColor,
    Value<int>? sortOrder,
    Value<int>? rowid,
  }) {
    return DepartmentsCompanion(
      name: name ?? this.name,
      emoji: emoji ?? this.emoji,
      imageUrl: imageUrl ?? this.imageUrl,
      buttonColor: buttonColor ?? this.buttonColor,
      sortOrder: sortOrder ?? this.sortOrder,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (emoji.present) {
      map['emoji'] = Variable<String>(emoji.value);
    }
    if (imageUrl.present) {
      map['image_url'] = Variable<String>(imageUrl.value);
    }
    if (buttonColor.present) {
      map['button_color'] = Variable<String>(buttonColor.value);
    }
    if (sortOrder.present) {
      map['sort_order'] = Variable<int>(sortOrder.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DepartmentsCompanion(')
          ..write('name: $name, ')
          ..write('emoji: $emoji, ')
          ..write('imageUrl: $imageUrl, ')
          ..write('buttonColor: $buttonColor, ')
          ..write('sortOrder: $sortOrder, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $CashDenominationsTable extends CashDenominations
    with TableInfo<$CashDenominationsTable, CashDenomination> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CashDenominationsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _valueMinorMeta = const VerificationMeta(
    'valueMinor',
  );
  @override
  late final GeneratedColumn<int> valueMinor = GeneratedColumn<int>(
    'value_minor',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _labelMeta = const VerificationMeta('label');
  @override
  late final GeneratedColumn<String> label = GeneratedColumn<String>(
    'label',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _imageUrlMeta = const VerificationMeta(
    'imageUrl',
  );
  @override
  late final GeneratedColumn<String> imageUrl = GeneratedColumn<String>(
    'image_url',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _sortOrderMeta = const VerificationMeta(
    'sortOrder',
  );
  @override
  late final GeneratedColumn<int> sortOrder = GeneratedColumn<int>(
    'sort_order',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  @override
  List<GeneratedColumn> get $columns => [
    valueMinor,
    label,
    imageUrl,
    sortOrder,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'cash_denominations';
  @override
  VerificationContext validateIntegrity(
    Insertable<CashDenomination> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('value_minor')) {
      context.handle(
        _valueMinorMeta,
        valueMinor.isAcceptableOrUnknown(data['value_minor']!, _valueMinorMeta),
      );
    }
    if (data.containsKey('label')) {
      context.handle(
        _labelMeta,
        label.isAcceptableOrUnknown(data['label']!, _labelMeta),
      );
    } else if (isInserting) {
      context.missing(_labelMeta);
    }
    if (data.containsKey('image_url')) {
      context.handle(
        _imageUrlMeta,
        imageUrl.isAcceptableOrUnknown(data['image_url']!, _imageUrlMeta),
      );
    }
    if (data.containsKey('sort_order')) {
      context.handle(
        _sortOrderMeta,
        sortOrder.isAcceptableOrUnknown(data['sort_order']!, _sortOrderMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {valueMinor};
  @override
  CashDenomination map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CashDenomination(
      valueMinor: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}value_minor'],
      )!,
      label: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}label'],
      )!,
      imageUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}image_url'],
      ),
      sortOrder: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}sort_order'],
      )!,
    );
  }

  @override
  $CashDenominationsTable createAlias(String alias) {
    return $CashDenominationsTable(attachedDatabase, alias);
  }
}

class CashDenomination extends DataClass
    implements Insertable<CashDenomination> {
  /// Pence. £20 is 2000; the value doubles as the key, since two keys for the
  /// same amount would only be a way to miscount the drawer.
  final int valueMinor;

  /// What the key says when the picture is missing.
  final String label;

  /// Absolute URL of the note artwork, resolved against the server at sync
  /// time so the widget does not have to know where the server lives.
  final String? imageUrl;
  final int sortOrder;
  const CashDenomination({
    required this.valueMinor,
    required this.label,
    this.imageUrl,
    required this.sortOrder,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['value_minor'] = Variable<int>(valueMinor);
    map['label'] = Variable<String>(label);
    if (!nullToAbsent || imageUrl != null) {
      map['image_url'] = Variable<String>(imageUrl);
    }
    map['sort_order'] = Variable<int>(sortOrder);
    return map;
  }

  CashDenominationsCompanion toCompanion(bool nullToAbsent) {
    return CashDenominationsCompanion(
      valueMinor: Value(valueMinor),
      label: Value(label),
      imageUrl: imageUrl == null && nullToAbsent
          ? const Value.absent()
          : Value(imageUrl),
      sortOrder: Value(sortOrder),
    );
  }

  factory CashDenomination.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CashDenomination(
      valueMinor: serializer.fromJson<int>(json['valueMinor']),
      label: serializer.fromJson<String>(json['label']),
      imageUrl: serializer.fromJson<String?>(json['imageUrl']),
      sortOrder: serializer.fromJson<int>(json['sortOrder']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'valueMinor': serializer.toJson<int>(valueMinor),
      'label': serializer.toJson<String>(label),
      'imageUrl': serializer.toJson<String?>(imageUrl),
      'sortOrder': serializer.toJson<int>(sortOrder),
    };
  }

  CashDenomination copyWith({
    int? valueMinor,
    String? label,
    Value<String?> imageUrl = const Value.absent(),
    int? sortOrder,
  }) => CashDenomination(
    valueMinor: valueMinor ?? this.valueMinor,
    label: label ?? this.label,
    imageUrl: imageUrl.present ? imageUrl.value : this.imageUrl,
    sortOrder: sortOrder ?? this.sortOrder,
  );
  CashDenomination copyWithCompanion(CashDenominationsCompanion data) {
    return CashDenomination(
      valueMinor: data.valueMinor.present
          ? data.valueMinor.value
          : this.valueMinor,
      label: data.label.present ? data.label.value : this.label,
      imageUrl: data.imageUrl.present ? data.imageUrl.value : this.imageUrl,
      sortOrder: data.sortOrder.present ? data.sortOrder.value : this.sortOrder,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CashDenomination(')
          ..write('valueMinor: $valueMinor, ')
          ..write('label: $label, ')
          ..write('imageUrl: $imageUrl, ')
          ..write('sortOrder: $sortOrder')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(valueMinor, label, imageUrl, sortOrder);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CashDenomination &&
          other.valueMinor == this.valueMinor &&
          other.label == this.label &&
          other.imageUrl == this.imageUrl &&
          other.sortOrder == this.sortOrder);
}

class CashDenominationsCompanion extends UpdateCompanion<CashDenomination> {
  final Value<int> valueMinor;
  final Value<String> label;
  final Value<String?> imageUrl;
  final Value<int> sortOrder;
  const CashDenominationsCompanion({
    this.valueMinor = const Value.absent(),
    this.label = const Value.absent(),
    this.imageUrl = const Value.absent(),
    this.sortOrder = const Value.absent(),
  });
  CashDenominationsCompanion.insert({
    this.valueMinor = const Value.absent(),
    required String label,
    this.imageUrl = const Value.absent(),
    this.sortOrder = const Value.absent(),
  }) : label = Value(label);
  static Insertable<CashDenomination> custom({
    Expression<int>? valueMinor,
    Expression<String>? label,
    Expression<String>? imageUrl,
    Expression<int>? sortOrder,
  }) {
    return RawValuesInsertable({
      if (valueMinor != null) 'value_minor': valueMinor,
      if (label != null) 'label': label,
      if (imageUrl != null) 'image_url': imageUrl,
      if (sortOrder != null) 'sort_order': sortOrder,
    });
  }

  CashDenominationsCompanion copyWith({
    Value<int>? valueMinor,
    Value<String>? label,
    Value<String?>? imageUrl,
    Value<int>? sortOrder,
  }) {
    return CashDenominationsCompanion(
      valueMinor: valueMinor ?? this.valueMinor,
      label: label ?? this.label,
      imageUrl: imageUrl ?? this.imageUrl,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (valueMinor.present) {
      map['value_minor'] = Variable<int>(valueMinor.value);
    }
    if (label.present) {
      map['label'] = Variable<String>(label.value);
    }
    if (imageUrl.present) {
      map['image_url'] = Variable<String>(imageUrl.value);
    }
    if (sortOrder.present) {
      map['sort_order'] = Variable<int>(sortOrder.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CashDenominationsCompanion(')
          ..write('valueMinor: $valueMinor, ')
          ..write('label: $label, ')
          ..write('imageUrl: $imageUrl, ')
          ..write('sortOrder: $sortOrder')
          ..write(')'))
        .toString();
  }
}

class $StaffTable extends Staff with TableInfo<$StaffTable, StaffData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $StaffTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _pluidMeta = const VerificationMeta('pluid');
  @override
  late final GeneratedColumn<int> pluid = GeneratedColumn<int>(
    'pluid',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _pinMeta = const VerificationMeta('pin');
  @override
  late final GeneratedColumn<String> pin = GeneratedColumn<String>(
    'pin',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _swipeCardMeta = const VerificationMeta(
    'swipeCard',
  );
  @override
  late final GeneratedColumn<String> swipeCard = GeneratedColumn<String>(
    'swipe_card',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _permissionsMeta = const VerificationMeta(
    'permissions',
  );
  @override
  late final GeneratedColumn<String> permissions = GeneratedColumn<String>(
    'permissions',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _trainingMeta = const VerificationMeta(
    'training',
  );
  @override
  late final GeneratedColumn<bool> training = GeneratedColumn<bool>(
    'training',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("training" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    pluid,
    name,
    pin,
    swipeCard,
    permissions,
    training,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'staff';
  @override
  VerificationContext validateIntegrity(
    Insertable<StaffData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('pluid')) {
      context.handle(
        _pluidMeta,
        pluid.isAcceptableOrUnknown(data['pluid']!, _pluidMeta),
      );
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('pin')) {
      context.handle(
        _pinMeta,
        pin.isAcceptableOrUnknown(data['pin']!, _pinMeta),
      );
    } else if (isInserting) {
      context.missing(_pinMeta);
    }
    if (data.containsKey('swipe_card')) {
      context.handle(
        _swipeCardMeta,
        swipeCard.isAcceptableOrUnknown(data['swipe_card']!, _swipeCardMeta),
      );
    }
    if (data.containsKey('permissions')) {
      context.handle(
        _permissionsMeta,
        permissions.isAcceptableOrUnknown(
          data['permissions']!,
          _permissionsMeta,
        ),
      );
    }
    if (data.containsKey('training')) {
      context.handle(
        _trainingMeta,
        training.isAcceptableOrUnknown(data['training']!, _trainingMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  StaffData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return StaffData(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      pluid: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}pluid'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      pin: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}pin'],
      )!,
      swipeCard: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}swipe_card'],
      )!,
      permissions: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}permissions'],
      )!,
      training: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}training'],
      )!,
    );
  }

  @override
  $StaffTable createAlias(String alias) {
    return $StaffTable(attachedDatabase, alias);
  }
}

class StaffData extends DataClass implements Insertable<StaffData> {
  /// bo_clarks.id from the back office. The stable key a report groups by.
  final int id;

  /// The operator number a venue puts on a rota, not a database key.
  final int pluid;
  final String name;

  /// The PIN as the back office holds it. See the class note above.
  final String pin;

  /// The number on this person's swipe card, or empty where they have none.
  ///
  /// Cached here for exactly the reason the PIN is: signing on has to work with
  /// the broadband down, so the check is an equality against a handful of local
  /// rows and never a round trip. A staff card that only worked online would be
  /// a card that stops working at the one moment nobody can afford it.
  ///
  /// The whole number, prefix included — see `data/swipe_cards.dart`. Empty
  /// rather than nullable, so the match below cannot be satisfied by a person
  /// with no card and a reader that sent nothing.
  final String swipeCard;

  /// The permission group's switches, as JSON, or empty for somebody in no
  /// group.
  ///
  /// Cached here for the reason the PIN and the card are: a manager approving a
  /// void at eight on a Friday cannot wait for the broadband, and a till that
  /// could only check a permission online would start refusing them at the one
  /// moment that matters. See `data/till_permissions.dart`.
  ///
  /// Empty means every key — not none. Every member of staff at every venue
  /// trading today has no group, so an empty column has to keep meaning what it
  /// has always meant.
  final String permissions;

  /// A training account: signing on with it puts the till in training mode.
  ///
  /// Only ever true for a till that asked for training accounts
  /// (`/till/staff?features=training`); an older till is never sent one. False
  /// on every existing row until the next staff pull, which is correct --
  /// nobody is a trainee until the back office says so.
  final bool training;
  const StaffData({
    required this.id,
    required this.pluid,
    required this.name,
    required this.pin,
    required this.swipeCard,
    required this.permissions,
    required this.training,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['pluid'] = Variable<int>(pluid);
    map['name'] = Variable<String>(name);
    map['pin'] = Variable<String>(pin);
    map['swipe_card'] = Variable<String>(swipeCard);
    map['permissions'] = Variable<String>(permissions);
    map['training'] = Variable<bool>(training);
    return map;
  }

  StaffCompanion toCompanion(bool nullToAbsent) {
    return StaffCompanion(
      id: Value(id),
      pluid: Value(pluid),
      name: Value(name),
      pin: Value(pin),
      swipeCard: Value(swipeCard),
      permissions: Value(permissions),
      training: Value(training),
    );
  }

  factory StaffData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return StaffData(
      id: serializer.fromJson<int>(json['id']),
      pluid: serializer.fromJson<int>(json['pluid']),
      name: serializer.fromJson<String>(json['name']),
      pin: serializer.fromJson<String>(json['pin']),
      swipeCard: serializer.fromJson<String>(json['swipeCard']),
      permissions: serializer.fromJson<String>(json['permissions']),
      training: serializer.fromJson<bool>(json['training']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'pluid': serializer.toJson<int>(pluid),
      'name': serializer.toJson<String>(name),
      'pin': serializer.toJson<String>(pin),
      'swipeCard': serializer.toJson<String>(swipeCard),
      'permissions': serializer.toJson<String>(permissions),
      'training': serializer.toJson<bool>(training),
    };
  }

  StaffData copyWith({
    int? id,
    int? pluid,
    String? name,
    String? pin,
    String? swipeCard,
    String? permissions,
    bool? training,
  }) => StaffData(
    id: id ?? this.id,
    pluid: pluid ?? this.pluid,
    name: name ?? this.name,
    pin: pin ?? this.pin,
    swipeCard: swipeCard ?? this.swipeCard,
    permissions: permissions ?? this.permissions,
    training: training ?? this.training,
  );
  StaffData copyWithCompanion(StaffCompanion data) {
    return StaffData(
      id: data.id.present ? data.id.value : this.id,
      pluid: data.pluid.present ? data.pluid.value : this.pluid,
      name: data.name.present ? data.name.value : this.name,
      pin: data.pin.present ? data.pin.value : this.pin,
      swipeCard: data.swipeCard.present ? data.swipeCard.value : this.swipeCard,
      permissions: data.permissions.present
          ? data.permissions.value
          : this.permissions,
      training: data.training.present ? data.training.value : this.training,
    );
  }

  @override
  String toString() {
    return (StringBuffer('StaffData(')
          ..write('id: $id, ')
          ..write('pluid: $pluid, ')
          ..write('name: $name, ')
          ..write('pin: $pin, ')
          ..write('swipeCard: $swipeCard, ')
          ..write('permissions: $permissions, ')
          ..write('training: $training')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, pluid, name, pin, swipeCard, permissions, training);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is StaffData &&
          other.id == this.id &&
          other.pluid == this.pluid &&
          other.name == this.name &&
          other.pin == this.pin &&
          other.swipeCard == this.swipeCard &&
          other.permissions == this.permissions &&
          other.training == this.training);
}

class StaffCompanion extends UpdateCompanion<StaffData> {
  final Value<int> id;
  final Value<int> pluid;
  final Value<String> name;
  final Value<String> pin;
  final Value<String> swipeCard;
  final Value<String> permissions;
  final Value<bool> training;
  const StaffCompanion({
    this.id = const Value.absent(),
    this.pluid = const Value.absent(),
    this.name = const Value.absent(),
    this.pin = const Value.absent(),
    this.swipeCard = const Value.absent(),
    this.permissions = const Value.absent(),
    this.training = const Value.absent(),
  });
  StaffCompanion.insert({
    this.id = const Value.absent(),
    this.pluid = const Value.absent(),
    required String name,
    required String pin,
    this.swipeCard = const Value.absent(),
    this.permissions = const Value.absent(),
    this.training = const Value.absent(),
  }) : name = Value(name),
       pin = Value(pin);
  static Insertable<StaffData> custom({
    Expression<int>? id,
    Expression<int>? pluid,
    Expression<String>? name,
    Expression<String>? pin,
    Expression<String>? swipeCard,
    Expression<String>? permissions,
    Expression<bool>? training,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (pluid != null) 'pluid': pluid,
      if (name != null) 'name': name,
      if (pin != null) 'pin': pin,
      if (swipeCard != null) 'swipe_card': swipeCard,
      if (permissions != null) 'permissions': permissions,
      if (training != null) 'training': training,
    });
  }

  StaffCompanion copyWith({
    Value<int>? id,
    Value<int>? pluid,
    Value<String>? name,
    Value<String>? pin,
    Value<String>? swipeCard,
    Value<String>? permissions,
    Value<bool>? training,
  }) {
    return StaffCompanion(
      id: id ?? this.id,
      pluid: pluid ?? this.pluid,
      name: name ?? this.name,
      pin: pin ?? this.pin,
      swipeCard: swipeCard ?? this.swipeCard,
      permissions: permissions ?? this.permissions,
      training: training ?? this.training,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (pluid.present) {
      map['pluid'] = Variable<int>(pluid.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (pin.present) {
      map['pin'] = Variable<String>(pin.value);
    }
    if (swipeCard.present) {
      map['swipe_card'] = Variable<String>(swipeCard.value);
    }
    if (permissions.present) {
      map['permissions'] = Variable<String>(permissions.value);
    }
    if (training.present) {
      map['training'] = Variable<bool>(training.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('StaffCompanion(')
          ..write('id: $id, ')
          ..write('pluid: $pluid, ')
          ..write('name: $name, ')
          ..write('pin: $pin, ')
          ..write('swipeCard: $swipeCard, ')
          ..write('permissions: $permissions, ')
          ..write('training: $training')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $ProductsTable products = $ProductsTable(this);
  late final $OrdersTable orders = $OrdersTable(this);
  late final $OrderLinesTable orderLines = $OrderLinesTable(this);
  late final $PaymentsTable payments = $PaymentsTable(this);
  late final $OutboxEntriesTable outboxEntries = $OutboxEntriesTable(this);
  late final $TillSessionsTable tillSessions = $TillSessionsTable(this);
  late final $TillEventsTable tillEvents = $TillEventsTable(this);
  late final $DiningTablesTable diningTables = $DiningTablesTable(this);
  late final $CustomersTable customers = $CustomersTable(this);
  late final $LoyaltyEntriesTable loyaltyEntries = $LoyaltyEntriesTable(this);
  late final $MixMatchDealsTable mixMatchDeals = $MixMatchDealsTable(this);
  late final $MixMatchProductsTable mixMatchProducts = $MixMatchProductsTable(
    this,
  );
  late final $DepartmentsTable departments = $DepartmentsTable(this);
  late final $CashDenominationsTable cashDenominations =
      $CashDenominationsTable(this);
  late final $StaffTable staff = $StaffTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    products,
    orders,
    orderLines,
    payments,
    outboxEntries,
    tillSessions,
    tillEvents,
    diningTables,
    customers,
    loyaltyEntries,
    mixMatchDeals,
    mixMatchProducts,
    departments,
    cashDenominations,
    staff,
  ];
}

typedef $$ProductsTableCreateCompanionBuilder =
    ProductsCompanion Function({
      Value<int> pluId,
      required String name,
      Value<String?> departmentName,
      Value<String?> groupName,
      Value<String?> accountingCode,
      required int priceMinor,
      Value<int?> price2Minor,
      Value<int?> price3Minor,
      Value<int?> price4Minor,
      Value<int?> price5Minor,
      Value<int?> price6Minor,
      Value<String?> printCategory,
      Value<int?> printCategoryOrder,
      Value<String?> allergens,
      Value<bool> renewsMembership,
      Value<double> taxPercentage,
      Value<double> stockQuantity,
      Value<int?> buttonPosition,
      Value<String?> buttonColor,
      Value<String?> printerRoutes,
      Value<bool> printToReceipt,
      Value<String?> emoji,
      Value<String?> imageUrl,
      Value<bool> isModifier,
      Value<String?> barcode,
      Value<String?> packName,
      Value<double?> packUnits,
      Value<String?> extras,
    });
typedef $$ProductsTableUpdateCompanionBuilder =
    ProductsCompanion Function({
      Value<int> pluId,
      Value<String> name,
      Value<String?> departmentName,
      Value<String?> groupName,
      Value<String?> accountingCode,
      Value<int> priceMinor,
      Value<int?> price2Minor,
      Value<int?> price3Minor,
      Value<int?> price4Minor,
      Value<int?> price5Minor,
      Value<int?> price6Minor,
      Value<String?> printCategory,
      Value<int?> printCategoryOrder,
      Value<String?> allergens,
      Value<bool> renewsMembership,
      Value<double> taxPercentage,
      Value<double> stockQuantity,
      Value<int?> buttonPosition,
      Value<String?> buttonColor,
      Value<String?> printerRoutes,
      Value<bool> printToReceipt,
      Value<String?> emoji,
      Value<String?> imageUrl,
      Value<bool> isModifier,
      Value<String?> barcode,
      Value<String?> packName,
      Value<double?> packUnits,
      Value<String?> extras,
    });

class $$ProductsTableFilterComposer
    extends Composer<_$AppDatabase, $ProductsTable> {
  $$ProductsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get pluId => $composableBuilder(
    column: $table.pluId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get departmentName => $composableBuilder(
    column: $table.departmentName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get groupName => $composableBuilder(
    column: $table.groupName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get accountingCode => $composableBuilder(
    column: $table.accountingCode,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get priceMinor => $composableBuilder(
    column: $table.priceMinor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get price2Minor => $composableBuilder(
    column: $table.price2Minor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get price3Minor => $composableBuilder(
    column: $table.price3Minor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get price4Minor => $composableBuilder(
    column: $table.price4Minor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get price5Minor => $composableBuilder(
    column: $table.price5Minor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get price6Minor => $composableBuilder(
    column: $table.price6Minor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get printCategory => $composableBuilder(
    column: $table.printCategory,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get printCategoryOrder => $composableBuilder(
    column: $table.printCategoryOrder,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get allergens => $composableBuilder(
    column: $table.allergens,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get renewsMembership => $composableBuilder(
    column: $table.renewsMembership,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get taxPercentage => $composableBuilder(
    column: $table.taxPercentage,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get stockQuantity => $composableBuilder(
    column: $table.stockQuantity,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get buttonPosition => $composableBuilder(
    column: $table.buttonPosition,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get buttonColor => $composableBuilder(
    column: $table.buttonColor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get printerRoutes => $composableBuilder(
    column: $table.printerRoutes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get printToReceipt => $composableBuilder(
    column: $table.printToReceipt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get emoji => $composableBuilder(
    column: $table.emoji,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get imageUrl => $composableBuilder(
    column: $table.imageUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isModifier => $composableBuilder(
    column: $table.isModifier,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get barcode => $composableBuilder(
    column: $table.barcode,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get packName => $composableBuilder(
    column: $table.packName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get packUnits => $composableBuilder(
    column: $table.packUnits,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get extras => $composableBuilder(
    column: $table.extras,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ProductsTableOrderingComposer
    extends Composer<_$AppDatabase, $ProductsTable> {
  $$ProductsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get pluId => $composableBuilder(
    column: $table.pluId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get departmentName => $composableBuilder(
    column: $table.departmentName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get groupName => $composableBuilder(
    column: $table.groupName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get accountingCode => $composableBuilder(
    column: $table.accountingCode,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get priceMinor => $composableBuilder(
    column: $table.priceMinor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get price2Minor => $composableBuilder(
    column: $table.price2Minor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get price3Minor => $composableBuilder(
    column: $table.price3Minor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get price4Minor => $composableBuilder(
    column: $table.price4Minor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get price5Minor => $composableBuilder(
    column: $table.price5Minor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get price6Minor => $composableBuilder(
    column: $table.price6Minor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get printCategory => $composableBuilder(
    column: $table.printCategory,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get printCategoryOrder => $composableBuilder(
    column: $table.printCategoryOrder,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get allergens => $composableBuilder(
    column: $table.allergens,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get renewsMembership => $composableBuilder(
    column: $table.renewsMembership,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get taxPercentage => $composableBuilder(
    column: $table.taxPercentage,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get stockQuantity => $composableBuilder(
    column: $table.stockQuantity,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get buttonPosition => $composableBuilder(
    column: $table.buttonPosition,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get buttonColor => $composableBuilder(
    column: $table.buttonColor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get printerRoutes => $composableBuilder(
    column: $table.printerRoutes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get printToReceipt => $composableBuilder(
    column: $table.printToReceipt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get emoji => $composableBuilder(
    column: $table.emoji,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get imageUrl => $composableBuilder(
    column: $table.imageUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isModifier => $composableBuilder(
    column: $table.isModifier,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get barcode => $composableBuilder(
    column: $table.barcode,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get packName => $composableBuilder(
    column: $table.packName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get packUnits => $composableBuilder(
    column: $table.packUnits,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get extras => $composableBuilder(
    column: $table.extras,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ProductsTableAnnotationComposer
    extends Composer<_$AppDatabase, $ProductsTable> {
  $$ProductsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get pluId =>
      $composableBuilder(column: $table.pluId, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get departmentName => $composableBuilder(
    column: $table.departmentName,
    builder: (column) => column,
  );

  GeneratedColumn<String> get groupName =>
      $composableBuilder(column: $table.groupName, builder: (column) => column);

  GeneratedColumn<String> get accountingCode => $composableBuilder(
    column: $table.accountingCode,
    builder: (column) => column,
  );

  GeneratedColumn<int> get priceMinor => $composableBuilder(
    column: $table.priceMinor,
    builder: (column) => column,
  );

  GeneratedColumn<int> get price2Minor => $composableBuilder(
    column: $table.price2Minor,
    builder: (column) => column,
  );

  GeneratedColumn<int> get price3Minor => $composableBuilder(
    column: $table.price3Minor,
    builder: (column) => column,
  );

  GeneratedColumn<int> get price4Minor => $composableBuilder(
    column: $table.price4Minor,
    builder: (column) => column,
  );

  GeneratedColumn<int> get price5Minor => $composableBuilder(
    column: $table.price5Minor,
    builder: (column) => column,
  );

  GeneratedColumn<int> get price6Minor => $composableBuilder(
    column: $table.price6Minor,
    builder: (column) => column,
  );

  GeneratedColumn<String> get printCategory => $composableBuilder(
    column: $table.printCategory,
    builder: (column) => column,
  );

  GeneratedColumn<int> get printCategoryOrder => $composableBuilder(
    column: $table.printCategoryOrder,
    builder: (column) => column,
  );

  GeneratedColumn<String> get allergens =>
      $composableBuilder(column: $table.allergens, builder: (column) => column);

  GeneratedColumn<bool> get renewsMembership => $composableBuilder(
    column: $table.renewsMembership,
    builder: (column) => column,
  );

  GeneratedColumn<double> get taxPercentage => $composableBuilder(
    column: $table.taxPercentage,
    builder: (column) => column,
  );

  GeneratedColumn<double> get stockQuantity => $composableBuilder(
    column: $table.stockQuantity,
    builder: (column) => column,
  );

  GeneratedColumn<int> get buttonPosition => $composableBuilder(
    column: $table.buttonPosition,
    builder: (column) => column,
  );

  GeneratedColumn<String> get buttonColor => $composableBuilder(
    column: $table.buttonColor,
    builder: (column) => column,
  );

  GeneratedColumn<String> get printerRoutes => $composableBuilder(
    column: $table.printerRoutes,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get printToReceipt => $composableBuilder(
    column: $table.printToReceipt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get emoji =>
      $composableBuilder(column: $table.emoji, builder: (column) => column);

  GeneratedColumn<String> get imageUrl =>
      $composableBuilder(column: $table.imageUrl, builder: (column) => column);

  GeneratedColumn<bool> get isModifier => $composableBuilder(
    column: $table.isModifier,
    builder: (column) => column,
  );

  GeneratedColumn<String> get barcode =>
      $composableBuilder(column: $table.barcode, builder: (column) => column);

  GeneratedColumn<String> get packName =>
      $composableBuilder(column: $table.packName, builder: (column) => column);

  GeneratedColumn<double> get packUnits =>
      $composableBuilder(column: $table.packUnits, builder: (column) => column);

  GeneratedColumn<String> get extras =>
      $composableBuilder(column: $table.extras, builder: (column) => column);
}

class $$ProductsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ProductsTable,
          Product,
          $$ProductsTableFilterComposer,
          $$ProductsTableOrderingComposer,
          $$ProductsTableAnnotationComposer,
          $$ProductsTableCreateCompanionBuilder,
          $$ProductsTableUpdateCompanionBuilder,
          (Product, BaseReferences<_$AppDatabase, $ProductsTable, Product>),
          Product,
          PrefetchHooks Function()
        > {
  $$ProductsTableTableManager(_$AppDatabase db, $ProductsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ProductsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ProductsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ProductsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> pluId = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String?> departmentName = const Value.absent(),
                Value<String?> groupName = const Value.absent(),
                Value<String?> accountingCode = const Value.absent(),
                Value<int> priceMinor = const Value.absent(),
                Value<int?> price2Minor = const Value.absent(),
                Value<int?> price3Minor = const Value.absent(),
                Value<int?> price4Minor = const Value.absent(),
                Value<int?> price5Minor = const Value.absent(),
                Value<int?> price6Minor = const Value.absent(),
                Value<String?> printCategory = const Value.absent(),
                Value<int?> printCategoryOrder = const Value.absent(),
                Value<String?> allergens = const Value.absent(),
                Value<bool> renewsMembership = const Value.absent(),
                Value<double> taxPercentage = const Value.absent(),
                Value<double> stockQuantity = const Value.absent(),
                Value<int?> buttonPosition = const Value.absent(),
                Value<String?> buttonColor = const Value.absent(),
                Value<String?> printerRoutes = const Value.absent(),
                Value<bool> printToReceipt = const Value.absent(),
                Value<String?> emoji = const Value.absent(),
                Value<String?> imageUrl = const Value.absent(),
                Value<bool> isModifier = const Value.absent(),
                Value<String?> barcode = const Value.absent(),
                Value<String?> packName = const Value.absent(),
                Value<double?> packUnits = const Value.absent(),
                Value<String?> extras = const Value.absent(),
              }) => ProductsCompanion(
                pluId: pluId,
                name: name,
                departmentName: departmentName,
                groupName: groupName,
                accountingCode: accountingCode,
                priceMinor: priceMinor,
                price2Minor: price2Minor,
                price3Minor: price3Minor,
                price4Minor: price4Minor,
                price5Minor: price5Minor,
                price6Minor: price6Minor,
                printCategory: printCategory,
                printCategoryOrder: printCategoryOrder,
                allergens: allergens,
                renewsMembership: renewsMembership,
                taxPercentage: taxPercentage,
                stockQuantity: stockQuantity,
                buttonPosition: buttonPosition,
                buttonColor: buttonColor,
                printerRoutes: printerRoutes,
                printToReceipt: printToReceipt,
                emoji: emoji,
                imageUrl: imageUrl,
                isModifier: isModifier,
                barcode: barcode,
                packName: packName,
                packUnits: packUnits,
                extras: extras,
              ),
          createCompanionCallback:
              ({
                Value<int> pluId = const Value.absent(),
                required String name,
                Value<String?> departmentName = const Value.absent(),
                Value<String?> groupName = const Value.absent(),
                Value<String?> accountingCode = const Value.absent(),
                required int priceMinor,
                Value<int?> price2Minor = const Value.absent(),
                Value<int?> price3Minor = const Value.absent(),
                Value<int?> price4Minor = const Value.absent(),
                Value<int?> price5Minor = const Value.absent(),
                Value<int?> price6Minor = const Value.absent(),
                Value<String?> printCategory = const Value.absent(),
                Value<int?> printCategoryOrder = const Value.absent(),
                Value<String?> allergens = const Value.absent(),
                Value<bool> renewsMembership = const Value.absent(),
                Value<double> taxPercentage = const Value.absent(),
                Value<double> stockQuantity = const Value.absent(),
                Value<int?> buttonPosition = const Value.absent(),
                Value<String?> buttonColor = const Value.absent(),
                Value<String?> printerRoutes = const Value.absent(),
                Value<bool> printToReceipt = const Value.absent(),
                Value<String?> emoji = const Value.absent(),
                Value<String?> imageUrl = const Value.absent(),
                Value<bool> isModifier = const Value.absent(),
                Value<String?> barcode = const Value.absent(),
                Value<String?> packName = const Value.absent(),
                Value<double?> packUnits = const Value.absent(),
                Value<String?> extras = const Value.absent(),
              }) => ProductsCompanion.insert(
                pluId: pluId,
                name: name,
                departmentName: departmentName,
                groupName: groupName,
                accountingCode: accountingCode,
                priceMinor: priceMinor,
                price2Minor: price2Minor,
                price3Minor: price3Minor,
                price4Minor: price4Minor,
                price5Minor: price5Minor,
                price6Minor: price6Minor,
                printCategory: printCategory,
                printCategoryOrder: printCategoryOrder,
                allergens: allergens,
                renewsMembership: renewsMembership,
                taxPercentage: taxPercentage,
                stockQuantity: stockQuantity,
                buttonPosition: buttonPosition,
                buttonColor: buttonColor,
                printerRoutes: printerRoutes,
                printToReceipt: printToReceipt,
                emoji: emoji,
                imageUrl: imageUrl,
                isModifier: isModifier,
                barcode: barcode,
                packName: packName,
                packUnits: packUnits,
                extras: extras,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ProductsTable, Product>(table),
                  BaseReferences<_$AppDatabase, $ProductsTable, Product>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ProductsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ProductsTable,
      Product,
      $$ProductsTableFilterComposer,
      $$ProductsTableOrderingComposer,
      $$ProductsTableAnnotationComposer,
      $$ProductsTableCreateCompanionBuilder,
      $$ProductsTableUpdateCompanionBuilder,
      (Product, BaseReferences<_$AppDatabase, $ProductsTable, Product>),
      Product,
      PrefetchHooks Function()
    >;
typedef $$OrdersTableCreateCompanionBuilder =
    OrdersCompanion Function({
      required String id,
      Value<String> status,
      Value<int?> tableNumber,
      Value<int?> roomId,
      Value<String?> clerkPin,
      Value<String?> heldBy,
      Value<int?> staffId,
      Value<String?> staffName,
      Value<String?> sessionId,
      Value<String?> customerId,
      Value<String?> splitFromOrderId,
      Value<int> subtotalMinor,
      Value<int> manualDiscountMinor,
      Value<int> discountMinor,
      Value<int> taxMinor,
      Value<int> totalMinor,
      Value<int> gratuityBp,
      Value<int?> covers,
      Value<String?> notes,
      Value<String?> customerName,
      Value<String> customerDiscountType,
      Value<int> customerDiscountValue,
      Value<String?> customerPhone,
      Value<String?> customerEmail,
      Value<String?> customerCardNumber,
      Value<int?> customerPoints,
      Value<String?> customerScheme,
      Value<String?> customerMemberNo,
      Value<bool> training,
      Value<DateTime> createdAt,
      Value<DateTime?> closedAt,
      Value<DateTime?> syncedAt,
      Value<int> rowid,
    });
typedef $$OrdersTableUpdateCompanionBuilder =
    OrdersCompanion Function({
      Value<String> id,
      Value<String> status,
      Value<int?> tableNumber,
      Value<int?> roomId,
      Value<String?> clerkPin,
      Value<String?> heldBy,
      Value<int?> staffId,
      Value<String?> staffName,
      Value<String?> sessionId,
      Value<String?> customerId,
      Value<String?> splitFromOrderId,
      Value<int> subtotalMinor,
      Value<int> manualDiscountMinor,
      Value<int> discountMinor,
      Value<int> taxMinor,
      Value<int> totalMinor,
      Value<int> gratuityBp,
      Value<int?> covers,
      Value<String?> notes,
      Value<String?> customerName,
      Value<String> customerDiscountType,
      Value<int> customerDiscountValue,
      Value<String?> customerPhone,
      Value<String?> customerEmail,
      Value<String?> customerCardNumber,
      Value<int?> customerPoints,
      Value<String?> customerScheme,
      Value<String?> customerMemberNo,
      Value<bool> training,
      Value<DateTime> createdAt,
      Value<DateTime?> closedAt,
      Value<DateTime?> syncedAt,
      Value<int> rowid,
    });

final class $$OrdersTableReferences
    extends BaseReferences<_$AppDatabase, $OrdersTable, Order> {
  $$OrdersTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$OrderLinesTable, List<OrderLine>>
  _orderLinesRefsTable(_$AppDatabase db) => MultiTypedResultKey.fromTable(
    db.orderLines,
    aliasName: 'orders__id__order_lines__order_id',
  );

  $$OrderLinesTableProcessedTableManager get orderLinesRefs {
    final manager = $$OrderLinesTableTableManager(
      $_db,
      $_db.orderLines,
    ).filter((f) => f.orderId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_orderLinesRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<$PaymentsTable, List<Payment>> _paymentsRefsTable(
    _$AppDatabase db,
  ) => MultiTypedResultKey.fromTable(
    db.payments,
    aliasName: 'orders__id__payments__order_id',
  );

  $$PaymentsTableProcessedTableManager get paymentsRefs {
    final manager = $$PaymentsTableTableManager(
      $_db,
      $_db.payments,
    ).filter((f) => f.orderId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_paymentsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$OrdersTableFilterComposer
    extends Composer<_$AppDatabase, $OrdersTable> {
  $$OrdersTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get tableNumber => $composableBuilder(
    column: $table.tableNumber,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get roomId => $composableBuilder(
    column: $table.roomId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get clerkPin => $composableBuilder(
    column: $table.clerkPin,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get heldBy => $composableBuilder(
    column: $table.heldBy,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get staffId => $composableBuilder(
    column: $table.staffId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get staffName => $composableBuilder(
    column: $table.staffName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sessionId => $composableBuilder(
    column: $table.sessionId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get customerId => $composableBuilder(
    column: $table.customerId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get splitFromOrderId => $composableBuilder(
    column: $table.splitFromOrderId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get subtotalMinor => $composableBuilder(
    column: $table.subtotalMinor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get manualDiscountMinor => $composableBuilder(
    column: $table.manualDiscountMinor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get discountMinor => $composableBuilder(
    column: $table.discountMinor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get taxMinor => $composableBuilder(
    column: $table.taxMinor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get totalMinor => $composableBuilder(
    column: $table.totalMinor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get gratuityBp => $composableBuilder(
    column: $table.gratuityBp,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get covers => $composableBuilder(
    column: $table.covers,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get notes => $composableBuilder(
    column: $table.notes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get customerName => $composableBuilder(
    column: $table.customerName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get customerDiscountType => $composableBuilder(
    column: $table.customerDiscountType,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get customerDiscountValue => $composableBuilder(
    column: $table.customerDiscountValue,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get customerPhone => $composableBuilder(
    column: $table.customerPhone,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get customerEmail => $composableBuilder(
    column: $table.customerEmail,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get customerCardNumber => $composableBuilder(
    column: $table.customerCardNumber,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get customerPoints => $composableBuilder(
    column: $table.customerPoints,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get customerScheme => $composableBuilder(
    column: $table.customerScheme,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get customerMemberNo => $composableBuilder(
    column: $table.customerMemberNo,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get training => $composableBuilder(
    column: $table.training,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get closedAt => $composableBuilder(
    column: $table.closedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get syncedAt => $composableBuilder(
    column: $table.syncedAt,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> orderLinesRefs(
    Expression<bool> Function($$OrderLinesTableFilterComposer f) f,
  ) {
    final $$OrderLinesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.orderLines,
      getReferencedColumn: (t) => t.orderId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$OrderLinesTableFilterComposer(
            $db: $db,
            $table: $db.orderLines,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> paymentsRefs(
    Expression<bool> Function($$PaymentsTableFilterComposer f) f,
  ) {
    final $$PaymentsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.payments,
      getReferencedColumn: (t) => t.orderId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$PaymentsTableFilterComposer(
            $db: $db,
            $table: $db.payments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$OrdersTableOrderingComposer
    extends Composer<_$AppDatabase, $OrdersTable> {
  $$OrdersTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get tableNumber => $composableBuilder(
    column: $table.tableNumber,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get roomId => $composableBuilder(
    column: $table.roomId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get clerkPin => $composableBuilder(
    column: $table.clerkPin,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get heldBy => $composableBuilder(
    column: $table.heldBy,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get staffId => $composableBuilder(
    column: $table.staffId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get staffName => $composableBuilder(
    column: $table.staffName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sessionId => $composableBuilder(
    column: $table.sessionId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get customerId => $composableBuilder(
    column: $table.customerId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get splitFromOrderId => $composableBuilder(
    column: $table.splitFromOrderId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get subtotalMinor => $composableBuilder(
    column: $table.subtotalMinor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get manualDiscountMinor => $composableBuilder(
    column: $table.manualDiscountMinor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get discountMinor => $composableBuilder(
    column: $table.discountMinor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get taxMinor => $composableBuilder(
    column: $table.taxMinor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get totalMinor => $composableBuilder(
    column: $table.totalMinor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get gratuityBp => $composableBuilder(
    column: $table.gratuityBp,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get covers => $composableBuilder(
    column: $table.covers,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get notes => $composableBuilder(
    column: $table.notes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get customerName => $composableBuilder(
    column: $table.customerName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get customerDiscountType => $composableBuilder(
    column: $table.customerDiscountType,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get customerDiscountValue => $composableBuilder(
    column: $table.customerDiscountValue,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get customerPhone => $composableBuilder(
    column: $table.customerPhone,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get customerEmail => $composableBuilder(
    column: $table.customerEmail,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get customerCardNumber => $composableBuilder(
    column: $table.customerCardNumber,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get customerPoints => $composableBuilder(
    column: $table.customerPoints,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get customerScheme => $composableBuilder(
    column: $table.customerScheme,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get customerMemberNo => $composableBuilder(
    column: $table.customerMemberNo,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get training => $composableBuilder(
    column: $table.training,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get closedAt => $composableBuilder(
    column: $table.closedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get syncedAt => $composableBuilder(
    column: $table.syncedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$OrdersTableAnnotationComposer
    extends Composer<_$AppDatabase, $OrdersTable> {
  $$OrdersTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<int> get tableNumber => $composableBuilder(
    column: $table.tableNumber,
    builder: (column) => column,
  );

  GeneratedColumn<int> get roomId =>
      $composableBuilder(column: $table.roomId, builder: (column) => column);

  GeneratedColumn<String> get clerkPin =>
      $composableBuilder(column: $table.clerkPin, builder: (column) => column);

  GeneratedColumn<String> get heldBy =>
      $composableBuilder(column: $table.heldBy, builder: (column) => column);

  GeneratedColumn<int> get staffId =>
      $composableBuilder(column: $table.staffId, builder: (column) => column);

  GeneratedColumn<String> get staffName =>
      $composableBuilder(column: $table.staffName, builder: (column) => column);

  GeneratedColumn<String> get sessionId =>
      $composableBuilder(column: $table.sessionId, builder: (column) => column);

  GeneratedColumn<String> get customerId => $composableBuilder(
    column: $table.customerId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get splitFromOrderId => $composableBuilder(
    column: $table.splitFromOrderId,
    builder: (column) => column,
  );

  GeneratedColumn<int> get subtotalMinor => $composableBuilder(
    column: $table.subtotalMinor,
    builder: (column) => column,
  );

  GeneratedColumn<int> get manualDiscountMinor => $composableBuilder(
    column: $table.manualDiscountMinor,
    builder: (column) => column,
  );

  GeneratedColumn<int> get discountMinor => $composableBuilder(
    column: $table.discountMinor,
    builder: (column) => column,
  );

  GeneratedColumn<int> get taxMinor =>
      $composableBuilder(column: $table.taxMinor, builder: (column) => column);

  GeneratedColumn<int> get totalMinor => $composableBuilder(
    column: $table.totalMinor,
    builder: (column) => column,
  );

  GeneratedColumn<int> get gratuityBp => $composableBuilder(
    column: $table.gratuityBp,
    builder: (column) => column,
  );

  GeneratedColumn<int> get covers =>
      $composableBuilder(column: $table.covers, builder: (column) => column);

  GeneratedColumn<String> get notes =>
      $composableBuilder(column: $table.notes, builder: (column) => column);

  GeneratedColumn<String> get customerName => $composableBuilder(
    column: $table.customerName,
    builder: (column) => column,
  );

  GeneratedColumn<String> get customerDiscountType => $composableBuilder(
    column: $table.customerDiscountType,
    builder: (column) => column,
  );

  GeneratedColumn<int> get customerDiscountValue => $composableBuilder(
    column: $table.customerDiscountValue,
    builder: (column) => column,
  );

  GeneratedColumn<String> get customerPhone => $composableBuilder(
    column: $table.customerPhone,
    builder: (column) => column,
  );

  GeneratedColumn<String> get customerEmail => $composableBuilder(
    column: $table.customerEmail,
    builder: (column) => column,
  );

  GeneratedColumn<String> get customerCardNumber => $composableBuilder(
    column: $table.customerCardNumber,
    builder: (column) => column,
  );

  GeneratedColumn<int> get customerPoints => $composableBuilder(
    column: $table.customerPoints,
    builder: (column) => column,
  );

  GeneratedColumn<String> get customerScheme => $composableBuilder(
    column: $table.customerScheme,
    builder: (column) => column,
  );

  GeneratedColumn<String> get customerMemberNo => $composableBuilder(
    column: $table.customerMemberNo,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get training =>
      $composableBuilder(column: $table.training, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get closedAt =>
      $composableBuilder(column: $table.closedAt, builder: (column) => column);

  GeneratedColumn<DateTime> get syncedAt =>
      $composableBuilder(column: $table.syncedAt, builder: (column) => column);

  Expression<T> orderLinesRefs<T extends Object>(
    Expression<T> Function($$OrderLinesTableAnnotationComposer a) f,
  ) {
    final $$OrderLinesTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.orderLines,
      getReferencedColumn: (t) => t.orderId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$OrderLinesTableAnnotationComposer(
            $db: $db,
            $table: $db.orderLines,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> paymentsRefs<T extends Object>(
    Expression<T> Function($$PaymentsTableAnnotationComposer a) f,
  ) {
    final $$PaymentsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.payments,
      getReferencedColumn: (t) => t.orderId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$PaymentsTableAnnotationComposer(
            $db: $db,
            $table: $db.payments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$OrdersTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $OrdersTable,
          Order,
          $$OrdersTableFilterComposer,
          $$OrdersTableOrderingComposer,
          $$OrdersTableAnnotationComposer,
          $$OrdersTableCreateCompanionBuilder,
          $$OrdersTableUpdateCompanionBuilder,
          (Order, $$OrdersTableReferences),
          Order,
          PrefetchHooks Function({bool orderLinesRefs, bool paymentsRefs})
        > {
  $$OrdersTableTableManager(_$AppDatabase db, $OrdersTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$OrdersTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$OrdersTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$OrdersTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<int?> tableNumber = const Value.absent(),
                Value<int?> roomId = const Value.absent(),
                Value<String?> clerkPin = const Value.absent(),
                Value<String?> heldBy = const Value.absent(),
                Value<int?> staffId = const Value.absent(),
                Value<String?> staffName = const Value.absent(),
                Value<String?> sessionId = const Value.absent(),
                Value<String?> customerId = const Value.absent(),
                Value<String?> splitFromOrderId = const Value.absent(),
                Value<int> subtotalMinor = const Value.absent(),
                Value<int> manualDiscountMinor = const Value.absent(),
                Value<int> discountMinor = const Value.absent(),
                Value<int> taxMinor = const Value.absent(),
                Value<int> totalMinor = const Value.absent(),
                Value<int> gratuityBp = const Value.absent(),
                Value<int?> covers = const Value.absent(),
                Value<String?> notes = const Value.absent(),
                Value<String?> customerName = const Value.absent(),
                Value<String> customerDiscountType = const Value.absent(),
                Value<int> customerDiscountValue = const Value.absent(),
                Value<String?> customerPhone = const Value.absent(),
                Value<String?> customerEmail = const Value.absent(),
                Value<String?> customerCardNumber = const Value.absent(),
                Value<int?> customerPoints = const Value.absent(),
                Value<String?> customerScheme = const Value.absent(),
                Value<String?> customerMemberNo = const Value.absent(),
                Value<bool> training = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime?> closedAt = const Value.absent(),
                Value<DateTime?> syncedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => OrdersCompanion(
                id: id,
                status: status,
                tableNumber: tableNumber,
                roomId: roomId,
                clerkPin: clerkPin,
                heldBy: heldBy,
                staffId: staffId,
                staffName: staffName,
                sessionId: sessionId,
                customerId: customerId,
                splitFromOrderId: splitFromOrderId,
                subtotalMinor: subtotalMinor,
                manualDiscountMinor: manualDiscountMinor,
                discountMinor: discountMinor,
                taxMinor: taxMinor,
                totalMinor: totalMinor,
                gratuityBp: gratuityBp,
                covers: covers,
                notes: notes,
                customerName: customerName,
                customerDiscountType: customerDiscountType,
                customerDiscountValue: customerDiscountValue,
                customerPhone: customerPhone,
                customerEmail: customerEmail,
                customerCardNumber: customerCardNumber,
                customerPoints: customerPoints,
                customerScheme: customerScheme,
                customerMemberNo: customerMemberNo,
                training: training,
                createdAt: createdAt,
                closedAt: closedAt,
                syncedAt: syncedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                Value<String> status = const Value.absent(),
                Value<int?> tableNumber = const Value.absent(),
                Value<int?> roomId = const Value.absent(),
                Value<String?> clerkPin = const Value.absent(),
                Value<String?> heldBy = const Value.absent(),
                Value<int?> staffId = const Value.absent(),
                Value<String?> staffName = const Value.absent(),
                Value<String?> sessionId = const Value.absent(),
                Value<String?> customerId = const Value.absent(),
                Value<String?> splitFromOrderId = const Value.absent(),
                Value<int> subtotalMinor = const Value.absent(),
                Value<int> manualDiscountMinor = const Value.absent(),
                Value<int> discountMinor = const Value.absent(),
                Value<int> taxMinor = const Value.absent(),
                Value<int> totalMinor = const Value.absent(),
                Value<int> gratuityBp = const Value.absent(),
                Value<int?> covers = const Value.absent(),
                Value<String?> notes = const Value.absent(),
                Value<String?> customerName = const Value.absent(),
                Value<String> customerDiscountType = const Value.absent(),
                Value<int> customerDiscountValue = const Value.absent(),
                Value<String?> customerPhone = const Value.absent(),
                Value<String?> customerEmail = const Value.absent(),
                Value<String?> customerCardNumber = const Value.absent(),
                Value<int?> customerPoints = const Value.absent(),
                Value<String?> customerScheme = const Value.absent(),
                Value<String?> customerMemberNo = const Value.absent(),
                Value<bool> training = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime?> closedAt = const Value.absent(),
                Value<DateTime?> syncedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => OrdersCompanion.insert(
                id: id,
                status: status,
                tableNumber: tableNumber,
                roomId: roomId,
                clerkPin: clerkPin,
                heldBy: heldBy,
                staffId: staffId,
                staffName: staffName,
                sessionId: sessionId,
                customerId: customerId,
                splitFromOrderId: splitFromOrderId,
                subtotalMinor: subtotalMinor,
                manualDiscountMinor: manualDiscountMinor,
                discountMinor: discountMinor,
                taxMinor: taxMinor,
                totalMinor: totalMinor,
                gratuityBp: gratuityBp,
                covers: covers,
                notes: notes,
                customerName: customerName,
                customerDiscountType: customerDiscountType,
                customerDiscountValue: customerDiscountValue,
                customerPhone: customerPhone,
                customerEmail: customerEmail,
                customerCardNumber: customerCardNumber,
                customerPoints: customerPoints,
                customerScheme: customerScheme,
                customerMemberNo: customerMemberNo,
                training: training,
                createdAt: createdAt,
                closedAt: closedAt,
                syncedAt: syncedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$OrdersTable, Order>(table),
                  $$OrdersTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback:
              ({orderLinesRefs = false, paymentsRefs = false}) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (orderLinesRefs) db.orderLines,
                    if (paymentsRefs) db.payments,
                  ],
                  addJoins: null,
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (orderLinesRefs)
                        await $_getPrefetchedDataByColumns<
                          Order,
                          $OrdersTable,
                          OrderLine,
                          $OrderLinesTable
                        >(
                          currentTable: table,
                          referencedTable: $$OrdersTableReferences
                              ._orderLinesRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$OrdersTableReferences(
                                db,
                                table,
                                p0,
                              ).orderLinesRefs,
                          currentColumn: 'id',
                          referencedColumn: 'order_id',
                          typedResults: items,
                        ),
                      if (paymentsRefs)
                        await $_getPrefetchedDataByColumns<
                          Order,
                          $OrdersTable,
                          Payment,
                          $PaymentsTable
                        >(
                          currentTable: table,
                          referencedTable: $$OrdersTableReferences
                              ._paymentsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$OrdersTableReferences(
                                db,
                                table,
                                p0,
                              ).paymentsRefs,
                          currentColumn: 'id',
                          referencedColumn: 'order_id',
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $$OrdersTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $OrdersTable,
      Order,
      $$OrdersTableFilterComposer,
      $$OrdersTableOrderingComposer,
      $$OrdersTableAnnotationComposer,
      $$OrdersTableCreateCompanionBuilder,
      $$OrdersTableUpdateCompanionBuilder,
      (Order, $$OrdersTableReferences),
      Order,
      PrefetchHooks Function({bool orderLinesRefs, bool paymentsRefs})
    >;
typedef $$OrderLinesTableCreateCompanionBuilder =
    OrderLinesCompanion Function({
      required String id,
      required String orderId,
      required int pluId,
      required String name,
      Value<double> quantity,
      required int unitPriceMinor,
      Value<double> taxPercentage,
      Value<String?> notes,
      Value<int> lineDiscountMinor,
      Value<String?> addedBy,
      Value<DateTime?> addedAt,
      Value<String?> parentLineId,
      Value<DateTime?> kitchenPrintedAt,
      Value<int> rowid,
    });
typedef $$OrderLinesTableUpdateCompanionBuilder =
    OrderLinesCompanion Function({
      Value<String> id,
      Value<String> orderId,
      Value<int> pluId,
      Value<String> name,
      Value<double> quantity,
      Value<int> unitPriceMinor,
      Value<double> taxPercentage,
      Value<String?> notes,
      Value<int> lineDiscountMinor,
      Value<String?> addedBy,
      Value<DateTime?> addedAt,
      Value<String?> parentLineId,
      Value<DateTime?> kitchenPrintedAt,
      Value<int> rowid,
    });

final class $$OrderLinesTableReferences
    extends BaseReferences<_$AppDatabase, $OrderLinesTable, OrderLine> {
  $$OrderLinesTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $OrdersTable _orderIdTable(_$AppDatabase db) =>
      db.orders.createAlias('order_lines__order_id__orders__id');

  $$OrdersTableProcessedTableManager get orderId {
    final $_column = $_itemColumn<String>('order_id')!;

    final manager = $$OrdersTableTableManager(
      $_db,
      $_db.orders,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_orderIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$OrderLinesTableFilterComposer
    extends Composer<_$AppDatabase, $OrderLinesTable> {
  $$OrderLinesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get pluId => $composableBuilder(
    column: $table.pluId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get quantity => $composableBuilder(
    column: $table.quantity,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get unitPriceMinor => $composableBuilder(
    column: $table.unitPriceMinor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get taxPercentage => $composableBuilder(
    column: $table.taxPercentage,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get notes => $composableBuilder(
    column: $table.notes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lineDiscountMinor => $composableBuilder(
    column: $table.lineDiscountMinor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get addedBy => $composableBuilder(
    column: $table.addedBy,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get addedAt => $composableBuilder(
    column: $table.addedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get parentLineId => $composableBuilder(
    column: $table.parentLineId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get kitchenPrintedAt => $composableBuilder(
    column: $table.kitchenPrintedAt,
    builder: (column) => ColumnFilters(column),
  );

  $$OrdersTableFilterComposer get orderId {
    final $$OrdersTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.orderId,
      referencedTable: $db.orders,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$OrdersTableFilterComposer(
            $db: $db,
            $table: $db.orders,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$OrderLinesTableOrderingComposer
    extends Composer<_$AppDatabase, $OrderLinesTable> {
  $$OrderLinesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get pluId => $composableBuilder(
    column: $table.pluId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get quantity => $composableBuilder(
    column: $table.quantity,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get unitPriceMinor => $composableBuilder(
    column: $table.unitPriceMinor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get taxPercentage => $composableBuilder(
    column: $table.taxPercentage,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get notes => $composableBuilder(
    column: $table.notes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lineDiscountMinor => $composableBuilder(
    column: $table.lineDiscountMinor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get addedBy => $composableBuilder(
    column: $table.addedBy,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get addedAt => $composableBuilder(
    column: $table.addedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get parentLineId => $composableBuilder(
    column: $table.parentLineId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get kitchenPrintedAt => $composableBuilder(
    column: $table.kitchenPrintedAt,
    builder: (column) => ColumnOrderings(column),
  );

  $$OrdersTableOrderingComposer get orderId {
    final $$OrdersTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.orderId,
      referencedTable: $db.orders,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$OrdersTableOrderingComposer(
            $db: $db,
            $table: $db.orders,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$OrderLinesTableAnnotationComposer
    extends Composer<_$AppDatabase, $OrderLinesTable> {
  $$OrderLinesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get pluId =>
      $composableBuilder(column: $table.pluId, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<double> get quantity =>
      $composableBuilder(column: $table.quantity, builder: (column) => column);

  GeneratedColumn<int> get unitPriceMinor => $composableBuilder(
    column: $table.unitPriceMinor,
    builder: (column) => column,
  );

  GeneratedColumn<double> get taxPercentage => $composableBuilder(
    column: $table.taxPercentage,
    builder: (column) => column,
  );

  GeneratedColumn<String> get notes =>
      $composableBuilder(column: $table.notes, builder: (column) => column);

  GeneratedColumn<int> get lineDiscountMinor => $composableBuilder(
    column: $table.lineDiscountMinor,
    builder: (column) => column,
  );

  GeneratedColumn<String> get addedBy =>
      $composableBuilder(column: $table.addedBy, builder: (column) => column);

  GeneratedColumn<DateTime> get addedAt =>
      $composableBuilder(column: $table.addedAt, builder: (column) => column);

  GeneratedColumn<String> get parentLineId => $composableBuilder(
    column: $table.parentLineId,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get kitchenPrintedAt => $composableBuilder(
    column: $table.kitchenPrintedAt,
    builder: (column) => column,
  );

  $$OrdersTableAnnotationComposer get orderId {
    final $$OrdersTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.orderId,
      referencedTable: $db.orders,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$OrdersTableAnnotationComposer(
            $db: $db,
            $table: $db.orders,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$OrderLinesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $OrderLinesTable,
          OrderLine,
          $$OrderLinesTableFilterComposer,
          $$OrderLinesTableOrderingComposer,
          $$OrderLinesTableAnnotationComposer,
          $$OrderLinesTableCreateCompanionBuilder,
          $$OrderLinesTableUpdateCompanionBuilder,
          (OrderLine, $$OrderLinesTableReferences),
          OrderLine,
          PrefetchHooks Function({bool orderId})
        > {
  $$OrderLinesTableTableManager(_$AppDatabase db, $OrderLinesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$OrderLinesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$OrderLinesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$OrderLinesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> orderId = const Value.absent(),
                Value<int> pluId = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<double> quantity = const Value.absent(),
                Value<int> unitPriceMinor = const Value.absent(),
                Value<double> taxPercentage = const Value.absent(),
                Value<String?> notes = const Value.absent(),
                Value<int> lineDiscountMinor = const Value.absent(),
                Value<String?> addedBy = const Value.absent(),
                Value<DateTime?> addedAt = const Value.absent(),
                Value<String?> parentLineId = const Value.absent(),
                Value<DateTime?> kitchenPrintedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => OrderLinesCompanion(
                id: id,
                orderId: orderId,
                pluId: pluId,
                name: name,
                quantity: quantity,
                unitPriceMinor: unitPriceMinor,
                taxPercentage: taxPercentage,
                notes: notes,
                lineDiscountMinor: lineDiscountMinor,
                addedBy: addedBy,
                addedAt: addedAt,
                parentLineId: parentLineId,
                kitchenPrintedAt: kitchenPrintedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String orderId,
                required int pluId,
                required String name,
                Value<double> quantity = const Value.absent(),
                required int unitPriceMinor,
                Value<double> taxPercentage = const Value.absent(),
                Value<String?> notes = const Value.absent(),
                Value<int> lineDiscountMinor = const Value.absent(),
                Value<String?> addedBy = const Value.absent(),
                Value<DateTime?> addedAt = const Value.absent(),
                Value<String?> parentLineId = const Value.absent(),
                Value<DateTime?> kitchenPrintedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => OrderLinesCompanion.insert(
                id: id,
                orderId: orderId,
                pluId: pluId,
                name: name,
                quantity: quantity,
                unitPriceMinor: unitPriceMinor,
                taxPercentage: taxPercentage,
                notes: notes,
                lineDiscountMinor: lineDiscountMinor,
                addedBy: addedBy,
                addedAt: addedAt,
                parentLineId: parentLineId,
                kitchenPrintedAt: kitchenPrintedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$OrderLinesTable, OrderLine>(table),
                  $$OrderLinesTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({orderId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (orderId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.orderId,
                                referencedTable: $$OrderLinesTableReferences
                                    ._orderIdTable(db),
                                referencedColumn: $$OrderLinesTableReferences
                                    ._orderIdTable(db)
                                    .id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$OrderLinesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $OrderLinesTable,
      OrderLine,
      $$OrderLinesTableFilterComposer,
      $$OrderLinesTableOrderingComposer,
      $$OrderLinesTableAnnotationComposer,
      $$OrderLinesTableCreateCompanionBuilder,
      $$OrderLinesTableUpdateCompanionBuilder,
      (OrderLine, $$OrderLinesTableReferences),
      OrderLine,
      PrefetchHooks Function({bool orderId})
    >;
typedef $$PaymentsTableCreateCompanionBuilder =
    PaymentsCompanion Function({
      required String id,
      required String orderId,
      required String method,
      required int amountMinor,
      Value<DateTime> takenAt,
      Value<String?> cashBreakdown,
      Value<String?> reference,
      Value<int> cashbackMinor,
      Value<int> gratuityMinor,
      Value<String?> entryMode,
      Value<String?> lineIds,
      Value<int> rowid,
    });
typedef $$PaymentsTableUpdateCompanionBuilder =
    PaymentsCompanion Function({
      Value<String> id,
      Value<String> orderId,
      Value<String> method,
      Value<int> amountMinor,
      Value<DateTime> takenAt,
      Value<String?> cashBreakdown,
      Value<String?> reference,
      Value<int> cashbackMinor,
      Value<int> gratuityMinor,
      Value<String?> entryMode,
      Value<String?> lineIds,
      Value<int> rowid,
    });

final class $$PaymentsTableReferences
    extends BaseReferences<_$AppDatabase, $PaymentsTable, Payment> {
  $$PaymentsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $OrdersTable _orderIdTable(_$AppDatabase db) =>
      db.orders.createAlias('payments__order_id__orders__id');

  $$OrdersTableProcessedTableManager get orderId {
    final $_column = $_itemColumn<String>('order_id')!;

    final manager = $$OrdersTableTableManager(
      $_db,
      $_db.orders,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_orderIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$PaymentsTableFilterComposer
    extends Composer<_$AppDatabase, $PaymentsTable> {
  $$PaymentsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get method => $composableBuilder(
    column: $table.method,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get amountMinor => $composableBuilder(
    column: $table.amountMinor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get takenAt => $composableBuilder(
    column: $table.takenAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get cashBreakdown => $composableBuilder(
    column: $table.cashBreakdown,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get reference => $composableBuilder(
    column: $table.reference,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get cashbackMinor => $composableBuilder(
    column: $table.cashbackMinor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get gratuityMinor => $composableBuilder(
    column: $table.gratuityMinor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get entryMode => $composableBuilder(
    column: $table.entryMode,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get lineIds => $composableBuilder(
    column: $table.lineIds,
    builder: (column) => ColumnFilters(column),
  );

  $$OrdersTableFilterComposer get orderId {
    final $$OrdersTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.orderId,
      referencedTable: $db.orders,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$OrdersTableFilterComposer(
            $db: $db,
            $table: $db.orders,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$PaymentsTableOrderingComposer
    extends Composer<_$AppDatabase, $PaymentsTable> {
  $$PaymentsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get method => $composableBuilder(
    column: $table.method,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get amountMinor => $composableBuilder(
    column: $table.amountMinor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get takenAt => $composableBuilder(
    column: $table.takenAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get cashBreakdown => $composableBuilder(
    column: $table.cashBreakdown,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get reference => $composableBuilder(
    column: $table.reference,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get cashbackMinor => $composableBuilder(
    column: $table.cashbackMinor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get gratuityMinor => $composableBuilder(
    column: $table.gratuityMinor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get entryMode => $composableBuilder(
    column: $table.entryMode,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get lineIds => $composableBuilder(
    column: $table.lineIds,
    builder: (column) => ColumnOrderings(column),
  );

  $$OrdersTableOrderingComposer get orderId {
    final $$OrdersTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.orderId,
      referencedTable: $db.orders,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$OrdersTableOrderingComposer(
            $db: $db,
            $table: $db.orders,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$PaymentsTableAnnotationComposer
    extends Composer<_$AppDatabase, $PaymentsTable> {
  $$PaymentsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get method =>
      $composableBuilder(column: $table.method, builder: (column) => column);

  GeneratedColumn<int> get amountMinor => $composableBuilder(
    column: $table.amountMinor,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get takenAt =>
      $composableBuilder(column: $table.takenAt, builder: (column) => column);

  GeneratedColumn<String> get cashBreakdown => $composableBuilder(
    column: $table.cashBreakdown,
    builder: (column) => column,
  );

  GeneratedColumn<String> get reference =>
      $composableBuilder(column: $table.reference, builder: (column) => column);

  GeneratedColumn<int> get cashbackMinor => $composableBuilder(
    column: $table.cashbackMinor,
    builder: (column) => column,
  );

  GeneratedColumn<int> get gratuityMinor => $composableBuilder(
    column: $table.gratuityMinor,
    builder: (column) => column,
  );

  GeneratedColumn<String> get entryMode =>
      $composableBuilder(column: $table.entryMode, builder: (column) => column);

  GeneratedColumn<String> get lineIds =>
      $composableBuilder(column: $table.lineIds, builder: (column) => column);

  $$OrdersTableAnnotationComposer get orderId {
    final $$OrdersTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.orderId,
      referencedTable: $db.orders,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$OrdersTableAnnotationComposer(
            $db: $db,
            $table: $db.orders,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$PaymentsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $PaymentsTable,
          Payment,
          $$PaymentsTableFilterComposer,
          $$PaymentsTableOrderingComposer,
          $$PaymentsTableAnnotationComposer,
          $$PaymentsTableCreateCompanionBuilder,
          $$PaymentsTableUpdateCompanionBuilder,
          (Payment, $$PaymentsTableReferences),
          Payment,
          PrefetchHooks Function({bool orderId})
        > {
  $$PaymentsTableTableManager(_$AppDatabase db, $PaymentsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PaymentsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PaymentsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PaymentsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> orderId = const Value.absent(),
                Value<String> method = const Value.absent(),
                Value<int> amountMinor = const Value.absent(),
                Value<DateTime> takenAt = const Value.absent(),
                Value<String?> cashBreakdown = const Value.absent(),
                Value<String?> reference = const Value.absent(),
                Value<int> cashbackMinor = const Value.absent(),
                Value<int> gratuityMinor = const Value.absent(),
                Value<String?> entryMode = const Value.absent(),
                Value<String?> lineIds = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PaymentsCompanion(
                id: id,
                orderId: orderId,
                method: method,
                amountMinor: amountMinor,
                takenAt: takenAt,
                cashBreakdown: cashBreakdown,
                reference: reference,
                cashbackMinor: cashbackMinor,
                gratuityMinor: gratuityMinor,
                entryMode: entryMode,
                lineIds: lineIds,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String orderId,
                required String method,
                required int amountMinor,
                Value<DateTime> takenAt = const Value.absent(),
                Value<String?> cashBreakdown = const Value.absent(),
                Value<String?> reference = const Value.absent(),
                Value<int> cashbackMinor = const Value.absent(),
                Value<int> gratuityMinor = const Value.absent(),
                Value<String?> entryMode = const Value.absent(),
                Value<String?> lineIds = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PaymentsCompanion.insert(
                id: id,
                orderId: orderId,
                method: method,
                amountMinor: amountMinor,
                takenAt: takenAt,
                cashBreakdown: cashBreakdown,
                reference: reference,
                cashbackMinor: cashbackMinor,
                gratuityMinor: gratuityMinor,
                entryMode: entryMode,
                lineIds: lineIds,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$PaymentsTable, Payment>(table),
                  $$PaymentsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({orderId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (orderId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.orderId,
                                referencedTable: $$PaymentsTableReferences
                                    ._orderIdTable(db),
                                referencedColumn: $$PaymentsTableReferences
                                    ._orderIdTable(db)
                                    .id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$PaymentsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $PaymentsTable,
      Payment,
      $$PaymentsTableFilterComposer,
      $$PaymentsTableOrderingComposer,
      $$PaymentsTableAnnotationComposer,
      $$PaymentsTableCreateCompanionBuilder,
      $$PaymentsTableUpdateCompanionBuilder,
      (Payment, $$PaymentsTableReferences),
      Payment,
      PrefetchHooks Function({bool orderId})
    >;
typedef $$OutboxEntriesTableCreateCompanionBuilder =
    OutboxEntriesCompanion Function({
      required String id,
      required String entity,
      required String entityId,
      required String payload,
      Value<int> attempts,
      Value<String?> lastError,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });
typedef $$OutboxEntriesTableUpdateCompanionBuilder =
    OutboxEntriesCompanion Function({
      Value<String> id,
      Value<String> entity,
      Value<String> entityId,
      Value<String> payload,
      Value<int> attempts,
      Value<String?> lastError,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });

class $$OutboxEntriesTableFilterComposer
    extends Composer<_$AppDatabase, $OutboxEntriesTable> {
  $$OutboxEntriesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get entity => $composableBuilder(
    column: $table.entity,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get entityId => $composableBuilder(
    column: $table.entityId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get attempts => $composableBuilder(
    column: $table.attempts,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get lastError => $composableBuilder(
    column: $table.lastError,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$OutboxEntriesTableOrderingComposer
    extends Composer<_$AppDatabase, $OutboxEntriesTable> {
  $$OutboxEntriesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get entity => $composableBuilder(
    column: $table.entity,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get entityId => $composableBuilder(
    column: $table.entityId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get attempts => $composableBuilder(
    column: $table.attempts,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get lastError => $composableBuilder(
    column: $table.lastError,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$OutboxEntriesTableAnnotationComposer
    extends Composer<_$AppDatabase, $OutboxEntriesTable> {
  $$OutboxEntriesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get entity =>
      $composableBuilder(column: $table.entity, builder: (column) => column);

  GeneratedColumn<String> get entityId =>
      $composableBuilder(column: $table.entityId, builder: (column) => column);

  GeneratedColumn<String> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => column);

  GeneratedColumn<int> get attempts =>
      $composableBuilder(column: $table.attempts, builder: (column) => column);

  GeneratedColumn<String> get lastError =>
      $composableBuilder(column: $table.lastError, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$OutboxEntriesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $OutboxEntriesTable,
          OutboxEntry,
          $$OutboxEntriesTableFilterComposer,
          $$OutboxEntriesTableOrderingComposer,
          $$OutboxEntriesTableAnnotationComposer,
          $$OutboxEntriesTableCreateCompanionBuilder,
          $$OutboxEntriesTableUpdateCompanionBuilder,
          (
            OutboxEntry,
            BaseReferences<_$AppDatabase, $OutboxEntriesTable, OutboxEntry>,
          ),
          OutboxEntry,
          PrefetchHooks Function()
        > {
  $$OutboxEntriesTableTableManager(_$AppDatabase db, $OutboxEntriesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$OutboxEntriesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$OutboxEntriesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$OutboxEntriesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> entity = const Value.absent(),
                Value<String> entityId = const Value.absent(),
                Value<String> payload = const Value.absent(),
                Value<int> attempts = const Value.absent(),
                Value<String?> lastError = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => OutboxEntriesCompanion(
                id: id,
                entity: entity,
                entityId: entityId,
                payload: payload,
                attempts: attempts,
                lastError: lastError,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String entity,
                required String entityId,
                required String payload,
                Value<int> attempts = const Value.absent(),
                Value<String?> lastError = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => OutboxEntriesCompanion.insert(
                id: id,
                entity: entity,
                entityId: entityId,
                payload: payload,
                attempts: attempts,
                lastError: lastError,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$OutboxEntriesTable, OutboxEntry>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $OutboxEntriesTable,
                    OutboxEntry
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$OutboxEntriesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $OutboxEntriesTable,
      OutboxEntry,
      $$OutboxEntriesTableFilterComposer,
      $$OutboxEntriesTableOrderingComposer,
      $$OutboxEntriesTableAnnotationComposer,
      $$OutboxEntriesTableCreateCompanionBuilder,
      $$OutboxEntriesTableUpdateCompanionBuilder,
      (
        OutboxEntry,
        BaseReferences<_$AppDatabase, $OutboxEntriesTable, OutboxEntry>,
      ),
      OutboxEntry,
      PrefetchHooks Function()
    >;
typedef $$TillSessionsTableCreateCompanionBuilder =
    TillSessionsCompanion Function({
      required String id,
      Value<DateTime> openedAt,
      Value<DateTime?> closedAt,
      Value<int?> zNumber,
      Value<int> openingFloatMinor,
      Value<int> rowid,
    });
typedef $$TillSessionsTableUpdateCompanionBuilder =
    TillSessionsCompanion Function({
      Value<String> id,
      Value<DateTime> openedAt,
      Value<DateTime?> closedAt,
      Value<int?> zNumber,
      Value<int> openingFloatMinor,
      Value<int> rowid,
    });

class $$TillSessionsTableFilterComposer
    extends Composer<_$AppDatabase, $TillSessionsTable> {
  $$TillSessionsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get openedAt => $composableBuilder(
    column: $table.openedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get closedAt => $composableBuilder(
    column: $table.closedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get zNumber => $composableBuilder(
    column: $table.zNumber,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get openingFloatMinor => $composableBuilder(
    column: $table.openingFloatMinor,
    builder: (column) => ColumnFilters(column),
  );
}

class $$TillSessionsTableOrderingComposer
    extends Composer<_$AppDatabase, $TillSessionsTable> {
  $$TillSessionsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get openedAt => $composableBuilder(
    column: $table.openedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get closedAt => $composableBuilder(
    column: $table.closedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get zNumber => $composableBuilder(
    column: $table.zNumber,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get openingFloatMinor => $composableBuilder(
    column: $table.openingFloatMinor,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$TillSessionsTableAnnotationComposer
    extends Composer<_$AppDatabase, $TillSessionsTable> {
  $$TillSessionsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<DateTime> get openedAt =>
      $composableBuilder(column: $table.openedAt, builder: (column) => column);

  GeneratedColumn<DateTime> get closedAt =>
      $composableBuilder(column: $table.closedAt, builder: (column) => column);

  GeneratedColumn<int> get zNumber =>
      $composableBuilder(column: $table.zNumber, builder: (column) => column);

  GeneratedColumn<int> get openingFloatMinor => $composableBuilder(
    column: $table.openingFloatMinor,
    builder: (column) => column,
  );
}

class $$TillSessionsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $TillSessionsTable,
          TillSession,
          $$TillSessionsTableFilterComposer,
          $$TillSessionsTableOrderingComposer,
          $$TillSessionsTableAnnotationComposer,
          $$TillSessionsTableCreateCompanionBuilder,
          $$TillSessionsTableUpdateCompanionBuilder,
          (
            TillSession,
            BaseReferences<_$AppDatabase, $TillSessionsTable, TillSession>,
          ),
          TillSession,
          PrefetchHooks Function()
        > {
  $$TillSessionsTableTableManager(_$AppDatabase db, $TillSessionsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$TillSessionsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$TillSessionsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$TillSessionsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<DateTime> openedAt = const Value.absent(),
                Value<DateTime?> closedAt = const Value.absent(),
                Value<int?> zNumber = const Value.absent(),
                Value<int> openingFloatMinor = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => TillSessionsCompanion(
                id: id,
                openedAt: openedAt,
                closedAt: closedAt,
                zNumber: zNumber,
                openingFloatMinor: openingFloatMinor,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                Value<DateTime> openedAt = const Value.absent(),
                Value<DateTime?> closedAt = const Value.absent(),
                Value<int?> zNumber = const Value.absent(),
                Value<int> openingFloatMinor = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => TillSessionsCompanion.insert(
                id: id,
                openedAt: openedAt,
                closedAt: closedAt,
                zNumber: zNumber,
                openingFloatMinor: openingFloatMinor,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$TillSessionsTable, TillSession>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $TillSessionsTable,
                    TillSession
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$TillSessionsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $TillSessionsTable,
      TillSession,
      $$TillSessionsTableFilterComposer,
      $$TillSessionsTableOrderingComposer,
      $$TillSessionsTableAnnotationComposer,
      $$TillSessionsTableCreateCompanionBuilder,
      $$TillSessionsTableUpdateCompanionBuilder,
      (
        TillSession,
        BaseReferences<_$AppDatabase, $TillSessionsTable, TillSession>,
      ),
      TillSession,
      PrefetchHooks Function()
    >;
typedef $$TillEventsTableCreateCompanionBuilder =
    TillEventsCompanion Function({
      required String id,
      required String sessionId,
      required String kind,
      Value<int> amountMinor,
      Value<String?> note,
      Value<String?> staffName,
      Value<DateTime> at,
      Value<String?> reason,
      Value<int?> pluId,
      Value<double?> quantity,
      Value<int> cashMinor,
      Value<int> rowid,
    });
typedef $$TillEventsTableUpdateCompanionBuilder =
    TillEventsCompanion Function({
      Value<String> id,
      Value<String> sessionId,
      Value<String> kind,
      Value<int> amountMinor,
      Value<String?> note,
      Value<String?> staffName,
      Value<DateTime> at,
      Value<String?> reason,
      Value<int?> pluId,
      Value<double?> quantity,
      Value<int> cashMinor,
      Value<int> rowid,
    });

class $$TillEventsTableFilterComposer
    extends Composer<_$AppDatabase, $TillEventsTable> {
  $$TillEventsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sessionId => $composableBuilder(
    column: $table.sessionId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get amountMinor => $composableBuilder(
    column: $table.amountMinor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get staffName => $composableBuilder(
    column: $table.staffName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get at => $composableBuilder(
    column: $table.at,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get reason => $composableBuilder(
    column: $table.reason,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get pluId => $composableBuilder(
    column: $table.pluId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get quantity => $composableBuilder(
    column: $table.quantity,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get cashMinor => $composableBuilder(
    column: $table.cashMinor,
    builder: (column) => ColumnFilters(column),
  );
}

class $$TillEventsTableOrderingComposer
    extends Composer<_$AppDatabase, $TillEventsTable> {
  $$TillEventsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sessionId => $composableBuilder(
    column: $table.sessionId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get amountMinor => $composableBuilder(
    column: $table.amountMinor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get staffName => $composableBuilder(
    column: $table.staffName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get at => $composableBuilder(
    column: $table.at,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get reason => $composableBuilder(
    column: $table.reason,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get pluId => $composableBuilder(
    column: $table.pluId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get quantity => $composableBuilder(
    column: $table.quantity,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get cashMinor => $composableBuilder(
    column: $table.cashMinor,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$TillEventsTableAnnotationComposer
    extends Composer<_$AppDatabase, $TillEventsTable> {
  $$TillEventsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get sessionId =>
      $composableBuilder(column: $table.sessionId, builder: (column) => column);

  GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<int> get amountMinor => $composableBuilder(
    column: $table.amountMinor,
    builder: (column) => column,
  );

  GeneratedColumn<String> get note =>
      $composableBuilder(column: $table.note, builder: (column) => column);

  GeneratedColumn<String> get staffName =>
      $composableBuilder(column: $table.staffName, builder: (column) => column);

  GeneratedColumn<DateTime> get at =>
      $composableBuilder(column: $table.at, builder: (column) => column);

  GeneratedColumn<String> get reason =>
      $composableBuilder(column: $table.reason, builder: (column) => column);

  GeneratedColumn<int> get pluId =>
      $composableBuilder(column: $table.pluId, builder: (column) => column);

  GeneratedColumn<double> get quantity =>
      $composableBuilder(column: $table.quantity, builder: (column) => column);

  GeneratedColumn<int> get cashMinor =>
      $composableBuilder(column: $table.cashMinor, builder: (column) => column);
}

class $$TillEventsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $TillEventsTable,
          TillEvent,
          $$TillEventsTableFilterComposer,
          $$TillEventsTableOrderingComposer,
          $$TillEventsTableAnnotationComposer,
          $$TillEventsTableCreateCompanionBuilder,
          $$TillEventsTableUpdateCompanionBuilder,
          (
            TillEvent,
            BaseReferences<_$AppDatabase, $TillEventsTable, TillEvent>,
          ),
          TillEvent,
          PrefetchHooks Function()
        > {
  $$TillEventsTableTableManager(_$AppDatabase db, $TillEventsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$TillEventsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$TillEventsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$TillEventsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> sessionId = const Value.absent(),
                Value<String> kind = const Value.absent(),
                Value<int> amountMinor = const Value.absent(),
                Value<String?> note = const Value.absent(),
                Value<String?> staffName = const Value.absent(),
                Value<DateTime> at = const Value.absent(),
                Value<String?> reason = const Value.absent(),
                Value<int?> pluId = const Value.absent(),
                Value<double?> quantity = const Value.absent(),
                Value<int> cashMinor = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => TillEventsCompanion(
                id: id,
                sessionId: sessionId,
                kind: kind,
                amountMinor: amountMinor,
                note: note,
                staffName: staffName,
                at: at,
                reason: reason,
                pluId: pluId,
                quantity: quantity,
                cashMinor: cashMinor,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String sessionId,
                required String kind,
                Value<int> amountMinor = const Value.absent(),
                Value<String?> note = const Value.absent(),
                Value<String?> staffName = const Value.absent(),
                Value<DateTime> at = const Value.absent(),
                Value<String?> reason = const Value.absent(),
                Value<int?> pluId = const Value.absent(),
                Value<double?> quantity = const Value.absent(),
                Value<int> cashMinor = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => TillEventsCompanion.insert(
                id: id,
                sessionId: sessionId,
                kind: kind,
                amountMinor: amountMinor,
                note: note,
                staffName: staffName,
                at: at,
                reason: reason,
                pluId: pluId,
                quantity: quantity,
                cashMinor: cashMinor,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$TillEventsTable, TillEvent>(table),
                  BaseReferences<_$AppDatabase, $TillEventsTable, TillEvent>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$TillEventsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $TillEventsTable,
      TillEvent,
      $$TillEventsTableFilterComposer,
      $$TillEventsTableOrderingComposer,
      $$TillEventsTableAnnotationComposer,
      $$TillEventsTableCreateCompanionBuilder,
      $$TillEventsTableUpdateCompanionBuilder,
      (TillEvent, BaseReferences<_$AppDatabase, $TillEventsTable, TillEvent>),
      TillEvent,
      PrefetchHooks Function()
    >;
typedef $$DiningTablesTableCreateCompanionBuilder =
    DiningTablesCompanion Function({Value<int> number, Value<String?> label});
typedef $$DiningTablesTableUpdateCompanionBuilder =
    DiningTablesCompanion Function({Value<int> number, Value<String?> label});

class $$DiningTablesTableFilterComposer
    extends Composer<_$AppDatabase, $DiningTablesTable> {
  $$DiningTablesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get number => $composableBuilder(
    column: $table.number,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get label => $composableBuilder(
    column: $table.label,
    builder: (column) => ColumnFilters(column),
  );
}

class $$DiningTablesTableOrderingComposer
    extends Composer<_$AppDatabase, $DiningTablesTable> {
  $$DiningTablesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get number => $composableBuilder(
    column: $table.number,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get label => $composableBuilder(
    column: $table.label,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$DiningTablesTableAnnotationComposer
    extends Composer<_$AppDatabase, $DiningTablesTable> {
  $$DiningTablesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get number =>
      $composableBuilder(column: $table.number, builder: (column) => column);

  GeneratedColumn<String> get label =>
      $composableBuilder(column: $table.label, builder: (column) => column);
}

class $$DiningTablesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $DiningTablesTable,
          DiningTable,
          $$DiningTablesTableFilterComposer,
          $$DiningTablesTableOrderingComposer,
          $$DiningTablesTableAnnotationComposer,
          $$DiningTablesTableCreateCompanionBuilder,
          $$DiningTablesTableUpdateCompanionBuilder,
          (
            DiningTable,
            BaseReferences<_$AppDatabase, $DiningTablesTable, DiningTable>,
          ),
          DiningTable,
          PrefetchHooks Function()
        > {
  $$DiningTablesTableTableManager(_$AppDatabase db, $DiningTablesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$DiningTablesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$DiningTablesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$DiningTablesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> number = const Value.absent(),
                Value<String?> label = const Value.absent(),
              }) => DiningTablesCompanion(number: number, label: label),
          createCompanionCallback:
              ({
                Value<int> number = const Value.absent(),
                Value<String?> label = const Value.absent(),
              }) => DiningTablesCompanion.insert(number: number, label: label),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$DiningTablesTable, DiningTable>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $DiningTablesTable,
                    DiningTable
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$DiningTablesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $DiningTablesTable,
      DiningTable,
      $$DiningTablesTableFilterComposer,
      $$DiningTablesTableOrderingComposer,
      $$DiningTablesTableAnnotationComposer,
      $$DiningTablesTableCreateCompanionBuilder,
      $$DiningTablesTableUpdateCompanionBuilder,
      (
        DiningTable,
        BaseReferences<_$AppDatabase, $DiningTablesTable, DiningTable>,
      ),
      DiningTable,
      PrefetchHooks Function()
    >;
typedef $$CustomersTableCreateCompanionBuilder =
    CustomersCompanion Function({
      required String id,
      required String name,
      Value<String?> phone,
      Value<String?> email,
      Value<String?> cardNumber,
      Value<int> pointsBalance,
      Value<DateTime?> membershipExpiry,
      Value<DateTime?> syncedAt,
      Value<int> rowid,
    });
typedef $$CustomersTableUpdateCompanionBuilder =
    CustomersCompanion Function({
      Value<String> id,
      Value<String> name,
      Value<String?> phone,
      Value<String?> email,
      Value<String?> cardNumber,
      Value<int> pointsBalance,
      Value<DateTime?> membershipExpiry,
      Value<DateTime?> syncedAt,
      Value<int> rowid,
    });

final class $$CustomersTableReferences
    extends BaseReferences<_$AppDatabase, $CustomersTable, Customer> {
  $$CustomersTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$LoyaltyEntriesTable, List<LoyaltyEntry>>
  _loyaltyEntriesRefsTable(_$AppDatabase db) => MultiTypedResultKey.fromTable(
    db.loyaltyEntries,
    aliasName: 'customers__id__loyalty_entries__customer_id',
  );

  $$LoyaltyEntriesTableProcessedTableManager get loyaltyEntriesRefs {
    final manager = $$LoyaltyEntriesTableTableManager(
      $_db,
      $_db.loyaltyEntries,
    ).filter((f) => f.customerId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_loyaltyEntriesRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$CustomersTableFilterComposer
    extends Composer<_$AppDatabase, $CustomersTable> {
  $$CustomersTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get phone => $composableBuilder(
    column: $table.phone,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get email => $composableBuilder(
    column: $table.email,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get cardNumber => $composableBuilder(
    column: $table.cardNumber,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get pointsBalance => $composableBuilder(
    column: $table.pointsBalance,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get membershipExpiry => $composableBuilder(
    column: $table.membershipExpiry,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get syncedAt => $composableBuilder(
    column: $table.syncedAt,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> loyaltyEntriesRefs(
    Expression<bool> Function($$LoyaltyEntriesTableFilterComposer f) f,
  ) {
    final $$LoyaltyEntriesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.loyaltyEntries,
      getReferencedColumn: (t) => t.customerId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$LoyaltyEntriesTableFilterComposer(
            $db: $db,
            $table: $db.loyaltyEntries,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$CustomersTableOrderingComposer
    extends Composer<_$AppDatabase, $CustomersTable> {
  $$CustomersTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get phone => $composableBuilder(
    column: $table.phone,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get email => $composableBuilder(
    column: $table.email,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get cardNumber => $composableBuilder(
    column: $table.cardNumber,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get pointsBalance => $composableBuilder(
    column: $table.pointsBalance,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get membershipExpiry => $composableBuilder(
    column: $table.membershipExpiry,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get syncedAt => $composableBuilder(
    column: $table.syncedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$CustomersTableAnnotationComposer
    extends Composer<_$AppDatabase, $CustomersTable> {
  $$CustomersTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get phone =>
      $composableBuilder(column: $table.phone, builder: (column) => column);

  GeneratedColumn<String> get email =>
      $composableBuilder(column: $table.email, builder: (column) => column);

  GeneratedColumn<String> get cardNumber => $composableBuilder(
    column: $table.cardNumber,
    builder: (column) => column,
  );

  GeneratedColumn<int> get pointsBalance => $composableBuilder(
    column: $table.pointsBalance,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get membershipExpiry => $composableBuilder(
    column: $table.membershipExpiry,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get syncedAt =>
      $composableBuilder(column: $table.syncedAt, builder: (column) => column);

  Expression<T> loyaltyEntriesRefs<T extends Object>(
    Expression<T> Function($$LoyaltyEntriesTableAnnotationComposer a) f,
  ) {
    final $$LoyaltyEntriesTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.loyaltyEntries,
      getReferencedColumn: (t) => t.customerId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$LoyaltyEntriesTableAnnotationComposer(
            $db: $db,
            $table: $db.loyaltyEntries,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$CustomersTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $CustomersTable,
          Customer,
          $$CustomersTableFilterComposer,
          $$CustomersTableOrderingComposer,
          $$CustomersTableAnnotationComposer,
          $$CustomersTableCreateCompanionBuilder,
          $$CustomersTableUpdateCompanionBuilder,
          (Customer, $$CustomersTableReferences),
          Customer,
          PrefetchHooks Function({bool loyaltyEntriesRefs})
        > {
  $$CustomersTableTableManager(_$AppDatabase db, $CustomersTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$CustomersTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$CustomersTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$CustomersTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String?> phone = const Value.absent(),
                Value<String?> email = const Value.absent(),
                Value<String?> cardNumber = const Value.absent(),
                Value<int> pointsBalance = const Value.absent(),
                Value<DateTime?> membershipExpiry = const Value.absent(),
                Value<DateTime?> syncedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => CustomersCompanion(
                id: id,
                name: name,
                phone: phone,
                email: email,
                cardNumber: cardNumber,
                pointsBalance: pointsBalance,
                membershipExpiry: membershipExpiry,
                syncedAt: syncedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String name,
                Value<String?> phone = const Value.absent(),
                Value<String?> email = const Value.absent(),
                Value<String?> cardNumber = const Value.absent(),
                Value<int> pointsBalance = const Value.absent(),
                Value<DateTime?> membershipExpiry = const Value.absent(),
                Value<DateTime?> syncedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => CustomersCompanion.insert(
                id: id,
                name: name,
                phone: phone,
                email: email,
                cardNumber: cardNumber,
                pointsBalance: pointsBalance,
                membershipExpiry: membershipExpiry,
                syncedAt: syncedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$CustomersTable, Customer>(table),
                  $$CustomersTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({loyaltyEntriesRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [
                if (loyaltyEntriesRefs) db.loyaltyEntries,
              ],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (loyaltyEntriesRefs)
                    await $_getPrefetchedDataByColumns<
                      Customer,
                      $CustomersTable,
                      LoyaltyEntry,
                      $LoyaltyEntriesTable
                    >(
                      currentTable: table,
                      referencedTable: $$CustomersTableReferences
                          ._loyaltyEntriesRefsTable(db),
                      managerFromTypedResult: (p0) =>
                          $$CustomersTableReferences(
                            db,
                            table,
                            p0,
                          ).loyaltyEntriesRefs,
                      currentColumn: 'id',
                      referencedColumn: 'customer_id',
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$CustomersTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $CustomersTable,
      Customer,
      $$CustomersTableFilterComposer,
      $$CustomersTableOrderingComposer,
      $$CustomersTableAnnotationComposer,
      $$CustomersTableCreateCompanionBuilder,
      $$CustomersTableUpdateCompanionBuilder,
      (Customer, $$CustomersTableReferences),
      Customer,
      PrefetchHooks Function({bool loyaltyEntriesRefs})
    >;
typedef $$LoyaltyEntriesTableCreateCompanionBuilder =
    LoyaltyEntriesCompanion Function({
      required String id,
      required String customerId,
      Value<String?> orderId,
      required int points,
      required String reason,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });
typedef $$LoyaltyEntriesTableUpdateCompanionBuilder =
    LoyaltyEntriesCompanion Function({
      Value<String> id,
      Value<String> customerId,
      Value<String?> orderId,
      Value<int> points,
      Value<String> reason,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });

final class $$LoyaltyEntriesTableReferences
    extends BaseReferences<_$AppDatabase, $LoyaltyEntriesTable, LoyaltyEntry> {
  $$LoyaltyEntriesTableReferences(
    super.$_db,
    super.$_table,
    super.$_typedResult,
  );

  static $CustomersTable _customerIdTable(_$AppDatabase db) =>
      db.customers.createAlias('loyalty_entries__customer_id__customers__id');

  $$CustomersTableProcessedTableManager get customerId {
    final $_column = $_itemColumn<String>('customer_id')!;

    final manager = $$CustomersTableTableManager(
      $_db,
      $_db.customers,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_customerIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$LoyaltyEntriesTableFilterComposer
    extends Composer<_$AppDatabase, $LoyaltyEntriesTable> {
  $$LoyaltyEntriesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get orderId => $composableBuilder(
    column: $table.orderId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get points => $composableBuilder(
    column: $table.points,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get reason => $composableBuilder(
    column: $table.reason,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  $$CustomersTableFilterComposer get customerId {
    final $$CustomersTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.customerId,
      referencedTable: $db.customers,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$CustomersTableFilterComposer(
            $db: $db,
            $table: $db.customers,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$LoyaltyEntriesTableOrderingComposer
    extends Composer<_$AppDatabase, $LoyaltyEntriesTable> {
  $$LoyaltyEntriesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get orderId => $composableBuilder(
    column: $table.orderId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get points => $composableBuilder(
    column: $table.points,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get reason => $composableBuilder(
    column: $table.reason,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  $$CustomersTableOrderingComposer get customerId {
    final $$CustomersTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.customerId,
      referencedTable: $db.customers,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$CustomersTableOrderingComposer(
            $db: $db,
            $table: $db.customers,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$LoyaltyEntriesTableAnnotationComposer
    extends Composer<_$AppDatabase, $LoyaltyEntriesTable> {
  $$LoyaltyEntriesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get orderId =>
      $composableBuilder(column: $table.orderId, builder: (column) => column);

  GeneratedColumn<int> get points =>
      $composableBuilder(column: $table.points, builder: (column) => column);

  GeneratedColumn<String> get reason =>
      $composableBuilder(column: $table.reason, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  $$CustomersTableAnnotationComposer get customerId {
    final $$CustomersTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.customerId,
      referencedTable: $db.customers,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$CustomersTableAnnotationComposer(
            $db: $db,
            $table: $db.customers,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$LoyaltyEntriesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $LoyaltyEntriesTable,
          LoyaltyEntry,
          $$LoyaltyEntriesTableFilterComposer,
          $$LoyaltyEntriesTableOrderingComposer,
          $$LoyaltyEntriesTableAnnotationComposer,
          $$LoyaltyEntriesTableCreateCompanionBuilder,
          $$LoyaltyEntriesTableUpdateCompanionBuilder,
          (LoyaltyEntry, $$LoyaltyEntriesTableReferences),
          LoyaltyEntry,
          PrefetchHooks Function({bool customerId})
        > {
  $$LoyaltyEntriesTableTableManager(
    _$AppDatabase db,
    $LoyaltyEntriesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$LoyaltyEntriesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$LoyaltyEntriesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$LoyaltyEntriesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> customerId = const Value.absent(),
                Value<String?> orderId = const Value.absent(),
                Value<int> points = const Value.absent(),
                Value<String> reason = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LoyaltyEntriesCompanion(
                id: id,
                customerId: customerId,
                orderId: orderId,
                points: points,
                reason: reason,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String customerId,
                Value<String?> orderId = const Value.absent(),
                required int points,
                required String reason,
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LoyaltyEntriesCompanion.insert(
                id: id,
                customerId: customerId,
                orderId: orderId,
                points: points,
                reason: reason,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$LoyaltyEntriesTable, LoyaltyEntry>(table),
                  $$LoyaltyEntriesTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({customerId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (customerId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.customerId,
                                referencedTable: $$LoyaltyEntriesTableReferences
                                    ._customerIdTable(db),
                                referencedColumn:
                                    $$LoyaltyEntriesTableReferences
                                        ._customerIdTable(db)
                                        .id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$LoyaltyEntriesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $LoyaltyEntriesTable,
      LoyaltyEntry,
      $$LoyaltyEntriesTableFilterComposer,
      $$LoyaltyEntriesTableOrderingComposer,
      $$LoyaltyEntriesTableAnnotationComposer,
      $$LoyaltyEntriesTableCreateCompanionBuilder,
      $$LoyaltyEntriesTableUpdateCompanionBuilder,
      (LoyaltyEntry, $$LoyaltyEntriesTableReferences),
      LoyaltyEntry,
      PrefetchHooks Function({bool customerId})
    >;
typedef $$MixMatchDealsTableCreateCompanionBuilder =
    MixMatchDealsCompanion Function({
      Value<int> id,
      required String name,
      Value<int> triggerQty,
      required int dealPriceMinor,
      Value<bool> active,
    });
typedef $$MixMatchDealsTableUpdateCompanionBuilder =
    MixMatchDealsCompanion Function({
      Value<int> id,
      Value<String> name,
      Value<int> triggerQty,
      Value<int> dealPriceMinor,
      Value<bool> active,
    });

class $$MixMatchDealsTableFilterComposer
    extends Composer<_$AppDatabase, $MixMatchDealsTable> {
  $$MixMatchDealsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get triggerQty => $composableBuilder(
    column: $table.triggerQty,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get dealPriceMinor => $composableBuilder(
    column: $table.dealPriceMinor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get active => $composableBuilder(
    column: $table.active,
    builder: (column) => ColumnFilters(column),
  );
}

class $$MixMatchDealsTableOrderingComposer
    extends Composer<_$AppDatabase, $MixMatchDealsTable> {
  $$MixMatchDealsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get triggerQty => $composableBuilder(
    column: $table.triggerQty,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get dealPriceMinor => $composableBuilder(
    column: $table.dealPriceMinor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get active => $composableBuilder(
    column: $table.active,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$MixMatchDealsTableAnnotationComposer
    extends Composer<_$AppDatabase, $MixMatchDealsTable> {
  $$MixMatchDealsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<int> get triggerQty => $composableBuilder(
    column: $table.triggerQty,
    builder: (column) => column,
  );

  GeneratedColumn<int> get dealPriceMinor => $composableBuilder(
    column: $table.dealPriceMinor,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get active =>
      $composableBuilder(column: $table.active, builder: (column) => column);
}

class $$MixMatchDealsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $MixMatchDealsTable,
          MixMatchDeal,
          $$MixMatchDealsTableFilterComposer,
          $$MixMatchDealsTableOrderingComposer,
          $$MixMatchDealsTableAnnotationComposer,
          $$MixMatchDealsTableCreateCompanionBuilder,
          $$MixMatchDealsTableUpdateCompanionBuilder,
          (
            MixMatchDeal,
            BaseReferences<_$AppDatabase, $MixMatchDealsTable, MixMatchDeal>,
          ),
          MixMatchDeal,
          PrefetchHooks Function()
        > {
  $$MixMatchDealsTableTableManager(_$AppDatabase db, $MixMatchDealsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$MixMatchDealsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$MixMatchDealsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$MixMatchDealsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<int> triggerQty = const Value.absent(),
                Value<int> dealPriceMinor = const Value.absent(),
                Value<bool> active = const Value.absent(),
              }) => MixMatchDealsCompanion(
                id: id,
                name: name,
                triggerQty: triggerQty,
                dealPriceMinor: dealPriceMinor,
                active: active,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String name,
                Value<int> triggerQty = const Value.absent(),
                required int dealPriceMinor,
                Value<bool> active = const Value.absent(),
              }) => MixMatchDealsCompanion.insert(
                id: id,
                name: name,
                triggerQty: triggerQty,
                dealPriceMinor: dealPriceMinor,
                active: active,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$MixMatchDealsTable, MixMatchDeal>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $MixMatchDealsTable,
                    MixMatchDeal
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$MixMatchDealsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $MixMatchDealsTable,
      MixMatchDeal,
      $$MixMatchDealsTableFilterComposer,
      $$MixMatchDealsTableOrderingComposer,
      $$MixMatchDealsTableAnnotationComposer,
      $$MixMatchDealsTableCreateCompanionBuilder,
      $$MixMatchDealsTableUpdateCompanionBuilder,
      (
        MixMatchDeal,
        BaseReferences<_$AppDatabase, $MixMatchDealsTable, MixMatchDeal>,
      ),
      MixMatchDeal,
      PrefetchHooks Function()
    >;
typedef $$MixMatchProductsTableCreateCompanionBuilder =
    MixMatchProductsCompanion Function({
      required int dealId,
      required int pluId,
      Value<int> rowid,
    });
typedef $$MixMatchProductsTableUpdateCompanionBuilder =
    MixMatchProductsCompanion Function({
      Value<int> dealId,
      Value<int> pluId,
      Value<int> rowid,
    });

class $$MixMatchProductsTableFilterComposer
    extends Composer<_$AppDatabase, $MixMatchProductsTable> {
  $$MixMatchProductsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get dealId => $composableBuilder(
    column: $table.dealId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get pluId => $composableBuilder(
    column: $table.pluId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$MixMatchProductsTableOrderingComposer
    extends Composer<_$AppDatabase, $MixMatchProductsTable> {
  $$MixMatchProductsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get dealId => $composableBuilder(
    column: $table.dealId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get pluId => $composableBuilder(
    column: $table.pluId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$MixMatchProductsTableAnnotationComposer
    extends Composer<_$AppDatabase, $MixMatchProductsTable> {
  $$MixMatchProductsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get dealId =>
      $composableBuilder(column: $table.dealId, builder: (column) => column);

  GeneratedColumn<int> get pluId =>
      $composableBuilder(column: $table.pluId, builder: (column) => column);
}

class $$MixMatchProductsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $MixMatchProductsTable,
          MixMatchProduct,
          $$MixMatchProductsTableFilterComposer,
          $$MixMatchProductsTableOrderingComposer,
          $$MixMatchProductsTableAnnotationComposer,
          $$MixMatchProductsTableCreateCompanionBuilder,
          $$MixMatchProductsTableUpdateCompanionBuilder,
          (
            MixMatchProduct,
            BaseReferences<
              _$AppDatabase,
              $MixMatchProductsTable,
              MixMatchProduct
            >,
          ),
          MixMatchProduct,
          PrefetchHooks Function()
        > {
  $$MixMatchProductsTableTableManager(
    _$AppDatabase db,
    $MixMatchProductsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$MixMatchProductsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$MixMatchProductsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$MixMatchProductsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> dealId = const Value.absent(),
                Value<int> pluId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => MixMatchProductsCompanion(
                dealId: dealId,
                pluId: pluId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required int dealId,
                required int pluId,
                Value<int> rowid = const Value.absent(),
              }) => MixMatchProductsCompanion.insert(
                dealId: dealId,
                pluId: pluId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$MixMatchProductsTable, MixMatchProduct>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $MixMatchProductsTable,
                    MixMatchProduct
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$MixMatchProductsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $MixMatchProductsTable,
      MixMatchProduct,
      $$MixMatchProductsTableFilterComposer,
      $$MixMatchProductsTableOrderingComposer,
      $$MixMatchProductsTableAnnotationComposer,
      $$MixMatchProductsTableCreateCompanionBuilder,
      $$MixMatchProductsTableUpdateCompanionBuilder,
      (
        MixMatchProduct,
        BaseReferences<_$AppDatabase, $MixMatchProductsTable, MixMatchProduct>,
      ),
      MixMatchProduct,
      PrefetchHooks Function()
    >;
typedef $$DepartmentsTableCreateCompanionBuilder =
    DepartmentsCompanion Function({
      required String name,
      Value<String?> emoji,
      Value<String?> imageUrl,
      Value<String?> buttonColor,
      Value<int> sortOrder,
      Value<int> rowid,
    });
typedef $$DepartmentsTableUpdateCompanionBuilder =
    DepartmentsCompanion Function({
      Value<String> name,
      Value<String?> emoji,
      Value<String?> imageUrl,
      Value<String?> buttonColor,
      Value<int> sortOrder,
      Value<int> rowid,
    });

class $$DepartmentsTableFilterComposer
    extends Composer<_$AppDatabase, $DepartmentsTable> {
  $$DepartmentsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get emoji => $composableBuilder(
    column: $table.emoji,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get imageUrl => $composableBuilder(
    column: $table.imageUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get buttonColor => $composableBuilder(
    column: $table.buttonColor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get sortOrder => $composableBuilder(
    column: $table.sortOrder,
    builder: (column) => ColumnFilters(column),
  );
}

class $$DepartmentsTableOrderingComposer
    extends Composer<_$AppDatabase, $DepartmentsTable> {
  $$DepartmentsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get emoji => $composableBuilder(
    column: $table.emoji,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get imageUrl => $composableBuilder(
    column: $table.imageUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get buttonColor => $composableBuilder(
    column: $table.buttonColor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get sortOrder => $composableBuilder(
    column: $table.sortOrder,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$DepartmentsTableAnnotationComposer
    extends Composer<_$AppDatabase, $DepartmentsTable> {
  $$DepartmentsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get emoji =>
      $composableBuilder(column: $table.emoji, builder: (column) => column);

  GeneratedColumn<String> get imageUrl =>
      $composableBuilder(column: $table.imageUrl, builder: (column) => column);

  GeneratedColumn<String> get buttonColor => $composableBuilder(
    column: $table.buttonColor,
    builder: (column) => column,
  );

  GeneratedColumn<int> get sortOrder =>
      $composableBuilder(column: $table.sortOrder, builder: (column) => column);
}

class $$DepartmentsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $DepartmentsTable,
          Department,
          $$DepartmentsTableFilterComposer,
          $$DepartmentsTableOrderingComposer,
          $$DepartmentsTableAnnotationComposer,
          $$DepartmentsTableCreateCompanionBuilder,
          $$DepartmentsTableUpdateCompanionBuilder,
          (
            Department,
            BaseReferences<_$AppDatabase, $DepartmentsTable, Department>,
          ),
          Department,
          PrefetchHooks Function()
        > {
  $$DepartmentsTableTableManager(_$AppDatabase db, $DepartmentsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$DepartmentsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$DepartmentsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$DepartmentsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> name = const Value.absent(),
                Value<String?> emoji = const Value.absent(),
                Value<String?> imageUrl = const Value.absent(),
                Value<String?> buttonColor = const Value.absent(),
                Value<int> sortOrder = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DepartmentsCompanion(
                name: name,
                emoji: emoji,
                imageUrl: imageUrl,
                buttonColor: buttonColor,
                sortOrder: sortOrder,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String name,
                Value<String?> emoji = const Value.absent(),
                Value<String?> imageUrl = const Value.absent(),
                Value<String?> buttonColor = const Value.absent(),
                Value<int> sortOrder = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DepartmentsCompanion.insert(
                name: name,
                emoji: emoji,
                imageUrl: imageUrl,
                buttonColor: buttonColor,
                sortOrder: sortOrder,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$DepartmentsTable, Department>(table),
                  BaseReferences<_$AppDatabase, $DepartmentsTable, Department>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$DepartmentsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $DepartmentsTable,
      Department,
      $$DepartmentsTableFilterComposer,
      $$DepartmentsTableOrderingComposer,
      $$DepartmentsTableAnnotationComposer,
      $$DepartmentsTableCreateCompanionBuilder,
      $$DepartmentsTableUpdateCompanionBuilder,
      (
        Department,
        BaseReferences<_$AppDatabase, $DepartmentsTable, Department>,
      ),
      Department,
      PrefetchHooks Function()
    >;
typedef $$CashDenominationsTableCreateCompanionBuilder =
    CashDenominationsCompanion Function({
      Value<int> valueMinor,
      required String label,
      Value<String?> imageUrl,
      Value<int> sortOrder,
    });
typedef $$CashDenominationsTableUpdateCompanionBuilder =
    CashDenominationsCompanion Function({
      Value<int> valueMinor,
      Value<String> label,
      Value<String?> imageUrl,
      Value<int> sortOrder,
    });

class $$CashDenominationsTableFilterComposer
    extends Composer<_$AppDatabase, $CashDenominationsTable> {
  $$CashDenominationsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get valueMinor => $composableBuilder(
    column: $table.valueMinor,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get label => $composableBuilder(
    column: $table.label,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get imageUrl => $composableBuilder(
    column: $table.imageUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get sortOrder => $composableBuilder(
    column: $table.sortOrder,
    builder: (column) => ColumnFilters(column),
  );
}

class $$CashDenominationsTableOrderingComposer
    extends Composer<_$AppDatabase, $CashDenominationsTable> {
  $$CashDenominationsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get valueMinor => $composableBuilder(
    column: $table.valueMinor,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get label => $composableBuilder(
    column: $table.label,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get imageUrl => $composableBuilder(
    column: $table.imageUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get sortOrder => $composableBuilder(
    column: $table.sortOrder,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$CashDenominationsTableAnnotationComposer
    extends Composer<_$AppDatabase, $CashDenominationsTable> {
  $$CashDenominationsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get valueMinor => $composableBuilder(
    column: $table.valueMinor,
    builder: (column) => column,
  );

  GeneratedColumn<String> get label =>
      $composableBuilder(column: $table.label, builder: (column) => column);

  GeneratedColumn<String> get imageUrl =>
      $composableBuilder(column: $table.imageUrl, builder: (column) => column);

  GeneratedColumn<int> get sortOrder =>
      $composableBuilder(column: $table.sortOrder, builder: (column) => column);
}

class $$CashDenominationsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $CashDenominationsTable,
          CashDenomination,
          $$CashDenominationsTableFilterComposer,
          $$CashDenominationsTableOrderingComposer,
          $$CashDenominationsTableAnnotationComposer,
          $$CashDenominationsTableCreateCompanionBuilder,
          $$CashDenominationsTableUpdateCompanionBuilder,
          (
            CashDenomination,
            BaseReferences<
              _$AppDatabase,
              $CashDenominationsTable,
              CashDenomination
            >,
          ),
          CashDenomination,
          PrefetchHooks Function()
        > {
  $$CashDenominationsTableTableManager(
    _$AppDatabase db,
    $CashDenominationsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$CashDenominationsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$CashDenominationsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$CashDenominationsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<int> valueMinor = const Value.absent(),
                Value<String> label = const Value.absent(),
                Value<String?> imageUrl = const Value.absent(),
                Value<int> sortOrder = const Value.absent(),
              }) => CashDenominationsCompanion(
                valueMinor: valueMinor,
                label: label,
                imageUrl: imageUrl,
                sortOrder: sortOrder,
              ),
          createCompanionCallback:
              ({
                Value<int> valueMinor = const Value.absent(),
                required String label,
                Value<String?> imageUrl = const Value.absent(),
                Value<int> sortOrder = const Value.absent(),
              }) => CashDenominationsCompanion.insert(
                valueMinor: valueMinor,
                label: label,
                imageUrl: imageUrl,
                sortOrder: sortOrder,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$CashDenominationsTable, CashDenomination>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $CashDenominationsTable,
                    CashDenomination
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$CashDenominationsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $CashDenominationsTable,
      CashDenomination,
      $$CashDenominationsTableFilterComposer,
      $$CashDenominationsTableOrderingComposer,
      $$CashDenominationsTableAnnotationComposer,
      $$CashDenominationsTableCreateCompanionBuilder,
      $$CashDenominationsTableUpdateCompanionBuilder,
      (
        CashDenomination,
        BaseReferences<
          _$AppDatabase,
          $CashDenominationsTable,
          CashDenomination
        >,
      ),
      CashDenomination,
      PrefetchHooks Function()
    >;
typedef $$StaffTableCreateCompanionBuilder =
    StaffCompanion Function({
      Value<int> id,
      Value<int> pluid,
      required String name,
      required String pin,
      Value<String> swipeCard,
      Value<String> permissions,
      Value<bool> training,
    });
typedef $$StaffTableUpdateCompanionBuilder =
    StaffCompanion Function({
      Value<int> id,
      Value<int> pluid,
      Value<String> name,
      Value<String> pin,
      Value<String> swipeCard,
      Value<String> permissions,
      Value<bool> training,
    });

class $$StaffTableFilterComposer extends Composer<_$AppDatabase, $StaffTable> {
  $$StaffTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get pluid => $composableBuilder(
    column: $table.pluid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get pin => $composableBuilder(
    column: $table.pin,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get swipeCard => $composableBuilder(
    column: $table.swipeCard,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get permissions => $composableBuilder(
    column: $table.permissions,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get training => $composableBuilder(
    column: $table.training,
    builder: (column) => ColumnFilters(column),
  );
}

class $$StaffTableOrderingComposer
    extends Composer<_$AppDatabase, $StaffTable> {
  $$StaffTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get pluid => $composableBuilder(
    column: $table.pluid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get pin => $composableBuilder(
    column: $table.pin,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get swipeCard => $composableBuilder(
    column: $table.swipeCard,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get permissions => $composableBuilder(
    column: $table.permissions,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get training => $composableBuilder(
    column: $table.training,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$StaffTableAnnotationComposer
    extends Composer<_$AppDatabase, $StaffTable> {
  $$StaffTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get pluid =>
      $composableBuilder(column: $table.pluid, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get pin =>
      $composableBuilder(column: $table.pin, builder: (column) => column);

  GeneratedColumn<String> get swipeCard =>
      $composableBuilder(column: $table.swipeCard, builder: (column) => column);

  GeneratedColumn<String> get permissions => $composableBuilder(
    column: $table.permissions,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get training =>
      $composableBuilder(column: $table.training, builder: (column) => column);
}

class $$StaffTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $StaffTable,
          StaffData,
          $$StaffTableFilterComposer,
          $$StaffTableOrderingComposer,
          $$StaffTableAnnotationComposer,
          $$StaffTableCreateCompanionBuilder,
          $$StaffTableUpdateCompanionBuilder,
          (StaffData, BaseReferences<_$AppDatabase, $StaffTable, StaffData>),
          StaffData,
          PrefetchHooks Function()
        > {
  $$StaffTableTableManager(_$AppDatabase db, $StaffTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$StaffTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$StaffTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$StaffTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<int> pluid = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> pin = const Value.absent(),
                Value<String> swipeCard = const Value.absent(),
                Value<String> permissions = const Value.absent(),
                Value<bool> training = const Value.absent(),
              }) => StaffCompanion(
                id: id,
                pluid: pluid,
                name: name,
                pin: pin,
                swipeCard: swipeCard,
                permissions: permissions,
                training: training,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<int> pluid = const Value.absent(),
                required String name,
                required String pin,
                Value<String> swipeCard = const Value.absent(),
                Value<String> permissions = const Value.absent(),
                Value<bool> training = const Value.absent(),
              }) => StaffCompanion.insert(
                id: id,
                pluid: pluid,
                name: name,
                pin: pin,
                swipeCard: swipeCard,
                permissions: permissions,
                training: training,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$StaffTable, StaffData>(table),
                  BaseReferences<_$AppDatabase, $StaffTable, StaffData>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$StaffTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $StaffTable,
      StaffData,
      $$StaffTableFilterComposer,
      $$StaffTableOrderingComposer,
      $$StaffTableAnnotationComposer,
      $$StaffTableCreateCompanionBuilder,
      $$StaffTableUpdateCompanionBuilder,
      (StaffData, BaseReferences<_$AppDatabase, $StaffTable, StaffData>),
      StaffData,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$ProductsTableTableManager get products =>
      $$ProductsTableTableManager(_db, _db.products);
  $$OrdersTableTableManager get orders =>
      $$OrdersTableTableManager(_db, _db.orders);
  $$OrderLinesTableTableManager get orderLines =>
      $$OrderLinesTableTableManager(_db, _db.orderLines);
  $$PaymentsTableTableManager get payments =>
      $$PaymentsTableTableManager(_db, _db.payments);
  $$OutboxEntriesTableTableManager get outboxEntries =>
      $$OutboxEntriesTableTableManager(_db, _db.outboxEntries);
  $$TillSessionsTableTableManager get tillSessions =>
      $$TillSessionsTableTableManager(_db, _db.tillSessions);
  $$TillEventsTableTableManager get tillEvents =>
      $$TillEventsTableTableManager(_db, _db.tillEvents);
  $$DiningTablesTableTableManager get diningTables =>
      $$DiningTablesTableTableManager(_db, _db.diningTables);
  $$CustomersTableTableManager get customers =>
      $$CustomersTableTableManager(_db, _db.customers);
  $$LoyaltyEntriesTableTableManager get loyaltyEntries =>
      $$LoyaltyEntriesTableTableManager(_db, _db.loyaltyEntries);
  $$MixMatchDealsTableTableManager get mixMatchDeals =>
      $$MixMatchDealsTableTableManager(_db, _db.mixMatchDeals);
  $$MixMatchProductsTableTableManager get mixMatchProducts =>
      $$MixMatchProductsTableTableManager(_db, _db.mixMatchProducts);
  $$DepartmentsTableTableManager get departments =>
      $$DepartmentsTableTableManager(_db, _db.departments);
  $$CashDenominationsTableTableManager get cashDenominations =>
      $$CashDenominationsTableTableManager(_db, _db.cashDenominations);
  $$StaffTableTableManager get staff =>
      $$StaffTableTableManager(_db, _db.staff);
}
