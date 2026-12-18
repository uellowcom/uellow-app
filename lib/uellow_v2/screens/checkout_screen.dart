// =============================================================================
// CheckoutScreen — native (NOT a webview). Fetches:
//   • /orders/checkout/summary       — cart + saved addresses
//   • /orders/shipping-methods        — real delivery carriers + zone rates
//   • /orders/payment-methods         — enabled payment.providers from Odoo
//   • /orders/checkout/geoip          — IP + city + matched stored address
//
// Then renders 3 selectable sections (address, shipping, payment) plus a
// summary block and a GREEN "Place order" CTA.
// =============================================================================
import 'dart:async';
import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api/uellow_api.dart';
import '../../api/uellow_models.dart';
import '../../services/tiktok_tracker.dart';
import '../router/uellow_router.dart';
import '../services/first_launch_service.dart';
import '../theme/uellow_l10n.dart';
import '../theme/uellow_theme.dart';
import '../widgets/updating_pane.dart';
import 'address_picker_screen.dart';
import 'addresses_screen.dart';
import 'auth_screen.dart';
import 'order_confirmation_screen.dart';
import 'webview_screen.dart';

class CheckoutScreen extends StatefulWidget {
  const CheckoutScreen({super.key, this.lineIds});

  /// Selective checkout (v2.1.65): when set, the customer pays for ONLY
  /// these cart lines — the summary, shipping rates and the placed order
  /// all reflect just this subset; the rest stays in the cart.
  final List<int>? lineIds;
  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  late Future<_CheckoutData> _data;
  int? _selectedAddressId;
  int? _selectedCarrierId;
  int? _selectedPaymentId;
  bool _placing = false;
  // v2.1.20 — guest checkout: opt-in after a lose-perks warning; only
  // offered when the per-website backend setting enables it.
  bool _guestMode = false;
  bool _guestAllowed = false;

  @override
  void initState() {
    super.initState();
    _data = _bootstrap();
    // TikTok: InitiateCheckout when the checkout screen opens.
    _data.then((d) {
      final tot = (d.summary?['cart']?['totals']?['total'] as Map?);
      TikTokTracker.instance.checkout(
        contentId: 'cart',
        value: ((tot?['amount'] as num?) ?? 0).toDouble(),
        currency: (tot?['currency'] ?? 'KWD').toString(),
      );
    }).catchError((_) {});
    _loadGuestFlag();
  }

  void _loadGuestFlag() async {
    try {
      final s = await UellowApi.instance.settings.get();
      if (mounted) setState(() => _guestAllowed = s.guestCheckout);
    } catch (_) {}
  }

  Future<_CheckoutData> _bootstrap() async {
    // v2.0.81 — defensive bootstrap. Every HTTP call is wrapped with a
    // timeout + try/catch so a single dead endpoint never takes down the
    // whole checkout screen. IDs are coerced through `_asInt()` because
    // Odoo sometimes returns them as String/num and the bare `as int?`
    // throws on a TypeError that's invisible to the user (just shows
    // "Could not load checkout").
    final base = UellowApi.instance.baseUrl;
    final token = await UellowApi.instance.tokenStore.readToken();
    final cartToken = await UellowApi.instance.tokenStore.readCartToken();
    Map<String, String> hdrs(bool needAuth) => {
      'Accept': 'application/json',
      if (token != null && needAuth) 'Authorization': 'Bearer $token',
      if (cartToken != null) 'X-Cart-Token': cartToken,
    };

    String? country;
    try {
      final prefs = await SharedPreferences.getInstance();
      country = prefs.getString('uellow_country_code_v1');
    } catch (_) {}
    final pmUrl = country != null && country.isNotEmpty
        ? '$base/api/mobile/v2/orders/payment-methods?country=$country'
        : '$base/api/mobile/v2/orders/payment-methods';

    Future<Map<String, dynamic>> safeGet(String url, {required bool needAuth}) async {
      try {
        final r = await http.get(Uri.parse(url), headers: hdrs(needAuth))
            .timeout(const Duration(seconds: 15));
        final text = utf8.decode(r.bodyBytes);
        // Some proxies return HTML error pages on 5xx; jsonDecode would throw.
        if (text.isEmpty || !text.trimLeft().startsWith('{')) {
          return {'success': false, 'error': 'Bad response (${r.statusCode})'};
        }
        return jsonDecode(text) as Map<String, dynamic>;
      } on TimeoutException {
        return {'success': false, 'error': 'Request timed out'};
      } catch (e) {
        return {'success': false, 'error': '$e'};
      }
    }

    // Selective checkout: scope summary + shipping rates to the chosen lines.
    final selIds = (widget.lineIds ?? const <int>[]);
    final selCsv = selIds.isEmpty ? '' : selIds.join(',');
    final guestQ = _guestMode ? '?guest=1' : '';
    final sumSel = selCsv.isEmpty
        ? ''
        : '${guestQ.isEmpty ? '?' : '&'}line_ids=$selCsv';
    final shipSel = selCsv.isEmpty ? '' : '?line_ids=$selCsv';
    // v2.2.04 — rate shipping against the PICKED address so zone prices
    // update the moment the customer switches address.
    final addrQ = _selectedAddressId == null
        ? ''
        : '${shipSel.isEmpty ? '?' : '&'}address_id=$_selectedAddressId';
    final results = await Future.wait([
      safeGet('$base/api/mobile/v2/orders/checkout/summary$guestQ$sumSel', needAuth: true),
      safeGet('$base/api/mobile/v2/orders/shipping-methods$shipSel$addrQ', needAuth: true),
      safeGet(pmUrl, needAuth: false),
      safeGet('$base/api/mobile/v2/orders/checkout/geoip', needAuth: true),
      // v2.2.139 — وسائل الدفع غير المتوفرة (طبقة عرض إضافية فقط). endpoint
      // منفصل تمامًا عن الوسائل المتاحة → صفر خطر على منطق الدفع.
      safeGet('$base/api/mobile/v2/orders/payment-methods/unavailable',
          needAuth: false),
    ]);
    final summary = results[0];
    final shipping = results[1];
    final payment = results[2];
    final geoip = results[3];
    final payUnavail = results[4];

    Map<String, dynamic>? asMap(dynamic d) =>
        d is Map ? d.cast<String, dynamic>() : null;
    List<Map<String, dynamic>> asList(dynamic d) => d is List
        ? d.map((e) => (e is Map ? e.cast<String, dynamic>() : <String, dynamic>{}))
            .toList()
        : <Map<String, dynamic>>[];

    final out = _CheckoutData(
      summary: summary['success'] == true ? asMap(summary['data']) : null,
      shippingMethods: shipping['success'] == true ? asList(shipping['data']) : [],
      paymentMethods: payment['success'] == true ? asList(payment['data']) : [],
      geoip: geoip['success'] == true ? asMap(geoip['data']) : null,
      unavailableMethods:
          payUnavail['success'] == true ? asList(payUnavail['data']) : [],
    );
    // The summary endpoint is the load-bearing one — surface its failure
    // as the screen-level error so the user sees a friendly message.
    if (out.summary == null) {
      // v2.1.2 — distinguish "not logged in" from a generic failure so the
      // screen can show a Sign-in CTA instead of a useless Retry on a raw
      // "Authentication required" string.
      final code = summary['code']?.toString() ?? '';
      final errStr = (summary['error']?.toString() ?? '').toLowerCase();
      if (code == 'AUTH_REQUIRED' || errStr.contains('authentication')
          || errStr.contains('logged in')) {
        throw Exception('AUTH_REQUIRED');
      }
      final reason = summary['error']?.toString() ?? 'Could not load checkout';
      throw Exception(reason);
    }

    // Initial selections — defensive ID coercion across the board.
    int? asInt(dynamic v) =>
        v is int ? v : (v is num ? v.toInt() : int.tryParse('$v'));

    final addrs = (out.summary?['addresses'] as List?) ?? [];
    if (addrs.isNotEmpty) {
      final stored = await UellowApi.instance.tokenStore.readAddressId();
      final hasStored = stored != null
          && addrs.any((a) => asInt((a as Map)['id']) == stored);
      final geoMatch = out.geoip?['matched_address'] as Map?;
      _selectedAddressId = hasStored
          ? stored
          : (asInt(geoMatch?['id']) ?? asInt((addrs.first as Map)['id']));
      // v2.1.18 — prefer a COMPLETE address over an incomplete default
      // (fresh signups have a name-only record).
      final selMap = addrs.cast<Map>().firstWhere(
          (a) => asInt(a['id']) == _selectedAddressId,
          orElse: () => addrs.first as Map);
      if (!addrComplete(selMap.cast<String, dynamic>())) {
        for (final a in addrs.cast<Map>()) {
          if (addrComplete(a.cast<String, dynamic>())) {
            _selectedAddressId = asInt(a['id']);
            break;
          }
        }
      }
    }
    if (out.shippingMethods.isNotEmpty) {
      _selectedCarrierId = asInt(out.shippingMethods.first['id']);
    }
    if (out.paymentMethods.isNotEmpty) {
      _selectedPaymentId = asInt(out.paymentMethods.first['id']);
    }
    return out;
  }

