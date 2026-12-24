import 'dart:convert';
import 'dart:io';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';

class WelcomeEmailService {
  static bool _inFlight = false;

  static Future<void> sendIfNeeded(User user) async {
    if (!user.emailVerified || _inFlight) return;
    _inFlight = true;
    HttpClient? client;
    try {
      final ref = FirebaseDatabase.instanceFor(
        app: Firebase.app(),
        databaseURL: 'https://flising-default-rtdb.asia-southeast1.firebasedatabase.app',
      ).ref('drivers/${user.uid}/profile');

      final snap = await ref.get().timeout(const Duration(seconds: 8));
      if (!snap.exists || snap.value is! Map) return;
      final data = snap.value as Map;

      // Only send to newly registered drivers awaiting post-verification welcome
      if (data['welcomeEmailSent'] != false) return;

      final email = (data['email'] ?? user.email ?? '').toString().trim();
      final name = (data['fullName'] ?? user.displayName ?? '').toString().trim();
      final vehicleType = (data['vehicleType'] ?? '').toString().trim();
      if (email.isEmpty) return;

      client = HttpClient();
      final req = await client
          .postUrl(Uri.parse('https://api.emailjs.com/api/v1.0/email/send'))
          .timeout(const Duration(seconds: 10));
      req.headers.set('Content-Type', 'application/json');
      req.headers.set('origin', 'https://flisingtechnologies.com');
      req.add(utf8.encode(jsonEncode({
        'service_id': 'service_jb6hh4q',
        'template_id': 'template_bknsq48',
        'user_id': 'tOGsH_WSEa8_Bwyav',
        'template_params': {
          'email': email,
          'driver_name': name.isEmpty ? 'Driver' : name,
          'vehicle_type': vehicleType.isEmpty ? 'Driver Account' : vehicleType,
        },
      })));

      final res = await req.close().timeout(const Duration(seconds: 10));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 200) {
        await ref.update({'welcomeEmailSent': true}).timeout(const Duration(seconds: 8));
      } else {
        debugPrint('EmailJS driver welcome failed (${res.statusCode}): $body');
      }
    } catch (e) {
      debugPrint('EmailJS driver welcome error: $e');
    } finally {
      client?.close();
      _inFlight = false;
    }
  }
}