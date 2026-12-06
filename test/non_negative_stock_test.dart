import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:quickbill/models/cart_item.dart';
import 'package:quickbill/models/product.dart';
import 'package:quickbill/models/sale.dart';
import 'package:quickbill/services/database_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('quickbill_neg_stock_test_');
    await databaseFactory.setDatabasesPath(tempDir.path);
  });

  tearDown(() async {
    await DatabaseService.instance.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('Rejects negative product stock on insert/update and over-selling in createSale', () async {
    await expectLater(
      () => DatabaseService.instance.insertProduct(
        Product(name: 'Bad Item', price: 100.0, stock: -1.0),
      ),
      throwsA(isA<ArgumentError>()),
    );

    final prodId = await DatabaseService.instance.insertProduct(
      Product(name: 'Sugar 1kg', price: 300.0, stock: 2.0),
    );
    final loaded = (await DatabaseService.instance.getProductById(prodId))!;

    await expectLater(
      () => DatabaseService.instance.updateProduct(loaded.copyWith(stock: -5.0)),
      throwsA(isA<ArgumentError>()),
    );

    await expectLater(
      () => DatabaseService.instance.insertSale(
        Sale(
          billNumber: 'INV-NEG-1',
          total: 1500.0,
          itemsCount: 1,
          paymentMethod: 'cash',
        ),
        [CartItem(product: loaded, quantity: 5.0)],
      ),
      throwsException,
    );

    final afterFailedSale = (await DatabaseService.instance.getProductById(prodId))!;
    expect(afterFailedSale.stock, 2.0);
  });
}
