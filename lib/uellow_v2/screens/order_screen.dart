// =============================================================================
// OrderScreen — real Odoo order detail with multi-stage live tracking map.
//
// Map stages (from delivery_tracking.stage):
//   placed/at_warehouse   — single pin at Uellow warehouse
//   at_carrier            — two pins (warehouse → carrier) + parcel icon
//   in_transit/arriving   — three pins (carrier → live driver van → customer)
//   delivered             — fixed pin at customer location with checkmark
//
// AppBar has a Refresh button that re-fetches the order; pull-to-refresh too.
// Actions: Invoice (PDF download/share), Contact Seller (helpdesk form),
// Rate Items (inline dialog), Reorder, Return, Share.
// =============================================================================
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../api/uellow_api.dart';
import '../../api/uellow_models.dart';
import '../theme/uellow_theme.dart';
import 'map_icons.dart';
import 'helpdesk_screen.dart';
import 'helpdesk_conversation_screen.dart';
import 'webview_screen.dart';

class OrderScreen extends StatefulWidget {
  const OrderScreen({super.key, required this.orderId});
  final int orderId;
  @override
  State<OrderScreen> createState() => _OrderScreenState();
}

class _OrderScreenState extends State<OrderScreen> {
  late Future<UellowOrderDetail> _future;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _future = UellowApi.instance.orders.detail(widget.orderId);
  }

  Future<void> _refresh() async {
    setState(() {
      _refreshing = true;
      _future = UellowApi.instance.orders.refresh(widget.orderId);
    });
    try { await _future; } catch (_) {}
    if (mounted) setState(() => _refreshing = false);
  }

  @override
  Widget build(BuildContext context) {
    final ar = UellowApi.instance.lang == 'ar';
    return Scaffold(
      backgroundColor: UellowColors.bg,
      body: SafeArea(bottom: false, child: FutureBuilder<UellowOrderDetail>(
        future: _future,
        builder: (_, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator(color: UellowColors.darkBrown));
          }
          if (snap.hasError) {
            return _errorState(snap.error.toString(), ar);
          }
          final order = snap.data!;
          return RefreshIndicator(
            onRefresh: _refresh,
            color: UellowColors.darkBrown,
            child: ListView(padding: EdgeInsets.zero, children: [
              _Header(order: order, ar: ar, refreshing: _refreshing,
                  onRefresh: _refresh),
              if (order.hold != null) _HoldCard(data: order.hold!, ar: ar),
              // Uellow World (China dropship): air-shipping tracking instead of
              // the local driver map.
              if (order.dropship != null)
                _WorldTracking(dropship: order.dropship!, ar: ar)
              // استلام من المعرض (BOPIS): لا يوجد سائق/خريطة توصيل — نعرض
              // بطاقة موقع المعرض وزر بطاقة الاستلام بدلًا من ذلك.
              else if (order.pickup?.isPickup == true) ...[
                _PickupCard(order: order, pickup: order.pickup!, ar: ar,
                    onPaid: _refresh),
                if (order.timeline.isNotEmpty) _Timeline(timeline: order.timeline, ar: ar),
              ]
              else ...[
                // «الدفع بالبطاقة عند الاستلام» لطلب توصيل: زر دفع احترافي داخل الطلب.
                if (order.cardOnDelivery)
                  _CodPayCard(order: order, ar: ar, onPaid: _refresh),
                if (order.deliveryTracking != null) _EtaCard(tracking: order.deliveryTracking!, ar: ar),
                if (order.deliveryTracking != null)
                  _JourneyStrip(tracking: order.deliveryTracking!, ar: ar),
                _MapBox(tracking: order.deliveryTracking, ar: ar),
                if (order.dropship == null && order.scheduled != null &&
                    (order.state == 'sale' || order.state == 'done'))
                  _ScheduledCard(data: order.scheduled!, ar: ar),
                if (order.dropship == null && order.shipment != null &&
                    (order.shipment!['carrier'] ?? '').toString().isNotEmpty)
                  _ShipmentCard(data: order.shipment!, ar: ar),
                if (order.timeline.isNotEmpty) _Timeline(timeline: order.timeline, ar: ar),
              ],
              // v2.1.42 — cancellation-request banner (paid orders).
              if (order.cancelRequested) Container(
                margin: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF3CD),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFF0D88C)),
                ),
                child: Row(children: [
                  const Text('⏳', style: TextStyle(fontSize: 18)),
                  const SizedBox(width: 8),
                  Expanded(child: Text(ar
                      ? 'طلب الإلغاء قيد مراجعة الإدارة — سنبلغك فور البت فيه'
                      : 'Your cancellation request is under review — we will notify you once decided',
                      style: const TextStyle(fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF8A6D00), height: 1.4))),
                ]),
              ),
              _Items(order: order, ar: ar),
              _Summary(order: order, ar: ar),
              // v2.2.142 — ثريد الدعم المرتبط بهذا الطلب (عرض الحالة والرد)
              _OrderSupportCard(orderId: widget.orderId,
                  orderName: order.name, ar: ar),
              _Actions(order: order, ar: ar,
                  onChanged: () => setState(() {
                    _future = UellowApi.instance.orders.detail(widget.orderId);
                  })),
              const SizedBox(height: 24),
            ]),
          );
        },
      )),
    );
  }

  Widget _errorState(String msg, bool ar) {
    return Center(child: Padding(
      padding: const EdgeInsets.all(30),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.error_outline, size: 56, color: UellowColors.muted),
        const SizedBox(height: 12),
        Text(ar ? 'تعذّر تحميل الطلب' : 'Could not load order', style: UT.h3),
        const SizedBox(height: 4),
        Text(msg, textAlign: TextAlign.center, style: UT.subtitle),
        const SizedBox(height: 16),
        ElevatedButton.icon(onPressed: _refresh,
          icon: const Icon(Icons.refresh, size: 16),
          label: Text(ar ? 'إعادة المحاولة' : 'Retry')),
      ]),
    ));
  }
}

// ─── Header with Refresh button ──────────────────────────────────────

class _Header extends StatelessWidget {
  const _Header({required this.order, required this.ar,
      required this.refreshing, required this.onRefresh});
  final UellowOrderDetail order;
  final bool ar;
  final bool refreshing;
  final VoidCallback onRefresh;
  Color _statusColor(String s) => switch (s) {
    'draft'     => UellowColors.muted,
    'confirmed' => const Color(0xFF0EA5E9),
    'preparing' => const Color(0xFF8B5CF6),
    'shipping'  => const Color(0xFFF59E0B),
    'ready_for_pickup' => const Color(0xFF2E7D32),  // جاهز للاستلام
    'collected' => UellowColors.successDk,           // تم الاستلام
    'delivered' => UellowColors.successDk,
    'cancelled' => UellowColors.muted,
    'returned'  => UellowColors.danger,
    _ => UellowColors.muted,
  };
  @override
  Widget build(BuildContext context) {
    final accent = _statusColor(order.uellowStatus);
    final placedDate = (order.date ?? '').split('T').first;
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          IconButton(
              icon: const Icon(Icons.arrow_back_ios_new, size: 18,
                  color: UellowColors.darkBrown),
              onPressed: () => Navigator.maybePop(context)),
          Expanded(child: Text(
            '${ar ? "طلب" : "Order"} ${order.name}',
            style: UT.h2,
          )),
          IconButton(
              tooltip: ar ? 'تحديث الحالة' : 'Refresh status',
              icon: refreshing
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(
                    strokeWidth: 2, color: UellowColors.darkBrown))
                : const Icon(Icons.refresh, size: 20, color: UellowColors.darkBrown),
              onPressed: refreshing ? null : onRefresh),
          // Status pill on the right of the header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Container(width: 6, height: 6,
                  decoration: BoxDecoration(color: accent, shape: BoxShape.circle)),
              const SizedBox(width: 6),
              Text(order.uellowStatusLabel.current(ar ? 'ar' : 'en').toUpperCase(),
                  style: TextStyle(color: accent, fontSize: 10.5,
                      fontWeight: FontWeight.w900, letterSpacing: 0.5)),
            ]),
          ),
          const SizedBox(width: 6),
        ]),
        Padding(padding: const EdgeInsets.only(left: 8, top: 2),
            child: Text(
                (ar ? 'تم في $placedDate · ${order.lineCount} عناصر · ${order.total.format()}'
                    : 'Placed on $placedDate · ${order.lineCount} items · ${order.total.format()}'),
                style: UT.small)),
      ]),
    );
  }
}

// ─── ETA card — stage label + driver info ────────────────────────────

class _EtaCard extends StatelessWidget {
  const _EtaCard({required this.tracking, required this.ar});
  final Map<String, dynamic> tracking;
  final bool ar;
  @override
  Widget build(BuildContext context) {
    final stageLabel = (tracking['stage_label'] as Map?) ?? const {};
    final stageText = (ar ? stageLabel['ar'] : stageLabel['en']) as String?
        ?? ((tracking['eta_text'] as Map?)?[ar ? 'ar' : 'en'] as String?)
        ?? (ar ? 'قيد المعالجة' : 'In progress');
    final driverMap = tracking['driver'] is Map ? Map<String, dynamic>.from(tracking['driver'] as Map) : const <String, dynamic>{};
    final driver = (driverMap['name'] as String?) ?? (tracking['driver_name'] as String?) ?? '';
    final phone  = (driverMap['phone'] as String?) ?? (tracking['driver_phone'] as String?) ?? '';
    final distance = tracking['distance_km'];
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 8, 14, 0),
      padding: const EdgeInsets.all(14),
      decoration: const BoxDecoration(
        gradient: UellowColors.heroWallet,
        borderRadius: BorderRadius.all(Radius.circular(16)),
        boxShadow: [BoxShadow(color: Color(0x66412402),
            blurRadius: 18, offset: Offset(0, 8))],
      ),
      child: Row(children: [
        Container(
          width: 52, height: 52,
          decoration: BoxDecoration(
            color: UellowColors.yellowLight.withValues(alpha: 0.2),
            borderRadius: BorderRadius.circular(14),
          ),
          child: const Icon(Icons.local_shipping_outlined,
              size: 26, color: UellowColors.yellowLight),
        ),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min, children: [
          Text(ar ? 'الحالة' : 'Status',
              style: const TextStyle(fontSize: 11,
                  color: UellowColors.yellowLight, fontWeight: FontWeight.w600)),
          Text(stageText, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900,
                  color: UellowColors.yellowLight, height: 1.2)),
          if (driver.isNotEmpty || distance != null) Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text([
              if (driver.isNotEmpty) (ar ? 'المندوب: $driver' : 'Courier: $driver'),
              if (distance != null) (ar
                  ? 'تبعد ${distance.toStringAsFixed(1)} كم'
                  : '${distance.toStringAsFixed(1)} km away'),
            ].join(' · '),
                style: const TextStyle(fontSize: 11,
                    color: UellowColors.yellowLight)),
          ),
        ])),
        if (phone.isNotEmpty) ElevatedButton(
          onPressed: () => launchUrl(Uri.parse('tel:$phone')),
          style: ElevatedButton.styleFrom(
            backgroundColor: UellowColors.yellowLight,
            foregroundColor: UellowColors.darkBrown,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          ),
          child: Text(ar ? 'اتصال' : 'Call'),
        ),
      ]),
    );
  }
}

