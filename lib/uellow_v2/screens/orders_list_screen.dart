// =============================================================================
// شاشة «طلباتي» — طلبات المستخدم الحالي غير الملغاة. شرائح تصفية أعلى الشاشة
// يحمل كلٌّ منها عدّادًا، وكل طلب يظهر كبطاقة كاملة قابلة للنقر فيها: صندوق
// أيقونة ملوّن بحسب الحالة، شارة حالة بأيقونة ولون، مسار تقدّم بأربع محطّات،
// وزر «تتبع الطلب» أصفر مميّز → صفحة تفاصيل الطلب.
// =============================================================================
import 'package:flutter/material.dart';

import '../../api/uellow_api.dart';
import '../../api/uellow_models.dart';
import '../theme/uellow_theme.dart';

class OrdersListScreen extends StatefulWidget {
  const OrdersListScreen({super.key, this.filterState});
  final String? filterState;
  @override
  State<OrdersListScreen> createState() => _OrdersListScreenState();
}

class _OrdersListScreenState extends State<OrdersListScreen> {
  late Future<UellowPage<UellowOrderSummary>> _future;
  String? _filter;

  @override
  void initState() {
    super.initState();
    _filter = widget.filterState;
    // نجلب صفحة واسعة مرة واحدة ثم نصفّي ونعدّ محليًا لتُظهر الشرائح الأعداد.
    _future = UellowApi.instance.orders.list(perPage: 50);
  }

  @override
  Widget build(BuildContext context) {
    final ar = UellowApi.instance.lang == 'ar';
    return Scaffold(
      backgroundColor: UellowColors.bg,
      appBar: AppBar(
        title: Text(ar ? 'طلباتي' : 'My Orders', style: UT.h1),
        backgroundColor: Colors.white,
      ),
      body: SafeArea(child: FutureBuilder<UellowPage<UellowOrderSummary>>(
        future: _future,
        builder: (_, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator(
                color: UellowColors.darkBrown));
          }
          if (snap.hasError) {
            return Center(child: Padding(padding: const EdgeInsets.all(20),
                child: Text(snap.error.toString(),
                    textAlign: TextAlign.center, style: UT.body)));
          }
          // نُسقط الطلبات الملغاة تمامًا (المطلوب غير الملغاة فقط).
          final all = (snap.data?.items ?? const <UellowOrderSummary>[])
              .where((o) => o.uellowStatus != 'cancelled').toList();
          final counts = <String, int>{};
          for (final o in all) {
            counts[o.uellowStatus] = (counts[o.uellowStatus] ?? 0) + 1;
          }
          final shown = _filter == null
              ? all
              : all.where((o) => o.uellowStatus == _filter).toList();
          return Column(children: [
            _FilterStrip(active: _filter, ar: ar, total: all.length,
                counts: counts,
                onSelect: (s) => setState(() => _filter = s)),
            Expanded(child: shown.isEmpty
                ? Center(child: Padding(padding: const EdgeInsets.all(40),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.inbox_outlined, size: 64,
                          color: UellowColors.muted),
                      const SizedBox(height: 12),
                      Text(ar ? 'لا توجد طلبات' : 'No orders', style: UT.body),
                    ])))
                : ListView.separated(
                    padding: const EdgeInsets.all(14),
                    itemCount: shown.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 13),
                    itemBuilder: (_, i) => _OrderCard(order: shown[i], ar: ar))),
          ]);
        },
      )),
    );
  }
}

// ═══════════════════════ شريط التصفية (شرائح بأيقونات وأعداد) ═══════════════
class _FilterStrip extends StatelessWidget {
  const _FilterStrip({required this.active, required this.onSelect,
      required this.ar, required this.counts, required this.total});
  final String? active;
  final ValueChanged<String?> onSelect;
  final bool ar;
  final Map<String, int> counts;
  final int total;
  static const _en = {'confirmed': 'Confirmed', 'preparing': 'Preparing',
      'shipping': 'Shipping', 'delivered': 'Delivered', 'returned': 'Returned'};
  static const _ar = {'confirmed': 'مؤكد', 'preparing': 'قيد التجهيز',
      'shipping': 'قيد الشحن', 'delivered': 'تم التوصيل', 'returned': 'مُرتجع'};

