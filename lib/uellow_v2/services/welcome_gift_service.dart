// Welcome / Gift credit — celebration popup shown ~10s after app open.
// Talks to /api/mobile/v2/welcome/* (pending → claim → ack). Shown once per
// grant (backend `shown` flag + ack). Design matches the approved mockup.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../api/uellow_api.dart';
import '../theme/uellow_theme.dart';

class WelcomeGiftService {
  WelcomeGiftService._();

  static Future<Map<String, dynamic>> _req(String method, String path,
      [Map<String, dynamic>? body]) async {
    try {
      final base = UellowApi.instance.baseUrl;
      final headers = <String, String>{
        'Content-Type': 'application/json',
        'X-Lang': UellowApi.instance.lang,
      };
      final t = await UellowApi.instance.tokenStore.readToken();
      if (t != null && t.isNotEmpty) headers['Authorization'] = 'Bearer $t';
      final uri = Uri.parse('$base/api/mobile/v2/welcome/$path');
      final res = method == 'POST'
          ? await http
              .post(uri, headers: headers, body: jsonEncode(body ?? {}))
              .timeout(const Duration(seconds: 15))
          : await http
              .get(uri, headers: headers)
              .timeout(const Duration(seconds: 15));
      final j = jsonDecode(res.body);
      return (j is Map) ? Map<String, dynamic>.from(j) : {};
    } catch (_) {
      return {};
    }
  }

  /// Show the welcome gift popup if the customer has an unseen grant
  /// (admin bulk grant OR a fresh signup grant). No-op otherwise.
  static Future<void> maybeShow(BuildContext context) async {
    final t = await UellowApi.instance.tokenStore.readToken();
    if (t == null || t.isEmpty) return; // must be logged in

    Map<String, dynamic> popup = {};
    // 1) any active, not-yet-shown grant (covers existing-customer bulk)
    final pend = await _req('GET', 'pending');
    final pd = pend['data'];
    if (pend['success'] == true && pd is Map && pd['has'] == true) {
      popup = Map<String, dynamic>.from(pd['popup'] ?? {});
    } else {
      // 2) new customer — claim now (all anti-abuse checks run server-side)
      final cl = await _req('POST', 'claim', {});
      final cd = cl['data'];
      if (cl['success'] == true && cd is Map && cd['granted'] == true) {
        popup = Map<String, dynamic>.from(cd['popup'] ?? {});
      }
    }
    if (popup.isEmpty) return;
    int grantId = 0;
    final gid = popup['grant_id'];
    if (gid is int) {
      grantId = gid;
    } else {
      grantId = int.tryParse('$gid') ?? 0;
    }
    if (!context.mounted) return;
    await showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => WelcomeGiftDialog(popup: popup),
    );
    if (grantId > 0) await _req('POST', 'ack', {'grant_id': grantId});
  }
}

String _fmtAmount(dynamic amt) {
  try {
    if (amt is Map) {
      final v = (amt['amount'] as num?)?.toDouble() ?? 0.0;
      final d = (amt['digits'] as num?)?.toInt() ?? 3;
      final sym = (amt['symbol'] ?? amt['currency'] ?? '').toString();
      var s = v.toStringAsFixed(d);
      if (s.contains('.')) {
        s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
      }
      return '$s $sym'.trim();
    }
  } catch (_) {}
  return amt?.toString() ?? '';
}

class WelcomeGiftDialog extends StatefulWidget {
  const WelcomeGiftDialog({super.key, required this.popup});
  final Map<String, dynamic> popup;
  @override
  State<WelcomeGiftDialog> createState() => _WelcomeGiftDialogState();
}

