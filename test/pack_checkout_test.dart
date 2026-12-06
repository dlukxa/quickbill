import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quickbill/models/cart_item.dart';
import 'package:quickbill/models/product.dart';
import 'package:quickbill/models/product_batch.dart';
import 'package:quickbill/models/sale.dart';
import 'package:quickbill/providers/cart_provider.dart';
import 'package:quickbill/services/database_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('quickbill_pack_checkout_');
    await databaseFactory.setDatabasesPath(tempDir.path);
  });

  tearDown(() async {
    await DatabaseService.instance.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('Pack mode computes correct pack availableStock, unit, and switching to loose clears pack price', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final toffee = Product(
      id: 1,
      name: 'Jelly Toffee',
      price: 10.0,
      costPrice: 8.5,
      stock: 400.0,
      unit: 'pcs',
      allowLoose: false,
      allowPack: true,
      packSize: 200.0,
      packSizeUnit: 'pcs',
      packUnit: 'pack',
      packPrice: 1900.0,
      packCostPrice: 1700.0,
    );

    final notifier = container.read(cartProvider.notifier);
    notifier.addProduct(toffee);

    final packItem = container.read(cartProvider).first;
    expect(packItem.sellingMode, 'pack');
    expect(packItem.itemUnit, 'pack');
    expect(packItem.itemPrice, 1900.0);
    expect(packItem.baseQuantity, 200.0);
    expect(packItem.availableStock, 2.0); // 400 pcs / 200 pcs per pack
    expect(packItem.total, 1900.0);

    // Switch from pack back to loose single pieces
    notifier.updateItemQuantityAndUnit(
      index: 0,
      quantity: 3.0,
      unit: 'pcs',
      sellingMode: 'piece',
      packSize: null,
      packSizeUnit: null,
      customPrice: null,
    );

    final looseItem = container.read(cartProvider).first;
    expect(looseItem.sellingMode, 'piece');
    expect(looseItem.itemUnit, 'pcs');
    expect(looseItem.itemPrice, 10.0);
    expect(looseItem.baseQuantity, 3.0);
    expect(looseItem.total, 30.0);
  });

  test('Batch FEFO checkout in Pack mode records pack total and deducts baseQuantity across batches', () async {
    final prodId = await DatabaseService.instance.insertProduct(
      Product(
        name: 'Batch Toffee',
        price: 10.0,
        costPrice: 8.5,
        stock: 0.0,
        trackBatches: true,
        unit: 'pcs',
        allowLoose: true,
        allowPack: true,
        packSize: 200.0,
        packSizeUnit: 'pcs',
        packUnit: 'pack',
        packPrice: 1900.0,
        packCostPrice: 1700.0,
      ),
    );

    await DatabaseService.instance.addProductBatch(ProductBatch(
      productId: prodId,
      batchNumber: 'B-OLD',
      barcode: '888000111',
      purchasePrice: 8.5,
      sellingPrice: 10.0,
      stock: 120.0,
      expiryDate: DateTime(2026, 12, 20),
    ));
    await DatabaseService.instance.addProductBatch(ProductBatch(
      productId: prodId,
      batchNumber: 'B-NEW',
      barcode: '888000111',
      purchasePrice: 8.5,
      sellingPrice: 10.0,
      stock: 150.0,
      expiryDate: DateTime(2027, 6, 1),
    ));

    final loaded = (await DatabaseService.instance.getProductById(prodId))!;
    final cartItem = CartItem(
      product: loaded,
      quantity: 1.0,
      selectedUnit: 'pack',
      sellingMode: 'pack',
      packSize: 200.0,
      packSizeUnit: 'pcs',
      customSellingPrice: 1900.0,
    );
    expect(cartItem.total, 1900.0);
    expect(cartItem.baseQuantity, 200.0);

    final saleId = await DatabaseService.instance.insertSale(
      Sale(
        billNumber: 'INV-PACK-1',
        total: 1900.0,
        itemsCount: 1,
        paymentMethod: 'cash',
      ),
      [cartItem],
    );

    final db = await DatabaseService.instance.database;
    final saleItems = await db.query('sale_items', where: 'sale_id = ?', whereArgs: [saleId]);
    expect(saleItems.length, 2); // Split across B-OLD (120) and B-NEW (80)
    final sumTotals = saleItems.fold<double>(
      0.0,
      (sum, row) => sum + (row['total'] as num).toDouble(),
    );
    expect(sumTotals, closeTo(1900.0, 0.01));

    final updatedProd = (await DatabaseService.instance.getProductById(prodId))!;
    expect(updatedProd.calculatedStock, 70.0); // 270 - 200
  });
}