  // أيقونة الشريحة بحسب الحالة.
  IconData _chipIcon(String? s) => switch (s) {
    'confirmed' => Icons.check_circle_outline,
    'preparing' => Icons.inventory_2_outlined,
    'shipping'  => Icons.local_shipping_outlined,
    'delivered' => Icons.verified_outlined,
    'returned'  => Icons.assignment_return_outlined,
    _ => Icons.grid_view_rounded,
  };

  Color _chipIconColor(String? s) => switch (s) {
    'confirmed' => const Color(0xFF0EA5E9),
    'preparing' => const Color(0xFF8B5CF6),
    'shipping'  => const Color(0xFFF59E0B),
    'delivered' => UellowColors.successDk,
    'returned'  => UellowColors.danger,
    _ => UellowColors.muted,
  };

  @override
  Widget build(BuildContext context) {
    final order = ['confirmed', 'preparing', 'shipping', 'delivered', 'returned'];
    final chips = <(String?, String, int)>[
      (null, ar ? 'الكل' : 'All', total),
      for (final s in order)
        if ((counts[s] ?? 0) > 0) (s, (ar ? _ar : _en)[s]!, counts[s]!),
    ];
    return Container(
      color: Colors.white,
      decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: UellowColors.border))),
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: SizedBox(height: 36, child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 13),
        itemCount: chips.length,
        separatorBuilder: (_, __) => const SizedBox(width: 7),
        itemBuilder: (_, i) {
          final (val, label, count) = chips[i];
          final on = active == val;
          return GestureDetector(
            onTap: () => onSelect(val),
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 0, 8, 0),
              decoration: BoxDecoration(
                color: on ? UellowColors.darkBrown : const Color(0xFFF3F3F3),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: on
                    ? UellowColors.darkBrown : UellowColors.border)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(_chipIcon(val), size: 14,
                    color: on ? UellowColors.yellowLight : _chipIconColor(val)),
                const SizedBox(width: 6),
                Text(label, style: TextStyle(
                    color: on ? UellowColors.yellowLight : UellowColors.text,
                    fontWeight: FontWeight.w800, fontSize: 12.5)),
                const SizedBox(width: 6),
                // عدّاد هذه الحالة.
                Container(
                  constraints: const BoxConstraints(minWidth: 18),
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: on ? UellowColors.yellow : Colors.white,
                    borderRadius: BorderRadius.circular(999),
                    border: on ? null
                        : Border.all(color: UellowColors.border)),
                  child: Text('$count', style: const TextStyle(
                      color: UellowColors.darkBrown,
                      fontWeight: FontWeight.w900, fontSize: 10.5)),
                ),
              ]),
            ),
          );
        },
      )),
    );
  }
}

// ═══════════════════════════ بطاقة الطلب (كاملة قابلة للنقر) ═════════════════
class _OrderCard extends StatelessWidget {
  const _OrderCard({required this.order, required this.ar});
  final UellowOrderSummary order;
  final bool ar;

  // اللون التمثيلي للحالة.
  Color _color(String s) => switch (s) {
    'confirmed' => const Color(0xFF0EA5E9),
    'preparing' => const Color(0xFF8B5CF6),
    'shipping'  => const Color(0xFFF59E0B),
    'delivered' => UellowColors.successDk,
    'returned'  => UellowColors.danger,
    _ => UellowColors.muted,
  };

  // أيقونة الحالة (صندوق الأيقونة + الشارة).
  IconData _statusIcon(String s) => switch (s) {
    'confirmed' => Icons.check_circle_outline,
    'preparing' => Icons.inventory_2_outlined,
    'shipping'  => Icons.local_shipping_outlined,
    'delivered' => Icons.inventory_2_rounded,
    'returned'  => Icons.assignment_return_outlined,
    _ => Icons.schedule_rounded,
  };