class _WelcomeGiftDialogState extends State<WelcomeGiftDialog>
    with TickerProviderStateMixin {
  late final AnimationController _in = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 620))
    ..forward();

  // [leftFraction, topFraction, colorHex, size]
  static const List<List<num>> _confetti = [
    [0.10, 0.12, 0xFFF5C320, 8],
    [0.30, 0.30, 0xFF06D6A0, 7],
    [0.46, 0.08, 0xFFEF476F, 9],
    [0.62, 0.26, 0xFFFFFFFF, 7],
    [0.80, 0.14, 0xFF4CC9F0, 8],
    [0.90, 0.40, 0xFFF5C320, 6],
    [0.18, 0.44, 0xFFFFFFFF, 6],
  ];

  @override
  void dispose() {
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ar = UellowApi.instance.lang == 'ar';
    final p = widget.popup;
    final title =
        (p['title'] as String?) ?? (ar ? 'مبروك! 🎉' : 'Congratulations! 🎉');
    final sub = (p['subtitle'] as String?) ??
        (ar ? 'هدية ترحيب خاصة لك' : 'A special welcome gift for you');
    final cta = (p['cta'] as String?) ?? (ar ? 'تسوّق الآن' : 'Shop now');
    final cond = (p['conditions'] as String?) ?? '';
    final amount = _fmtAmount(p['amount']);
    final expiry = (p['expiry_days'] as num?)?.toInt() ?? 0;

    return Directionality(
      textDirection: ar ? TextDirection.rtl : TextDirection.ltr,
      child: FadeTransition(
        opacity: _in,
        child: ScaleTransition(
          scale: CurvedAnimation(parent: _in, curve: Curves.easeOutBack)
              .drive(Tween(begin: 0.82, end: 1.0)),
          child: Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(horizontal: 26),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(26),
              child: Container(
                color: Colors.white,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  // ── luxe gold hero + medal ──
                  SizedBox(
                    height: 132,
                    child: Stack(clipBehavior: Clip.none, children: [
                      const Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: RadialGradient(
                              center: Alignment(0, -1.1),
                              radius: 1.3,
                              colors: [
                                Color(0xFF8A560F),
                                Color(0xFF53300A),
                                Color(0xFF2C1804),
                              ],
                              stops: [0.0, 0.55, 1.0],
                            ),
                          ),
                        ),
                      ),
                      // expiry chip
                      if (expiry > 0)
                        Positioned(
                          top: 12,
                          right: 12,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.3)),
                            ),
                            child: Text(
                              ar ? '⏳ صالح $expiry يوم' : '⏳ $expiry days',
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800),
                            ),
                          ),
                        ),
                      // confetti
                      for (final c in _confetti)
                        Positioned(
                          left: (MediaQuery.of(context).size.width - 52) *
                              (c[0].toDouble()),
                          top: 132 * (c[1].toDouble()),
                          child: Transform.rotate(
                            angle: c[0].toDouble() * 6,
                            child: Container(
                              width: c[3].toDouble(),
                              height: c[3].toDouble() + 4,
                              decoration: BoxDecoration(
                                color: Color(c[2].toInt()),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ),
                      // medal
                      Positioned(
                        bottom: -34,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: Container(
                            width: 84,
                            height: 84,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: const SweepGradient(colors: [
                                Color(0xFFC98400),
                                Color(0xFFFFE98A),
                                Color(0xFFF5C320),
                                Color(0xFFB8860B),
                                Color(0xFFFFF4C2),
                                Color(0xFFE0A800),
                                Color(0xFFC98400),
                              ]),
                              border: Border.all(color: Colors.white, width: 5),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFFC98400)
                                      .withValues(alpha: 0.55),
                                  blurRadius: 22,
                                  offset: const Offset(0, 8),
                                ),
                              ],
                            ),
                            child: const Center(
                              child: Text('🎁',
                                  style: TextStyle(fontSize: 38)),
                            ),
                          ),
                        ),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 44),
                  // ── body ──
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 0, 22, 20),
                    child: Column(children: [
                      Text(title,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 23,
                              fontWeight: FontWeight.w900,
                              color: UellowColors.ink)),
                      const SizedBox(height: 2),
                      Text(sub,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 14, color: Color(0xFF8A8575))),
                      const SizedBox(height: 15),
                      // amount pill with gold foil text
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            vertical: 13, horizontal: 10),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Color(0xFFFFFDF4), Color(0xFFFFF2CF)],
                          ),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: const Color(0xFFEFCF74)),
                        ),
                        child: Column(children: [
                          ShaderMask(
                            shaderCallback: (r) => const LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Color(0xFFB8860B),
                                Color(0xFFE0A800),
                                Color(0xFFF5C320),
                                Color(0xFF9A6E08),
                              ],
                              stops: [0.0, 0.35, 0.6, 1.0],
                            ).createShader(r),
                            child: Text(amount,
                                style: const TextStyle(
                                    fontSize: 36,
                                    height: 1.0,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.white)),
                          ),
                          const SizedBox(height: 2),
                          Text(ar ? 'رصيد هدية في محفظتك' : 'Gift credit in your wallet',
                              style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF9A7A2A))),
                        ]),
                      ),
                      if (cond.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        const Divider(height: 1, color: Color(0xFFEDEDED)),
                        const SizedBox(height: 10),
                        Text(cond,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                fontSize: 11.5,
                                height: 1.5,
                                color: Color(0xFF9A9A9A))),
                      ],
                      const SizedBox(height: 16),
                      // CTA
                      SizedBox(
                        width: double.infinity,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                Color(0xFFFFE888),
                                Color(0xFFF5C320),
                                Color(0xFFE0A800),
                              ],
                            ),
                            borderRadius: BorderRadius.circular(15),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFFE0A800)
                                    .withValues(alpha: 0.5),
                                blurRadius: 18,
                                offset: const Offset(0, 8),
                              ),
                            ],
                          ),
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(15),
                              onTap: () => Navigator.of(context).maybePop(),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 14),
                                child: Text('🛍️  $cta',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w900,
                                        color: Color(0xFF3A2600))),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        child: Text(ar ? 'لاحقًا' : 'Later',
                            style: const TextStyle(
                                color: Color(0xFF9A9A9A),
                                fontWeight: FontWeight.w700)),
                      ),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