// ─── v2.2.173 — Expected delivery date + "may arrive earlier" note ───
class _HoldCard extends StatelessWidget {
  const _HoldCard({required this.data, required this.ar});
  final Map<String, dynamic> data;
  final bool ar;
  String _bi(String k) =>
      ((data[k] as Map?)?[ar ? 'ar' : 'en'] ?? '').toString();
  @override
  Widget build(BuildContext context) {
    final title = _bi('title'), message = _bi('message'), note = _bi('note');
    const amberBg = Color(0xFFFFF4F0);
    const amberBd = Color(0xFFFFD9C7);
    const amberTx = Color(0xFFB9420E);
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 10, 14, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: amberBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: amberBd)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 46, height: 46,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(13),
              gradient: const LinearGradient(
                  colors: [Color(0xFFFFE0CC), Color(0xFFFFC6A3)])),
            child: const Center(
                child: Text('⏸️', style: TextStyle(fontSize: 20)))),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(ar ? 'حالة الطلب' : 'Order status',
                  style: const TextStyle(fontSize: 12, color: amberTx,
                      fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text(title.isNotEmpty ? title
                      : (ar ? 'طلبك قيد الانتظار' : 'Your order is on hold'),
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900,
                      color: UellowColors.darkBrown)),
            ])),
        ]),
        if (message.isNotEmpty) ...[
          const SizedBox(height: 11),
          Text(message, style: const TextStyle(fontSize: 12.5, height: 1.55,
              color: amberTx, fontWeight: FontWeight.w600)),
        ],
        if (note.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: Colors.white,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: const Color(0xFFECECEC))),
            child: Text(note, style: const TextStyle(fontSize: 11.5,
                height: 1.5, color: UellowColors.muted))),
        ],
      ]),
    );
  }
}

class _ScheduledCard extends StatelessWidget {
  const _ScheduledCard({required this.data, required this.ar});
  final Map<String, dynamic> data;
  final bool ar;
  @override
  Widget build(BuildContext context) {
    String bi(String k) =>
        ((data[k] as Map?)?[ar ? 'ar' : 'en'] ?? '').toString();
    final date = bi('date'), time = bi('time'), note = bi('note');
    final pending = data['pending'] == true;
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFECECEC))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 46, height: 46,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(13),
              gradient: const LinearGradient(
                  colors: [Color(0xFFFFF3CF), Color(0xFFFFE39C)])),
            child: Center(
                child: Text(pending ? '⏳' : '📅',
                    style: const TextStyle(fontSize: 22)))),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(pending
                      ? (ar ? 'موعد التوصيل' : 'Delivery time')
                      : (ar ? 'موعد التوصيل المتوقّع' : 'Expected delivery'),
                  style: const TextStyle(fontSize: 12,
                      color: UellowColors.muted, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text('$date${time.isNotEmpty ? ' · $time' : ''}',
                  style: const TextStyle(fontSize: 16,
                      fontWeight: FontWeight.w900,
                      color: UellowColors.darkBrown)),
            ])),
        ]),
        if (note.isNotEmpty) ...[
          const SizedBox(height: 11),
          Container(padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: const Color(0xFFFFF6E6),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: const Color(0xFFF0DCA8))),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('⚡', style: TextStyle(fontSize: 13)),
              const SizedBox(width: 7),
              Expanded(child: Text(note, style: const TextStyle(fontSize: 11.5,
                  height: 1.5, color: Color(0xFFB45309),
                  fontWeight: FontWeight.w600))),
            ])),
        ],
      ]),
    );
  }
}

// ─── v2.2.173 — "Shipped with carrier" professional card ───
class _ShipmentCard extends StatelessWidget {
  const _ShipmentCard({required this.data, required this.ar});
  final Map<String, dynamic> data;
  final bool ar;
  @override
  Widget build(BuildContext context) {
    final carrier = (data['carrier'] ?? '').toString();
    final tracking = (data['tracking'] ?? '').toString();
    final delivered = data['delivered'] == true;
    final status = ((data['status'] as Map?)?[ar ? 'ar' : 'en'] ?? '')
        .toString();
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFECECEC))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 42, height: 42,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(12),
                color: UellowColors.successBg),
            child: const Center(
                child: Text('🚚', style: TextStyle(fontSize: 20)))),
          const SizedBox(width: 11),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(delivered
                      ? (ar ? 'تم تسليم طلبك' : 'Order delivered')
                      : (ar ? 'تم شحن طلبك' : 'Your order is shipped'),
                  style: const TextStyle(fontSize: 15,
                      fontWeight: FontWeight.w900,
                      color: UellowColors.darkBrown)),
              if (status.isNotEmpty) ...[
                const SizedBox(height: 1),
                Text(status, style: const TextStyle(fontSize: 12,
                    color: UellowColors.muted, fontWeight: FontWeight.w600)),
              ],
            ])),
        ]),
        if (carrier.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(color: const Color(0xFFF2F4F7),
                borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              Container(width: 40, height: 40, alignment: Alignment.center,
                decoration: BoxDecoration(color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE7EAEF))),
                child: const Icon(Icons.local_shipping_rounded, size: 20,
                    color: UellowColors.darkBrown)),
              const SizedBox(width: 11),
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(carrier, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5,
                          fontWeight: FontWeight.w900)),
                  Text(ar
                          ? 'شركة التوصيل${tracking.isNotEmpty ? ' · شحنة $tracking' : ''}'
                          : 'Carrier${tracking.isNotEmpty ? ' · #$tracking' : ''}',
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11,
                          color: UellowColors.muted,
                          fontWeight: FontWeight.w600)),
                ])),
            ])),
        ],
      ]),
    );
  }
}

// ─── Pickup card (BOPIS) ─────────────────────────────────────────────
// بطاقة الاستلام من المعرض: تحلّ محلّ خريطة/شريط السائق لطلبات الاستلام.
// تعرض حالة الاستلام واسم/موقع المعرض وزرّ "بطاقة الاستلام" + الاتجاهات.

// v2026-12-16 — زر «ادفع الآن بالبطاقة» لطلب الاستلام غير المدفوع. يبدأ دفع
// UPayments المستضاف (بطاقة/كي نت/Apple Pay — بلا تقسيط ولا كاش) ثم يتحقّق من
// الحالة فعليًا من الخادم ويُحدّث الشاشة.
// علامة الدفع الأصلية (نفس علامات شاشة الدفع): كي نت/فيزا+ماستر/أبل/جوجل.
Widget _payMark(String code) {
  switch (code) {
    case 'knet':
      return Image.asset('assets/images/pay_knet.png',
          height: 22, fit: BoxFit.contain);
    case 'card':
      return Row(mainAxisSize: MainAxisSize.min, children: [
        const Text('VISA',
            style: TextStyle(
                color: Color(0xFF1A1F71),
                fontWeight: FontWeight.w900,
                fontStyle: FontStyle.italic,
                fontSize: 15)),
        const SizedBox(width: 6),
        SizedBox(width: 26, height: 16, child: Stack(children: [
          const Positioned(left: 0, child: CircleAvatar(radius: 8,
              backgroundColor: Color(0xFFEB001B))),
          Positioned(left: 10, child: CircleAvatar(radius: 8,
              backgroundColor: const Color(0xFFF79E1B).withValues(alpha: 0.9))),
        ])),
      ]);
    case 'apple_pay':
      return Row(mainAxisSize: MainAxisSize.min, children: const [
        Icon(Icons.apple, size: 21, color: Colors.black),
        Text(' Pay', style: TextStyle(color: Colors.black,
            fontWeight: FontWeight.w800, fontSize: 15)),
      ]);
    case 'google_pay':
      return Row(mainAxisSize: MainAxisSize.min, children: const [
        Text('G', style: TextStyle(color: Color(0xFF4285F4),
            fontWeight: FontWeight.w900, fontSize: 17)),
        Text(' Pay', style: TextStyle(color: Color(0xFF5F6368),
            fontWeight: FontWeight.w800, fontSize: 15)),
      ]);
  }
  return const Icon(Icons.credit_card, size: 20, color: Color(0xFF3E3020));
}

// شيت اختيار وسيلة الدفع لطلب قائم — بطاقة/كي نت/Apple/Google بعلاماتها الأصلية
// (التقسيط والكاش مستبعدان بالكامل).
Future<String?> _pickPayMethod(BuildContext context, bool ar) async {
  final opts = <List<String>>[
    ['card', ar ? 'بطاقة ائتمان' : 'Credit card'],
    ['knet', ar ? 'كي نت' : 'KNET'],
    if (Platform.isIOS) ['apple_pay', 'Apple Pay'],
    if (Platform.isAndroid) ['google_pay', 'Google Pay'],
  ];
  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (bctx) => Container(
      decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      padding: EdgeInsets.fromLTRB(
          16, 16, 16, 16 + MediaQuery.of(bctx).padding.bottom),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(ar ? 'اختر وسيلة الدفع' : 'Choose payment method',
                style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF3E3020))),
            const SizedBox(height: 4),
            Text(
                ar
                    ? 'بلا تقسيط · بلا دفع نقدًا عند الاستلام'
                    : 'No installments · no cash on delivery',
                style: const TextStyle(fontSize: 11.5, color: Colors.black54)),
            const SizedBox(height: 12),
            for (final op in opts)
              Padding(
                padding: const EdgeInsets.only(bottom: 9),
                child: Material(
                  color: const Color(0xFFF6F4EE),
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    onTap: () => Navigator.pop(bctx, op[0]),
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      child: Row(children: [
                        SizedBox(
                            width: 56,
                            child: Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: _payMark(op[0]))),
                        const SizedBox(width: 10),
                        Expanded(
                            child: Text(op[1],
                                style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800))),
                        const Icon(Icons.chevron_left, color: Colors.black38),
                      ]),
                    ),
                  ),
                ),
              ),
          ]),
    ),
  );
}
class _PickupPayButton extends StatefulWidget {
  const _PickupPayButton(
      {required this.order, required this.ar, required this.onPaid});
  final UellowOrderDetail order;
  final bool ar;
  final VoidCallback onPaid;
  @override
  State<_PickupPayButton> createState() => _PickupPayButtonState();
}