  // موضع الطلب على المسار: المحطّة الحالية + نسبة امتلاء الشريط.
  // المحطّات الأربع: السلة → مؤكد → قيد التجهيز → تم التسليم.
  ({int now, double bar}) _journey(String s) => switch (s) {
    'confirmed' => (now: 1, bar: 0.30),
    'preparing' => (now: 2, bar: 0.60),
    'shipping'  => (now: 3, bar: 0.80),
    'delivered' => (now: 3, bar: 1.0),
    'returned'  => (now: 3, bar: 1.0),
    _ => (now: 0, bar: 0.06),           // مسودة/السلة
  };

  @override
  Widget build(BuildContext context) {
    final c = _color(order.uellowStatus);
    final j = _journey(order.uellowStatus);
    final delivered = order.uellowStatus == 'delivered';
    final lang = ar ? 'ar' : 'en';

    void openDetail() => Navigator.pushNamed(context, '/order',
        arguments: {'id': order.id});

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: openDetail,                      // البطاقة كاملة قابلة للنقر
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: UellowColors.border),
            boxShadow: const [BoxShadow(color: Color(0x14412402),
                blurRadius: 18, offset: Offset(0, 6))],
          ),
          child: Stack(children: [
            // سهم يوحي بأن البطاقة تفتح التفاصيل (أعلى اليسار).
            const Positioned(top: 14, left: 12, child: Icon(
                Icons.chevron_left_rounded, size: 20, color: Color(0xFFCBCBCB))),
            Padding(
              padding: const EdgeInsets.fromLTRB(15, 15, 15, 13),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                // ── الرأس: صندوق أيقونة ملوّن + رقم الطلب والتاريخ + المبلغ ──
                Row(children: [
                  Container(width: 46, height: 46,
                    decoration: BoxDecoration(color: c.withValues(alpha: 0.13),
                        borderRadius: BorderRadius.circular(14)),
                    child: Icon(_statusIcon(order.uellowStatus), color: c,
                        size: 22)),
                  const SizedBox(width: 12),
                  Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(order.name, style: const TextStyle(
                        fontWeight: FontWeight.w900, fontSize: 15.5,
                        color: UellowColors.ink, letterSpacing: 0.3)),
                    const SizedBox(height: 3),
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.event_outlined, size: 12,
                          color: UellowColors.muted),
                      const SizedBox(width: 5),
                      Text(order.date?.split('T').first ?? '',
                          style: const TextStyle(fontSize: 11.5,
                              color: UellowColors.muted)),
                    ]),
                  ])),
                  Padding(
                    padding: const EdgeInsets.only(left: 16),
                    child: Text(order.total.format(), style: const TextStyle(
                        fontWeight: FontWeight.w900, fontSize: 16.5,
                        color: UellowColors.ink)),
                  ),
                ]),
                // ── شارة الحالة (أيقونة + لون) ──
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(color: c.withValues(alpha: 0.13),
                      borderRadius: BorderRadius.circular(999)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(_statusIcon(order.uellowStatus), size: 12, color: c),
                    const SizedBox(width: 5),
                    Text(order.uellowStatusLabel.current(lang),
                        style: TextStyle(color: c, fontSize: 11,
                            fontWeight: FontWeight.w900)),
                  ]),
                ),
                // ── مسار التقدّم ──
                const SizedBox(height: 14),
                _Tracker(color: c, now: j.now, bar: j.bar, ar: ar),
                // ── التذييل: تلميح + زر الإجراء ──
                const SizedBox(height: 13),
                const Divider(height: 1, color: Color(0xFFEEEEEE)),
                const SizedBox(height: 11),
                Row(children: [
                  Expanded(child: Row(children: [
                    Icon(delivered ? Icons.star_rounded
                            : Icons.touch_app_outlined,
                        size: 14,
                        color: delivered ? UellowColors.warn
                            : UellowColors.muted),
                    const SizedBox(width: 6),
                    Flexible(child: Text(
                        delivered
                            ? (ar ? 'قيّم طلبك' : 'Rate your order')
                            : (ar ? 'اضغط لعرض التفاصيل' : 'Tap for details'),
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: UellowColors.muted))),
                  ])),
                  const SizedBox(width: 8),
                  // زر الإجراء — «تتبع الطلب» أصفر، أو «عرض الإيصال» للمُسلَّم.
                  _ActionButton(delivered: delivered, ar: ar, onTap: openDetail),
                ]),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

