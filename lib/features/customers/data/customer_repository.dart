import 'dart:convert';
import 'dart:math';

import 'package:sqflite/sqflite.dart';

import '../../../core/auth/app_permission.dart';
import '../../../core/auth/app_role.dart';
import '../../../core/auth/authorization_policy.dart';
import '../../../core/auth/authorization_service.dart';
import 'customer_model.dart';

/// Permission-enforced SQLite access to the customer directory.
class CustomerRepository {
  CustomerRepository(
    this.database,
    this.authorization, {
    this.policy = const AuthorizationPolicy(),
    DateTime Function()? clock,
    Random? random,
  }) : _clock = clock ?? DateTime.now,
       _random = random ?? Random.secure();

  final Database database;
  final AuthorizationService authorization;
  final AuthorizationPolicy policy;
  final DateTime Function() _clock;
  final Random _random;

  Future<List<CustomerRecord>> search(
    String query, {
    bool includeArchived = false,
  }) async {
    final context = await authorization.loadContext();
    policy.requirePermission(context, AppPermission.customerRead);

    final term = query.trim();
    final clauses = <String>[];
    final args = <Object?>[];
    if (!includeArchived) clauses.add('is_archived = 0');
    if (term.isNotEmpty) {
      clauses.add('(name LIKE ? OR phone LIKE ?)');
      args
        ..add('%$term%')
        ..add('%$term%');
    }
    if (context.role != AppRole.manager &&
        context.role != AppRole.employee) {
      if (context.scopedCustomerIds.isEmpty) return const [];
      final ids = context.scopedCustomerIds.toList(growable: false);
      clauses.add('id IN (${List.filled(ids.length, '?').join(',')})');
      args.addAll(ids);
    }

    final where = clauses.isEmpty ? null : clauses.join(' AND ');
    final rows = await database.query(
      'customers',
      where: where,
      whereArgs: where == null ? null : args,
      orderBy: 'name COLLATE NOCASE ASC',
    );
    return rows.map(CustomerRecord.fromMap).toList(growable: false);
  }

  Future<CustomerRecord?> getById(String customerId) async {
    final context = await authorization.loadContext();
    policy.requireCustomerAccess(context, customerId);
    final rows = await database.query(
      'customers',
      where: 'id = ? AND is_archived = 0',
      whereArgs: [customerId],
      limit: 1,
    );
    return rows.isEmpty ? null : CustomerRecord.fromMap(rows.single);
  }

