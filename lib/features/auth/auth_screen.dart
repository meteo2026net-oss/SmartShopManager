// ignore_for_file: deprecated_member_use, require_trailing_commas

import 'package:flutter/material.dart';

import '../../core/network/api_client.dart';
import '../dashboard/api_home_screen.dart';
import 'auth_repository.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _company = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _api = ApiClient();
  bool _register = false;
  bool _busy = false;
  String _currency = 'USD';

  @override
  void dispose() {
    _name.dispose(); _company.dispose(); _email.dispose(); _password.dispose();
    super.dispose();
  }

  String? _required(String? value) => value == null || value.trim().isEmpty ? 'هذا الحقل مطلوب' : null;

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      final repository = AuthRepository(_api);
      final company = _register
          ? await repository.register(fullName: _name.text.trim(), email: _email.text.trim(), password: _password.text, companyName: _company.text.trim(), currencyCode: _currency)
          : await repository.login(email: _email.text.trim(), password: _password.text);
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (_) => ApiHomeScreen(company: company, api: _api),
      ));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(String label, TextEditingController controller, {bool secret = false, TextInputType? keyboardType}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextFormField(
          controller: controller,
          obscureText: secret,
          keyboardType: keyboardType,
          validator: _required,
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        ),
      );

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Form(
                    key: _form,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Icon(Icons.storefront_rounded, size: 58, color: Color(0xFF176B5B)),
                        const SizedBox(height: 16),
                        Text(_register ? 'إنشاء حساب ومساحة عمل' : 'تسجيل الدخول', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
                        const SizedBox(height: 8),
                        const Text('SmartShopManager', textAlign: TextAlign.center),
                        const SizedBox(height: 24),
                        if (_register) ...[
                          _field('الاسم الكامل', _name),
                          _field('اسم الشركة أو المتجر', _company),
                          DropdownButtonFormField<String>(
                            initialValue: _currency,
                            decoration: const InputDecoration(labelText: 'العملة الأساسية', border: OutlineInputBorder()),
                            items: const [
                              DropdownMenuItem(value: 'USD', child: Text('USD')),
                              DropdownMenuItem(value: 'GBP', child: Text('GBP')),
                              DropdownMenuItem(value: 'EUR', child: Text('EUR')),
                              DropdownMenuItem(value: 'TRY', child: Text('TRY')),
                            ],
                            onChanged: (value) => setState(() => _currency = value ?? 'USD'),
                          ),
                          const SizedBox(height: 12),
                        ],
                        _field('البريد الإلكتروني', _email, keyboardType: TextInputType.emailAddress),
                        _field('كلمة المرور (12 حرفاً على الأقل عند التسجيل)', _password, secret: true),
                        const SizedBox(height: 8),
                        FilledButton(
                          onPressed: _busy ? null : _submit,
                          child: _busy ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2)) : Text(_register ? 'إنشاء الحساب' : 'دخول'),
                        ),
                        TextButton(
                          onPressed: _busy ? null : () => setState(() => _register = !_register),
                          child: Text(_register ? 'لدي حساب بالفعل' : 'إنشاء حساب جديد'),
                        ),
                        const SizedBox(height: 12),
                        const Text('يلزم ضبط عنوان الخادم عند بناء التطبيق باستخدام API_BASE_URL.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: Colors.black54)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}