  Future<void> _confirmGuestCheckout() async {
    final ar = UellowApi.instance.lang == 'ar';
    await showDialog(context: context, builder: (dctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(ar ? 'المتابعة كزائر؟' : 'Continue as guest?',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900,
              color: UellowColors.darkBrown)),
      // v2.1.34 — both buttons on ONE row (AlertDialog actions stacked
      // them vertically when the labels were too wide), so they moved
      // into the content column as a side-by-side Row.
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(ar
            ? 'بدون حساب ستفقد: متابعة حالة الطلب، نقاط الولاء والمكافآت، '
              'حفظ العناوين، وسجلّ مشترياتك. يمكنك إنشاء حساب في ثوانٍ.'
            : 'Without an account you lose: order tracking, loyalty points '
              'and rewards, saved addresses, and your purchase history. '
              'Creating an account takes seconds.',
            style: const TextStyle(fontSize: 13, height: 1.5)),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: OutlinedButton(
            onPressed: () {
              Navigator.pop(dctx);
              setState(() {
                _guestMode = true;
                _data = _bootstrap();
              });
            },
            style: OutlinedButton.styleFrom(
              foregroundColor: UellowColors.muted,
              side: const BorderSide(color: UellowColors.border),
              padding: const EdgeInsets.symmetric(vertical: 10),
            ),
            child: Text(ar ? 'الاستمرار كزائر' : 'Continue as guest',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 11.5, fontWeight: FontWeight.w700)),
          )),
          const SizedBox(width: 8),
          Expanded(child: ElevatedButton(
            onPressed: () async {
              Navigator.pop(dctx);
              final ok = await showAuthSheet(context);
              if (ok && mounted) setState(() => _data = _bootstrap());
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: UellowColors.yellow,
              foregroundColor: UellowColors.darkBrown,
              padding: const EdgeInsets.symmetric(vertical: 10),
            ),
            child: Text(ar ? 'تسجيل الدخول' : 'Sign in',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w900)),
          )),
        ]),
      ]),
    ));
  }

  // هل طريقة الشحن المختارة = الاستلام من المعرض؟
  bool _selectedMethodIsPickup(_CheckoutData d) {
    for (final mm in d.shippingMethods) {
      if ((mm['id'] as int?) == _selectedCarrierId) {
        return mm['is_pickup'] == true;
      }
    }
    return false;
  }

  // حوار خفيف لجمع الاسم والهاتف فقط للاستلام (بلا عنوان).
  Future<void> _showPickupContactDialog(
      _CheckoutData d, Map<String, dynamic>? cur) async {
    final ar = UellowApi.instance.lang == 'ar';
    final nameC = TextEditingController(text: (cur?['name'] ?? '').toString());
    final phoneC =
        TextEditingController(text: (cur?['phone'] ?? '').toString());
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(children: [
          const Icon(Icons.storefront_outlined, color: Color(0xFF2E7D32)),
          const SizedBox(width: 8),
          Expanded(
              child: Text(ar ? 'أكمل بياناتك للاستلام' : 'Your pickup details',
                  style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                      color: UellowColors.darkBrown))),
        ]),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(
              ar
                  ? 'نحتاج اسمك ورقم هاتفك فقط لنُعلِمك عند جاهزية الطلب — بلا عنوان.'
                  : 'We only need your name and phone to notify you — no address.',
              style:
                  const TextStyle(fontSize: 12.5, color: UellowColors.muted)),
          const SizedBox(height: 12),
          TextField(
              controller: nameC,
              decoration: InputDecoration(
                  labelText: ar ? 'الاسم' : 'Name',
                  prefixIcon: const Icon(Icons.person_outline, size: 18),
                  border: const OutlineInputBorder())),
          const SizedBox(height: 10),
          TextField(
              controller: phoneC,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                  labelText: ar ? 'رقم الهاتف' : 'Phone',
                  prefixIcon: const Icon(Icons.phone_outlined, size: 18),
                  border: const OutlineInputBorder())),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dctx, false),
              child: Text(ar ? 'إلغاء' : 'Cancel',
                  style: const TextStyle(color: UellowColors.muted))),
          ElevatedButton(
              onPressed: () => Navigator.pop(dctx, true),
              style: ElevatedButton.styleFrom(
                  backgroundColor: UellowColors.yellow,
                  foregroundColor: UellowColors.darkBrown),
              child: Text(ar ? 'تأكيد' : 'Confirm',
                  style: const TextStyle(fontWeight: FontWeight.w900))),
        ],
      ),
    );
    if (ok != true) return;
    final name = nameC.text.trim();
    final phone = phoneC.text.trim();
    if (name.isEmpty || phone.isEmpty) return;
    try {
      // pickup=1 يُعفي الخادم من اشتراط الشارع/المدينة لطلب الاستلام.
      final data = {'name': name, 'phone': phone, 'pickup': 1};
      UellowAddress saved;
      if (cur != null && cur['id'] != null) {
        saved =
            await UellowApi.instance.addresses.update(cur['id'] as int, data);
      } else {
        saved = await UellowApi.instance.addresses.create(data);
      }
      if (!mounted) return;
      setState(() {
        _selectedAddressId = saved.id;
        _data = _bootstrap();
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(ar ? 'تعذّر الحفظ، حاول مجددًا' : 'Could not save'),
            backgroundColor: UellowColors.danger));
      }
    }
  }

  // ديالوج تعليمات «الدفع بالبطاقة عند الاستلام» — النص قابل للتحرير من
  // إعدادات أودو ويصل ضمن وسيلة الدفع؛ «موافق واعتمد» يُتمّ الطلب.
  Future<bool?> _showCardOnDeliveryDialog(_CheckoutData d) async {
    final ar = UellowApi.instance.lang == 'ar';
    final lang = UellowApi.instance.lang;
    Map? pm;
    for (final m in d.paymentMethods) {
      if (m['id'] == _selectedPaymentId) { pm = m as Map; break; }
    }
    String pick(dynamic v) {
      if (v is Map) return (v[lang] ?? v['en'] ?? v['ar'] ?? '').toString();
      return (v ?? '').toString();
    }
    final tt = pick(pm?['instructions_title']);
    final bb = pick(pm?['instructions']);
    final title = tt.isNotEmpty
        ? tt
        : (ar ? 'تعليمات الدفع بالبطاقة عند الاستلام' : 'Pay by card on delivery');
    final body = bb.isNotEmpty
        ? bb
        : (ar
            ? 'يتم الدفع عبر رابط دفع إلكتروني أو مباشرةً بأي وسيلة دفع إلكترونية '
              'داخل التطبيق عند استلام الطلب. لا يجوز الدفع نقدًا طبقًا لأحكام القانون.'
            : 'Payment is made via a secure payment link or directly by any '
              'electronic method inside the app upon delivery. Cash is not '
              'permitted under the applicable law.');
    return showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(children: [
          const Icon(Icons.contactless_outlined, color: Color(0xFF2E7D32)),
          const SizedBox(width: 8),
          Expanded(
              child: Text(title,
                  style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w900,
                      color: UellowColors.darkBrown))),
        ]),
        content: SingleChildScrollView(
            child: Text(body,
                style: const TextStyle(
                    fontSize: 13, height: 1.6, color: UellowColors.text))),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dctx, false),
              child: Text(ar ? 'إلغاء' : 'Cancel',
                  style: const TextStyle(color: UellowColors.muted))),
          ElevatedButton.icon(
              onPressed: () => Navigator.pop(dctx, true),
              icon: const Icon(Icons.check_circle_outline, size: 18),
              style: ElevatedButton.styleFrom(
                  backgroundColor: UellowColors.yellow,
                  foregroundColor: UellowColors.darkBrown),
              label: Text(ar ? 'موافق واعتمد' : 'Agree & confirm',
                  style: const TextStyle(fontWeight: FontWeight.w900))),
        ],
      ),
    );
  }

  Future<void> _placeOrder(_CheckoutData d) async {
    if (_placing) return;
    // v2.1.18 — the order can only be placed with a COMPLETE address
    // (phone + street + city). Otherwise: red dialog with a button that
    // edits the SAME record (no new address row is created).
    final addrs = ((d.summary?['addresses'] as List?) ?? const [])
        .cast<Map>().map((a) => a.cast<String, dynamic>()).toList();
    Map<String, dynamic>? cur;
    for (final a in addrs) {
      if (a['id'] == _selectedAddressId) { cur = a; break; }
    }
    cur ??= addrs.isNotEmpty ? addrs.first : null;
    // v2026-12-18 — الاستلام من المعرض لا يحتاج عنوانًا؛ اسم + هاتف يكفيان.
    if (_selectedMethodIsPickup(d)) {
      if (cur == null || !pickupContactComplete(cur)) {
        await _showPickupContactDialog(d, cur);
        return;
      }
    } else if (cur == null || !addrComplete(cur)) {
      final ar = UellowApi.instance.lang == 'ar';
      await showDialog(context: context, builder: (dctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(children: [
          const Icon(Icons.error_outline, color: UellowColors.danger),
          const SizedBox(width: 8),
          Expanded(child: Text(ar ? 'عبّئ عنوانك' : 'Complete your address',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900,
                  color: UellowColors.danger))),
        ]),
        content: Text(ar
            ? 'لا يمكن إتمام الطلب قبل تعبئة الهاتف والشارع والمدينة في عنوانك.'
            : 'Phone, street and city are required before placing the order.',
            style: const TextStyle(fontSize: 13)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx),
            child: Text(ar ? 'لاحقاً' : 'Later',
                style: const TextStyle(color: UellowColors.muted)),
          ),
          ElevatedButton.icon(
            onPressed: () async {
              Navigator.pop(dctx);
              await Navigator.push(context, MaterialPageRoute(
                builder: (_) => AddressPickerScreen(
                  editing: cur == null ? null : UellowAddress.fromJson(cur),
                ),
              ));
              if (mounted) setState(() { _data = _bootstrap(); });
            },
            icon: const Icon(Icons.add_location_alt_outlined, size: 16),
            label: Text(ar ? 'أكمل العنوان' : 'Complete address',
                style: const TextStyle(fontWeight: FontWeight.w900)),
            style: ElevatedButton.styleFrom(
              backgroundColor: UellowColors.yellow,
              foregroundColor: UellowColors.darkBrown,
            ),
          ),
        ],
      ));
      return;
    }
    // «الدفع بالبطاقة عند الاستلام»: اعرض تعليمات الدفع واطلب
    // «موافق واعتمد» قبل إتمام الطلب (إلغاء = لا يُنشأ الطلب).
    final _preCode = _paymentCodeOf(d, _selectedPaymentId);
    if (_preCode == 'card_on_delivery') {
      if (await _showCardOnDeliveryDialog(d) != true) return;
    }
    setState(() => _placing = true);
    // كود طريقة الدفع المختارة — نحتاجه لحالة "الدفع عند الاستلام".
    final payCode = _paymentCodeOf(d, _selectedPaymentId);
    try {
      final result = await UellowApi.instance.orders.checkoutConfirm(
        deliveryAddressId: _selectedAddressId,
        carrierId: _selectedCarrierId ?? 0,
        paymentMethod: payCode,
        guest: _guestMode,
        lineIds: widget.lineIds,
      );
      if (!mounted) return;
      // v2.0.85 — honor paymentRequired + paymentUrl. For non-COD
      // (UPayments / KNET / Visa / Apple Pay / etc.), push the payment
      // page in a webview FIRST. The backend redirects to /payment/status
      // when the gateway returns; we listen for that URL and only then
      // route to the order-confirmation screen.
      final ar = UellowApi.instance.lang == 'ar';
      if (result.paymentRequired && (result.paymentUrl ?? '').isNotEmpty) {
        // v2.1.14 — payment opens as a DIALOG over the checkout (white-label
        // links land straight on the chosen gateway: KNET / Apple Pay / card)
        // instead of navigating away to a separate page.
        await showPaymentSheet(context,
            url: result.paymentUrl!,
            title: ar ? 'الدفع الآمن' : 'Secure payment');
        if (!mounted) return;
        // Cancelled / not completed / closed with back → cart is preserved
        // (online order stayed a draft until payment). Only an explicit `true`
        // (gateway redirected to the return/status URL) counts as paid.
        // v2.x — NEVER trust the webview result alone. Ask the server for
        // the REAL payment status (it re-verifies the UPayments charge
        // server-side), so a captured payment confirms even if the webview
        // closed early, and a non-captured one is correctly rejected. Poll
        // briefly to catch a slightly-delayed gateway capture.
        bool serverPaid = false;
        bool serverPending = false;
        for (int i = 0; i < 6; i++) {
          try {
            final st = await UellowApi.instance.orders
                .verifyPayment(result.orderId);
            // paid وحده يثبت الدفع — «مؤكَّد» غير كافٍ (قد يُؤكَّد الطلب
            // دون التقاط الدفعة). pending يُعرض كحالة «جارٍ التأكيد».
            if (st['paid'] == true) {
              serverPaid = true;
              break;
            }
            serverPending = st['pending'] == true;
          } catch (_) {}
          if (!mounted) return;
          await Future.delayed(const Duration(seconds: 2));
        }
        if (!mounted) return;
        if (!serverPaid) {
          // Deferred capture: a charge was initiated but not yet captured.
          // Show a 'confirming payment' state, never a false failure.
          if (serverPending) {
            Navigator.pushReplacementNamed(context, Routes.orderConfirm,
              arguments: OrderConfirmationArgs(
                success: false,
                pending: true,
                orderId: result.orderId,
                orderName: result.orderName,
              ));
          } else {
            Navigator.pushReplacementNamed(context, Routes.orderConfirm,
              arguments: OrderConfirmationArgs(
                success: false,
                failureMessage: ar
                    ? 'لم يكتمل الدفع — سلتك محفوظة، يمكنك المحاولة مرة أخرى.'
                    : 'Payment was not completed — your cart is saved, you can try again.',
              ));
          }
          return;
        }
      }
      // Guest receipt payload — the confirmation page is the guest's only
      // record of the order, so hand it everything we know.
      Map<String, dynamic>? gAddr;
      String? gShip, gShipPrice, gPay;
      if (_guestMode) {
        final addrs2 = ((d.summary?['addresses'] as List?) ?? const [])
            .cast<Map>().map((a) => a.cast<String, dynamic>()).toList();
        for (final a in addrs2) {
          if (a['id'] == _selectedAddressId) { gAddr = a; break; }
        }
        gAddr ??= addrs2.isNotEmpty ? addrs2.first : null;
        for (final m in d.shippingMethods) {
          if (m['id'] == _selectedCarrierId) {
            final lang2 = UellowApi.instance.lang;
            gShip = ((m['name'] as Map?)?[lang2]
                ?? (m['name'] as Map?)?['en'] ?? '').toString();
            final pm2 = m['price'] as Map?;
            if (pm2 != null) {
              gShipPrice = '${((pm2['amount'] as num?) ?? 0).toDouble().toStringAsFixed(3)} ${pm2['symbol'] ?? 'KD'}';
            }
            break;
          }
        }
        for (final m in d.paymentMethods) {
          if (m['id'] == _selectedPaymentId) {
            final lang2 = UellowApi.instance.lang;
            final nm = m['name'];
            gPay = nm is Map
                ? (nm[lang2] ?? nm['en'] ?? '').toString()
                : (nm ?? '').toString();
            break;
          }
        }
      }
      // هل هذا طلب استلام من المعرض؟ (طريقة الشحن is_pickup أو الدفع عند الاستلام)
      bool isPickupOrder = payCode == 'pay_at_pickup';
      String pickupShowroom = '';
      for (final m in d.shippingMethods) {
        if (m['id'] == _selectedCarrierId) {
          if (m['is_pickup'] == true) isPickupOrder = true;
          final _psn = (m['location'] as Map?)?['name'];
          pickupShowroom = (_psn is Map)
              ? ((_psn[UellowApi.instance.lang] ?? _psn['en'] ?? '').toString())
              : ((_psn ?? '').toString());
          break;
        }
      }
      // ── الدفع بالبطاقة عند الاستلام ────────────────────────────────
      // عند اختيار "pay_at_pickup" لا توجد بوابة دفع؛ نعرض تعليمات
      // الاستلام ثم ننتقل مباشرة لشاشة نجاح الطلب (بلا webview).
      if (payCode == 'pay_at_pickup') {
        await _showPayAtPickupDialog(pickupShowroom);
        if (!mounted) return;
      }
      // TikTok: Purchase — both COD and gateway-paid paths converge here.
      final ttTot = (d.summary?['cart']?['totals']?['total'] as Map?);
      TikTokTracker.instance.purchase(
        contentId: result.orderId.toString(),
        contentName: result.orderName,
        value: ((ttTot?['amount'] as num?) ?? 0).toDouble(),
        currency: (ttTot?['currency'] ?? 'KWD').toString(),
      );
      Navigator.pushReplacementNamed(context, Routes.orderConfirm,
        arguments: OrderConfirmationArgs(
          success: true,
          orderId: result.orderId,
          orderName: result.orderName,
          summary: d.summary,
          // Cashback only exists for ONLINE payments (backend sends it
          // only then; cash orders get nothing).
          cashbackAmount:
              result.cashbackAmount > 0 ? result.cashbackAmount : null,
          cashbackCurrency: result.cashbackCurrency,
          guest: _guestMode,
          guestAddress: gAddr,
          guestShipping: gShip,
          guestShippingPrice: gShipPrice,
          guestPayment: gPay,
          isPickup: isPickupOrder,
        ));
    } on UellowApiException catch (e) {
      if (!mounted) return;
      Navigator.pushReplacementNamed(context, Routes.orderConfirm,
        arguments: OrderConfirmationArgs(
          success: false,
          failureMessage: e.message,
        ));
    } finally {
      if (mounted) setState(() => _placing = false);
    }
  }

  String _paymentCodeOf(_CheckoutData d, int? id) {
    final pm = d.paymentMethods.firstWhere(
      (m) => m['id'] == id, orElse: () => const {});
    return (pm['code'] as String?) ?? 'card';
  }

  /// نافذة تعليمات "الدفع بالبطاقة عند الاستلام" — تظهر بعد تأكيد الطلب
  /// مباشرة وقبل الانتقال لشاشة النجاح (لا توجد بوابة دفع).
  Future<void> _showPayAtPickupDialog(String showroom) async {
    final ar = UellowApi.instance.lang == 'ar';
    final steps = ar
        ? [
            'سنجهّز طلبك ونُعلمك عند جاهزيته للاستلام.',
            'توجّه إلى المعرض واعرض بطاقة الاستلام عند الكاونتر.',
            'ادفع بالبطاقة عند الاستلام واستلم طلبك فورًا.',
          ]
        : [
            "We'll prepare your order and notify you when it's ready.",
            'Visit the showroom and show your pickup pass at the counter.',
            'Pay by card at pickup and collect your order right away.',
          ];
    await showDialog(
      context: context,
      builder: (dctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(children: [
          const Icon(Icons.storefront_outlined, color: Color(0xFF2E7D32)),
          const SizedBox(width: 8),
          Expanded(child: Text(
              ar ? 'الدفع بالبطاقة عند الاستلام' : 'Pay by card at pickup',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900,
                  color: UellowColors.darkBrown))),
        ]),
        content: Column(mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (int i = 0; i < steps.length; i++) Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 22, height: 22,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                    color: Color(0xFFE7F7ED), shape: BoxShape.circle),
                child: Text('${i + 1}', style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w900,
                    color: Color(0xFF1B5E20))),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(steps[i],
                  style: const TextStyle(fontSize: 13, height: 1.35,
                      color: UellowColors.ink))),
            ]),
          ),
          if (showroom.isNotEmpty) Container(
            margin: const EdgeInsets.only(top: 2),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFF4F6F4),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(children: [
              const Icon(Icons.place_outlined, size: 15,
                  color: Color(0xFF2E7D32)),
              const SizedBox(width: 6),
              Expanded(child: Text(showroom,
                  style: const TextStyle(fontSize: 12.5,
                      fontWeight: FontWeight.w800, color: UellowColors.ink))),
            ]),
          ),
        ]),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(dctx),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF2E7D32),
              foregroundColor: Colors.white,
            ),
            child: Text(ar ? 'تمام، فهمت' : 'Got it',
                style: const TextStyle(fontWeight: FontWeight.w900)),
          ),
        ],
      ),
    );
  }

  // v2.1.77 — does the currently selected carrier's company accept cash?
  // Drives whether COD is offered in the payment grid.
  bool _codAllowed(_CheckoutData d) {
    final m = d.shippingMethods.firstWhere(
      (e) => (e['id'] is int ? e['id'] as int
              : int.tryParse('${e['id']}')) == _selectedCarrierId,
      orElse: () => const {});
    if (m.isEmpty) return true;
    final v = m['cod_enabled'];
    return v == null ? true : v == true;
  }

  @override
  Widget build(BuildContext context) {
    final ar = UellowApi.instance.lang == 'ar';
    return Scaffold(
      backgroundColor: UellowColors.bg,
      appBar: AppBar(
        leading: const BackButton(color: UellowColors.darkBrown),
        title: Text(ar ? 'إتمام الطلب' : 'Checkout', style: UT.h1),
        backgroundColor: Colors.white,
      ),
      body: FutureBuilder<_CheckoutData>(
        future: _data,
        builder: (_, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator(
                color: UellowColors.darkBrown));
          }
          if (snap.hasError || snap.data?.summary == null) {
            // v2.0.81 — friendlier error state with a Retry button. The
            // bootstrap throws when the summary endpoint can't be fetched,
            // and previously the user just saw a stack trace and had to
            // close the screen to try again.
            final ar = UellowApi.instance.lang == 'ar';
            final rawMsg = snap.hasError ? snap.error.toString() : 'no_summary';
            // v2.1.2 — guests hit AUTH_REQUIRED on the summary endpoint; show
            // a Sign-in CTA (Retry would just fail again) instead of a raw
            // "Authentication required" line.
            final isAuth = rawMsg.contains('AUTH_REQUIRED');
            if (isAuth) {
              return Center(child: Padding(
                padding: const EdgeInsets.all(30),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.lock_outline, size: 56, color: UellowColors.muted),
                  const SizedBox(height: 14),
                  Text(ar ? 'سجّل الدخول لإتمام الطلب' : 'Sign in to complete checkout',
                      textAlign: TextAlign.center, style: UT.h3),
                  const SizedBox(height: 6),
                  Text(ar
                      ? 'تحتاج لحساب لإتمام الطلب وحفظ عناوينك وطلباتك.'
                      : 'You need an account to place the order and keep your addresses & orders.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 12.5, color: UellowColors.muted)),
                  const SizedBox(height: 18),
                  ElevatedButton.icon(
                    onPressed: () async {
                      // Login as a DIALOG; stay on checkout and reload on success.
                      final ok = await showAuthSheet(context);
                      if (ok && mounted) setState(() => _data = _bootstrap());
                    },
                    icon: const Icon(Icons.login, size: 16),
                    label: Text(ar ? 'تسجيل الدخول' : 'Sign in'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: UellowColors.yellow,
                      foregroundColor: UellowColors.darkBrown,
                      padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 12),
                    ),
                  ),
                  // v2.1.20 — quiet, professional guest option (only when
                  // the backend setting allows it).
                  if (_guestAllowed) Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: TextButton(
                      onPressed: _confirmGuestCheckout,
                      style: TextButton.styleFrom(
                        foregroundColor: UellowColors.muted,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 6),
                      ),
                      child: Text(ar ? 'الاستكمال كزائر' : 'Continue as guest',
                          style: const TextStyle(fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              decoration: TextDecoration.underline,
                              decorationColor: UellowColors.muted)),
                    ),
                  ),
                ]),
              ));
            }
            // v2.1.66 — friendly "app is being updated" pane instead of
            // the raw connection error.
            return UpdatingPane(
                onRetry: () => setState(() => _data = _bootstrap()));
          }
          return _content(snap.data!);
        },
      ),
      bottomNavigationBar: FutureBuilder<_CheckoutData>(
        future: _data,
        builder: (_, snap) {
          UellowMoney? total;
          final tot = (snap.data?.summary?['cart']?['totals'] as Map?);
          if (tot != null) {
            double a(Map? m) => (m?['amount'] as num?)?.toDouble() ?? 0;
            final ship = snap.data != null ? _selectedShipping(snap.data!) : null;
            // v2.1.96 — the shipping price already includes the cash
            // surcharge (cash-first); nothing extra to add here.
            final pay = a(tot['subtotal'] as Map?) - a(tot['discount'] as Map?)
                + a(tot['tax'] as Map?) + a((ship ?? tot['shipping']) as Map?);
            final tmpl = (tot['subtotal'] ?? tot['total']) as Map?;
            if (tmpl != null) {
              final mm = Map<String, dynamic>.from(tmpl);
              mm['amount'] = pay;
              total = UellowMoney.fromJson(mm);
            }
          }
          return _PlaceOrderBar(
            busy: _placing,
            total: total,
            onPress: snap.hasData ? () => _placeOrder(snap.data!) : null,
          );
        },
      ),
    );
  }

  // The money map of the currently-selected shipping method (or null).
  Map<String, dynamic>? _selectedShipping(_CheckoutData d) {
    for (final m in d.shippingMethods) {
      if ((m['id'] as int?) == _selectedCarrierId) {
        final p = m['price'] ?? m['rate'];
        return p is Map ? p.cast<String, dynamic>() : null;
      }
    }
    return null;
  }

  // v2.1.96 — cash-first pricing: the server's delivery price ALREADY
  // includes the zone cash surcharge. This returns that surcharge so the
  // summary can explain it (and tease the wallet refund for online payers).
  double _zoneSurcharge(_CheckoutData d) {
    for (final m in d.shippingMethods) {
      if ((m['id'] as int?) == _selectedCarrierId) {
        if (m['is_free'] == true) return 0;   // free stays free, no surcharge
        return ((m['zone'] as Map?)?['cash_surcharge'] as num?)
                ?.toDouble() ?? 0;
      }
    }
    return 0;
  }

  // refund teaser only when the zone + global + display switches allow it.
  bool _refundEnabled(_CheckoutData d) {
    for (final m in d.shippingMethods) {
      if ((m['id'] as int?) == _selectedCarrierId) {
        return (m['zone'] as Map?)?['cod_refund_enabled'] == true;
      }
    }
    return false;
  }

  // v2.2.00 — the grey "incl. cash fee" line is per-website opt-in too.
  bool _feeNoteEnabled(_CheckoutData d) {
    for (final m in d.shippingMethods) {
      if ((m['id'] as int?) == _selectedCarrierId) {
        return (m['zone'] as Map?)?['cod_fee_note_enabled'] == true;
      }
    }
    return false;
  }

  Widget _content(_CheckoutData d) {
    final addrs = ((d.summary?['addresses'] as List?) ?? const [])
        .cast<Map<String, dynamic>>();
    final geoCity = d.geoip?['city'] as String?;
    return ListView(children: [
      _section(num: 1, title: T.t('product.deliver_to'), child: _AddressList(
        addresses: addrs,
        selected: _selectedAddressId,
        geoCity: geoCity,
        guestMode: _guestMode,
        onSelect: (id) {
          // v2.2.04 — refetch shipping rates for the new address.
          setState(() {
            _selectedAddressId = id;
            _data = _bootstrap();
          });
          UellowApi.instance.tokenStore.writeAddressId(id);
        },
      )),
      _section(num: 2, title: UellowApi.instance.lang == 'ar' ? 'طريقة الشحن' : 'SHIPPING METHOD',
          child: _ShippingMethodList(
            methods: d.shippingMethods,
            selected: _selectedCarrierId,
            onSelect: (id) => setState(() {
              _selectedCarrierId = id;
              // Payment derives from the carrier company: if the new carrier
              // doesn't accept cash and COD was selected, drop the selection.
              if (!_codAllowed(d) && _paymentCodeOf(d, _selectedPaymentId) == 'cod') {
                final first = d.paymentMethods.isNotEmpty
                    ? d.paymentMethods.first['id'] : null;
                _selectedPaymentId = first is int
                    ? first : int.tryParse('$first');
              }
            }),
          )),
      _section(num: 3, title: UellowApi.instance.lang == 'ar' ? 'طريقة الدفع' : 'PAYMENT METHOD',
          child: _PaymentMethodGrid(
            methods: d.paymentMethods,
            unavailable: d.unavailableMethods,
            selected: _selectedPaymentId,
            codAllowed: _codAllowed(d),
            onSelect: (id) {
              setState(() => _selectedPaymentId = id);
              // TikTok: AddPaymentInfo when a payment method is picked.
              TikTokTracker.instance.addPaymentInfo();
            },
          )),
      _section(num: null,
          title: UellowApi.instance.lang == 'ar' ? 'ملخص الطلب' : 'ORDER SUMMARY',
          child: _SumBlock(
            cart: (d.summary?['cart'] as Map?),
            shippingOverride: _selectedShipping(d),
            surcharge: _zoneSurcharge(d),
            isCod: _paymentCodeOf(d, _selectedPaymentId) == 'cod',
            refundEnabled: _refundEnabled(d),
            feeNoteEnabled: _feeNoteEnabled(d),
          )),
      // No trailing gap — sticky Place Order bar hugs the last block.
    ]);
  }

  Widget _section({required int? num, required String title, required Widget child}) {
    return Container(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (num != null) Container(
            width: 22, height: 22, alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: UellowColors.yellowLight, shape: BoxShape.circle,
            ),
            child: Text('$num', style: const TextStyle(
                color: UellowColors.darkBrown,
                fontWeight: FontWeight.w900, fontSize: 12)),
          ),
          if (num != null) const SizedBox(width: 8),
          Text(title.toUpperCase(), style: const TextStyle(
              fontSize: 13, fontWeight: FontWeight.w800, color: UellowColors.ink,
              letterSpacing: 0.5)),
        ]),
        const SizedBox(height: 12),
        child,
      ]),
    );
  }
}