class _PickupPayButtonState extends State<_PickupPayButton> {
  bool _busy = false;

  void _snack(String m, {bool bad = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(m),
        backgroundColor: bad ? UellowColors.danger : const Color(0xFF15803D)));
  }

  Future<void> _pay() async {
    final ar = widget.ar;
    final pm = await _pickPayMethod(context, ar);
    if (pm == null) return;
    setState(() => _busy = true);
    try {
      final url =
          await UellowApi.instance.orders.orderPay(widget.order.id, pm: pm);
      if (!mounted) return;
      if (url == null || url.isEmpty) {
        _snack(ar ? 'تعذّر بدء الدفع' : 'Could not start payment', bad: true);
        return;
      }
      await showPaymentSheet(context,
          url: url, title: ar ? 'الدفع الآمن' : 'Secure payment');
      if (!mounted) return;
      // لا نثق بنتيجة الـwebview وحدها — نسأل الخادم عن حالة الدفع الحقيقية.
      bool paid = false;
      bool pending = false;
      for (int i = 0; i < 6; i++) {
        try {
          final st = await UellowApi.instance.orders
              .verifyPayment(widget.order.id);
          // الدفع الحقيقي وحده ينهي الانتظار. «مؤكَّد» لا يعني «مدفوع»:
          // طلب الاستلام يُؤكَّد مسبقًا قبل الدفع، فلا نعتمد عليه إطلاقًا.
          if (st['paid'] == true) {
            paid = true;
            break;
          }
          pending = st['pending'] == true;
        } catch (_) {}
        if (!mounted) return;
        await Future.delayed(const Duration(seconds: 2));
      }
      if (!mounted) return;
      if (paid) {
        _snack(ar ? 'تم الدفع بنجاح ✓' : 'Payment successful ✓');
        widget.onPaid();
      } else if (pending) {
        _snack(ar
            ? 'جارٍ تأكيد الدفع… سنحدّث الحالة قريبًا'
            : 'Confirming your payment… we will update shortly');
      } else {
        _snack(ar ? 'لم يكتمل الدفع' : 'Payment not completed', bad: true);
      }
    } catch (_) {
      if (mounted) _snack(ar ? 'تعذّر الدفع' : 'Payment failed', bad: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = widget.ar;
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        onPressed: _busy ? null : _pay,
        icon: _busy
            ? const SizedBox(
                width: 16, height: 16,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.white))
            : const Icon(Icons.credit_card, size: 18),
        label: Text(ar ? 'ادفع الآن بالبطاقة' : 'Pay now by card',
            style: const TextStyle(fontWeight: FontWeight.w900)),
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF1B5E20),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 13),
        ),
      ),
    );
  }
}

class _PickupCard extends StatelessWidget {
  const _PickupCard({required this.order, required this.pickup, required this.ar,
      required this.onPaid});
  final UellowOrderDetail order;
  final UellowOrderPickup pickup;
  final bool ar;
  final VoidCallback onPaid;

  @override
  Widget build(BuildContext context) {
    final showroom = pickup.location?.name(ar ? 'ar' : 'en') ?? '';
    final lat = pickup.location?.lat;
    final lng = pickup.location?.lng;
    final state = pickup.state;
    final statusText = state == 'picked_up'
        ? (ar ? 'تم الاستلام' : 'Collected')
        : (state == 'ready'
            ? (ar ? 'جاهز للاستلام' : 'Ready for pickup')
            : (ar ? 'قيد التجهيز' : 'Being prepared'));
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 8, 14, 0),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFD5EADD)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 40, height: 40,
            decoration: const BoxDecoration(
                color: Color(0xFFE7F7ED), shape: BoxShape.circle),
            child: const Icon(Icons.storefront_outlined,
                size: 20, color: Color(0xFF2E7D32)),
          ),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text(ar ? 'الاستلام من المعرض' : 'Pickup from showroom',
                style: UT.h3),
            const SizedBox(height: 2),
            Text(statusText,
                style: const TextStyle(fontSize: 12,
                    fontWeight: FontWeight.w800, color: Color(0xFF1B5E20))),
          ])),
        ]),
        if (showroom.isNotEmpty) ...[
          const SizedBox(height: 12),
          Row(children: [
            const Icon(Icons.place_outlined, size: 16,
                color: UellowColors.muted),
            const SizedBox(width: 6),
            Expanded(child: Text(showroom,
                style: const TextStyle(fontSize: 13,
                    fontWeight: FontWeight.w700, color: UellowColors.ink))),
          ]),
        ],
        // v2026-12-16 — «الدفع بالبطاقة عند الاستلام»: زر دفع يظهر فقط
        // لطلب الاستلام غير المدفوع الذي اختار الدفع عند الاستلام.
        // مدفوع ⇒ بادج احترافي؛ وإلا نُظهر زر الدفع دائمًا لطلب الاستلام
        // غير المدفوع (يمكنه الدفع بالبطاقة في أي وقت).
        if (order.isPaid) ...[
          const SizedBox(height: 14),
          _PaidBadge(ar: ar),
        ] else ...[
          const SizedBox(height: 14),
          _PickupPayButton(order: order, ar: ar, onPaid: onPaid),
        ],
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: ElevatedButton.icon(
            onPressed: () => Navigator.pushNamed(context, '/pickup-pass',
                arguments: order),
            icon: const Icon(Icons.qr_code_2, size: 16),
            label: Text(ar ? 'بطاقة الاستلام' : 'Pickup pass',
                style: const TextStyle(fontWeight: FontWeight.w900)),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF2E7D32),
              foregroundColor: Colors.white,
            ),
          )),
          if (lat != null && lng != null) ...[
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: () => launchUrl(
                  Uri.parse(
                      'https://www.google.com/maps/search/?api=1&query=$lat,$lng'),
                  mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.directions_outlined, size: 16),
              label: Text(ar ? 'الاتجاهات' : 'Directions',
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF2E7D32),
                side: const BorderSide(color: Color(0xFF2E7D32)),
              ),
            ),
          ],
        ]),
      ]),
    );
  }
}

// بادج «مدفوع» احترافي — يحل محل زر الدفع عند إتمام الدفع.
class _PaidBadge extends StatelessWidget {
  const _PaidBadge({required this.ar});
  final bool ar;
  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
            colors: [Color(0xFF1B5E20), Color(0xFF2E7D32)]),
        borderRadius: BorderRadius.circular(12),
        boxShadow: const [BoxShadow(color: Color(0x332E7D32),
            blurRadius: 10, offset: Offset(0, 4))],
      ),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        const Icon(Icons.verified_rounded, color: Colors.white, size: 20),
        const SizedBox(width: 8),
        Text(ar ? 'مدفوع' : 'Paid',
            style: const TextStyle(color: Colors.white, fontSize: 15,
                fontWeight: FontWeight.w900, letterSpacing: 0.5)),
      ]),
    );
  }
}

// بطاقة «الدفع بالبطاقة عند الاستلام» لطلب توصيل — زر دفع احترافي أو بادج مدفوع.
class _CodPayCard extends StatelessWidget {
  const _CodPayCard(
      {required this.order, required this.ar, required this.onPaid});
  final UellowOrderDetail order;
  final bool ar;
  final VoidCallback onPaid;
  @override
  Widget build(BuildContext context) {
    final paid = order.isPaid;
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 8, 14, 0),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: paid ? const Color(0xFFD5EADD) : const Color(0xFFF3E3B5)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 40, height: 40,
            decoration: BoxDecoration(
                color: paid ? const Color(0xFFE7F7ED) : const Color(0xFFFFF8E1),
                shape: BoxShape.circle),
            child: Icon(paid ? Icons.verified_rounded : Icons.credit_card,
                size: 20,
                color: paid ? const Color(0xFF2E7D32) : const Color(0xFFB8860B)),
          ),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text(ar ? 'الدفع بالبطاقة عند الاستلام' : 'Pay by card on delivery',
                style: UT.h3),
            const SizedBox(height: 2),
            Text(
                paid
                    ? (ar ? 'تم الدفع — شكرًا لك' : 'Paid — thank you')
                    : (ar
                        ? 'ادفع الآن بالبطاقة بسهولة وأمان'
                        : 'Pay now securely by card'),
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                    color: paid
                        ? const Color(0xFF1B5E20)
                        : UellowColors.muted)),
          ])),
        ]),
        const SizedBox(height: 14),
        if (paid) _PaidBadge(ar: ar)
        else _PickupPayButton(order: order, ar: ar, onPaid: onPaid),
      ]),
    );
  }
}

// ─── Map box — multi-stage Leaflet map. Pins:
//     warehouse 📦 → carrier 🏬 → driver 🚚 → customer 📍
// Polyline connects them in the order that exists. Live driver pin
// animates between heartbeats by reloading the URL via setState.

class _MapBox extends StatefulWidget {
  const _MapBox({this.tracking, required this.ar});
  final Map<String, dynamic>? tracking;
  final bool ar;
  @override
  State<_MapBox> createState() => _MapBoxState();
}

class _MapBoxState extends State<_MapBox> {
  WebViewController? _wv;
  String _lastSig = '';

  @override
  void initState() { super.initState(); _maybeLoad(); }

  @override
  void didUpdateWidget(covariant _MapBox old) {
    super.didUpdateWidget(old);
    _maybeLoad();
  }

