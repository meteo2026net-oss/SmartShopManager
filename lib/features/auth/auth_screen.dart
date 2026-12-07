// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';

import 'package:smart_shop_manager/features/auth/auth_repository.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({
    required this.auth,
    required this.onAuthenticated,
    super.key,
  });

  final AuthRepository auth;
  final VoidCallback onAuthenticated;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _company = TextEditingController();
  String _organizationType = 'company';
  String _businessActivity = 'general';
  bool _registerMode = false;
  bool _busy = false;
  bool _obscurePassword = true;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _company.dispose();
    super.dispose();
  }

  String? _required(String? value) =>
      value == null || value.trim().isEmpty ? 'هذا الحقل مطلوب' : null;

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_registerMode) {
        await widget.auth.register(
          displayName: _name.text,
          email: _email.text,
          password: _password.text,
          companyName: _company.text,
          organizationType: _organizationType,
          businessActivity: _businessActivity,
        );
      } else {
        await widget.auth.login(
          email: _email.text,
          password: _password.text,
        );
      }
      if (mounted) widget.onAuthenticated();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error is ApiException ? error.message : 'تعذر الاتصال بالخادم أو إكمال العملية';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(title: const Text('SmartShopManager')),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: ListView(
                padding: const EdgeInsets.all(24),
                shrinkWrap: true,
                children: [
                  const Icon(
                    Icons.storefront_rounded,
                    size: 56,
                    color: Color(0xFF176B5B),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    _registerMode ? 'إنشاء حساب المتجر' : 'تسجيل الدخول',
                    style: Theme.of(context).textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _registerMode
                        ? 'أنشئ حساب المالك ومساحة العمل الأولى'
                        : 'سجّل الدخول للوصول إلى مساحة عملك',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  Form(
                    key: _formKey,
                    child: Column(
                      children: [
                        if (_registerMode) ...[
                          TextFormField(
                            controller: _name,
                            validator: _required,
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(
                              labelText: 'اسم صاحب الحساب',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _company,
                            validator: _required,
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(
                              labelText: 'اسم المتجر أو الشركة',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<String>(
                            initialValue: _organizationType,
                            decoration: const InputDecoration(labelText: 'نوع الجهة', border: OutlineInputBorder()),
                            items: const [
                              DropdownMenuItem(value: 'company', child: Text('شركة أو مؤسسة')),
                              DropdownMenuItem(value: 'store', child: Text('متجر أو محل تجاري')),
                              DropdownMenuItem(value: 'center', child: Text('مركز أو منشأة خدمية')),
                              DropdownMenuItem(value: 'institution', child: Text('جهة تعليمية')),
                              DropdownMenuItem(value: 'clinic', child: Text('عيادة أو مركز صحي')),
                              DropdownMenuItem(value: 'other', child: Text('نشاط آخر')),
                            ],
                            onChanged: (value) { if (value != null) setState(() => _organizationType = value); },
                          ),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<String>(
                            initialValue: _businessActivity,
                            decoration: const InputDecoration(labelText: 'النشاط الرئيسي', border: OutlineInputBorder()),
                            items: const [
                              DropdownMenuItem(value: 'general', child: Text('تجارة عامة')),
                              DropdownMenuItem(value: 'retail', child: Text('بيع بالتجزئة')),
                              DropdownMenuItem(value: 'wholesale', child: Text('بيع بالجملة')),
                              DropdownMenuItem(value: 'distribution', child: Text('توزيع ومستودعات')),
                              DropdownMenuItem(value: 'services', child: Text('خدمات')),
                              DropdownMenuItem(value: 'manufacturing', child: Text('تصنيع وإنتاج')),
                              DropdownMenuItem(value: 'education', child: Text('تعليم وتدريب')),
                              DropdownMenuItem(value: 'healthcare', child: Text('رعاية صحية')),
                              DropdownMenuItem(value: 'repairs', child: Text('صيانة وإصلاح')),
                            ],
                            onChanged: (value) { if (value != null) setState(() => _businessActivity = value); },
                          ),
                          const SizedBox(height: 12),
                        ],
                        TextFormField(
                          controller: _email,
                          validator: (value) {
                            final required = _required(value);
                            if (required != null) return required;
                            if (!value!.contains('@')) return 'أدخل بريداً إلكترونياً صحيحاً';
                            return null;
                          },
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'البريد الإلكتروني',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _password,
                          validator: (value) {
                            final required = _required(value);
                            if (required != null) return required;
                            if (_registerMode && value!.length < 12) {
                              return 'كلمة المرور عند إنشاء الحساب يجب ألا تقل عن 12 حرفاً';
                            }
                            return null;
                          },
                          obscureText: _obscurePassword,
                          onFieldSubmitted: (_) => _submit(),
                          decoration: InputDecoration(
                            labelText: _registerMode
                                ? 'كلمة المرور (12 حرفاً على الأقل)'
                                : 'كلمة المرور',
                            border: const OutlineInputBorder(),
                            suffixIcon: IconButton(
                              onPressed: () => setState(
                                () => _obscurePassword = !_obscurePassword,
                              ),
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility
                                    : Icons.visibility_off,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                      textAlign: TextAlign.center,
                    ),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(_registerMode ? 'إنشاء الحساب' : 'دخول'),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                              _registerMode = !_registerMode;
                              _error = null;
                            }),
                    child: Text(
                      _registerMode
                          ? 'لديك حساب بالفعل؟ تسجيل الدخول'
                          : 'ليس لديك حساب؟ إنشاء حساب جديد',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
