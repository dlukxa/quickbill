import 'dart:math';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/employee.dart';

class StaffLoginService {
  static final StaffLoginService instance = StaffLoginService._init();
  StaffLoginService._init();

  FirebaseFirestore get _firestore => FirebaseFirestore.instance;

  /// Generates a cryptographically random 6-digit numeric pairing code and
  /// stores a short-lived (2-minute), password-free handshake in Firestore.
  /// Never stores plaintext owner passwords in Firestore.
  Future<String> generateLoginCode(
    Employee employee,
    String ownerUid,
    String ownerEmail,
  ) async {
    if (Platform.isWindows || Platform.isLinux || Firebase.apps.isEmpty) {
      throw Exception('Online staff pairing is not available in offline desktop mode.');
    }
    final code = _generateSecureCode();
    final now = DateTime.now();
    final expiry = now.add(const Duration(minutes: 2));

    await _firestore.collection('temp_logins').doc(code).set({
      'employee_id': employee.id,
      'employee_name': employee.name,
      'branch_id': employee.branchId,
      'owner_uid': ownerUid,
      'owner_email': ownerEmail,
      'created_at': Timestamp.fromDate(now),
      'expires_at': Timestamp.fromDate(expiry),
      'used': false,
    });

    return code;
  }

  /// Validates a 6-digit staff pairing code and marks it single-use immediately.
  Future<Map<String, dynamic>?> validateLoginCode(String rawCode) async {
    if (Platform.isWindows || Platform.isLinux || Firebase.apps.isEmpty) return null;
    final code = rawCode.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) return null;

    try {
      final docRef = _firestore.collection('temp_logins').doc(code);
      final doc = await docRef.get(const GetOptions(source: Source.serverAndCache));

      if (!doc.exists) {
        debugPrint('StaffLoginService: Code does not exist.');
        return null;
      }

      final data = doc.data()!;
      final expiresTs = data['expires_at'];
      final expiry = expiresTs is Timestamp ? expiresTs.toDate() : DateTime.fromMillisecondsSinceEpoch(0);
      final used = data['used'] as bool? ?? false;
      final now = DateTime.now();

      if (now.isAfter(expiry) || used) {
        try {
          await docRef.delete();
        } catch (_) {}
        return null;
      }

      // Mark as used immediately to prevent replay
      await docRef.update({'used': true});

      return {
        'owner_uid': data['owner_uid'],
        'email': data['owner_email'],
        'employee_id': data['employee_id'],
        'branch_id': data['branch_id'],
      };
    } catch (e) {
      debugPrint('StaffLoginService: Exception checking code: $e');
      rethrow;
    }
  }

  String _generateSecureCode() {
    final rnd = Random.secure();
    return (100000 + rnd.nextInt(900000)).toString();
  }

  /// Cleans up the handshake document after successful pairing.
  Future<void> deleteCode(String code) async {
    if (Platform.isWindows || Platform.isLinux || Firebase.apps.isEmpty) return;
    try {
      await _firestore.collection('temp_logins').doc(code.trim()).delete();
    } catch (_) {}
  }
}