  Map<String, dynamic>? get _t => widget.tracking;
  Map<String, dynamic>? _pt(String key) {
    final raw = _t?[key];
    return raw is Map ? Map<String, dynamic>.from(raw) : null;
  }

  void _maybeLoad() {
    final w = _pt('warehouse');
    final c = _pt('carrier');
    final d = _pt('driver');
    final u = _pt('customer');
    final stage = (_t?['stage'] as String?) ?? 'placed';
    final pins = <String>[];
    if (w != null) pins.add('w:${w['lat']},${w['lng']}');
    if (c != null) pins.add('c:${c['lat']},${c['lng']}');
    if (d != null && d['is_live'] == true) pins.add('d:${d['lat']},${d['lng']}');
    if (u != null) pins.add('u:${u['lat']},${u['lng']}');
    final sig = '$stage|${pins.join('|')}';
    if (sig == _lastSig && _wv != null) return;
    if (pins.isEmpty) return;
    _lastSig = sig;
    try {
      final wv = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(const Color(0xFFEFEAE0))
        ..loadHtmlString(_html(stage));
      setState(() => _wv = wv);
    } catch (_) {
      setState(() => _wv = null);
    }
  }

  String _esc(String s) => s.replaceAll("'", "\\'").replaceAll('"', '\\"');

  String _html(String stage) {
    final ar = widget.ar;
    final w = _pt('warehouse');
    final c = _pt('carrier');
    final d = _pt('driver');
    final u = _pt('customer');
    final markers = <String>[];
    final coords = <String>[];
    // v2.1.74 — once the courier is on the road (live broadcast), the map
    // shows ONLY the moving courier car tracking towards the customer —
    // everything else (warehouse/hub) is hidden for a clean live view.
    final liveTracking = d != null && d['is_live'] == true &&
        stage != 'delivered';
    // stage index (mirrors the journey strip) → grey out completed pins.
    final act = switch (stage) {
      'placed' || 'at_warehouse' => 0,
      'at_carrier' || 'with_courier' => 1,
      'in_transit' || 'arriving' => 2,
      'delivered' => 3,
      _ => 0,
    };
    if (!liveTracking) {
      if (w != null) {
        markers.add(_mapPin(w['lat'], w['lng'], MapIcons.order,
            ar ? 'طلبك' : 'Your order', done: act > 0));
        coords.add('[${w['lat']},${w['lng']}]');
      }
      if (c != null) {
        markers.add(_mapPin(c['lat'], c['lng'], MapIcons.carrier,
            ar ? 'شركة الشحن' : 'Carrier', done: act > 1));
        coords.add('[${c['lat']},${c['lng']}]');
      }
    }
    if (d != null && d['is_live'] == true) {
      // the courier car — animated pulse, always shown when live
      markers.add(_carPin(d['lat'], d['lng'], ar ? 'المندوب' : 'Courier'));
      coords.add('[${d['lat']},${d['lng']}]');
    }
    if (u != null) {
      markers.add(_mapPin(u['lat'], u['lng'], MapIcons.customer,
          ar ? 'أنت' : 'You'));
      coords.add('[${u['lat']},${u['lng']}]');
    }
    final markersJs = markers.join('\n');
    // route line only when NOT in clean live-tracking mode
    final polyJs = (!liveTracking && coords.length >= 2)
        ? "L.polyline([${coords.join(',')}],{color:'#E11D2E',weight:3,opacity:0.75,dashArray:'2,8',lineCap:'round'}).addTo(map);"
        : "";
    return '''
<!doctype html><html><head><meta charset="utf-8"/>
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no"/>
<link rel="stylesheet" href="https://unpkg.com/leaflet\@1.9.4/dist/leaflet.css"/>
<style>html,body,#m{margin:0;padding:0;height:100%;width:100%;background:#efeae0}
.leaflet-control-attribution{font-size:9px}</style>
</head><body><div id="m"></div>
<script src="https://unpkg.com/leaflet\@1.9.4/dist/leaflet.js"></script>
<link href="https://fonts.googleapis.com/icon?family=Material+Icons+Round" rel="stylesheet"/>
<style>
.uic{display:flex;flex-direction:column;align-items:center}
/* v2.2.34 — bare flaticon markers (no surrounding disc/circle), just a soft
   drop-shadow on the icon itself for legibility on the map. */
.ricon{width:46px;height:46px;display:flex;
  align-items:center;justify-content:center;}
.ricon img{width:44px;height:44px;object-fit:contain;display:block;
  filter:drop-shadow(0 2px 3px rgba(0,0,0,.35))}
.ricon.done{filter:grayscale(1);opacity:.55}
.shadow{width:16px;height:5px;border-radius:50%;background:rgba(0,0,0,.22);
  filter:blur(2px);margin-top:1px;}
.uic .lbl{margin-top:5px;background:#fff;border-radius:10px;padding:2px 8px;font-size:10px;
  font-weight:800;color:#233330;white-space:nowrap;box-shadow:0 2px 5px rgba(0,0,0,.22);
  font-family:-apple-system,Segoe UI,Tahoma,Arial,sans-serif}
/* v2.2.34 — live courier: bare delivery-van icon (no disc/circle/pulse),
   just a gentle bob + drop-shadow so it reads as "moving". */
.carwrap{position:relative;width:50px;height:50px;display:flex;align-items:center;justify-content:center}
.carwrap .disc{position:relative;z-index:2;width:46px;height:46px;
  display:flex;align-items:center;justify-content:center;
  animation:bob 1.1s ease-in-out infinite}
.carwrap .disc .mi{font-family:'Material Icons Round';font-size:40px;color:#412402;
  line-height:1;font-weight:normal;font-style:normal;
  filter:drop-shadow(0 2px 3px rgba(0,0,0,.4))}
.carwrap .disc .carimg{width:46px;height:46px;object-fit:contain;
  filter:drop-shadow(0 2px 4px rgba(0,0,0,.45))}
@keyframes bob{0%,100%{transform:translateY(0)}50%{transform:translateY(-3px)}}
</style>
<script>
var map=L.map('m',{zoomControl:true,attributionControl:true,scrollWheelZoom:false});
L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',
  {maxZoom:19,attribution:'© OSM'}).addTo(map);
$markersJs
$polyJs
var pts=[${coords.join(',')}];
if(pts.length>=2){map.fitBounds(L.latLngBounds(pts).pad(0.25));}
else if(pts.length==1){map.setView(pts[0],15);}
</script></body></html>''';
  }

  // Real flaticon image marker on a clean white disc. `done` greys completed.
  String _mapPin(dynamic lat, dynamic lng, String img, String label,
      {bool done = false}) {
    final cls = done ? 'ricon done' : 'ricon';
    return "L.marker([$lat,$lng],{icon:L.divIcon({className:'',iconSize:[80,70],iconAnchor:[40,40],"
        "html:'<div class=\"uic\"><div class=\"$cls\">"
        "<img src=\"$img\"/></div><div class=\"shadow\"></div>"
        "<span class=\"lbl\">${_esc(label)}</span></div>'})}).addTo(map);";
  }

  // the live courier — driver image disc + double sonar pulse.
  String _carPin(dynamic lat, dynamic lng, String label) {
    // v2.2.36 — colored delivery-car icon (flaticon) instead of the mono glyph.
    return "L.marker([$lat,$lng],{zIndexOffset:1000,icon:L.divIcon({className:'',iconSize:[90,68],iconAnchor:[45,34],"
        "html:'<div class=\"uic\"><div class=\"carwrap\">"
        "<div class=\"disc\"><img class=\"carimg\" src=\"https://cdn-icons-png.flaticon.com/512/7511/7511673.png\"/></div></div>"
        "<span class=\"lbl\">${_esc(label)}</span></div>'})}).addTo(map);";
  }

  @override
  Widget build(BuildContext context) {
    final ar = widget.ar;
    final hasAny = _pt('warehouse') != null || _pt('carrier') != null ||
        _pt('customer') != null ||
        (_pt('driver')?['is_live'] == true);
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 8, 14, 0),
      height: 220,
      decoration: BoxDecoration(
        color: UellowColors.yellowFaint,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: UellowColors.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Stack(children: [
          if (hasAny && _wv != null)
            Positioned.fill(child: WebViewWidget(controller: _wv!))
          else
            Center(child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.location_searching,
                    size: 28, color: UellowColors.darkBrown),
                const SizedBox(height: 8),
                Text(ar
                    ? 'سيظهر تتبع الطلب هنا فور تأكيده'
                    : 'Tracking will appear here once the order is confirmed',
                    textAlign: TextAlign.center, style: UT.subtitle),
              ]),
            )),
          if (hasAny) Positioned(top: 8, right: 8, child: _buildOpenInMaps()),
        ]),
      ),
    );
  }

  Widget _buildOpenInMaps() {
    final c = _pt('customer');
    final d = _pt('driver');
    final target = (d?['is_live'] == true) ? d : c;
    if (target == null) return const SizedBox.shrink();
    final lat = target['lat']; final lng = target['lng'];
    return GestureDetector(
      onTap: () => launchUrl(
        Uri.parse('https://www.google.com/maps/search/?api=1&query=$lat,$lng'),
        mode: LaunchMode.externalApplication,
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: UellowColors.yellow,
            borderRadius: BorderRadius.circular(999),
            boxShadow: const [BoxShadow(color: Color(0x40000000),
                blurRadius: 6, offset: Offset(0, 2))]),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.map_rounded, size: 14, color: UellowColors.darkBrown),
          const SizedBox(width: 5),
          Text(widget.ar ? 'افتح الخريطة' : 'Open Map',
              style: const TextStyle(fontSize: 11.5,
                  fontWeight: FontWeight.w900,
                  color: UellowColors.darkBrown)),
        ]),
      ),
    );
  }
}

// ─── Journey strip (v2.1.72) — animated 4-node delivery path ──────────
// طلبك → شركة الشحن → المندوب → أنت. Small label above each icon, NO
// background box around icons, an animated pulse ring on the ACTIVE node,
// arrow connectors, and completed nodes greyed with a ✓.
class _JourneyStrip extends StatefulWidget {
  const _JourneyStrip({required this.tracking, required this.ar});
  final Map<String, dynamic> tracking;
  final bool ar;
  @override
  State<_JourneyStrip> createState() => _JourneyStripState();
}

