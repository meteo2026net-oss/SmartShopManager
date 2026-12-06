// ignore_for_file: deprecated_member_use, require_trailing_commas

import 'package:flutter/material.dart';

import '../../core/network/api_client.dart';
import '../auth/auth_screen.dart';
import 'api_home_screen.dart';

class ApiEntryScreen extends StatefulWidget {
  const ApiEntryScreen({super.key});
  @override
  State<ApiEntryScreen> createState() => _ApiEntryScreenState();
}

class _ApiEntryScreenState extends State<ApiEntryScreen> {
  final _api = ApiClient();
  late Future<Map<String, dynamic>?> _session;

  @override
  void initState() {
    super.initState();
    _session = _restoreSession();
  }

  Future<Map<String, dynamic>?> _restoreSession() async {
    final token = await _api.readToken();
    if (token == null) return null;
    try {
      final companies = await _api.get('/api/v1/companies');
      if (companies is! List || companies.isEmpty) {
        await _api.clearToken();
        return null;
      }
      return Map<String, dynamic>.from(companies.first as Map);
    } catch (_) {
      await _api.clearToken();
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>?>(
        future: _session,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Scaffold(body: Center(child: CircularProgressIndicator()));
          }
          final company = snapshot.data;
          if (company == null) return const AuthScreen();
          return ApiHomeScreen(company: company, api: _api);
        },
      );
}
