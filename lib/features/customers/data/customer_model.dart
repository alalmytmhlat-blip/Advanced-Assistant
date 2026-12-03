/// Customer directory record. Balances remain stored as exact decimal text.
class CustomerRecord {
  const CustomerRecord({
    required this.id,
    required this.name,
    required this.currentBalance,
    required this.isArchived,
    this.phone,
    this.address,
    this.category,
    this.notes,
    this.region,
    this.assignedUserId,
    this.status = 'active',
    this.importSource,
    this.currency = 'YER',
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String name;
  final String? phone;
  final String? address;
  final String? category;
  final String? notes;
  final String? region;
  final String? assignedUserId;
  final String status;
  final String? importSource;
  final String currentBalance;
  final String currency;
  final bool isArchived;
  final String createdAt;
  final String updatedAt;

  factory CustomerRecord.fromMap(Map<String, Object?> row) {
    return CustomerRecord(
      id: row['id']! as String,
      name: row['name']! as String,
      phone: row['phone'] as String?,
      address: row['address'] as String?,
      category: row['category'] as String?,
      notes: row['notes'] as String?,
      region: row['region'] as String?,
      assignedUserId: row['assigned_user_id'] as String?,
      status: row['status'] as String? ?? 'active',
      importSource: row['import_source'] as String?,
      currentBalance: row['current_balance']! as String,
      currency: row['currency'] as String? ?? 'YER',
      isArchived: row['is_archived'] == 1,
      createdAt: row['created_at']! as String,
      updatedAt: row['updated_at']! as String,
    );
  }
}

/// Editable customer fields. Current balance is intentionally not editable here.
class CustomerDraft {
  const CustomerDraft({
    required this.name,
    this.phone,
    this.address,
    this.category,
    this.notes,
    this.region,
    this.assignedUserId,
    this.status = 'active',
    this.importSource,
    this.currency = 'YER',
  });

  final String name;
  final String? phone;
  final String? address;
  final String? category;
  final String? notes;
  final String? region;
  final String? assignedUserId;
  final String status;
  final String? importSource;
  final String currency;
}