class _JourneyStripState extends State<_JourneyStrip>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1400))..repeat();

  @override
  void dispose() { _pulse.dispose(); super.dispose(); }

  // stage → active node index (0..3)
  int get _activeIndex {
    switch ((widget.tracking['stage'] as String?) ?? 'placed') {
      case 'placed':
      case 'at_warehouse': return 0;
      case 'at_carrier':
      case 'with_courier': return 1;
      case 'in_transit':
      case 'arriving':     return 2;
      case 'delivered':    return 3;
      default:             return 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = widget.ar;
    final active = _activeIndex;
    final delivered = ((widget.tracking['stage'] as String?) ?? '') == 'delivered';
    final nodes = <(IconData, String)>[
      (Icons.inventory_2_rounded, ar ? 'طلبك' : 'Your order'),
      (Icons.warehouse_rounded,   ar ? 'شركة الشحن' : 'Carrier'),
      (Icons.delivery_dining_rounded, ar ? 'المندوب' : 'Courier'),
      (Icons.person_pin_circle_rounded, ar ? 'أنت' : 'You'),
    ];
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 8, 14, 0),
      padding: const EdgeInsets.fromLTRB(8, 16, 8, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Directionality(
        textDirection: ar ? TextDirection.rtl : TextDirection.ltr,
        child: Row(children: [
          for (var i = 0; i < nodes.length; i++) ...[
            Expanded(child: _node(nodes[i].$1, nodes[i].$2, i, active, delivered)),
            if (i < nodes.length - 1) _arrow(i < active),
          ],
        ]),
      ),
    );
  }

  Widget _node(IconData icon, String label, int i, int active, bool delivered) {
    final done = i < active || delivered;
    final isNow = i == active && !delivered;
    final color = done
        ? const Color(0xFFB6B6B6)                  // completed → grey
        : (isNow ? UellowColors.darkBrown : const Color(0xFFD8D8D8));
    return Column(mainAxisSize: MainAxisSize.min, children: [
      // small label ABOVE the icon
      SizedBox(
        height: 26,
        child: Text(label, textAlign: TextAlign.center, maxLines: 2,
            style: TextStyle(
                fontSize: 9.5, height: 1.1,
                fontWeight: isNow ? FontWeight.w900 : FontWeight.w600,
                color: isNow ? UellowColors.darkBrown
                             : (done ? const Color(0xFFAAAAAA)
                                     : const Color(0xFFBDBDBD)))),
      ),
      const SizedBox(height: 6),
      // icon with NO background box; active gets an animated pulse ring
      SizedBox(
        width: 44, height: 44,
        child: Stack(alignment: Alignment.center, children: [
          if (isNow) AnimatedBuilder(
            animation: _pulse,
            builder: (_, __) {
              final t = _pulse.value;
              return Container(
                width: 22 + 22 * t, height: 22 + 22 * t,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: UellowColors.yellow.withValues(alpha: (1 - t) * 0.45),
                ),
              );
            },
          ),
          done
              ? const Icon(Icons.check_circle, size: 26, color: Color(0xFFB6B6B6))
              : Icon(icon, size: 26, color: color),
        ]),
      ),
    ]);
  }

  // arrow connector — solid grey once passed, dotted ahead
  Widget _arrow(bool passed) {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Icon(
        widget.ar ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
        size: 22,
        color: passed ? const Color(0xFFB6B6B6) : const Color(0xFFE2E2E2),
      ),
    );
  }
}

// ─── Timeline (uses backend timeline list) ───────────────────────────

class _Timeline extends StatelessWidget {
  const _Timeline({required this.timeline, required this.ar});
  final List<Map<String, dynamic>> timeline;
  final bool ar;
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 8, 14, 0),
      padding: const EdgeInsets.all(16),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.all(Radius.circular(16)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(ar ? 'التتبع' : 'Tracking', style: UT.h3),
        const SizedBox(height: 14),
        ...List.generate(timeline.length, (i) =>
            _step(timeline[i], i == timeline.length - 1)),
      ]),
    );
  }

  Widget _step(Map<String, dynamic> s, bool last) {
    final state = (s['state'] as String?) ?? 'upcoming';
    final code = (s['code'] as String?) ?? '';
    final label = (s['label'] as Map?)?[ar ? 'ar' : 'en'] as String? ?? code;
    final desc = (s['description'] as Map?)?[ar ? 'ar' : 'en'] as String? ?? '';
    final dateText = (s['date_text'] as String?) ?? '';
    final icon = {
      'draft':     Icons.receipt_long_outlined,
      'confirmed': Icons.check_circle_outline,
      'preparing': Icons.inventory_2_outlined,
      'shipping':  Icons.delivery_dining_outlined,
      'ready_for_pickup': Icons.store,   // جاهز للاستلام من المعرض
      'collected': Icons.check_circle,   // تم الاستلام
      'delivered': Icons.home_outlined,
    }[code] ?? Icons.circle_outlined;
    final isDone = state == 'done';
    final isNow = state == 'current';
    // v2.1.72 — done = green check, current = brand highlight + pulse ring
    // feel, upcoming = light grey. Each row now shows date+time and a short
    // description under the title.
    final dotColor = isDone ? UellowColors.success
        : (isNow ? UellowColors.darkBrown : const Color(0xFFE0E0E0));
    final dotFg = (isDone || isNow) ? Colors.white : UellowColors.muted;
    final titleCol = isDone ? UellowColors.ink
        : (isNow ? UellowColors.darkBrown : UellowColors.muted);
    return IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Column(children: [
        Container(
          width: 30, height: 30,
          decoration: BoxDecoration(
            color: dotColor, shape: BoxShape.circle,
            boxShadow: isNow ? [BoxShadow(
                color: UellowColors.darkBrown.withValues(alpha: .25),
                blurRadius: 6, spreadRadius: 1)] : null,
          ),
          child: Icon(isDone ? Icons.check : icon, size: 15, color: dotFg),
        ),
        if (!last) Expanded(child: Container(
          width: 2.5, margin: const EdgeInsets.symmetric(vertical: 2),
          color: isDone ? UellowColors.success : const Color(0xFFEAEAEA),
        )),
      ]),
      const SizedBox(width: 12),
      Expanded(child: Padding(
        padding: const EdgeInsets.only(bottom: 16, top: 2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(label, style: TextStyle(
                fontWeight: FontWeight.w900, fontSize: 13.5, color: titleCol))),
            if (dateText.isNotEmpty) Text(dateText, style: const TextStyle(
                fontSize: 10.5, color: UellowColors.muted,
                fontWeight: FontWeight.w600)),
          ]),
          if (desc.isNotEmpty) Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(desc, style: TextStyle(
                fontSize: 11.5, height: 1.35,
                color: (isDone || isNow) ? UellowColors.text
                                         : UellowColors.muted)),
          ),
        ]),
      )),
    ]));
  }
}

// ─── Items + Summary ─────────────────────────────────────────────────

class _Items extends StatelessWidget {
  const _Items({required this.order, required this.ar});
  final UellowOrderDetail order;
  final bool ar;
  @override
  Widget build(BuildContext context) {
    final lines = order.lines;
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 8, 14, 0),
      padding: const EdgeInsets.all(14),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.all(Radius.circular(16)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(ar ? 'العناصر' : 'Items', style: UT.h3)),
          TextButton.icon(onPressed: () => _RateDialog.show(context, order),
              icon: const Icon(Icons.star_outline, size: 16,
                  color: UellowColors.darkBrown),
              label: Text(ar ? 'قيّم' : 'Rate',
                  style: const TextStyle(color: UellowColors.darkBrown,
                      fontWeight: FontWeight.w800, fontSize: 12.5))),
        ]),
        const SizedBox(height: 6),
        if (lines.isEmpty) Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(ar ? 'لا توجد عناصر في هذا الطلب.'
                          : 'No items in this order.', style: UT.subtitle),
        ) else
          for (final l in lines) _line(l, context),
      ]),
    );
  }

  Widget _line(UellowCartLine l, BuildContext context) {
    return InkWell(
      onTap: () => _RateDialog.showFor(context, l),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(children: [
          ClipRRect(borderRadius: BorderRadius.circular(8),
            child: CachedNetworkImage(imageUrl: l.image,
                width: 60, height: 60, fit: BoxFit.cover,
                placeholder: (_, __) => Container(
                  width: 60, height: 60, color: UellowColors.yellowSoft),
                errorWidget: (_, __, ___) => Container(
                  width: 60, height: 60, color: UellowColors.yellowSoft,
                  alignment: Alignment.center,
                  child: const Icon(Icons.image_outlined, color: UellowColors.muted)))),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l.name.current(UellowApi.instance.lang),
                maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5, color: UellowColors.ink)),
            const SizedBox(height: 4),
            Row(children: [
              Text('${ar ? "الكمية" : "Qty"} ${l.qty.toInt()}', style: UT.small),
              const Spacer(),
              Text(l.total.format(), style: const TextStyle(
                  color: UellowColors.darkBrown, fontWeight: FontWeight.w800, fontSize: 12)),
            ]),
          ])),
          const Icon(Icons.star_outline, size: 16, color: UellowColors.warn),
        ]),
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.order, required this.ar});
  final UellowOrderDetail order;
  final bool ar;
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 8, 14, 0),
      padding: const EdgeInsets.all(14),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.all(Radius.circular(16)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(ar ? 'ملخص الدفع' : 'Payment summary', style: UT.h3),
        const SizedBox(height: 8),
        _r(ar ? 'الإجمالي قبل الخصم' : 'Subtotal', order.subtotal.format()),
        if (order.tax.amount > 0)
          _r(ar ? 'الضريبة' : 'Tax', order.tax.format()),
        _r(ar ? 'التوصيل' : 'Delivery', order.shipping.format()),
        _paymentMethodRow(order, ar),
        const Divider(height: 18),
        Row(children: [
          Expanded(child: Text(ar ? 'المدفوع' : 'Paid', style: const TextStyle(
              fontWeight: FontWeight.w900, fontSize: 16, color: UellowColors.darkBrown))),
          Text(order.total.format(), style: const TextStyle(
              fontWeight: FontWeight.w900, fontSize: 18, color: UellowColors.darkBrown)),
        ]),
      ]),
    );
  }
  // v2.2.13 — payment method + "paid"/"online pay" badge.
  Widget _paymentMethodRow(UellowOrderDetail order, bool ar) {
    final pm = order.payment;
    final labelMap = pm['label'] is Map ? Map<String, dynamic>.from(pm['label'] as Map) : null;
    final label = labelMap == null ? ''
        : ((ar ? labelMap['ar'] : labelMap['en']) as String? ?? '');
    if (label.isEmpty) return const SizedBox.shrink();
    final paid = pm['paid'] == true || order.isPaid;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Text(ar ? 'طريقة الدفع' : 'Payment method',
            style: const TextStyle(fontSize: 12.5, color: UellowColors.text)),
        const SizedBox(width: 8),
        const Spacer(),
        Flexible(child: Text(label, textAlign: TextAlign.end, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700,
                color: UellowColors.text))),
        // v2.2.37 — only a PAID status badge. The old "Online pay" badge
        // duplicated the method label (which already reads "دفع إلكتروني"),
        // showing the text twice and skewing the row.
        if (paid) ...[
          const SizedBox(width: 6),
          _payBadge(ar ? 'مدفوع' : 'Paid', UellowColors.successDk,
              const Color(0xFFE6F4EA)),
        ],
      ]),
    );
  }
  Widget _payBadge(String t, Color fg, Color bg) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.check_circle, size: 12, color: fg),
      const SizedBox(width: 3),
      Text(t, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: fg)),
    ]),
  );

  Widget _r(String l, String v, {bool good = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(children: [
      Expanded(child: Text(l, style: const TextStyle(fontSize: 12.5, color: UellowColors.text))),
      Text(v, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700,
          color: good ? UellowColors.successDk : UellowColors.text)),
    ]),
  );
}

