import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:quickbill/models/cart_item.dart';
import 'package:quickbill/models/product.dart';
import 'package:quickbill/models/sale.dart';
import 'package:quickbill/services/database_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('allowNegativeStock in DatabaseService.insertSale', () {
    test('blocks sale when allowNegativeStock is false and stock is 0', () async {
      final db = DatabaseService.instance;
      final productId = await db.insertProduct(
        Product(
          name: 'Sugar Test Strict ${DateTime.now().microsecondsSinceEpoch}',
          price: 280.0,
          costPrice: 240.0,
          stock: 0.0,
          unit: 'kg',
          type: 'product',
          branchId: 1,
        ),
      );
      final product = (await db.getProductById(productId))!;

      final sale = Sale(
        billNumber: 'NEG-STRICT-${DateTime.now().microsecondsSinceEpoch}',
        branchId: 1,
        total: 280.0,
        itemsCount: 1,
        paymentMethod: 'cash',
      );
      final cartItem = CartItem(product: product, quantity: 1.0);

      await expectLater(
        () => db.insertSale(sale, [cartItem], allowNegativeStock: false),
        throwsA(predicate((e) => e.toString().contains('Insufficient stock'))),
      );

      final refreshed = await db.getProductById(productId);
      expect(refreshed?.stock, 0.0);
    });

    test('completes sale and deducts stock negative when allowNegativeStock is true', () async {
      final db = DatabaseService.instance;
      final productId = await db.insertProduct(
        Product(
          name: 'Sugar Test Loose ${DateTime.now().microsecondsSinceEpoch}',
          price: 280.0,
          costPrice: 240.0,
          stock: 0.5,
          unit: 'kg',
          type: 'product',
          branchId: 1,
        ),
      );
      final product = (await db.getProductById(productId))!;

      final sale = Sale(
        billNumber: 'NEG-ALLOW-${DateTime.now().microsecondsSinceEpoch}',
        branchId: 1,
        total: 560.0,
        itemsCount: 1,
        paymentMethod: 'cash',
      );
      final cartItem = CartItem(product: product, quantity: 2.0);

      final saleId = await db.insertSale(
        sale,
        [cartItem],
        allowNegativeStock: true,
      );
      expect(saleId, greaterThan(0));

      final refreshed = await db.getProductById(productId);
      expect(refreshed?.stock, closeTo(-1.5, 0.0001));
    });
  });
}