class _CheckoutData {
  final Map<String, dynamic>? summary;
  final List<Map<String, dynamic>> shippingMethods;
  final List<Map<String, dynamic>> paymentMethods;
  final Map<String, dynamic>? geoip;
  // v2.2.139 — وسائل الدفع المعطّلة (عرض فقط، غير قابلة للاختيار).
  final List<Map<String, dynamic>> unavailableMethods;
  _CheckoutData({
    required this.summary, required this.shippingMethods,
    required this.paymentMethods, required this.geoip,
    this.unavailableMethods = const [],
  });
}

// ─── Addresses ─────────────────────────────────────────────────────


// v2.1.18 — an address is COMPLETE when its required fields are filled
// (fresh signups land in checkout with just a name). Incomplete addresses
// are flagged red and cannot be used to place an order.
bool addrComplete(Map<String, dynamic> a) {
  bool has(String k) => ((a[k] as String?) ?? '').trim().isNotEmpty;
  return has('phone') && has('street') && has('city');
}

// v2026-12-18 — للاستلام من المعرض يكفي اسم + هاتف (بلا شارع/مدينة).
bool pickupContactComplete(Map<String, dynamic> a) {
  bool has(String k) => ((a[k] as String?) ?? '').trim().isNotEmpty;
  return has('name') && has('phone');
}

