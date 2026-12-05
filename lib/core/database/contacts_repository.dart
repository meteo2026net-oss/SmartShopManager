import 'dart:convert';

import 'package:uuid/uuid.dart';

import 'app_database.dart';

class ContactDraft {
  const ContactDraft({
    required this.id,
    required this.companyId,
    required this.name,
    this.phone,
    this.email,
    this.address,
    this.taxNumber,
    this.notes,
  });

  final String id;
  final String companyId;
  final String name;
  final String? phone;
  final String? email;
  final String? address;
  final String? taxNumber;
  final String? notes;
}

/// Local-first customer and supplier directory, isolated by company.
class ContactsRepository {
  ContactsRepository({AppDatabase? database})
      : _database = database ?? AppDatabase.instance;

  final AppDatabase _database;
  static const _uuid = Uuid();

  Future<void> createCustomer(ContactDraft contact) =>
      _createContact('customers', 'customer', contact);

  Future<void> createSupplier(ContactDraft contact) =>
      _createContact('suppliers', 'supplier', contact);

  Future<List<Map<String, Object?>>> listCustomers({
    required String companyId,
    bool includeArchived = false,
  }) =>
      _listContacts('customers', companyId, includeArchived);

  Future<List<Map<String, Object?>>> listSuppliers({
    required String companyId,
    bool includeArchived = false,
  }) =>
      _listContacts('suppliers', companyId, includeArchived);

  Future<void> archiveCustomer({
    required String companyId,
    required String customerId,
  }) =>
      _setContactActive('customers', 'customer', companyId, customerId, false);

  Future<void> archiveSupplier({
    required String companyId,
    required String supplierId,
  }) =>
      _setContactActive('suppliers', 'supplier', companyId, supplierId, false);

  Future<void> _createContact(
    String table,
    String entityType,
    ContactDraft contact,
  ) async {
    if (contact.id.trim().isEmpty ||
        contact.companyId.trim().isEmpty ||
        contact.name.trim().isEmpty) {
      throw ArgumentError('Contact id, company, and name are required.');
    }
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final company = await txn.query(
        'companies',
        columns: ['id'],
        where: 'id = ? AND is_active = 1',
        whereArgs: [contact.companyId],
        limit: 1,
      );
      if (company.isEmpty) throw StateError('Company is not active.');
      await txn.insert(table, {
        'id': contact.id.trim(),
        'company_id': contact.companyId,
        'name': contact.name.trim(),
        'phone': _clean(contact.phone),
        'email': _clean(contact.email)?.toLowerCase(),
        'address': _clean(contact.address),
        'tax_number': _clean(contact.taxNumber),
        'notes': _clean(contact.notes),
        'created_at': now,
      });
      await txn.insert('sync_outbox', {
        'id': _uuid.v4(),
        'company_id': contact.companyId,
        'entity_type': entityType,
        'entity_id': contact.id.trim(),
        'operation': 'create',
        'payload_json': jsonEncode({
          'id': contact.id.trim(),
          'name': contact.name.trim(),
          'phone': _clean(contact.phone),
          'email': _clean(contact.email)?.toLowerCase(),
        }),
        'created_at': now,
      });
    });
  }

  Future<List<Map<String, Object?>>> _listContacts(
    String table,
    String companyId,
    bool includeArchived,
  ) async {
    if (companyId.trim().isEmpty) {
      throw ArgumentError.value(companyId, 'companyId');
    }
    final db = await _database.database;
    return db.query(
      table,
      where: includeArchived
          ? 'company_id = ?'
          : 'company_id = ? AND is_active = 1',
      whereArgs: [companyId],
      orderBy: 'name COLLATE NOCASE ASC',
    );
  }

  Future<void> _setContactActive(
    String table,
    String entityType,
    String companyId,
    String contactId,
    bool active,
  ) async {
    if (companyId.trim().isEmpty || contactId.trim().isEmpty) {
      throw ArgumentError('Company and contact identifiers are required.');
    }
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final changed = await txn.update(
        table,
        {'is_active': active ? 1 : 0},
        where: 'id = ? AND company_id = ?',
        whereArgs: [contactId, companyId],
      );
      if (changed != 1) throw StateError('Contact not found in this company.');
      await txn.insert('sync_outbox', {
        'id': _uuid.v4(),
        'company_id': companyId,
        'entity_type': entityType,
        'entity_id': contactId,
        'operation': 'update',
        'payload_json': jsonEncode({'id': contactId, 'isActive': active}),
        'created_at': now,
      });
    });
  }

  String? _clean(String? value) {
    final cleaned = value?.trim();
    return cleaned == null || cleaned.isEmpty ? null : cleaned;
  }
}