// زر الإجراء الأساسي للبطاقة.
class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.delivered, required this.ar,
      required this.onTap});
  final bool delivered;
  final bool ar;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final yellow = !delivered;
    return Material(
      color: yellow ? UellowColors.yellow : const Color(0xFFF4F4F4),
      borderRadius: BorderRadius.circular(999),
      elevation: yellow ? 3 : 0,
      shadowColor: yellow ? UellowColors.yellow.withValues(alpha: 0.6)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(delivered ? Icons.receipt_long_outlined
                    : Icons.local_shipping_rounded,
                size: 15, color: UellowColors.darkBrown),
            const SizedBox(width: 7),
            Text(
                delivered
                    ? (ar ? 'عرض الإيصال' : 'Receipt')
                    : (ar ? 'تتبع الطلب' : 'Track order'),
                style: const TextStyle(fontWeight: FontWeight.w900,
                    fontSize: 13, color: UellowColors.darkBrown)),
          ]),
        ),
      ),
    );
  }
}

// ═══════════════════════════ مسار التقدّم (شريط + محطّات) ════════════════════
class _Tracker extends StatelessWidget {
  const _Tracker({required this.color, required this.now, required this.bar,
      required this.ar});
  final Color color;
  final int now;          // فهرس المحطّة الحالية (0..3)
  final double bar;       // نسبة امتلاء الشريط
  final bool ar;

  @override
  Widget build(BuildContext context) {
    final labels = ar
        ? const ['السلة', 'مؤكد', 'قيد التجهيز', 'تم التسليم']
        : const ['Cart', 'Confirmed', 'Preparing', 'Delivered'];
    const icons = [Icons.shopping_cart_outlined, Icons.check_rounded,
        Icons.inventory_2_outlined, Icons.celebration_rounded];
    return Column(children: [
      // الشريط المتحرّك (تدرّج من الأخضر إلى لون الحالة).
      ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: Stack(children: [
          Container(height: 7, color: const Color(0xFFEDEDED)),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: bar.clamp(0.0, 1.0)),
            duration: const Duration(milliseconds: 900),
            curve: Curves.easeOutCubic,
            builder: (_, v, __) => FractionallySizedBox(
              widthFactor: v,
              child: Container(height: 7, decoration: BoxDecoration(
                  gradient: LinearGradient(
                      colors: [UellowColors.success, color]))),
            ),
          ),
        ]),
      ),
      const SizedBox(height: 9),
      // صفّ المحطّات الأربع.
      Row(children: [
        for (var i = 0; i < 4; i++) Expanded(child: Column(children: [
          _Dot(done: i < now, current: i == now, color: color,
              icon: i == now ? icons[i] : Icons.check_rounded),
          const SizedBox(height: 5),
          Text(labels[i], textAlign: TextAlign.center, style: TextStyle(
              fontSize: 9.5, fontWeight: FontWeight.w800,
              color: i <= now ? UellowColors.darkBrown
                  : const Color(0xFFB5B5B5))),
        ])),
      ]),
    ]);
  }
}

// نقطة محطّة واحدة على المسار.
class _Dot extends StatelessWidget {
  const _Dot({required this.done, required this.current, required this.color,
      required this.icon});
  final bool done;
  final bool current;
  final Color color;
  final IconData icon;
  @override
  Widget build(BuildContext context) {
    final filled = done || current;
    return Container(
      width: 22, height: 22,
      decoration: BoxDecoration(
        color: filled ? color : Colors.white,
        shape: BoxShape.circle,
        border: filled ? null
            : Border.all(color: const Color(0xFFE3E3E3), width: 2),
        boxShadow: current
            ? [BoxShadow(color: color.withValues(alpha: 0.28),
                blurRadius: 0, spreadRadius: 4)]
            : null,
      ),
      child: Icon(done ? Icons.check_rounded : icon, size: 12,
          color: filled ? Colors.white : const Color(0xFFC4C4C4)),
    );
  }
}