// زر «تفاصيل» على خانة الاستلام — يفتح شيت بيانات المعرض وآلية الاستلام.
Widget _pickupDetailsButton(BuildContext context, dynamic loc, String lang) {
  final ar = lang.toLowerCase().startsWith('ar');
  return GestureDetector(
    onTap: () => _showPickupDetailsSheet(context, loc, lang),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFF2E7D32), width: 1.4),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.info_outline, size: 13, color: Color(0xFF1B5E20)),
        const SizedBox(width: 4),
        Text(ar ? 'تفاصيل' : 'Details',
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w900,
                color: Color(0xFF1B5E20))),
      ]),
    ),
  );
}

Widget _pkInfoRow(IconData ic, String k, String v, {bool ltr = false}) => Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
          color: Colors.white, borderRadius: BorderRadius.circular(12)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(ic, size: 18, color: const Color(0xFF2E7D32)),
        const SizedBox(width: 9),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(k,
              style: const TextStyle(
                  fontSize: 11,
                  color: UellowColors.muted,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 1),
          Text(v,
              // الأرقام (كالهاتف) يجب أن تُقرأ يسار→يمين حتى في RTL.
              textDirection: ltr ? TextDirection.ltr : null,
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: UellowColors.ink)),
        ])),
      ]),
    );