// ─── Action buttons ──────────────────────────────────────────────────

class _Actions extends StatelessWidget {
  const _Actions({required this.order, required this.ar, this.onChanged});
  final UellowOrderDetail order;
  final bool ar;
  // v2.1.42 — parent reloads the order after a cancellation.
  final VoidCallback? onChanged;
  @override
  Widget build(BuildContext context) {
    final items = <_Action>[
      // بطاقة الاستلام من المعرض — تظهر أولًا لطلبات الاستلام (BOPIS).
      if (order.pickup?.isPickup == true)
        _Action(icon: Icons.qr_code_2,
            label: ar ? 'بطاقة الاستلام' : 'Pickup pass',
            primary: true,
            onTap: () => Navigator.pushNamed(context, '/pickup-pass',
                arguments: order)),
      // v2.1.42 — customer cancellation (draft/confirmed only). Paid
      // orders raise an admin-approval request instead of cancelling.
      if (order.canCancel)
        _Action(icon: Icons.cancel_outlined,
            label: ar ? 'إلغاء الطلب' : 'Cancel order', danger: true,
            onTap: () => _cancelOrder(context)),
      _Action(icon: Icons.replay,
          label: ar ? 'إعادة الطلب' : 'Reorder',
          onTap: () => _reorder(context)),
      _Action(icon: Icons.receipt_long_outlined,
          label: ar ? 'الفاتورة' : 'Invoice',
          onTap: () => _openInvoice(context)),
      _Action(icon: Icons.chat_bubble_outline,
          label: ar ? 'تواصل مع البائع' : 'Contact seller',
          onTap: () => _contactSeller(context)),
      _Action(icon: Icons.star_outline,
          label: ar ? 'قيّم المنتجات' : 'Rate items',
          onTap: () => _RateDialog.show(context, order)),
      _Action(icon: Icons.assignment_return_outlined,
          label: ar ? 'طلب إرجاع' : 'Request return', danger: true,
          onTap: () => _requestReturn(context)),
      _Action(icon: Icons.share_outlined,
          label: ar ? 'مشاركة الطلب' : 'Share order',
          onTap: () => _share(context)),
      _Action(icon: Icons.support_agent,
          label: ar ? 'الدعم الفني' : 'Support',
          primary: true,
          onTap: () => Navigator.pushNamed(context, '/helpdesk',
              arguments: {'order_ref': order.name, 'category': 'order'})),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
      child: GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2, crossAxisSpacing: 8, mainAxisSpacing: 8, childAspectRatio: 2.6,
        ),
        itemCount: items.length,
        itemBuilder: (_, i) {
          final a = items[i];
          Color bg = Colors.white, fg = UellowColors.darkBrown;
          BorderSide side = const BorderSide(color: UellowColors.border, width: 1.5);
          if (a.primary) {
            bg = UellowColors.darkBrown; fg = UellowColors.yellowLight; side = BorderSide.none;
          }
          if (a.danger) {
            fg = UellowColors.dangerDk;
            side = const BorderSide(color: UellowColors.dangerBg, width: 1.5);
          }
          return Material(
            color: bg, borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: a.onTap,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.fromBorderSide(side),
                ),
                alignment: Alignment.center,
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(a.icon, size: 14, color: fg),
                  const SizedBox(width: 6),
                  Flexible(child: Text(a.label, maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w800,
                          fontSize: 12.5, color: fg))),
                ]),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _cancelOrder(BuildContext context) async {
    final needsApproval = order.isPaid;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(ar ? 'إلغاء الطلب؟' : 'Cancel this order?',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900,
                color: UellowColors.darkBrown)),
        content: Text(
            needsApproval
                ? (ar
                    ? 'هذا الطلب مدفوع — سيُرسل طلب الإلغاء إلى الإدارة للموافقة، وسنبلغك بالنتيجة (والمبلغ يُعاد لك بعد الموافقة).'
                    : 'This order is PAID — a cancellation request will be sent for admin approval; you will be notified (refund follows approval).')
                : (ar
                    ? 'سيتم إلغاء الطلب فوراً. لا يمكن التراجع عن هذا الإجراء.'
                    : 'The order will be cancelled immediately. This cannot be undone.'),
            style: const TextStyle(fontSize: 13, height: 1.5)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx, false),
            child: Text(ar ? 'تراجع' : 'Keep order',
                style: const TextStyle(color: UellowColors.muted)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: UellowColors.danger,
              foregroundColor: Colors.white,
            ),
            child: Text(
                needsApproval
                    ? (ar ? 'إرسال طلب الإلغاء' : 'Send request')
                    : (ar ? 'تأكيد الإلغاء' : 'Confirm cancel'),
                style: const TextStyle(fontWeight: FontWeight.w900)),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      final result = await UellowApi.instance.orders.cancel(order.id);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          duration: const Duration(seconds: 4),
          content: Text(result == 'cancelled'
              ? (ar ? '✅ تم إلغاء الطلب' : '✅ Order cancelled')
              : (ar ? '⏳ أُرسل طلب الإلغاء للإدارة — سنبلغك بالنتيجة'
                    : '⏳ Cancellation request sent — we will notify you'))));
      onChanged?.call();
    } on UellowApiException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _reorder(BuildContext context) async {
    final api = UellowApi.instance;
    try {
      for (final l in order.lines) {
        await api.cart.add(productId: l.productId, qty: l.qty.toInt());
      }
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(ar ? 'تمت إضافة عناصر الطلب إلى السلة'
                            : 'Items added to your cart')));
      Navigator.pushNamed(context, '/cart');
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _openInvoice(BuildContext context) async {
    // Download PDF to a temp file, then open or share.
    final messenger = ScaffoldMessenger.of(context);
    // Invoices are issued after the order is delivered (or already paid).
    // Before that, show a friendly explanation instead of a hard error.
    final ready = order.isPaid ||
        order.uellowStatus == 'delivered' ||
        order.uellowStatus == 'done';
    if (!ready) {
      messenger.showSnackBar(SnackBar(content: Text(ar
          ? 'تصدر الفاتورة بعد تسليم الطلب.'
          : 'The invoice is issued after the order is delivered.')));
      return;
    }
    messenger.showSnackBar(SnackBar(
        content: Text(ar ? 'جاري تحضير الفاتورة...' : 'Preparing invoice...'),
        duration: const Duration(seconds: 1)));
    try {
      final bytes = await UellowApi.instance.orders.invoiceBytes(order.id);
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/${order.name.replaceAll('/', '-')}.pdf');
      await f.writeAsBytes(bytes, flush: true);
      if (!context.mounted) return;
      // Try url_launcher first; fall back to share sheet.
      final uri = Uri.file(f.path);
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok) {
        await Share.shareXFiles([XFile(f.path)],
            subject: ar ? 'فاتورة ${order.name}' : 'Invoice ${order.name}');
      }
    } catch (e) {
      if (!context.mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(
          ar ? 'تعذّر تحميل الفاتورة' : 'Could not load invoice — ${e.toString()}')));
    }
  }

  Future<void> _contactSeller(BuildContext context) async {
    await showDialog(context: context, builder: (_) => _ContactSellerDialog(order: order));
  }

  void _requestReturn(BuildContext context) {
    Navigator.pushNamed(context, '/helpdesk', arguments: {
      'order_ref': order.name, 'category': 'return',
      'subject': ar ? 'طلب إرجاع للطلب ${order.name}' : 'Return request for ${order.name}',
    });
  }

  Future<void> _share(BuildContext context) async {
    final url = '${UellowApi.instance.baseUrl}/my/orders/${order.id}';
    await Share.share(url, subject: order.name);
  }
}

class _Action {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary, danger;
  _Action({required this.icon, required this.label, required this.onTap,
      this.primary = false, this.danger = false});
}

// ─── Contact seller dialog (with up to 5 photo attachments) ──────────

class _ContactSellerDialog extends StatefulWidget {
  const _ContactSellerDialog({required this.order});
  final UellowOrderDetail order;
  @override
  State<_ContactSellerDialog> createState() => _ContactSellerDialogState();
}

class _ContactSellerDialogState extends State<_ContactSellerDialog> {
  late final TextEditingController _subjectC;
  final _bodyC = TextEditingController();
  final List<Uint8List> _photos = [];
  bool _busy = false;
  static const int _maxPhotos = 5;

  @override
  void initState() {
    super.initState();
    final ar = UellowApi.instance.lang == 'ar';
    _subjectC = TextEditingController(
        text: ar ? 'استفسار حول الطلب ${widget.order.name}'
                  : 'Question about order ${widget.order.name}');
  }

