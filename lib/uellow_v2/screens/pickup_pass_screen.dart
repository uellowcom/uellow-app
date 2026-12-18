// =============================================================================
// PickupPassScreen — بطاقة الاستلام من المعرض (BOPIS).
//
// تعرض رمز QR يحمل pass_token الخاص بالطلب (أو اسم/رقم الطلب كبديل)، مع اسم
// الطلب واسم/موقع المعرض وتعليمات ثنائية اللغة. يعرضها العميل عند كاونتر
// الاستلام ليمسحها الموظّف ويسلّمه طلبه.
// =============================================================================
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:barcode_widget/barcode_widget.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api/uellow_api.dart';
import '../../api/uellow_models.dart';
import '../theme/uellow_theme.dart';

class PickupPassScreen extends StatefulWidget {
  const PickupPassScreen({super.key, this.order, this.orderId = 0});
  // قد يُمرّر الطلب كاملًا (من شاشة الطلب) أو رقمه فقط (نجلبه حينها).
  final UellowOrderDetail? order;
  final int orderId;

  @override
  State<PickupPassScreen> createState() => _PickupPassScreenState();
}

class _PickupPassScreenState extends State<PickupPassScreen> {
  late Future<UellowOrderDetail> _future;

  @override
  void initState() {
    super.initState();
    if (widget.order != null) {
      _future = Future.value(widget.order!);
    } else {
      _future = UellowApi.instance.orders.detail(widget.orderId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = UellowApi.instance.lang == 'ar';
    return Scaffold(
      backgroundColor: UellowColors.bg,
      appBar: AppBar(
        backgroundColor: Colors.white,
        leading: const BackButton(color: UellowColors.darkBrown),
        title: Text(ar ? 'بطاقة الاستلام' : 'Pickup pass', style: UT.h1),
      ),
      body: FutureBuilder<UellowOrderDetail>(
        future: _future,
        builder: (_, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator(
                color: UellowColors.darkBrown));
          }
          if (snap.hasError || snap.data == null) {
            return Center(child: Padding(
              padding: const EdgeInsets.all(30),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.error_outline, size: 52,
                    color: UellowColors.muted),
                const SizedBox(height: 12),
                Text(ar ? 'تعذّر تحميل بطاقة الاستلام' : 'Could not load pickup pass',
                    textAlign: TextAlign.center, style: UT.h3),
              ]),
            ));
          }
          return _pass(context, snap.data!, ar);
        },
      ),
    );
  }

  Widget _pass(BuildContext context, UellowOrderDetail order, bool ar) {
    final pickup = order.pickup;
    // رمز QR: نُفضّل pass_token، وإلا نعود لاسم الطلب ثم رقمه.
    final token = (pickup?.passToken.isNotEmpty == true)
        ? pickup!.passToken
        : (order.name.isNotEmpty ? order.name : 'ORD-${order.id}');
    // كود الاستلام القصير (٥ خانات)؛ للطلبات القديمة قبله نعود للتوكن.
    final code = (pickup?.pickupCode.isNotEmpty == true)
        ? pickup!.pickupCode
        : token;
    final showroom = pickup?.location?.name(UellowApi.instance.lang) ?? '';
    final lat = pickup?.location?.lat;
    final lng = pickup?.location?.lng;
    final collected = pickup?.state == 'picked_up';

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      children: [
        // ── بطاقة رمز الاستلام ──────────────────────────────────────
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: UellowColors.border),
            boxShadow: const [BoxShadow(color: Color(0x0F000000),
                blurRadius: 12, offset: Offset(0, 4))],
          ),
          child: Column(children: [
            // حالة الاستلام
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: collected
                    ? UellowColors.successBg
                    : const Color(0xFFE7F7ED),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(collected ? Icons.check_circle : Icons.storefront_outlined,
                    size: 15, color: const Color(0xFF2E7D32)),
                const SizedBox(width: 6),
                Text(
                    collected
                        ? (ar ? 'تم الاستلام' : 'Collected')
                        : (pickup?.state == 'ready'
                            ? (ar ? 'جاهز للاستلام' : 'Ready for pickup')
                            : (ar ? 'قيد التجهيز' : 'Being prepared')),
                    style: const TextStyle(fontSize: 12,
                        fontWeight: FontWeight.w800, color: Color(0xFF1B5E20))),
              ]),
            ),
            const SizedBox(height: 16),
            // رمز QR — يحمل كود الاستلام
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: UellowColors.yellow, width: 2),
              ),
              child: QrImageView(
                data: code, size: 210,
                backgroundColor: Colors.white,
                eyeStyle: const QrEyeStyle(
                    eyeShape: QrEyeShape.square,
                    color: UellowColors.darkBrown),
                dataModuleStyle: const QrDataModuleStyle(
                    dataModuleShape: QrDataModuleShape.square,
                    color: UellowColors.darkBrown),
              ),
            ),
            const SizedBox(height: 16),
            // ── كود الاستلام (٥ خانات) — بارز، يبرزه العميل للموظف (نقرة لنسخه)
            Text(ar ? 'كود الاستلام' : 'Pickup code', style: UT.small),
            const SizedBox(height: 4),
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () async {
                await Clipboard.setData(ClipboardData(text: code));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(ar ? 'تم نسخ كود الاستلام' : 'Pickup code copied'),
                      duration: const Duration(seconds: 2)));
                }
              },
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF8E1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: UellowColors.yellow, width: 1.5),
                ),
                child: Text(code,
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(fontSize: 32,
                        fontWeight: FontWeight.w900, letterSpacing: 8,
                        color: UellowColors.darkBrown)),
              ),
            ),
            // ── باركود أسفل الكود — يمسحه موظّف المعرض بقارئ السكان ليُدخل
            // الكود في نافذة التأكيد بأودو ويتم التسليم.
            if (code.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                width: 230,
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: UellowColors.border),
                ),
                child: BarcodeWidget(
                  barcode: Barcode.code128(),
                  data: code,
                  drawText: true,
                  height: 60,
                  color: UellowColors.darkBrown,
                  style: const TextStyle(fontSize: 12, letterSpacing: 2,
                      fontWeight: FontWeight.w700,
                      color: UellowColors.darkBrown),
                ),
              ),
              const SizedBox(height: 4),
              Text(ar ? 'للمسح بقارئ المعرض' : 'For showroom scanner',
                  style: UT.small),
            ],
            const SizedBox(height: 14),
            Text(ar ? 'رقم الطلب' : 'Order',
                style: UT.small),
            const SizedBox(height: 2),
            // رقم الطلب — نقرة لنسخه
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () async {
                await Clipboard.setData(ClipboardData(text: order.name));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(ar ? 'تم نسخ رقم الطلب' : 'Order number copied'),
                      duration: const Duration(seconds: 2)));
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                child: Text(order.name,
                    style: const TextStyle(fontSize: 18,
                        fontWeight: FontWeight.w900, letterSpacing: 1,
                        color: UellowColors.darkBrown)),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 14),
        // ── تعليمات الاستلام ───────────────────────────────────────
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: UellowColors.border),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.qr_code_scanner,
                size: 20, color: Color(0xFF2E7D32)),
            const SizedBox(width: 10),
            Expanded(child: Text(
                ar
                    ? 'اعرض هذا الرمز عند كاونتر الاستلام ليتم تسليم طلبك.'
                    : 'Show this code at the pickup counter to collect your order.',
                style: const TextStyle(fontSize: 13, height: 1.4,
                    color: UellowColors.ink))),
          ]),
        ),
        // ── موقع المعرض ────────────────────────────────────────────
        if (showroom.isNotEmpty) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: UellowColors.border),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                children: [
              Row(children: [
                const Icon(Icons.place_outlined, size: 18,
                    color: Color(0xFF2E7D32)),
                const SizedBox(width: 8),
                Expanded(child: Text(showroom,
                    style: const TextStyle(fontSize: 14,
                        fontWeight: FontWeight.w800, color: UellowColors.ink))),
              ]),
              if (lat != null && lng != null) ...[
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () => launchUrl(
                        Uri.parse(
                            'https://www.google.com/maps/search/?api=1&query=$lat,$lng'),
                        mode: LaunchMode.externalApplication),
                    icon: const Icon(Icons.directions_outlined, size: 16),
                    label: Text(ar ? 'الاتجاهات إلى المعرض' : 'Directions to showroom',
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF2E7D32),
                      side: const BorderSide(color: Color(0xFF2E7D32)),
                    ),
                  ),
                ),
              ],
            ]),
          ),
        ],
      ],
    );
  }
}