Widget _pkActionBtn(
        IconData ic, String label, Color c, bool filled, VoidCallback onTap) =>
    Material(
      color: filled ? c : Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: filled ? null : Border.all(color: c, width: 1.4)),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(ic, size: 16, color: filled ? Colors.white : c),
            const SizedBox(width: 6),
            Text(label,
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w900,
                    color: filled ? Colors.white : c)),
          ]),
        ),
      ),
    );

// شيت سفلي يعرض عنوان المعرض ومواعيده وأرقامه وخطوات الاستلام.
Future<void> _showPickupDetailsSheet(
    BuildContext context, dynamic loc, String lang) async {
  final ar = lang.toLowerCase().startsWith('ar');
  final m = (loc is Map) ? Map<String, dynamic>.from(loc) : <String, dynamic>{};
  String bi(dynamic v) {
    if (v is Map) return (v[ar ? 'ar' : 'en'] ?? v['en'] ?? '').toString();
    return (v ?? '').toString();
  }

  final address = bi(m['address']);
  final hours = bi(m['hours']);
  final phone = (m['phone'] ?? '').toString();
  final whatsapp = (m['whatsapp'] ?? '').toString();
  final mapsUrl = (m['maps_url'] ?? '').toString();
  final instr = m['instructions'];
  final steps = (instr is Map && instr[ar ? 'ar' : 'en'] is List)
      ? (instr[ar ? 'ar' : 'en'] as List).map((e) => e.toString()).toList()
      : <String>[];
  final telDigits = phone.replaceAll(' ', '');
  final waDigits = whatsapp.replaceAll(RegExp(r'[^0-9]'), '');
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (bctx) => Container(
      decoration: const BoxDecoration(
          color: Color(0xFFF4EEE1),
          borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      padding: EdgeInsets.fromLTRB(
          16, 14, 16, 16 + MediaQuery.of(bctx).padding.bottom),
      child: SingleChildScrollView(
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                  child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                          color: Colors.black26,
                          borderRadius: BorderRadius.circular(2)))),
              const SizedBox(height: 14),
              Row(children: [
                Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12)),
                    child: const Icon(Icons.storefront_outlined,
                        color: Color(0xFF2E7D32))),
                const SizedBox(width: 10),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(
                          ar
                              ? 'الاستلام من المعرض'
                              : 'Pick up from showroom',
                          style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                              color: UellowColors.darkBrown)),
                      Text(ar ? 'مجاني · بلا رسوم توصيل' : 'Free · no delivery fee',
                          style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF1B5E20))),
                    ])),
              ]),
              if (address.isNotEmpty)
                _pkInfoRow(Icons.place_outlined, ar ? 'العنوان' : 'Address',
                    address),
              if (hours.isNotEmpty)
                _pkInfoRow(Icons.schedule_outlined,
                    ar ? 'مواعيد العمل' : 'Working hours', hours),
              if (phone.isNotEmpty)
                _pkInfoRow(
                    Icons.call_outlined, ar ? 'للتواصل' : 'Contact', phone,
                    ltr: true),
              if (steps.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(ar ? 'آلية الاستلام' : 'How to collect',
                    style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w900,
                        color: UellowColors.darkBrown)),
                const SizedBox(height: 8),
                for (int i = 0; i < steps.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 9),
                    child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                              width: 22,
                              height: 22,
                              alignment: Alignment.center,
                              decoration: const BoxDecoration(
                                  color: Color(0xFFE7F7ED),
                                  shape: BoxShape.circle),
                              child: Text('${i + 1}',
                                  style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w900,
                                      color: Color(0xFF1B5E20)))),
                          const SizedBox(width: 10),
                          Expanded(
                              child: Text(steps[i],
                                  style: const TextStyle(
                                      fontSize: 12.5,
                                      height: 1.4,
                                      color: UellowColors.ink))),
                        ]),
                  ),
              ],
              const SizedBox(height: 14),
              Row(children: [
                if (mapsUrl.isNotEmpty)
                  Expanded(
                      child: _pkActionBtn(
                          Icons.near_me_outlined,
                          ar ? 'الاتجاهات' : 'Directions',
                          const Color(0xFF2E7D32),
                          false,
                          () => launchUrl(Uri.parse(mapsUrl),
                              mode: LaunchMode.externalApplication))),
                if (mapsUrl.isNotEmpty && phone.isNotEmpty)
                  const SizedBox(width: 9),
                if (phone.isNotEmpty)
                  Expanded(
                      child: _pkActionBtn(Icons.call, ar ? 'اتصال' : 'Call',
                          const Color(0xFF2E7D32), true,
                          () => launchUrl(Uri.parse('tel:' + telDigits)))),
              ]),
              if (waDigits.isNotEmpty) ...[
                const SizedBox(height: 9),
                _pkActionBtn(
                    Icons.chat,
                    ar ? 'تواصل واتساب' : 'WhatsApp',
                    const Color(0xFF25D366),
                    true,
                    () => launchUrl(Uri.parse('https://wa.me/' + waDigits),
                        mode: LaunchMode.externalApplication)),
              ],
              const SizedBox(height: 10),
              SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                      onPressed: () => Navigator.pop(bctx),
                      style: ElevatedButton.styleFrom(
                          backgroundColor: UellowColors.darkBrown,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 13)),
                      child: Text(ar ? 'تمام، فهمت' : 'Got it',
                          style:
                              const TextStyle(fontWeight: FontWeight.w900)))),
            ]),
      ),
    ),
  );
}

// حوار سبب تعطيل وسيلة الدفع (الكاش «غير متاحة بالكويت»).
void _showPayReason(BuildContext context, String title, String body) {
  final ar = UellowApi.instance.lang == 'ar';
  showDialog(
    context: context,
    builder: (dctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(children: [
        const Icon(Icons.info_outline, color: Color(0xFFC23B2B)),
        const SizedBox(width: 8),
        Expanded(
            child: Text(title,
                style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                    color: UellowColors.darkBrown))),
      ]),
      content: Text(body, style: const TextStyle(fontSize: 13, height: 1.5)),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(dctx),
            child: Text(ar ? 'حسناً' : 'OK'))
      ],
    ),
  );
}

class _AddressList extends StatelessWidget {
  const _AddressList({
    required this.addresses, required this.selected,
    required this.onSelect, required this.geoCity,
    this.guestMode = false,
  });
  final List<Map<String, dynamic>> addresses;
  final int? selected;
  final ValueChanged<int> onSelect;
  final String? geoCity;
  final bool guestMode;

  void _reloadCheckout(BuildContext context) {
    final state = context.findAncestorStateOfType<_CheckoutScreenState>();
    if (state != null && state.mounted) {
      state.setState(() { state._data = state._bootstrap(); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = UellowApi.instance.lang == 'ar';
    if (addresses.isEmpty) {
      return _EmptyAddressCta(geoCity: geoCity);
    }
    // v2.1.21 — guest checkout: add buttons stay on top (side by side)
    // and the written address shows below them with an Edit button.
    if (guestMode) {
      final cur = addresses.firstWhere(
        (a) => a['id'] == selected, orElse: () => addresses.first);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _EmptyAddressCta(geoCity: geoCity),
        const SizedBox(height: 10),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: _addrCard(cur, selected: true)),
          const SizedBox(width: 8),
          // Edit pencil — reopens the form on the SAME guest record.
          Material(
            color: UellowColors.yellowSoft,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () async {
                await showModalBottomSheet(
                  context: context, isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (_) => AddressFormSheet(
                    initial: UellowAddress.fromJson(cur),
                    onSaved: () {},
                  ),
                );
                _reloadCheckout(context);
              },
              child: const Padding(
                padding: EdgeInsets.all(11),
                child: Icon(Icons.edit_outlined, size: 18,
                    color: UellowColors.darkBrown),
              ),
            ),
          ),
        ]),
      ]);
    }
    // Only the selected address is shown; tap opens a picker.
    final current = addresses.firstWhere(
      (a) => a['id'] == selected, orElse: () => addresses.first);
    // v2.1.19 — an INCOMPLETE address (e.g. fresh OTP signup) opens the
    // completion form on the SAME record directly. This edit path only
    // exists while the address is incomplete — a one-time completion.
    if (!addrComplete(current)) {
      return GestureDetector(
        onTap: () async {
          // v2.1.20 — full add-address flow (map → detailed form) that
          // UPDATES this same record, not the small dialog.
          await Navigator.push(context, MaterialPageRoute(
            builder: (_) => AddressPickerScreen(
              editing: UellowAddress.fromJson(current),
            ),
          ));
          final state = context.findAncestorStateOfType<_CheckoutScreenState>();
          if (state != null && state.mounted) {
            state.setState(() { state._data = state._bootstrap(); });
          }
        },
        child: _addrCard(current, selected: true, showChevron: true),
      );
    }
    return GestureDetector(
      onTap: () => _openPicker(context),
      child: _addrCard(current, selected: true, showChevron: true),
    );
  }

  void _openPicker(BuildContext context) {
    final ar = UellowApi.instance.lang == 'ar';
    showModalBottomSheet(
      context: context, isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheet) => Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(sheet).size.height * 0.85),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          AppBar(
            backgroundColor: Colors.white,
            elevation: 0.5,
            leading: IconButton(
              icon: const Icon(Icons.close, color: UellowColors.darkBrown),
              onPressed: () => Navigator.pop(sheet),
            ),
            title: Text(ar ? 'اختر عنواناً' : 'Select address', style: UT.h2),
          ),
          Flexible(child: ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: addresses.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (_, i) {
              final a = addresses[i];
              final on = a['id'] == selected;
              return GestureDetector(
                onTap: () { onSelect(a['id'] as int); Navigator.pop(sheet); },
                child: _addrCard(a, selected: on),
              );
            },
          )),
          // ── Sticky "+ Add new address" button at the bottom
          SafeArea(top: false, child: Container(
            padding: const EdgeInsets.all(14),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: UellowColors.border)),
            ),
            child: SizedBox(width: double.infinity, child: ElevatedButton.icon(
              onPressed: () async {
                Navigator.pop(sheet);
                final newId = await Navigator.push<int>(context, MaterialPageRoute(
                  builder: (_) => const AddressPickerScreen(),
                ));
                // Reload checkout + select the new address if one was created.
                final state = context.findAncestorStateOfType<_CheckoutScreenState>();
                if (state != null) {
                  state.setState(() { state._data = state._bootstrap(); });
                  if (newId != null) {
                    await state._data;
                    if (state.mounted) {
                      state.setState(() => state._selectedAddressId = newId);
                      UellowApi.instance.tokenStore.writeAddressId(newId);
                    }
                  }
                }
              },
              icon: const Icon(Icons.add_location_alt_outlined, size: 18),
              label: Text(ar ? 'إضافة عنوان جديد' : 'Add new address',
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14)),
              style: ElevatedButton.styleFrom(
                backgroundColor: UellowColors.darkBrown,
                foregroundColor: UellowColors.yellowLight,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.all(Radius.circular(12))),
              ),
            )),
          )),
        ]),
      ),
    );
  }

  Widget _addrCard(Map<String, dynamic> a,
      {required bool selected, bool showChevron = false}) {
    final ar = UellowApi.instance.lang == 'ar';
    final name = (a['name'] as String?) ?? '';
    final addr = [a['street'], a['street2'], a['city']]
        .where((s) => s != null && (s as String).isNotEmpty)
        .map((s) => s as String).join(', ');
    final phone = (a['phone'] as String?) ?? '';
    final complete = addrComplete(a);
    // Incomplete address is NEVER highlighted green — red outline instead.
    final on = selected && complete;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: on ? UellowColors.successBg
                  : (complete ? Colors.white : const Color(0xFFFFF5F5)),
        border: Border.all(
          color: on ? UellowColors.success
                    : (complete ? UellowColors.border : UellowColors.danger),
          width: (on || !complete) ? 2 : 1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2),
            child: Icon(on ? Icons.location_on : Icons.location_on_outlined,
                color: on ? UellowColors.warn
                          : (complete ? UellowColors.muted : UellowColors.danger),
                size: 20)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name, style: const TextStyle(
              fontWeight: FontWeight.w800, fontSize: 13, color: UellowColors.ink)),
          const SizedBox(height: 4),
          Text([addr, phone].where((s) => s.isNotEmpty).join(' · '),
              style: const TextStyle(fontSize: 12, color: UellowColors.text)),
          if (!complete) Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.error_outline, size: 13, color: UellowColors.danger),
              const SizedBox(width: 4),
              Text(ar ? 'أكمل عنوانك — الهاتف والشارع والمدينة مطلوبة'
                      : 'Complete your address — phone, street & city required',
                  style: const TextStyle(fontSize: 11,
                      color: UellowColors.danger, fontWeight: FontWeight.w800)),
            ]),
          ),
        ])),
        if (showChevron) const Icon(Icons.chevron_right, color: UellowColors.muted),
      ]),
    );
  }
}

