// Welcome gift — cart status banner. Tells the customer WHY the gift did/
// didn't apply (applied / add X to reach the minimum / remove the coupon /
// applies at checkout / expiring). Fetches /api/mobile/v2/welcome/cart-status.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../api/uellow_api.dart';
import '../theme/uellow_theme.dart';

class WelcomeCartBanner extends StatefulWidget {
  const WelcomeCartBanner({super.key, required this.sig});
  final String sig; // changes when the cart changes → re-fetch
  @override
  State<WelcomeCartBanner> createState() => _WelcomeCartBannerState();
}

class _WelcomeCartBannerState extends State<WelcomeCartBanner> {
  Map<String, dynamic>? _data;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void didUpdateWidget(covariant WelcomeCartBanner old) {
    super.didUpdateWidget(old);
    if (old.sig != widget.sig) _fetch();
  }

  Future<void> _fetch() async {
    try {
      final t = await UellowApi.instance.tokenStore.readToken();
      if (t == null || t.isEmpty) return;
      final r = await http.get(
        Uri.parse('${UellowApi.instance.baseUrl}/api/mobile/v2/welcome/cart-status'),
        headers: {
          'Accept': 'application/json',
          'Authorization': 'Bearer $t',
          'X-Lang': UellowApi.instance.lang,
        },
      ).timeout(const Duration(seconds: 12));
      final b = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
      if (b['success'] == true && b['data'] is Map) {
        if (!mounted) return;
        setState(() => _data = Map<String, dynamic>.from(b['data']));
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    if (d == null || d['has'] != true) return const SizedBox.shrink();
    final status = (d['status'] ?? '').toString();
    final msg = (d['message'] ?? '').toString();
    if (msg.isEmpty) return const SizedBox.shrink();

    Color bg, border, fg;
    IconData icon;
    if (status == 'applied') {
      bg = const Color(0xFFECFDF3); border = const Color(0xFFBBF7D0);
      fg = const Color(0xFF067647); icon = Icons.check_circle;
    } else if (status == 'blocked_stacking') {
      bg = const Color(0xFFFFF4E5); border = const Color(0xFFFEC68A);
      fg = const Color(0xFFB54708); icon = Icons.info_rounded;
    } else {
      // below_min / eligible
      bg = UellowColors.yellowSoft; border = const Color(0xFFEFCF74);
      fg = const Color(0xFF8A5A0A); icon = Icons.card_giftcard;
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 2),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: border),
        ),
        child: Row(children: [
          Icon(icon, color: fg, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              msg,
              style: TextStyle(
                  color: fg, fontSize: 12.5, fontWeight: FontWeight.w700,
                  height: 1.4),
            ),
          ),
        ]),
      ),
    );
  }
}