  Future<CustomerRecord> create(CustomerDraft draft) async {
    final context = await authorization.loadContext();
    policy.requirePermission(context, AppPermission.customerCreate);
    final name = draft.name.trim();
    _validateDraft(draft, name);
    await _validateAssignee(draft.assignedUserId);
    final now = _clock().toUtc().toIso8601String();
    final id = _newId();
    await database.transaction((txn) async {
      await txn.insert('customers', {
        'id': id, 'name': name, 'phone': _clean(draft.phone),
        'address': _clean(draft.address), 'category': _clean(draft.category),
        'notes': _clean(draft.notes), 'region': _clean(draft.region),
        'assigned_user_id': draft.assignedUserId, 'status': draft.status,
        'import_source': _clean(draft.importSource),
        'currency': _clean(draft.currency) ?? 'YER',
        'current_balance': '0', 'is_archived': 0,
        'created_at': now, 'updated_at': now,
      });
      await txn.insert('audit_events', {
        'id': _newId(), 'actor_user_id': context.userId,
        'entity_type': 'customer', 'entity_id': id, 'action': 'customer.create',
        'after_json': jsonEncode({'name': name, 'phone': _clean(draft.phone), 'region': _clean(draft.region), 'status': draft.status, 'assigned_user_id': draft.assignedUserId, 'currency': _clean(draft.currency) ?? 'YER'}),
        'occurred_at': now,
      });
    });
    final rows = await database.query(
      'customers',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return CustomerRecord.fromMap(rows.single);
  }

  Future<CustomerRecord> update(
    String customerId,
    CustomerDraft draft,
  ) async {
    final context = await authorization.loadContext();
    policy.requireCustomerAccess(context, customerId);
    policy.requirePermission(context, AppPermission.customerUpdate);
    final name = draft.name.trim();
    _validateDraft(draft, name);
    await _validateAssignee(draft.assignedUserId);
    final now = _clock().toUtc().toIso8601String();
    late CustomerRecord updatedRecord;
    await database.transaction((txn) async {
      final currentRows = await txn.query('customers', where: 'id = ? AND is_archived = 0', whereArgs: [customerId], limit: 1);
      if (currentRows.isEmpty) throw const CustomerNotFoundException();
      final before = currentRows.single;
      await txn.update('customers',
      {
        'name': name,
        'phone': _clean(draft.phone),
        'address': _clean(draft.address),
        'category': _clean(draft.category),
        'notes': _clean(draft.notes),
        'region': _clean(draft.region),
        'assigned_user_id': draft.assignedUserId,
        'status': draft.status,
        'import_source': _clean(draft.importSource),
        'currency': _clean(draft.currency) ?? 'YER',
        'updated_at': now,
      }, where: 'id = ? AND is_archived = 0', whereArgs: [customerId]);
      await txn.insert('audit_events', {
        'id': _newId(), 'actor_user_id': context.userId,
        'entity_type': 'customer', 'entity_id': customerId, 'action': 'customer.update',
        'before_json': jsonEncode({'name': before['name'], 'phone': before['phone'], 'address': before['address'], 'category': before['category'], 'notes': before['notes'], 'region': before['region'], 'assigned_user_id': before['assigned_user_id'], 'status': before['status'], 'import_source': before['import_source'], 'currency': before['currency']}),
        'after_json': jsonEncode({'name': name, 'phone': _clean(draft.phone), 'address': _clean(draft.address), 'category': _clean(draft.category), 'notes': _clean(draft.notes), 'region': _clean(draft.region), 'assigned_user_id': draft.assignedUserId, 'status': draft.status, 'import_source': _clean(draft.importSource), 'currency': _clean(draft.currency) ?? 'YER'}),
        'occurred_at': now,
      });
      final rows = await txn.query('customers', where: 'id = ?', whereArgs: [customerId], limit: 1);
      updatedRecord = CustomerRecord.fromMap(rows.single);
    });
    return updatedRecord;
  }

  Future<void> archive(String customerId) async {
    final context = await authorization.loadContext();
    policy.requireCustomerAccess(context, customerId);
    policy.requirePermission(context, AppPermission.customerArchive);
    final now = _clock().toUtc().toIso8601String();
    await database.transaction((txn) async {
      final rows = await txn.query('customers', where: 'id = ? AND is_archived = 0', whereArgs: [customerId], limit: 1);
      if (rows.isEmpty) throw const CustomerNotFoundException();
      await txn.update('customers', {'is_archived': 1, 'updated_at': now}, where: 'id = ?', whereArgs: [customerId]);
      await txn.insert('audit_events', {
        'id': _newId(), 'actor_user_id': context.userId, 'entity_type': 'customer',
        'entity_id': customerId, 'action': 'customer.archive',
        'before_json': jsonEncode({'is_archived': false}),
        'after_json': jsonEncode({'is_archived': true}), 'occurred_at': now,
      });
    });
  }

  void _validateDraft(CustomerDraft draft, String name) {
    if (name.isEmpty) {
      throw const CustomerValidationException('اسم العميل مطلوب');
    }
    if (name.length > 200) {
      throw const CustomerValidationException('اسم العميل طويل جداً');
    }
    if (!{'active', 'inactive'}.contains(draft.status)) {
      throw const CustomerValidationException('حالة العميل غير صحيحة');
    }
  }

  Future<void> _validateAssignee(String? userId) async {
    if (userId == null) {
      return;
    }
    final rows = await database.query('app_users', columns: ['role'], where: 'id = ? AND is_active = 1', whereArgs: [userId], limit: 1);
    if (rows.isEmpty || !{'employee', 'debt_collector'}.contains(rows.single['role'])) {
      throw const CustomerValidationException('المسؤول المحدد غير موجود أو ليس موظفاً نشطاً');
    }
  }

  String _newId() => List<int>.generate(
    16,
    (_) => _random.nextInt(256),
  ).map((value) => value.toRadixString(16).padLeft(2, '0')).join();

  String? _clean(String? value) {
    final cleaned = value?.trim();
    return cleaned == null || cleaned.isEmpty ? null : cleaned;
  }
}

class CustomerValidationException implements Exception {
  const CustomerValidationException(this.message);
  final String message;
  @override
  String toString() => message;
}

class CustomerNotFoundException implements Exception {
  const CustomerNotFoundException();
  @override
  String toString() => 'Customer not found';
}