  Future<void> _addPhoto() async {
    if (_photos.length >= _maxPhotos) return;
    final src = await showModalBottomSheet<ImageSource>(
      context: context, builder: (_) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.photo_camera_outlined),
            title: Text(UellowApi.instance.lang == 'ar' ? 'التقاط صورة' : 'Take photo'),
            onTap: () => Navigator.pop(context, ImageSource.camera)),
        ListTile(leading: const Icon(Icons.photo_library_outlined),
            title: Text(UellowApi.instance.lang == 'ar' ? 'اختيار من المعرض' : 'Choose from gallery'),
            onTap: () => Navigator.pop(context, ImageSource.gallery)),
      ])));
    if (src == null) return;
    final picked = await ImagePicker().pickImage(source: src,
        maxWidth: 1400, maxHeight: 1400, imageQuality: 82);
    if (picked == null) return;
    final bytes = await File(picked.path).readAsBytes();
    if (mounted) setState(() => _photos.add(bytes));
  }

  Future<void> _send() async {
    if (_bodyC.text.trim().isEmpty) return;
    final ar = UellowApi.instance.lang == 'ar';
    setState(() => _busy = true);
    try {
      final photosB64 = _photos.map((b) => base64Encode(b)).toList();
      await UellowApi.instance.orders.contactSeller(
        orderId: widget.order.id,
        subject: _subjectC.text.trim(),
        body: _bodyC.text.trim(),
        photosBase64: photosB64.isEmpty ? null : photosB64);
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
          ar ? 'تم إرسال رسالتك للبائع' : 'Message sent to seller')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = UellowApi.instance.lang == 'ar';
    return AlertDialog(
      title: Text(ar ? 'تواصل مع البائع' : 'Contact seller'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: _subjectC,
          decoration: InputDecoration(labelText: ar ? 'الموضوع' : 'Subject',
            border: const OutlineInputBorder(), isDense: true)),
        const SizedBox(height: 10),
        TextField(controller: _bodyC, minLines: 3, maxLines: 6,
          decoration: InputDecoration(labelText: ar ? 'الرسالة' : 'Message',
            border: const OutlineInputBorder(), isDense: true)),
        const SizedBox(height: 10),
        SizedBox(height: 72, child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: _photos.length + (_photos.length < _maxPhotos ? 1 : 0),
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (_, i) {
            if (i == _photos.length) {
              return GestureDetector(onTap: _addPhoto, child: Container(
                width: 64, height: 64,
                decoration: BoxDecoration(
                  color: UellowColors.yellowSoft,
                  border: Border.all(color: UellowColors.yellow, width: 1.5),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  const Icon(Icons.add_a_photo_outlined, color: UellowColors.darkBrown, size: 22),
                  const SizedBox(height: 2),
                  Text(UellowApi.instance.lang == 'ar' ? 'إضافة' : 'Add',
                      style: const TextStyle(fontSize: 9.5,
                      color: UellowColors.darkBrown, fontWeight: FontWeight.w800)),
                ]),
              ));
            }
            return Stack(clipBehavior: Clip.none, children: [
              ClipRRect(borderRadius: BorderRadius.circular(10),
                  child: Image.memory(_photos[i], width: 64, height: 64, fit: BoxFit.cover)),
              Positioned(top: -6, right: -6, child: GestureDetector(
                onTap: () => setState(() => _photos.removeAt(i)),
                child: Container(
                  width: 22, height: 22, alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    color: UellowColors.danger, shape: BoxShape.circle),
                  child: const Icon(Icons.close, color: Colors.white, size: 14),
                ),
              )),
            ]);
          },
        )),
        if (_photos.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4),
            child: Text('${_photos.length}/$_maxPhotos ${ar ? "صور" : "photos"}',
                style: const TextStyle(fontSize: 11, color: UellowColors.muted))),
      ])),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(ar ? 'إلغاء' : 'Cancel')),
        ElevatedButton(onPressed: _busy ? null : _send,
            child: _busy
              ? const SizedBox(width: 14, height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Text(ar ? 'إرسال' : 'Send')),
      ],
    );
  }
}

// ─── Rate dialog (inline, instead of pushing the product page) ───────

class _RateDialog extends StatefulWidget {
  const _RateDialog({required this.line});
  final UellowCartLine line;
  static Future<void> show(BuildContext context, UellowOrderDetail order) async {
    if (order.lines.isEmpty) return;
    if (order.lines.length == 1) {
      await showFor(context, order.lines.first);
      return;
    }
    // Multiple items — pick one via bottom sheet then open dialog.
    final ar = UellowApi.instance.lang == 'ar';
    final picked = await showModalBottomSheet<UellowCartLine>(
      context: context, isScrollControlled: true, backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(
          top: Radius.circular(18))),
      builder: (_) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
          child: Row(children: [
            Expanded(child: Text(ar ? 'اختر منتجاً لتقييمه' : 'Pick an item to rate',
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15))),
            IconButton(onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close, size: 18)),
          ])),
        const Divider(height: 1),
        Flexible(child: ListView.builder(shrinkWrap: true, itemCount: order.lines.length,
          itemBuilder: (_, i) {
            final l = order.lines[i];
            return ListTile(
              leading: ClipRRect(borderRadius: BorderRadius.circular(6),
                child: CachedNetworkImage(imageUrl: l.image, width: 40, height: 40, fit: BoxFit.cover,
                  errorWidget: (_,__,___) => Container(width: 40, height: 40,
                    color: UellowColors.yellowSoft))),
              title: Text(l.name.current(UellowApi.instance.lang),
                  maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
              trailing: const Icon(Icons.chevron_right, color: UellowColors.darkBrown),
              onTap: () => Navigator.pop(context, l),
            );
          })),
      ])));
    if (picked != null && context.mounted) {
      await showFor(context, picked);
    }
  }

  static Future<void> showFor(BuildContext context, UellowCartLine line) async {
    await showDialog(context: context, builder: (_) => _RateDialog(line: line));
  }

  @override
  State<_RateDialog> createState() => _RateDialogState();
}

class _RateDialogState extends State<_RateDialog> {
  double _rating = 5;
  final _comment = TextEditingController();
  final List<Uint8List> _photos = [];
  bool _busy = false;
  static const int _maxPhotos = 5;

  Future<void> _addPhoto() async {
    if (_photos.length >= _maxPhotos) return;
    final src = await showModalBottomSheet<ImageSource>(
      context: context, builder: (_) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.photo_camera_outlined),
            title: Text(UellowApi.instance.lang == 'ar' ? 'التقاط صورة' : 'Take photo'),
            onTap: () => Navigator.pop(context, ImageSource.camera)),
        ListTile(leading: const Icon(Icons.photo_library_outlined),
            title: Text(UellowApi.instance.lang == 'ar' ? 'اختيار من المعرض' : 'Choose from gallery'),
            onTap: () => Navigator.pop(context, ImageSource.gallery)),
      ])));
    if (src == null) return;
    final picked = await ImagePicker().pickImage(source: src,
        maxWidth: 1400, maxHeight: 1400, imageQuality: 82);
    if (picked == null) return;
    final bytes = await File(picked.path).readAsBytes();
    if (mounted) setState(() => _photos.add(bytes));
  }

  Future<void> _submit() async {
    setState(() => _busy = true);
    try {
      final photosB64 = _photos.map((b) => base64Encode(b)).toList();
      await UellowApi.instance.reviews.create(
        productId: widget.line.productId, rating: _rating,
        body: _comment.text.trim().isEmpty ? null : _comment.text.trim(),
        photosBase64: photosB64.isEmpty ? null : photosB64);
      if (!mounted) return;
      Navigator.pop(context);
      final ar = UellowApi.instance.lang == 'ar';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(ar ? 'شكراً على تقييمك!' : 'Thanks for your review!')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = UellowApi.instance.lang == 'ar';
    return AlertDialog(
      title: Text(widget.line.name.current(ar ? 'ar' : 'en'),
        maxLines: 2, overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900)),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(mainAxisAlignment: MainAxisAlignment.center, children: List.generate(5, (i) {
          final v = i + 1;
          return IconButton(onPressed: () => setState(() => _rating = v.toDouble()),
            icon: Icon(_rating >= v ? Icons.star : Icons.star_border,
              color: UellowColors.warn, size: 28));
        })),
        const SizedBox(height: 8),
        TextField(controller: _comment, minLines: 2, maxLines: 5,
          decoration: InputDecoration(
            hintText: ar ? 'تعليقك (اختياري)' : 'Your comment (optional)',
            border: const OutlineInputBorder())),
        const SizedBox(height: 10),
        // ── Photo strip (max 5)
        SizedBox(height: 72, child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: _photos.length + (_photos.length < _maxPhotos ? 1 : 0),
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (_, i) {
            if (i == _photos.length) {
              return GestureDetector(
                onTap: _addPhoto,
                child: Container(
                  width: 64, height: 64,
                  decoration: BoxDecoration(
                    color: UellowColors.yellowSoft,
                    border: Border.all(color: UellowColors.yellow, width: 1.5),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    const Icon(Icons.add_a_photo_outlined, color: UellowColors.darkBrown, size: 22),
                    const SizedBox(height: 2),
                    Text(UellowApi.instance.lang == 'ar' ? 'إضافة' : 'Add',
                        style: const TextStyle(fontSize: 9.5,
                        color: UellowColors.darkBrown, fontWeight: FontWeight.w800)),
                  ]),
                ),
              );
            }
            return Stack(clipBehavior: Clip.none, children: [
              ClipRRect(borderRadius: BorderRadius.circular(10),
                  child: Image.memory(_photos[i], width: 64, height: 64, fit: BoxFit.cover)),
              Positioned(top: -6, right: -6, child: GestureDetector(
                onTap: () => setState(() => _photos.removeAt(i)),
                child: Container(
                  width: 22, height: 22, alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    color: UellowColors.danger, shape: BoxShape.circle,
                    boxShadow: [BoxShadow(color: Color(0x33000000), blurRadius: 4)]),
                  child: const Icon(Icons.close, color: Colors.white, size: 14),
                ),
              )),
            ]);
          },
        )),
        if (_photos.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6),
            child: Text('${_photos.length}/$_maxPhotos ${ar ? "صور" : "photos"}',
                style: const TextStyle(fontSize: 11, color: UellowColors.muted))),
      ])),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(ar ? 'إلغاء' : 'Cancel')),
        ElevatedButton(onPressed: _busy ? null : _submit,
          child: _busy
            ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
            : Text(ar ? 'إرسال' : 'Submit')),
      ],
    );
  }
}

