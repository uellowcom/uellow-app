// =============================================================================
// AuthScreen — tabbed Sign in / Sign up + social providers + Phone OTP.
// Wires to UellowApi.auth.login / register / google / apple / facebook.
// =============================================================================
import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../services/fcm_service.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import '../../api/uellow_api.dart';
import '../theme/uellow_l10n.dart';
import '../theme/uellow_theme.dart';
import '../widgets/uellow_logo.dart';
import 'phone_login_screen.dart';
import 'package:intl_phone_field/intl_phone_field.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, this.asSheet = false});
  // When shown as a modal sheet, success pops with `true` and the caller stays
  // on the same page (instead of redirecting to /home).
  final bool asSheet;
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

/// Show the login/register flow as a DIALOG that keeps the user on the
/// current page. Returns true when authentication succeeded.
Future<bool> showAuthSheet(BuildContext context) async {
  final r = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    useSafeArea: true,
    builder: (_) => const AuthScreen(asSheet: true),
  );
  return r == true;
}

class _AuthScreenState extends State<AuthScreen> {
  int _tab = 0;   // 0 = sign in, 1 = sign up
  bool _busy = false;
  String? _err;
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  String _fullPhone = '';

  Future<void> _submit() async {
    setState(() { _busy = true; _err = null; });
    try {
      if (_tab == 0) {
        await UellowApi.instance.auth.login(_email.text, _password.text);
        // v2.1.64 — link the FCM token to the logged-in customer.
        unawaited(FcmService.instance.register());
      } else {
        final _reg = await UellowApi.instance.auth.register(
          name: _name.text, email: _email.text,
          password: _password.text,
          phone: _fullPhone.isNotEmpty ? _fullPhone : _phone.text,
        );
        unawaited(FcmService.instance.register());  // v2.2.02 — push link
        if (_reg.returningCustomer && mounted) {
          await _showWelcomeBack(context);
        }
      }
      if (!mounted) return;
      if (widget.asSheet) {
        Navigator.of(context).pop(true);     // stay on the current page
      } else {
        Navigator.of(context).pushReplacementNamed('/home');
      }
    } on UellowApiException catch (e) {
      setState(() => _err = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showWelcomeBack(BuildContext ctx) async {
    final ar = UellowApi.instance.lang == 'ar';
    await showDialog(
      context: ctx,
      barrierDismissible: false,
      builder: (dctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 84, height: 84,
              decoration: const BoxDecoration(color: Color(0xFFFFF3CE), shape: BoxShape.circle),
              child: const Center(child: Text('🎉', style: TextStyle(fontSize: 42))),
            ),
            const SizedBox(height: 16),
            Text(ar ? 'أهلاً بعودتك! 🐝' : 'Welcome back! 🐝',
                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 22, color: Color(0xFF412402))),
            const SizedBox(height: 8),
            Text(
                ar
                    ? 'أنت عميل سابق لدينا! سجلك قيد المراجعة للربط بحسابك — سيصلك إشعار فور الموافقة، وتقدر تستخدم حسابك عادي الآن.'
                    : 'You are a returning customer! Your records are under review to be linked — we will notify you once approved. Use your account normally meanwhile.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13.5, color: Color(0xFF6B5A37), fontWeight: FontWeight.w600, height: 1.6)),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity, height: 50,
              child: ElevatedButton(
                onPressed: () => Navigator.of(dctx).pop(),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFF5C320),
                  foregroundColor: const Color(0xFF412402),
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: Text(ar ? 'يلا نكمّل التسوّق 🛍️' : "Let's shop 🛍️",
                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final content = Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft, end: Alignment.bottomRight,
          colors: [Color(0xFFFFD340), UellowColors.yellow, Color(0xFFC99000)],
        ),
      ),
      child: SafeArea(
        top: !widget.asSheet,
        child: ListView(
          padding: EdgeInsets.fromLTRB(24, widget.asSheet ? 16 : 40, 24, 30),
          children: [
            if (widget.asSheet)
              Align(alignment: Alignment.centerRight, child: IconButton(
                icon: const Icon(Icons.close, color: UellowColors.darkBrown),
                onPressed: () => Navigator.of(context).maybePop(false),
              ))
            else
              // Full page (e.g. after logout): give a way back to browsing
              // so the user isn't trapped on the login screen.
              // v2.1.35 — proper pill button, RTL-aware (start-aligned,
              // back-arrow flips in Arabic), and it returns to the page
              // the user CAME FROM — home only as a last resort.
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Material(
                  color: Colors.white,
                  shape: const StadiumBorder(),
                  elevation: 2,
                  shadowColor: const Color(0x33000000),
                  child: InkWell(
                    customBorder: const StadiumBorder(),
                    onTap: () {
                      final nav = Navigator.of(context);
                      if (nav.canPop()) {
                        nav.pop(false);
                      } else {
                        nav.pushNamedAndRemoveUntil('/home', (_) => false);
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(
                            UellowApi.instance.lang.toLowerCase()
                                    .startsWith('ar')
                                ? Icons.arrow_forward
                                : Icons.arrow_back,
                            color: UellowColors.darkBrown, size: 16),
                        const SizedBox(width: 6),
                        Text(
                            UellowApi.instance.lang.toLowerCase()
                                    .startsWith('ar')
                                ? 'تصفّح كضيف' : 'Browse as guest',
                            style: const TextStyle(
                                color: UellowColors.darkBrown,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w900)),
                      ]),
                    ),
                  ),
                ),
              ),
            _logo(),
            const SizedBox(height: 24),
            _card(),
          ],
        ),
      ),
    );
    if (widget.asSheet) {
      return Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          child: SizedBox(
            height: MediaQuery.of(context).size.height * 0.9,
            child: content,
          ),
        ),
      );
    }
    return Scaffold(body: content);
  }

  Widget _logo() {
    return const Center(child: UellowLogo(height: 56));
  }

  Widget _card() {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 24),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.all(Radius.circular(20)),
        boxShadow: [BoxShadow(color: Color(0x40412402),
            blurRadius: 40, offset: Offset(0, 16))],
      ),
      child: Column(children: [
        _tabs(),
        const SizedBox(height: 22),
        if (_tab == 1) _field(T.t('account.name'), _name, hint: T.t('account.name')),
        _field(_tab == 1 ? T.t('account.email') : T.t('account.email_or_phone'),
            _email, hint: 'you@example.com'),
        if (_tab == 1) _phoneField(),
        _field(T.t('account.password'), _password, hint: '••••••••', obscure: true),
        if (_err != null) Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(_err!, style: const TextStyle(color: UellowColors.danger, fontSize: 12)),
        ),
        if (_tab == 0) Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(children: [
            const Checkbox(value: true, onChanged: null, activeColor: UellowColors.yellow),
            Text(T.t('account.remember'), style: const TextStyle(color: UellowColors.text, fontSize: 12)),
            const Spacer(),
            Text(T.t('account.forgot'),
                style: const TextStyle(color: UellowColors.darkBrown,
                    fontWeight: FontWeight.w800, fontSize: 12)),
          ]),
        ),
        const SizedBox(height: 14),
        SizedBox(width: double.infinity, child: ElevatedButton(
          onPressed: _busy ? null : _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: UellowColors.yellow,
            foregroundColor: UellowColors.darkBrown,
            padding: const EdgeInsets.symmetric(vertical: 14),
            elevation: 4,
            shadowColor: UellowColors.yellow.withValues(alpha: 0.4),
            shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.all(Radius.circular(12))),
          ),
          child: _busy
              ? const SizedBox(width: 18, height: 18,
                  child: CircularProgressIndicator(color: UellowColors.darkBrown, strokeWidth: 2))
              : Text(_tab == 0 ? T.t('account.signin_arrow') : T.t('account.create'),
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
        )),
        const SizedBox(height: 18),
        Row(children: [
          const Expanded(child: Divider(color: UellowColors.border)),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(T.t('account.or'),
                  style: const TextStyle(color: UellowColors.muted, fontSize: 11))),
          const Expanded(child: Divider(color: UellowColors.border)),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: _socialBtn('Google', Icons.g_mobiledata, const Color(0xFF4285F4),
              _googleFlow)),
          const SizedBox(width: 8),
          Expanded(child: _socialBtn('Apple', Icons.apple, Colors.black,
              _appleFlow)),
        ]),
        const SizedBox(height: 8),
        SizedBox(width: double.infinity, child: _socialBtn(
            UellowApi.instance.lang.toLowerCase().startsWith('ar')
                ? 'الدخول برقم الهاتف' : 'Continue with phone',
            Icons.smartphone, UellowColors.darkBrown, _phoneFlow)),
        const SizedBox(height: 8),
        SizedBox(width: double.infinity, child: _socialBtn(
            UellowApi.instance.lang.toLowerCase().startsWith('ar')
                ? 'رمز عبر البريد الإلكتروني' : 'Email one-time code',
            Icons.alternate_email, UellowColors.darkBrown,
            _otpFlow)),
        const SizedBox(height: 16),
        Text(T.t('account.terms'),
            style: const TextStyle(color: UellowColors.text, fontSize: 11),
            textAlign: TextAlign.center),
      ]),
    );
  }

  Widget _tabs() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: const BoxDecoration(
        color: UellowColors.border,
        borderRadius: BorderRadius.all(Radius.circular(12)),
      ),
      child: Row(children: [
        Expanded(child: _tabBtn(T.t('account.sign_in'), 0)),
        const SizedBox(width: 4),
        Expanded(child: _tabBtn(T.t('account.create_short'), 1)),
      ]),
    );
  }

  Widget _tabBtn(String label, int idx) {
    final on = _tab == idx;
    return GestureDetector(
      onTap: () => setState(() {
        // v2.0.76 — when switching to sign-up tab, clear pre-filled fields
        // so the user starts fresh (was leaking the sign-in email).
        if (idx == 1 && _tab != 1) {
          _email.clear(); _password.clear();
          _name.clear(); _phone.clear();
          _err = null;
        }
        _tab = idx;
      }),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: on ? UellowColors.darkBrown : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        alignment: Alignment.center,
        child: Text(label, style: TextStyle(
            color: on ? UellowColors.yellowLight : UellowColors.text,
            fontWeight: FontWeight.w800, fontSize: 13)),
      ),
    );
  }

  Widget _phoneField() {
    final ar = UellowApi.instance.lang == 'ar';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(T.t('account.phone').toUpperCase(),
                style: const TextStyle(
                    fontSize: 11, color: UellowColors.muted,
                    fontWeight: FontWeight.w800, letterSpacing: 0.5))),
        IntlPhoneField(
          languageCode: ar ? 'ar' : 'en',
          initialCountryCode: 'KW',
          disableLengthCheck: true,
          showCountryFlag: true,
          flagsButtonPadding: const EdgeInsets.symmetric(horizontal: 6),
          dropdownTextStyle: const TextStyle(
              fontWeight: FontWeight.w800, color: UellowColors.darkBrown),
          decoration: InputDecoration(
            hintText: '9999 0000',
            fillColor: UellowColors.yellowFaint,
            filled: true,
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: UellowColors.border, width: 1.5)),
            enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: UellowColors.border, width: 1.5)),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: UellowColors.yellow, width: 1.8)),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          ),
          onChanged: (phone) => _fullPhone = phone.completeNumber,
        ),
      ]),
    );
  }

  Widget _field(String label, TextEditingController c, {String? hint, bool obscure = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(label.toUpperCase(), style: const TextStyle(
                fontSize: 11, color: UellowColors.muted, fontWeight: FontWeight.w800,
                letterSpacing: 0.5))),
        TextField(
          controller: c, obscureText: obscure,
          decoration: InputDecoration(
            hintText: hint,
            fillColor: UellowColors.yellowFaint, filled: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: UellowColors.border, width: 1.5)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: UellowColors.border, width: 1.5)),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          ),
        ),
      ]),
    );
  }

  Widget _socialBtn(String label, IconData icon, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: UellowColors.border, width: 1.5),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 8),
          Text(label, style: TextStyle(
              fontWeight: FontWeight.w700, fontSize: 13, color: color)),
        ]),
      ),
    );
  }

  // Dedicated phone sign-in screen (country picker + flag → Firebase OTP).
  Future<void> _phoneFlow() async {
    final okSignedIn = await showPhoneLogin(context);
    if (okSignedIn && mounted) {
      if (widget.asSheet) {
        Navigator.of(context).pop(true);
      } else {
        Navigator.of(context).pushReplacementNamed('/home');
      }
    }
  }

  // v2.1.16 — email OTP sign-in: ask for email (or account phone), send a
  // 6-digit code, verify, and complete exactly like a password login.
  Future<void> _otpFlow() async {
    final ar = UellowApi.instance.lang.toLowerCase().startsWith('ar');
    final target = TextEditingController(text: _email.text);
    final codeCtl = TextEditingController();
    bool sent = false; bool busy = false; String? err; String maskedTo = '';
    String verificationId = '';
    bool isPhone(String t) => t.isNotEmpty && !t.contains('@');
    String normPhone(String t) {
      var d = t.replaceAll(RegExp(r'[^0-9]'), '');
      if (d.startsWith('00')) d = d.substring(2);
      if (d.length == 8) d = '965$d'; // Kuwait default
      return '+$d';
    }
    final done = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        // Phone → Firebase Phone Auth (Firebase sends the SMS itself, no
        // gateway needed). Email → Odoo email OTP (unchanged).
        Future<void> _firebaseLogin(String idToken, String phone) async {
          await UellowApi.instance.auth.firebaseSignIn(idToken, phone: phone);
          unawaited(FcmService.instance.register());
          if (ctx.mounted) Navigator.of(ctx).pop(true);
        }
        Future<void> send() async {
          setS(() { busy = true; err = null; });
          final t = target.text.trim();
          try {
            if (isPhone(t)) {
              final phone = normPhone(t);
              await FirebaseAuth.instance.verifyPhoneNumber(
                phoneNumber: phone,
                timeout: const Duration(seconds: 60),
                verificationCompleted: (cred) async {
                  // Android may auto-retrieve the SMS → sign in directly.
                  try {
                    final uc = await FirebaseAuth.instance
                        .signInWithCredential(cred);
                    final idt = await uc.user?.getIdToken() ?? '';
                    if (idt.isNotEmpty) await _firebaseLogin(idt, phone);
                  } catch (_) {}
                },
                verificationFailed: (e) {
                  setS(() { busy = false; err = ar
                      ? 'تعذر إرسال الرمز: ${e.message ?? ''}'
                      : 'Could not send code: ${e.message ?? ''}'; });
                },
                codeSent: (vid, _) {
                  setS(() {
                    verificationId = vid; sent = true; busy = false;
                    maskedTo = phone;
                  });
                },
                codeAutoRetrievalTimeout: (vid) { verificationId = vid; },
              );
            } else {
              maskedTo = await UellowApi.instance.auth.otpSend(t);
              setS(() { sent = true; busy = false; });
            }
          } on UellowApiException catch (e) {
            setS(() { err = e.message; busy = false; });
          } catch (e) {
            setS(() { err = ar ? 'تعذر إرسال الرمز' : 'Could not send the code';
                busy = false; });
          }
        }
        Future<void> verify() async {
          setS(() { busy = true; err = null; });
          final t = target.text.trim();
          try {
            if (isPhone(t)) {
              final cred = PhoneAuthProvider.credential(
                  verificationId: verificationId, smsCode: codeCtl.text.trim());
              final uc = await FirebaseAuth.instance
                  .signInWithCredential(cred);
              final idt = await uc.user?.getIdToken() ?? '';
              if (idt.isEmpty) {
                throw UellowApiException(code: 'NO_TOKEN',
                    message: ar ? 'تعذر الحصول على التوكن' : 'No token',
                    statusCode: 400);
              }
              await _firebaseLogin(idt, normPhone(t));
            } else {
              await UellowApi.instance.auth.otpCheck(
                  target: t, code: codeCtl.text.trim());
              if (ctx.mounted) Navigator.of(ctx).pop(true);
            }
          } on FirebaseAuthException catch (e) {
            setS(() { err = ar ? 'رمز غير صحيح أو منتهي'
                : (e.message ?? 'Invalid code'); busy = false; });
          } on UellowApiException catch (e) {
            setS(() { err = e.message; busy = false; });
          } catch (e) {
            setS(() { err = ar ? 'فشل التأكيد' : 'Verification failed';
                busy = false; });
          }
        }
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 18, 20,
              MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: Column(mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(ar ? 'الدخول برمز لمرة واحدة' : 'Sign in with a one-time code',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900,
                    color: UellowColors.darkBrown)),
            const SizedBox(height: 4),
            Text(sent
                ? (ar ? 'أرسلنا الرمز إلى $maskedTo' : 'We sent a code to $maskedTo')
                : (ar ? 'أدخل بريدك الإلكتروني أو رقم هاتفك وسنرسل لك رمز دخول'
                      : 'Enter your email or phone and we will send you a sign-in code'),
                style: const TextStyle(fontSize: 12, color: UellowColors.muted)),
            const SizedBox(height: 14),
            if (!sent) TextField(
              controller: target,
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(
                hintText: 'you@example.com / 9XXXXXXX',
                fillColor: UellowColors.yellowFaint, filled: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ) else TextField(
              controller: codeCtl,
              keyboardType: TextInputType.number,
              maxLength: 6,
              style: const TextStyle(fontSize: 22, letterSpacing: 10,
                  fontWeight: FontWeight.w900),
              textAlign: TextAlign.center,
              decoration: InputDecoration(
                counterText: '', hintText: '••••••',
                fillColor: UellowColors.yellowFaint, filled: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            if (err != null) Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(err!, style: const TextStyle(
                  color: UellowColors.danger, fontSize: 12)),
            ),
            const SizedBox(height: 14),
            SizedBox(width: double.infinity, child: ElevatedButton(
              onPressed: busy ? null : (sent ? verify : send),
              style: ElevatedButton.styleFrom(
                backgroundColor: UellowColors.yellow,
                foregroundColor: UellowColors.darkBrown,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.all(Radius.circular(12))),
              ),
              child: busy
                  ? const SizedBox(width: 18, height: 18,
                      child: CircularProgressIndicator(
                          color: UellowColors.darkBrown, strokeWidth: 2))
                  : Text(sent
                      ? (ar ? 'تأكيد الرمز' : 'Verify code')
                      : (ar ? 'إرسال الرمز' : 'Send code'),
                      style: const TextStyle(
                          fontWeight: FontWeight.w900, fontSize: 14)),
            )),
            if (sent) TextButton(
              onPressed: busy ? null : send,
              child: Text(ar ? 'إعادة إرسال الرمز' : 'Resend code',
                  style: const TextStyle(fontSize: 12,
                      color: UellowColors.darkBrown,
                      fontWeight: FontWeight.w700)),
            ),
          ]),
        );
      }),
    );
    if (done == true && mounted) {
      if (widget.asSheet) {
        Navigator.of(context).pop(true);
      } else {
        Navigator.of(context).pushReplacementNamed('/home');
      }
    }
  }

  // v2.1.23 — real Google sign-in: needs the Google Cloud OAuth WEB
  // client id stored in ir.config_parameter uellow_mobile.google_client_id
  // (served via /app/settings). Falls back to a clear bilingual message
  // until it's configured.
  Future<void> _googleFlow() async {
    final ar = UellowApi.instance.lang.toLowerCase().startsWith('ar');
    String clientId = '';
    try {
      final s = await UellowApi.instance.settings.get();
      clientId = s.googleClientId;
    } catch (_) {}
    if (clientId.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ar
          ? 'تسجيل جوجل سيتاح قريباً — استخدم البريد أو رمز OTP الآن'
          : 'Google sign-in is coming soon — use email or the OTP code')));
      return;
    }
    setState(() { _busy = true; _err = null; });
    try {
      final g = GoogleSignIn.instance;
      // google_sign_in 7.x: تهيئة لمرّة واحدة (idempotent).
      try { await g.initialize(serverClientId: clientId); } catch (_) {}
      late final GoogleSignInAccount acc;
      try {
        acc = await g.authenticate();            // 7.x: يرمي عند الإلغاء
      } on GoogleSignInException catch (e) {
        if (e.code == GoogleSignInExceptionCode.canceled) {
          if (mounted) setState(() => _busy = false);
          return;
        }
        rethrow;
      }
      final idToken = acc.authentication.idToken ?? '';
      if (idToken.isEmpty) {
        throw UellowApiException(
            code: 'NO_TOKEN',
            message: ar ? 'تعذر الحصول على توكن جوجل' : 'No Google token',
            statusCode: 400);
      }
      await UellowApi.instance.auth.googleSignIn(idToken);
      // v2.2.02 — link the FCM token to the customer (was email-login
      // only, so Google sign-ins got NO push notifications).
      unawaited(FcmService.instance.register());
      if (!mounted) return;
      if (widget.asSheet) {
        Navigator.of(context).pop(true);
      } else {
        Navigator.of(context).pushReplacementNamed('/home');
      }
    } on UellowApiException catch (e) {
      if (mounted) setState(() => _err = e.message);
    } catch (e) {
      if (mounted) setState(() => _err = ar
          ? 'فشل تسجيل جوجل — تأكد من إعداد Google Cloud'
          : 'Google sign-in failed — check the Google Cloud setup');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _appleFlow() async {
    final ar = UellowApi.instance.lang.toLowerCase().startsWith('ar');
    setState(() { _busy = true; _err = null; });
    try {
      // v2.1.95 — Android goes through Apple's WEB flow using the
      // Services ID + the already-registered website callback (which
      // bounces back into the app via the signinwithapple:// intent).
      // iOS keeps the fully native sheet.
      final cred = await SignInWithApple.getAppleIDCredential(
        scopes: [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
        state: 'uellow_app',
        webAuthenticationOptions: Platform.isIOS
            ? null
            : WebAuthenticationOptions(
                clientId: 'com.uellow.signin',
                redirectUri:
                    Uri.parse('https://uellow.com/apple/login/callback'),
              ),
      );
      final token = cred.identityToken ?? '';
      if (token.isEmpty) {
        throw UellowApiException(code: 'NO_TOKEN',
            message: ar ? 'تعذر الحصول على توكن أبل' : 'No Apple token',
            statusCode: 400);
      }
      final name = [cred.givenName, cred.familyName]
          .where((e) => (e ?? '').isNotEmpty).join(' ');
      await UellowApi.instance.auth.appleSignIn(token,
          email: cred.email, name: name);
      unawaited(FcmService.instance.register());   // v2.2.02 — push link
      if (!mounted) return;
      if (widget.asSheet) {
        Navigator.of(context).pop(true);
      } else {
        Navigator.of(context).pushReplacementNamed('/home');
      }
    } on SignInWithAppleAuthorizationException {
      if (mounted) setState(() => _busy = false);   // user cancelled
      return;
    } on UellowApiException catch (e) {
      if (mounted) setState(() => _err = e.message);
    } catch (e) {
      if (mounted) setState(() => _err = ar
          ? 'فشل تسجيل أبل — حاول مرة أخرى' : 'Apple sign-in failed');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ignore: unused_element
  void _socialPending(String name) {
    // v2.0.79 — bilingual placeholder until each provider's SDK is wired
    // (Apple/Google/Etisalat need separate auth-flow integrations).
    final ar = UellowApi.instance.lang.toLowerCase().startsWith('ar');
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ar
          ? 'تسجيل الدخول عبر $name سيتاح قريباً — استخدم البريد الإلكتروني ورقم الهاتف الآن'
          : '$name sign-in is coming soon — use email + password for now'),
      duration: const Duration(seconds: 3),
    ));
  }
}