// v2.0.72 (#416) — empty-state CTA that lets the user fill in their address
// from device GPS instead of typing. Uses FirstLaunchService's cached fix
// when possible, otherwise requests a fresh location reading.
class _EmptyAddressCta extends StatefulWidget {
  const _EmptyAddressCta({required this.geoCity});
  final String? geoCity;
  @override
  State<_EmptyAddressCta> createState() => _EmptyAddressCtaState();
}

class _EmptyAddressCtaState extends State<_EmptyAddressCta> {
  bool _busy = false;

  Future<void> _detect() async {
    setState(() => _busy = true);
    final ar = UellowApi.instance.lang == 'ar';
    // Ensure we either have a cached fix from first-launch or a fresh one
    // before opening the picker, so its map opens at the right spot.
    // v2.2.16 — staleness-aware (a forever-cached fix kept pointing at the
    // user's OLD location after travel).
    var fix = await FirstLaunchService.freshFix();
    fix ??= await FirstLaunchService.refreshNow();
    if (!mounted) return;
    setState(() => _busy = false);
    if (fix == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
          ar ? 'تعذّر تحديد موقعك — فعّل صلاحية الموقع وحاول مرة أخرى'
             : 'Could not detect your location — enable Location and retry')));
      return;
    }
    // AddressPickerScreen calls Geolocator on its own; with the perm + GPS
    // cache primed it lands on the user's location instantly.
    if (!mounted) return;
    Navigator.push(context, MaterialPageRoute(
        builder: (_) => const AddressPickerScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final ar = UellowApi.instance.lang == 'ar';
    // v2.1.23 — compact professional card: two slim equal buttons side
    // by side; manual entry opens the form DIRECTLY (no /addresses page,
    // which required an account and broke guest checkout).
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: UellowColors.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (widget.geoCity != null) Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(children: [
            const Icon(Icons.public, size: 13, color: UellowColors.muted),
            const SizedBox(width: 5),
            Flexible(child: Text(
                ar ? 'موقعك المكتشف: ${widget.geoCity}'
                   : 'Detected location: ${widget.geoCity}',
                style: const TextStyle(fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: UellowColors.muted))),
          ]),
        ),
        Row(children: [
          Expanded(child: SizedBox(height: 38, child: ElevatedButton.icon(
            onPressed: _busy ? null : _detect,
            icon: _busy
                ? const SizedBox(width: 12, height: 12,
                    child: CircularProgressIndicator(strokeWidth: 2,
                        color: UellowColors.darkBrown))
                : const Icon(Icons.my_location, size: 14),
            label: Text(ar ? 'موقعي الحالي' : 'My location',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5,
                    fontWeight: FontWeight.w800)),
            style: ElevatedButton.styleFrom(
              backgroundColor: UellowColors.yellow,
              foregroundColor: UellowColors.darkBrown,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(9))),
            ),
          ))),
          const SizedBox(width: 8),
          Expanded(child: SizedBox(height: 38, child: OutlinedButton.icon(
            onPressed: () async {
              await showModalBottomSheet(
                context: context, isScrollControlled: true,
                backgroundColor: Colors.transparent,
                builder: (_) => AddressFormSheet(onSaved: () {}),
              );
              if (!context.mounted) return;
              final state =
                  context.findAncestorStateOfType<_CheckoutScreenState>();
              if (state != null && state.mounted) {
                state.setState(() { state._data = state._bootstrap(); });
              }
            },
            icon: const Icon(Icons.edit_location_alt_outlined, size: 14),
            label: Text(ar ? 'إدخال يدوي' : 'Enter manually',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5,
                    fontWeight: FontWeight.w800)),
            style: OutlinedButton.styleFrom(
              foregroundColor: UellowColors.darkBrown,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              side: const BorderSide(color: UellowColors.border, width: 1.2),
              shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(9))),
            ),
          ))),
        ]),
      ]),
    );
  }
}

// ─── Shipping methods (real, zone-aware) ───────────────────────────

class _ShippingMethodList extends StatelessWidget {
  const _ShippingMethodList({
    required this.methods, required this.selected, required this.onSelect,
  });
  final List<Map<String, dynamic>> methods;
  final int? selected;
  final ValueChanged<int> onSelect;
  @override
  Widget build(BuildContext context) {
    final lang = UellowApi.instance.lang;
    if (methods.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(lang == 'ar'
            ? 'لا توجد طرق شحن متاحة لعنوانك.'
            : 'No shipping methods available for your address.',
            style: UT.body),
      );
    }
    return Column(children: methods.map((m) {
      final id = m['id'] as int;
      final on = selected == id;
      final name = ((m['name'] as Map?)?[lang] as String?)
          ?? ((m['name'] as Map?)?['en'] as String?) ?? 'Delivery';
      final priceMap = m['price'] as Map?;
      final price = priceMap == null
          ? null
          : UellowMoney.fromJson(Map<String, dynamic>.from(priceMap));
      // v2.1.18 — small public description under the method name.
      final descMap = m['description'] as Map?;
      final desc = (descMap?[lang] as String?)
          ?? (descMap?['en'] as String?) ?? '';
      final zone = m['zone'] as Map?;
      final cutoff = zone?['cutoff_time'] as String? ?? '';
      // v2.2.29 — per-zone delivery window line removed from the UI.
      // v2.1.55 — schedule/cutoff awareness: out-of-hours methods (e.g.
      // express after 9 PM) render dimmed with a professional
      // "unavailable now" chip.
      final unavailable = m['available_now'] == false;
      final availNote = ((m['availability_note'] as Map?)?[lang]
          ?? (m['availability_note'] as Map?)?['en'] ?? '').toString();
      // الاستلام من المعرض (BOPIS): أيقونة متجر + سطر موقع المعرض بدل الشاحنة.
      final isPickup = m['is_pickup'] == true;
      final _locNameRaw = (m['location'] as Map?)?['name'];
      final pickupLocName = (_locNameRaw is Map)
          ? ((_locNameRaw[lang] ?? _locNameRaw['en'] ?? '').toString())
          : ((_locNameRaw ?? '').toString());
      return GestureDetector(
        // v2.1.98 — an after-hours method can't be selected (confirming
        // it would fail); a small toast explains instead.
        onTap: unavailable
            ? () => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(availNote.isNotEmpty
                    ? availNote
                    : (lang == 'ar'
                        ? 'وسيلة التوصيل غير متاحة الآن'
                        : 'This delivery method is unavailable right now')),
                duration: const Duration(seconds: 2)))
            : () => onSelect(id),
        child: Opacity(
          opacity: unavailable ? 0.62 : 1.0,
          child: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: EdgeInsets.all(on ? 11 : 12),
          decoration: BoxDecoration(
            color: on ? UellowColors.successBg : Colors.white,
            border: Border.all(
              color: on ? UellowColors.success : UellowColors.border,
              width: on ? 2 : 1),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(children: [
            Icon(on ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                color: on ? UellowColors.success : UellowColors.muted, size: 18),
            const SizedBox(width: 10),
            Container(
              width: 36, height: 36,
              decoration: BoxDecoration(
                color: on ? UellowColors.successBg : UellowColors.border,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                  isPickup
                      ? Icons.storefront_outlined
                      : Icons.local_shipping_outlined,
                  size: 18,
                  color: on ? UellowColors.darkBrown : UellowColors.muted),
            ),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // v2.1.15 — smaller label per request (long names were loud).
              // v2.2.00 — the unavailable chip moved OUT of the name row
              // (it crowded long names) into the trailing price column.
              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w800,
                      color: UellowColors.ink)),
              // سطر موقع المعرض أسفل اسم طريقة الاستلام.
              if (isPickup) Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.place_outlined, size: 11,
                      color: UellowColors.muted),
                  const SizedBox(width: 3),
                  Flexible(child: Text(
                      pickupLocName.isNotEmpty
                          ? pickupLocName
                          : (lang == 'ar'
                              ? 'استلام من معرض يلو'
                              : 'Collect from Uellow showroom'),
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 10.5,
                          color: UellowColors.muted,
                          fontWeight: FontWeight.w600))),
                ]),
              ),
              if (unavailable && availNote.isNotEmpty) Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(availNote, maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 9.5,
                        color: Color(0xFFB91C1C),
                        fontWeight: FontWeight.w600)),
              ),
              if (desc.isNotEmpty) Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(desc, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 10.5,
                        color: UellowColors.muted)),
              ),
              if (cutoff.isNotEmpty) Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(lang == 'ar' ? 'اطلب قبل $cutoff' : 'Order before $cutoff',
                    style: const TextStyle(fontSize: 11, color: UellowColors.muted)),
              ),
              // v2.2.29 — delivery-window line (clock icon) removed per request.
            ])),
            // v2.1.51 — free shipping (flags / threshold / coupon) shows
            // a clear green "FREE SHIPPING" instead of 0.000.
            // v2.2.00 — trailing column also hosts the unavailable chip.
            Column(crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min, children: [
            isPickup
                ? _pickupDetailsButton(context, m['location'], lang)
                : m['is_free'] == true
                ? Column(crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: UellowColors.success,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(lang == 'ar' ? '🚚 شحن مجاني' : '🚚 FREE',
                          style: const TextStyle(fontSize: 10.5,
                              fontWeight: FontWeight.w900,
                              color: Colors.white)),
                    ),
                    if (((m['free_label'] as Map?)?[lang] ?? '')
                        .toString().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                            ((m['free_label'] as Map?)?[lang] ?? '')
                                .toString(),
                            style: const TextStyle(fontSize: 8.5,
                                color: UellowColors.successDk,
                                fontWeight: FontWeight.w700)),
                      ),
                  ])
                : Text(price?.format() ?? '—', style: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w900,
                    color: UellowColors.darkBrown)),
            if (unavailable) Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 6, vertical: 1.5),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF1F0),
                  border: Border.all(color: const Color(0xFFFFC9C5)),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(lang == 'ar' ? '⏰ غير متاح الآن' : '⏰ Unavailable',
                    style: const TextStyle(fontSize: 8.5,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFFB91C1C))),
              ),
            ),
            ]),
          ]),
        ),
        ),
      );
    }).toList());
  }
}