// ── Uellow World (China dropship) tracking — origin 🇨🇳 → ✈️ air → timeline ──
class _WorldTracking extends StatelessWidget {
  const _WorldTracking({required this.dropship, required this.ar});
  final Map<String, dynamic> dropship;
  final bool ar;

  IconData _icon(String key) => switch (key) {
        'receipt' => Icons.receipt_long_rounded,
        'store' => Icons.store_mall_directory_rounded,
        'flight' => Icons.flight_takeoff_rounded,
        'local_shipping' => Icons.local_shipping_rounded,
        'check_circle' => Icons.check_circle_rounded,
        _ => Icons.circle,
      };

  @override
  Widget build(BuildContext context) {
    final origin = (dropship['origin'] as Map?) ?? const {};
    final flag = (origin['flag'] as String?) ?? '🇨🇳';
    final originName = (origin[ar ? 'ar' : 'en'] as String?) ?? (ar ? 'الصين' : 'China');
    final tracking = (dropship['tracking_no'] as String?) ?? '';
    final status = (dropship['status'] as String?) ?? '';
    final steps = ((dropship['timeline'] as List?) ?? const [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    return Container(
      margin: const EdgeInsets.fromLTRB(14, 10, 14, 0),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 12, offset: const Offset(0, 4))],
      ),
      child: Column(children: [
        // header: origin → plane → you
        Container(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          decoration: const BoxDecoration(
            gradient: LinearGradient(colors: [Color(0xFF412402), Color(0xFF6B3D10)]),
            borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
          ),
          child: Column(children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              _endpoint(flag, originName),
              const Expanded(child: _FlightDash()),
              _endpoint('📦', ar ? 'إليك' : 'To you'),
            ]),
            const SizedBox(height: 8),
            Text(ar ? '✈️ شحن جوي دولي' : '✈️ International air shipping',
                style: const TextStyle(color: Color(0xFFF5C320), fontWeight: FontWeight.w800, fontSize: 13)),
            if (status.isNotEmpty)
              Padding(padding: const EdgeInsets.only(top: 3),
                  child: Text(status, style: const TextStyle(color: Colors.white70, fontSize: 11.5))),
          ]),
        ),
        if (tracking.isNotEmpty)
          Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Row(children: [
              const Icon(Icons.qr_code_2_rounded, size: 16, color: Color(0xFF412402)),
              const SizedBox(width: 6),
              Text(ar ? 'رقم التتبّع: ' : 'Tracking: ', style: const TextStyle(fontSize: 12, color: Colors.black54)),
              Expanded(child: SelectableText(tracking, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700))),
            ])),
        // vertical timeline
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
          child: Column(children: [
            for (int i = 0; i < steps.length; i++)
              _step(steps[i], i == steps.length - 1),
          ]),
        ),
      ]),
    );
  }

  Widget _endpoint(String emoji, String label) => Column(mainAxisSize: MainAxisSize.min, children: [
        Text(emoji, style: const TextStyle(fontSize: 26)),
        const SizedBox(height: 2),
        Text(label, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
      ]);

  Widget _step(Map<String, dynamic> s, bool last) {
    final done = s['done'] == true;
    final label = (s['label'] as Map?)?[ar ? 'ar' : 'en'] as String? ?? '';
    final date = s['date'] as String?;
    final green = const Color(0xFF1B7A2F);
    final grey = const Color(0xFFBDBDBD);
    return IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Column(children: [
        Container(width: 30, height: 30,
          decoration: BoxDecoration(color: done ? green.withValues(alpha: 0.12) : const Color(0xFFF2F2F2), shape: BoxShape.circle),
          child: Icon(_icon((s['icon'] as String?) ?? ''), size: 17, color: done ? green : grey)),
        if (!last) Expanded(child: Container(width: 2, color: done ? green.withValues(alpha: 0.4) : const Color(0xFFECECEC))),
      ]),
      const SizedBox(width: 12),
      Expanded(child: Padding(padding: const EdgeInsets.only(top: 5, bottom: 14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: TextStyle(fontSize: 13.5, fontWeight: done ? FontWeight.w700 : FontWeight.w500, color: done ? const Color(0xFF412402) : Colors.black45)),
        if (date != null && date.isNotEmpty)
          Text(date.split('T').first, style: const TextStyle(fontSize: 11, color: Colors.black38)),
      ]))),
    ]));
  }
}

class _FlightDash extends StatelessWidget {
  const _FlightDash();
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6),
    child: Row(children: [
      Expanded(child: Container(height: 1.5, color: const Color(0xFFF5C320))),
      const Padding(padding: EdgeInsets.symmetric(horizontal: 4),
          child: Icon(Icons.flight_rounded, color: Color(0xFFF5C320), size: 22)),
      Expanded(child: Container(height: 1.5, color: const Color(0xFFF5C320))),
    ]),
  );
}


// ─── v2.2.142 — كارت الدعم المرتبط بالطلب (جانب العميل) ──────────────────
class _OrderSupportCard extends StatefulWidget {
  const _OrderSupportCard(
      {required this.orderId, required this.orderName, required this.ar});
  final int orderId;
  final String orderName;
  final bool ar;
  @override
  State<_OrderSupportCard> createState() => _OrderSupportCardState();
}

class _OrderSupportCardState extends State<_OrderSupportCard> {
  List<Map<String, dynamic>> _tickets = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await UellowApi.instance
          .getRaw('/api/mobile/v2/helpdesk/tickets', auth: true);
      final all = (res['data']?['tickets'] as List?) ?? const [];
      final mine = <Map<String, dynamic>>[];
      for (final t in all) {
        if (t is Map) {
          final ord = t['order'];
          if (ord is Map && (ord['id'] as num?)?.toInt() == widget.orderId) {
            mine.add(t.cast<String, dynamic>());
          }
        }
      }
      if (mounted) setState(() { _tickets = mine; _loading = false; });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openTicket(Map<String, dynamic> t) {
    Navigator.push(context, MaterialPageRoute(
      builder: (_) => HelpdeskConversationScreen(
        ticketId: (t['id'] as num).toInt(),
        ref: (t['ref'] ?? '').toString(),
        subject: (t['subject'] ?? '').toString(),
      ),
    )).then((_) { if (mounted) _load(); });
  }

  void _newTicket() {
    Navigator.pushNamed(context, '/helpdesk', arguments: {
      'order_ref': widget.orderName,
      'category': 'order',
    }).then((_) { if (mounted) _load(); });
  }

  @override
  Widget build(BuildContext context) {
    final ar = widget.ar;
    if (_loading) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 8, 14, 0),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE9E1D1)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Text('🎧', style: TextStyle(fontSize: 15)),
          const SizedBox(width: 7),
          Text(ar ? 'الدعم لهذا الطلب' : 'Support for this order',
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900,
                  color: Color(0xFF1C1A14))),
        ]),
        const SizedBox(height: 9),
        if (_tickets.isEmpty) ...[
          Text(ar
                  ? 'لا توجد تذاكر دعم لهذا الطلب بعد.'
                  : 'No support tickets for this order yet.',
              style: const TextStyle(fontSize: 12, color: Color(0xFF6A6454),
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 9),
          SizedBox(width: double.infinity, child: OutlinedButton.icon(
            onPressed: _newTicket,
            icon: const Icon(Icons.support_agent, size: 18),
            label: Text(ar ? 'فتح تذكرة دعم' : 'Open a support ticket'),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF412402),
              side: const BorderSide(color: Color(0xFFE8A800)),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(11)),
            ),
          )),
        ] else ...[
          for (final t in _tickets) _ticketRow(t, ar),
          const SizedBox(height: 4),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: _newTicket,
              icon: const Icon(Icons.add, size: 16),
              label: Text(ar ? 'تذكرة جديدة' : 'New ticket',
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFB58A00),
                  padding: EdgeInsets.zero),
            ),
          ),
        ],
      ]),
    );
  }

  Widget _ticketRow(Map<String, dynamic> t, bool ar) {
    final unread = (t['unread'] as num?)?.toInt() ?? 0;
    final closed = t['closed'] == true;
    final stage = (t['stage_label'] ?? '').toString();
    final subject = (t['subject'] ?? '').toString();
    final last = (t['last_message'] ?? '').toString();
    return InkWell(
      onTap: () => _openTicket(t),
      borderRadius: BorderRadius.circular(11),
      child: Container(
        margin: const EdgeInsets.only(bottom: 7),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFFF7F5F0),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: const Color(0xFFEDE6D6)),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Text('🎫', style: TextStyle(fontSize: 16)),
          ),
          const SizedBox(width: 9),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Row(children: [
              Flexible(child: Text(subject, maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5,
                      fontWeight: FontWeight.w800, color: Color(0xFF1C1A14)))),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: closed
                      ? const Color(0xFFE3F3EA) : const Color(0xFFFBEFD6),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(stage.isNotEmpty
                        ? stage : (closed ? (ar ? 'مغلقة' : 'Closed')
                                          : (ar ? 'مفتوحة' : 'Open')),
                    style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w900,
                        color: closed
                            ? const Color(0xFF1A7A46) : const Color(0xFFA9680A))),
              ),
            ]),
            if (last.isNotEmpty) Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(last, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: Color(0xFF938B78),
                      fontWeight: FontWeight.w600)),
            ),
          ])),
          const SizedBox(width: 6),
          if (unread > 0) Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            constraints: const BoxConstraints(minWidth: 18),
            decoration: BoxDecoration(
              color: const Color(0xFFC23B2B),
              borderRadius: BorderRadius.circular(9),
            ),
            alignment: Alignment.center,
            child: Text('$unread', style: const TextStyle(color: Colors.white,
                fontSize: 9.5, fontWeight: FontWeight.w900)),
          )
          else const Icon(Icons.chevron_left, size: 18, color: Color(0xFFB7AF9B)),
        ]),
      ),
    );
  }
}
