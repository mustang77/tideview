import 'package:flutter/material.dart';

import '../jmap/jmap_client.dart';
import '../util/accounts_store.dart';
import '../util/brand.dart';
import 'mail_home_screen.dart';

class LoginScreen extends StatefulWidget {
  /// When true this screen adds another account (no auto-login).
  final bool adding;
  /// Pre-filled e-mail ("Masuk ulang" after a password change).
  final String? email;
  const LoginScreen({super.key, this.adding = false, this.email});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _server = TextEditingController(text: Brand.defaultServer);
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  final _otp = TextEditingController();
  final _otpFocus = FocusNode();

  /// The server asked for the 6-digit code of an account with 2FA (2026-12-20).
  bool _needOtp = false;
  bool _busy = false;
  String? _error;

  /// The password field still holds the password saved on this device (the
  /// auto-login fills it). When the server refuses it, the password was
  /// changed elsewhere (e.g. by the admin after the 2026-12-12 spam): the
  /// field is emptied and the message says so, instead of "email atau
  /// password salah" with the old password still in the box.
  bool _fromSaved = false;

  /// The eye on the password field (user, 2026-12-16: "add eyes ... so we know
  /// what we are pasting"): hotel passwords with symbols / look-alike letters
  /// were pasted or typed wrong on phones without anyone seeing it.
  bool _showPassword = false;

  @override
  void dispose() {
    _server.dispose();
    _email.dispose();
    _password.dispose();
    _passwordFocus.dispose();
    _otp.dispose();
    _otpFocus.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (widget.email != null) _email.text = widget.email!;
    if (!widget.adding) _tryAutoLogin();
  }

  Future<void> _tryAutoLogin() async {
    final saved = await AccountsStore.active();
    if (saved == null || !mounted) return;
    _server.text = saved.server;
    _email.text = saved.email;
    final token = saved.refreshToken;
    if (token != null && token.isNotEmpty) {
      // token login: no password on this device, the saved token signs in
      setState(() => _busy = true);
      final client = JmapClient(
          server: saved.server, username: saved.email, password: '', refreshToken: token)
        ..onTokens = (c) => AccountsStore.updateToken(c.server, c.username, c.refreshToken);
      try {
        await client.connect();
        if (!mounted) return;
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => MailHomeScreen(client: client)),
          (_) => false,
        );
      } on JmapException catch (e) {
        if (!mounted) return;
        setState(() => _error = e.unauthorized
            ? 'Sesi login sudah habis. Masukkan password lagi.'
            : e.message);
        if (e.unauthorized) _passwordFocus.requestFocus();
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }
    _password.text = saved.password;
    _fromSaved = true;
    await _login();
  }

  void _cancelOtp() => setState(() {
        _needOtp = false;
        _otp.clear();
        _error = null;
      });

  Future<void> _login() async {
    final email = _email.text.trim();
    final password = _password.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() => _error = 'Isi email dan password dulu.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final client = JmapClient(
      server: _server.text.trim(),
      username: email,
      password: password,
    );
    final otp = _needOtp ? _otp.text.replaceAll(' ', '') : null;
    if (_needOtp && (otp == null || otp.length < 6)) {
      setState(() {
        _busy = false;
        _error = 'Masukkan 6 angka kode 2FA dari aplikasi authenticator.';
      });
      return;
    }
    try {
      // the server's own sign-in (two-factor authentication happens here);
      // older servers fall back to sending the password with every request
      final bool token;
      try {
        token = await client.signIn(otp: otp);
      } on MfaRequired {
        if (!mounted) return;
        setState(() {
          _needOtp = true;
          _fromSaved = false;
          _error = null;
        });
        _otpFocus.requestFocus();
        return;
      }
      client.onTokens = (c) => AccountsStore.updateToken(c.server, c.username, c.refreshToken);
      await client.connect();
      await AccountsStore.upsert(SavedAccount(
          server: client.server,
          email: email,
          password: token ? '' : password,
          refreshToken: token ? client.refreshToken : null));
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => MailHomeScreen(client: client)),
        (_) => false,
      );
    } on JmapException catch (e) {
      if (e.unauthorized && _fromSaved) {
        _fromSaved = false;
        _password.clear();
        setState(() => _error =
            'Password untuk $email sudah berubah. Masukkan password baru.');
        _passwordFocus.requestFocus();
      } else {
        setState(() => _error = e.unauthorized
            ? 'Login gagal: email atau password salah. Tulis email dengan huruf '
                'kecil semua, tanpa spasi.'
            : e.message);
      }
    } catch (e) {
      setState(() => _error = 'Gagal terhubung: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: widget.adding
          ? AppBar(title: const Text('Tambah Akun'))
          : null,
      body: Center(
        child: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Card(
              margin: const EdgeInsets.all(24),
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(Brand.icon, size: 56, color: cs.primary),
                    const SizedBox(height: 8),
                    Text(Brand.name,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.headlineMedium),
                    const SizedBox(height: 24),
                    if (!Brand.serverLocked) ...[
                      TextField(
                        controller: _server,
                        decoration: const InputDecoration(
                          labelText: 'Server',
                          prefixIcon: Icon(Icons.dns_outlined),
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    TextField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      autocorrect: false,
                      enableSuggestions: false,
                      autofillHints: const [AutofillHints.username],
                      decoration: const InputDecoration(
                        labelText: 'Email',
                        prefixIcon: Icon(Icons.alternate_email),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _password,
                      focusNode: _passwordFocus,
                      obscureText: !_showPassword,
                      autocorrect: false,
                      enableSuggestions: false,
                      onChanged: (_) => _fromSaved = false,
                      autofillHints: const [AutofillHints.password],
                      onSubmitted: (_) => _busy ? null : _login(),
                      decoration: InputDecoration(
                        labelText: 'Password',
                        prefixIcon: const Icon(Icons.lock_outline),
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          key: const ValueKey('login-eye'),
                          tooltip: _showPassword
                              ? 'Sembunyikan password'
                              : 'Lihat password',
                          icon: Icon(_showPassword
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined),
                          onPressed: () =>
                              setState(() => _showPassword = !_showPassword),
                        ),
                      ),
                    ),
                    if (_needOtp) ...[
                      const SizedBox(height: 12),
                      TextField(
                        key: const ValueKey('login-otp'),
                        controller: _otp,
                        focusNode: _otpFocus,
                        keyboardType: TextInputType.number,
                        autofillHints: const [AutofillHints.oneTimeCode],
                        maxLength: 6,
                        onSubmitted: (_) => _busy ? null : _login(),
                        decoration: const InputDecoration(
                          labelText: 'Kode 2FA',
                          helperText: '6 angka dari aplikasi authenticator',
                          prefixIcon: Icon(Icons.verified_user_outlined),
                          border: OutlineInputBorder(),
                          counterText: '',
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                            onPressed: _busy ? null : _cancelOtp,
                            child: const Text('Batal')),
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(_error!,
                          style: TextStyle(color: cs.error),
                          textAlign: TextAlign.center),
                    ],
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: _busy ? null : _login,
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(_needOtp ? 'Verifikasi' : 'Masuk'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
