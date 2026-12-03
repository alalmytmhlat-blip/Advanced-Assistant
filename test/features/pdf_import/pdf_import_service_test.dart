import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:advanced_assistant/core/auth/auth_service.dart';
import 'package:advanced_assistant/core/auth/authorization_service.dart';
import 'package:advanced_assistant/core/auth/password_hasher.dart';
import 'package:advanced_assistant/core/auth/session_secret_store.dart';
import 'package:advanced_assistant/core/database/database_provider.dart';
import 'package:advanced_assistant/features/customers/data/customer_balance_repository.dart';
import 'package:advanced_assistant/features/customers/data/customer_repository.dart';
import 'package:advanced_assistant/features/pdf_import/data/pdf_import_service.dart';

import 'pdf_fixture_builder.dart';

class _TestSecretStore implements SessionSecretStore {
  String? value;

  @override
  Future<void> delete() async => value = null;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('imports a real synthetic PDF through preview and persists signed balances', () async {
    final pluginDirectory = await Directory.systemTemp.createTemp('pdfrx-service-plugin-');
    final fileDirectory = await Directory.systemTemp.createTemp('pdfrx-service-fixture-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => pluginDirectory.path,
    );

    final provider = DatabaseProvider(databasePath: inMemoryDatabasePath);
    try {
      final database = await provider.database;
      final auth = AuthService(
        database,
        _TestSecretStore(),
        passwordHasher: PasswordHasher(iterations: 10000),
      );
      await auth.createInitialManager(
        username: 'manager',
        displayName: 'المدير',
        password: 'Strong-password-123',
      );
      await auth.login(username: 'manager', password: 'Strong-password-123');

      final file = File('${fileDirectory.path}/customers.pdf');
      await file.writeAsBytes(await buildSyntheticPdf([
        'Name | Balance | Currency',
        'Ali Ahmed | -125000 | YER',
        'Salem Ali | 2500 | YER',
      ]));

      final service = PdfImportService(AuthorizationService(database, auth));
      final preview = await service.prepare(file, PdfImportKind.customers);
      expect(preview.pageCount, 1);
      expect(preview.rows, hasLength(2));
      expect(preview.selectedCount, 2);
      expect(preview.rows[0].values[3], '-125000.0');
      expect(preview.rows[0].values[4], 'YER');
      expect(preview.rows[1].values[3], '2500.0');

      final result = await service.commit(preview);
      expect(result.imported, 2);
      expect(result.failed, 0);
      expect(result.balancesImported, 2);
      expect(result.balanceFailures, 0);

      final customers = await CustomerRepository(
        database,
        AuthorizationService(database, auth),
      ).search('');
      expect(customers, hasLength(2));
      final balances = CustomerBalanceRepository(
        database,
        AuthorizationService(database, auth),
      );
      final imported = {for (final customer in customers) customer.name: customer};
      expect(await balances.readBalance(imported['Ali Ahmed']!.id), '-125000');
      expect(await balances.readBalance(imported['Salem Ali']!.id), '2500');
      expect(imported['Ali Ahmed']!.currency, 'YER');
      expect(imported['Salem Ali']!.currency, 'YER');
    } finally {
      await provider.close();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      );
      await pluginDirectory.delete(recursive: true);
      await fileDirectory.delete(recursive: true);
    }
  });
}