// ─── Payment methods (from Odoo) ────────────────────────────────────

class _PaymentMethodGrid extends StatelessWidget {
  const _PaymentMethodGrid({
    required this.methods, required this.selected, required this.onSelect,
    this.codAllowed = true, this.unavailable = const [],
  });
  final List<Map<String, dynamic>> methods;
  // v2.2.139 — وسائل معطّلة تُعرض باهتة بليبل «غير متوفر» وغير قابلة للاختيار.
  final List<Map<String, dynamic>> unavailable;
  final int? selected;
  final ValueChanged<int> onSelect;
  // v2.1.77 — payment derives from the carrier company: when the chosen
  // delivery method's company doesn't collect cash, COD is hidden here.
  final bool codAllowed;
  IconData _iconFor(String code) {
    switch (code) {
      case 'knet':         return Icons.account_balance_outlined;
      case 'mada':         return Icons.credit_card;
      case 'naps':         return Icons.account_balance_outlined;
      case 'omannet':      return Icons.account_balance_outlined;
      case 'benefit':      return Icons.account_balance_outlined;
      case 'fawry':        return Icons.payments_outlined;
      case 'vodafone_cash':return Icons.phone_android_outlined;
      case 'stc_pay':      return Icons.smartphone_outlined;
      case 'apple_pay':    return Icons.phone_iphone_outlined;
      case 'cod':          return Icons.local_shipping_outlined;
      case 'pay_at_pickup':return Icons.storefront_outlined;
      case 'card_on_delivery':return Icons.contactless_outlined;
      case 'tabby':        return Icons.event_note;
      case 'tamara':       return Icons.calendar_month;
      case 'taly':         return Icons.access_time;
      case 'card':         return Icons.credit_card;
      case 'upayments':    return Icons.account_balance_outlined;
      case 'wallet':       return Icons.account_balance_wallet_outlined;
      default:             return Icons.credit_card;
    }
  }
  Color _accentFor(String code) {
    switch (code) {
      case 'knet':         return const Color(0xFFD32F2F);  // KNET red
      case 'mada':         return const Color(0xFF84BD00);  // Mada green
      case 'tabby':        return const Color(0xFF42E0A0);  // Tabby green
      case 'tamara':       return const Color(0xFF4B0082);  // Tamara purple
      case 'apple_pay':    return Colors.black;
      case 'stc_pay':      return const Color(0xFF4F008C);  // STC purple
      case 'fawry':        return const Color(0xFFE89316);  // Fawry orange
      case 'vodafone_cash':return const Color(0xFFE60000);  // Vodafone red
      case 'naps':         return const Color(0xFFAF0028);  // NaPS maroon
      case 'omannet':      return const Color(0xFF006B3F);  // Oman green
      case 'benefit':      return const Color(0xFF0066B3);  // Bahrain blue
      case 'taly':         return const Color(0xFFEDA300);  // Taly yellow
      case 'cod':          return UellowColors.successDk;
      case 'pay_at_pickup':return const Color(0xFF2E7D32);  // أخضر الاستلام
      default:             return UellowColors.darkBrown;
    }
  }
  // Branded payment marks — recognizable, brand-coloured representations
  // (no logo files needed). Returns null for codes without a custom mark.
  Widget? _brandMark(String code) {
    switch (code) {
      case 'cod':
        return Row(mainAxisSize: MainAxisSize.min, children: const [
          Icon(Icons.payments_rounded, size: 20, color: UellowColors.successDk),
          SizedBox(width: 4),
          Text('Cash', style: TextStyle(fontWeight: FontWeight.w900,
              color: UellowColors.successDk, fontSize: 13)),
        ]);
      case 'pay_at_pickup':
        // الدفع بالبطاقة عند الاستلام من المعرض — علامة متجر + بطاقة.
        return Row(mainAxisSize: MainAxisSize.min, children: const [
          Icon(Icons.storefront_rounded, size: 19, color: Color(0xFF2E7D32)),
          SizedBox(width: 4),
          Icon(Icons.credit_card, size: 17, color: Color(0xFF2E7D32)),
        ]);
      case 'knet':
        // v2.1.16 — the real KNET logo (bundled asset).
        return Image.asset('assets/images/pay_knet.png',
            height: 22, fit: BoxFit.contain);
      case 'card':
        return Row(mainAxisSize: MainAxisSize.min, children: [
          const Text('VISA', style: TextStyle(color: Color(0xFF1A1F71),
              fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, fontSize: 14)),
          const SizedBox(width: 6),
          SizedBox(width: 26, height: 16, child: Stack(children: [
            const Positioned(left: 0, child: CircleAvatar(radius: 8,
                backgroundColor: Color(0xFFEB001B))),
            Positioned(left: 10, child: CircleAvatar(radius: 8,
                backgroundColor: const Color(0xFFF79E1B).withValues(alpha: 0.9))),
          ])),
        ]);
      case 'taly':
        // v2.2.34 — guaranteed-visible installments mark (the network logo
        // sometimes failed to load). "4×" conveys the 4-payment plan.
        return Row(mainAxisSize: MainAxisSize.min, children: const [
          Icon(Icons.calendar_month_rounded, size: 18,
              color: UellowColors.darkBrown),
          SizedBox(width: 4),
          Text('4×', style: TextStyle(fontWeight: FontWeight.w900,
              color: UellowColors.darkBrown, fontSize: 14)),
          SizedBox(width: 3),
          Text('Taly', style: TextStyle(fontWeight: FontWeight.w800,
              color: UellowColors.muted, fontSize: 12)),
        ]);
      case 'apple_pay':
        return Row(mainAxisSize: MainAxisSize.min, children: const [
          Icon(Icons.apple, size: 20, color: Colors.black),
          Text(' Pay', style: TextStyle(color: Colors.black,
              fontWeight: FontWeight.w800, fontSize: 14)),
        ]);
      case 'google_pay':
        return Row(mainAxisSize: MainAxisSize.min, children: const [
          Text('G', style: TextStyle(color: Color(0xFF4285F4),
              fontWeight: FontWeight.w900, fontSize: 16)),
          Text(' Pay', style: TextStyle(color: Color(0xFF5F6368),
              fontWeight: FontWeight.w800, fontSize: 14)),
        ]);
    }
    return null;
  }

