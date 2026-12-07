import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../services/legacy_migration_service.dart';
import 'forgot_password_screen.dart';

class LoginScreen extends ConsumerStatefulWidget {
  final bool isDeviceReplaced;

  const LoginScreen({
    super.key,
    this.isDeviceReplaced = false,
  });

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

enum _AuthFormMode { signIn, signUp }

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _identifierController = TextEditingController();
  final _passwordController = TextEditingController();
  final _emailController = TextEditingController();
  final _phoneController = TextEditingController();
  final _nameController = TextEditingController();
  final _shopNameController = TextEditingController();

  _AuthFormMode _mode = _AuthFormMode.signIn;
  bool _modeLockedByUser = false;
  bool _obscurePassword = true;
  bool _isSubmitting = false;
  String? _errorText;
  LegacyShopPreview? _legacyPreview;

  bool get _isSignup => _mode == _AuthFormMode.signUp;

  @override
  void initState() {
    super.initState();
    Future.microtask(_detectLegacyData);
  }

  Future<void> _detectLegacyData() async {
    try {
      final preview = await ref
          .read(legacyMigrationServiceProvider)
          .detectLegacyDatabase();
      if (!mounted || !preview.hasLegacyDatabase) return;
      final legacySettings = preview.shopSettings;
      setState(() {
        _legacyPreview = preview;
        if (legacySettings != null) {
          if (_shopNameController.text.isEmpty) {
            _shopNameController.text = legacySettings.businessName;
          }
          if (_nameController.text.isEmpty &&
              legacySettings.ownerName.isNotEmpty) {
            _nameController.text = legacySettings.ownerName;
          }
          if (_phoneController.text.isEmpty && legacySettings.phone.isNotEmpty) {
            _phoneController.text = legacySettings.phone;
          }
        }
        if (!_modeLockedByUser) {
          _mode = _AuthFormMode.signUp;
        }
      });
    } catch (_) {
      // Safe no-op when platform path channels are unavailable (e.g. tests).
    }
  }

  @override
  void dispose() {
    _identifierController.dispose();
    _passwordController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _nameController.dispose();
    _shopNameController.dispose();
    super.dispose();
  }

  Future<void> _submit({bool forceTakeover = false}) async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _isSubmitting = true;
      _errorText = null;
    });

    try {
      final notifier = ref.read(authStateProvider.notifier);
      if (_isSignup) {
        await notifier.signup(
          email: _emailController.text,
          phone: _phoneController.text,
          password: _passwordController.text,
          displayName: _nameController.text,
          businessName: _shopNameController.text,
        );
      } else {
        final result = await notifier.login(
          emailOrPhone: _identifierController.text,
          password: _passwordController.text,
          forceTakeover: forceTakeover,
        );

        if (result.isConflict && mounted) {
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Active Device Detected'),
              content: Text(
                'Your account is currently active on "${result.conflict!.activeDeviceName}".\n\n'
                'Any unsynced offline bills on your previous device will not sync automatically.\n\n'
                'Switch to this device and log out the previous device?',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: const Text('Switch Device'),
                ),
              ],
            ),
          );
          if (confirmed == true && mounted) {
            await _submit(forceTakeover: true);
          }
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorText = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(
                    Icons.garage_rounded,
                    size: 56,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _isSignup ? 'Create Owner Account' : 'Owner Sign In',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 16),
                  SegmentedButton<_AuthFormMode>(
                    segments: const [
                      ButtonSegment<_AuthFormMode>(
                        value: _AuthFormMode.signIn,
                        label: Text('Sign In'),
                        icon: Icon(Icons.login_rounded, size: 18),
                      ),
                      ButtonSegment<_AuthFormMode>(
                        value: _AuthFormMode.signUp,
                        label: Text('Create Account'),
                        icon: Icon(Icons.person_add_alt_1_rounded, size: 18),
                      ),
                    ],
                    selected: {_mode},
                    onSelectionChanged: _isSubmitting
                        ? null
                        : (selection) => setState(() {
                              _modeLockedByUser = true;
                              _mode = selection.first;
                              _errorText = null;
                            }),
                  ),
                  const SizedBox(height: 20),
                  if (widget.isDeviceReplaced) ...[
                    Material(
                      color: Theme.of(context).colorScheme.tertiaryContainer,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          'Your account was signed in on another phone. '
                          'Sign in again to continue—your local workshop data is kept safe.',
                          style: TextStyle(
                            color: Theme.of(context)
                                .colorScheme
                                .onTertiaryContainer,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (_legacyPreview != null &&
                      _legacyPreview!.hasLegacyDatabase) ...[
                    Material(
                      color: Theme.of(context).colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          'Existing offline workshop data found (${_legacyPreview!.totalRecords} records). '
                          'Create an account (or sign in) to link & back it up.',
                          style: TextStyle(
                            color: Theme.of(context)
                                .colorScheme
                                .onPrimaryContainer,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (_errorText != null) ...[
                    Material(
                      color: Theme.of(context).colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          _errorText!,
                          style: TextStyle(
                            color: Theme.of(context)
                                .colorScheme
                                .onErrorContainer,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (_isSignup) ...[
                    TextFormField(
                      controller: _nameController,
                      decoration: const InputDecoration(
                        labelText: 'Owner Name',
                        border: OutlineInputBorder(),
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? 'Enter owner name'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _shopNameController,
                      decoration: const InputDecoration(
                        labelText: 'Workshop / Shop Name',
                        border: OutlineInputBorder(),
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? 'Enter workshop name'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _emailController,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'Email',
                        border: OutlineInputBorder(),
                      ),
                      validator: (v) => (v == null || !v.contains('@'))
                          ? 'Enter valid email'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _phoneController,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'Phone Number',
                        border: OutlineInputBorder(),
                      ),
                      validator: (v) => (v == null || v.trim().length < 10)
                          ? 'Enter valid 10-digit phone'
                          : null,
                    ),
                  ] else
                    TextFormField(
                      controller: _identifierController,
                      decoration: const InputDecoration(
                        labelText: 'Email or Phone',
                        border: OutlineInputBorder(),
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? 'Enter email or phone'
                          : null,
                    ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _passwordController,
                    obscureText: _obscurePassword,
                    decoration: InputDecoration(
                      labelText: 'Password',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        tooltip: _obscurePassword
                            ? 'Show password'
                            : 'Hide password',
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () => setState(
                          () => _obscurePassword = !_obscurePassword,
                        ),
                      ),
                    ),
                    validator: (v) => (v == null || v.length < 6)
                        ? 'Minimum 6 characters'
                        : null,
                  ),
                  if (!_isSignup) ...[
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: _isSubmitting
                            ? null
                            : () {
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => ForgotPasswordScreen(
                                      initialIdentifier:
                                          _identifierController.text.trim(),
                                    ),
                                  ),
                                );
                              },
                        child: const Text('Forgot Password?'),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _isSubmitting ? null : () => _submit(),
                    child: _isSubmitting
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(_isSignup ? 'Create Account' : 'Sign In'),
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: _isSubmitting
                        ? null
                        : () => setState(() {
                              _modeLockedByUser = true;
                              _mode = _isSignup
                                  ? _AuthFormMode.signIn
                                  : _AuthFormMode.signUp;
                              _errorText = null;
                            }),
                    child: Text(
                      _isSignup
                          ? 'Already have an account? Sign In'
                          : 'New shop owner? Create Account',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