  // Always-on COD fallback — surface it even if backend didn't return any.
  static const _extras = [
    {'id': -1, 'code': 'cod', 'name': 'Cash on delivery'},
  ];
  @override
  Widget build(BuildContext context) {
    // Merge: server methods first, then COD (deduped by code). When the
    // selected carrier's company doesn't accept cash, drop COD entirely.
    final src = codAllowed
        ? methods
        : methods.where((m) => (m['code'] as String?) != 'cod').toList();
    final codes = src.map((m) => (m['code'] as String?) ?? '').toSet();
    final list = [
      ...src,
      if (codAllowed)
        for (final e in _extras) if (!codes.contains(e['code'])) e,
    ];
    if (list.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(UellowApi.instance.lang == 'ar'
            ? 'لا توجد طرق دفع مُهيّأة.' : 'No payment methods configured.',
            style: UT.body),
      );
    }
    final grid = GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2, crossAxisSpacing: 8,
        mainAxisSpacing: 8, childAspectRatio: 2.1,
      ),
      itemCount: list.length,
      itemBuilder: (_, i) {
        final m = list[i];
        final id = m['id'] as int;
        final on = selected == id;
        final code = (m['code'] as String?) ?? '';
        final ar = UellowApi.instance.lang == 'ar';
        final rawName = m['name'];
        final label = rawName is Map
            ? (rawName[ar ? 'ar' : 'en'] ?? rawName['en'] ?? code).toString()
            : (rawName as String?) ?? code;
        final logo = m['image'] as String?;
        final isTabby = code == 'tabby';
        return GestureDetector(
          onTap: () => onSelect(id),
          child: Container(
            decoration: BoxDecoration(
              color: on ? UellowColors.successBg : Colors.white,
              border: Border.all(
                color: on ? UellowColors.success : UellowColors.border,
                width: on ? 2 : 1),
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            padding: const EdgeInsets.all(8),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              if (_brandMark(code) != null)
                SizedBox(height: 22, child: Center(child: _brandMark(code)))
              else if (isTabby) Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF42E0A0),  // Tabby green
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text('tabby', style: TextStyle(
                    color: Color(0xFF1A1A1A), fontWeight: FontWeight.w900,
                    fontSize: 12, letterSpacing: -0.5)),
              )
              else if (logo != null) SizedBox(height: 22,
                  child: CachedNetworkImage(imageUrl: logo, fit: BoxFit.contain,
                      errorWidget: (_,__,___) => Icon(_iconFor(code),
                          size: 22, color: on ? UellowColors.darkBrown : UellowColors.muted)))
              else Icon(_iconFor(code), size: 22,
                  color: on ? UellowColors.darkBrown : UellowColors.muted),
              const SizedBox(height: 4),
              Text(label, textAlign: TextAlign.center, maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, height: 1.2,
                      fontWeight: FontWeight.w700,
                      color: on ? UellowColors.darkBrown : UellowColors.text)),
            ]),
          ),
        );
      },
    );
    // v2.2.139 — من غير أي تغيير في تصميم الوسائل المتاحة؛ لو فيه وسائل
    // معطّلة نعرضها كقسم منفصل باهت بليبل أحمر «غير متوفر» وغير قابلة للاختيار.
    if (unavailable.isEmpty) return grid;
    final ar = UellowApi.instance.lang == 'ar';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      grid,
      const SizedBox(height: 14),
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(ar ? 'غير متوفرة حاليًا' : 'Currently unavailable',
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800,
                color: UellowColors.muted)),
      ),
      GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2, crossAxisSpacing: 8,
          mainAxisSpacing: 8, childAspectRatio: 2.1,
        ),
        itemCount: unavailable.length,
        itemBuilder: (_, i) {
          final m = unavailable[i];
          final code = (m['code'] as String?) ?? '';
          final rawName = m['name'];
          final label = rawName is Map
              ? (rawName[ar ? 'ar' : 'en'] ?? rawName['en'] ?? code).toString()
              : (rawName as String?) ?? code;
          final _bdg = m['badge'];
          final _badgeTxt = (_bdg is Map)
              ? ((_bdg[ar ? 'ar' : 'en'] ?? _bdg['en'] ??
                      (ar ? 'غير متوفر' : 'Unavailable'))
                  .toString())
              : (ar ? 'غير متوفر' : 'Unavailable');
          final _rsn = m['reason'];
          final _reasonTxt = (_rsn is Map)
              ? ((_rsn[ar ? 'ar' : 'en'] ?? _rsn['en'] ?? '').toString())
              : ((_rsn ?? '').toString());
          return GestureDetector(
            onTap: _reasonTxt.isEmpty
                ? null
                : () => _showPayReason(context, _badgeTxt, _reasonTxt),
            child: Opacity(
            opacity: 0.55,
            child: Stack(children: [
              Container(
                decoration: BoxDecoration(
                  color: const Color(0xFFF5F4F0),
                  border: Border.all(color: UellowColors.border),
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                padding: const EdgeInsets.all(8),
                child: Column(mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                  _brandMark(code) != null
                      ? SizedBox(height: 22, child: Center(child: _brandMark(code)))
                      : Icon(_iconFor(code), size: 22, color: UellowColors.muted),
                  const SizedBox(height: 4),
                  Text(label, textAlign: TextAlign.center, maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, height: 1.2,
                          fontWeight: FontWeight.w700,
                          color: UellowColors.muted)),
                ]),
              ),
              PositionedDirectional(
                top: 6, start: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFC23B2B),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(_badgeTxt,
                      style: const TextStyle(color: Colors.white,
                          fontSize: 8.5, fontWeight: FontWeight.w900)),
                ),
              ),
              if (_reasonTxt.isNotEmpty)
                PositionedDirectional(
                  top: 6,
                  end: 6,
                  child: Container(
                    width: 18,
                    height: 18,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        border: Border.all(
                            color: const Color(0xFFC23B2B), width: 1.3)),
                    child: const Text('i',
                        style: TextStyle(
                            color: Color(0xFFC23B2B),
                            fontSize: 11,
                            fontWeight: FontWeight.w900)),
                  ),
                ),
            ]),
          ),
          );
        },
      ),
    ]);
  }
}

// ─── Summary block ────────────────────────────────────────────────

class _SumBlock extends StatelessWidget {
  const _SumBlock({this.cart, this.shippingOverride,
      this.surcharge = 0, this.isCod = true, this.refundEnabled = false,
      this.feeNoteEnabled = false});
  final Map? cart;
  // The selected shipping method's price (the order's amount_delivery is 0
  // until a carrier is applied at confirm, so the preview must use this).
  final Map<String, dynamic>? shippingOverride;
  // v2.1.96 — cash-first pricing: the surcharge INSIDE the shipping price
  // (info only) + whether the customer picked cash (refund teaser if not).
  final double surcharge;
  final bool isCod;
  final bool refundEnabled;
  final bool feeNoteEnabled;
  @override
  Widget build(BuildContext context) {
    final totals = cart?['totals'] as Map?;
    final coupons = ((cart?['coupons'] as List?) ?? const []).cast<String>();
    double amt(Map? m) => (m?['amount'] as num?)?.toDouble() ?? 0;
    String moneyOf(Map? m) => m == null
        ? '—'
        : UellowMoney.fromJson(Map<String, dynamic>.from(m)).format();
    // Build a money string for a computed amount, reusing a currency template.
    String moneyAmt(double a) {
      final tmpl = (totals?['subtotal'] ?? totals?['total'] ?? shippingOverride) as Map?;
      if (tmpl == null) return a.toStringAsFixed(3);
      final mm = Map<String, dynamic>.from(tmpl);
      mm['amount'] = a;
      return UellowMoney.fromJson(mm).format();
    }
    final ar = UellowApi.instance.lang == 'ar';
    final subAmt = amt(totals?['subtotal'] as Map?);
    final taxAmt = amt(totals?['tax'] as Map?);
    final discAmt = amt(totals?['discount'] as Map?);
    final shipMap = shippingOverride ?? (totals?['shipping'] as Map?);
    final shipAmt = amt(shipMap);
    final payAmt = subAmt - discAmt + taxAmt + shipAmt;
    return Column(children: [
      _r(ar ? 'الإجمالي قبل الخصم' : 'Subtotal', moneyOf(totals?['subtotal'] as Map?)),
      _r(ar ? 'الشحن' : 'Delivery',
          shipAmt <= 0 ? (ar ? 'مجاني' : 'Free') : moneyOf(shipMap)),
      // v2.1.96 — cash-first pricing explainer: cash payers see what's
      // included; online payers see the wallet refund they'll get.
      // v2.2.00 — BOTH explainer lines are hidden by default and each is
      // a per-website backend switch (Mobile App Settings).
      if (surcharge > 0 && shipAmt > 0)
        if (isCod && feeNoteEnabled)
          _r(ar ? '· شامل رسوم الدفع نقداً' : '· incl. cash handling fee',
              moneyAmt(surcharge))
        else if (!isCod && refundEnabled)
          _r(ar
                  ? '🎁 تُسترد رسوم الكاش في محفظتك بعد الدفع'
                  : '🎁 Cash fee refunded to your wallet after payment',
              '+ ${moneyAmt(surcharge)}', success: true),
      if (discAmt > 0) ...[
        if (coupons.isNotEmpty)
          for (final code in coupons)
            _r(ar ? 'كوبون $code' : 'Coupon $code',
                '− ${moneyOf(totals?['discount'] as Map?)}', success: true)
        else
          _r(ar ? 'الخصم' : 'Discount',
              '− ${moneyOf(totals?['discount'] as Map?)}', success: true),
      ],
      const Divider(height: 24),
      Row(children: [
        Expanded(child: Text(ar ? 'الإجمالي' : 'You pay', style: const TextStyle(
            fontWeight: FontWeight.w900, fontSize: 16, color: UellowColors.ink))),
        Text(moneyAmt(payAmt), style: const TextStyle(
            fontWeight: FontWeight.w900, fontSize: 18, color: UellowColors.ink)),
      ]),
    ]);
  }

  Widget _r(String l, String v, {bool success = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(child: Text(l, style: const TextStyle(
            fontSize: 13, color: UellowColors.text))),
        Text(v, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
            color: success ? UellowColors.successDk : UellowColors.text)),
      ]),
    );
  }
}

// ─── Place order CTA (GREEN) ──────────────────────────────────────

class _PlaceOrderBar extends StatelessWidget {
  const _PlaceOrderBar({required this.onPress, required this.total, required this.busy});
  final VoidCallback? onPress;
  final UellowMoney? total;
  final bool busy;
  @override
  Widget build(BuildContext context) {
    final ar = UellowApi.instance.lang == 'ar';
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 18),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: UellowColors.border)),
        boxShadow: [BoxShadow(
            color: Color(0x14000000), blurRadius: 10, offset: Offset(0, -2))],
      ),
      child: SafeArea(top: false, child: Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(width: double.infinity, child: ElevatedButton(
          onPressed: busy ? null : onPress,
          style: ElevatedButton.styleFrom(
            backgroundColor: UellowColors.yellow,
            foregroundColor: UellowColors.darkBrown,
            padding: const EdgeInsets.symmetric(vertical: 16),
            elevation: 4,
            shadowColor: UellowColors.yellow.withValues(alpha: 0.4),
            shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.all(Radius.circular(14))),
          ),
          child: busy
            ? const SizedBox(width: 18, height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: UellowColors.darkBrown))
            : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const Icon(Icons.check_circle_outline, size: 18, color: UellowColors.darkBrown),
                const SizedBox(width: 8),
                Text(ar
                    ? 'تأكيد الطلب${total != null ? " · ${total!.format()}" : ""}'
                    : 'Place order${total != null ? " · ${total!.format()}" : ""}',
                    style: const TextStyle(fontSize: 15,
                        fontWeight: FontWeight.w900, color: UellowColors.darkBrown)),
              ]),
        )),
        const SizedBox(height: 8),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          const Icon(Icons.lock_outline, size: 12, color: UellowColors.successDk),
          const SizedBox(width: 4),
          Text(ar
              ? 'دفع آمن · بياناتك محميه بالتشفير'
              : 'Secure checkout · Your data is encrypted',
              style: const TextStyle(fontSize: 11.5,
                  fontWeight: FontWeight.w700, color: UellowColors.successDk)),
        ]),
      ])),
    );
  }
}
