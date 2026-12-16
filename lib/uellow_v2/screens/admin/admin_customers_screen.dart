// AdminCustomersScreen — #10 customers console.
// Search by name/email/phone + customer file (stats, credit, points,
// full purchases with status, POS orders, quick actions).
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../api/uellow_api.dart';
import '../../services/admin_mode.dart';
import '../../theme/uellow_theme.dart';

String _m(Map? m) {
  if (m == null) return '';
  final a = (m['amount'] as num?) ?? 0;
  final d = (m['digits'] as num?)?.toInt() ?? 3;
  return '${a.toStringAsFixed(d)} ${m['symbol'] ?? ''}';
}

String _first(String s) {
  final t = s.trim();
  return t.isEmpty ? '?' : t.substring(0, 1);
}

Future<void> _dial(String phone) async {
  final p = phone.replaceAll(' ', '');
  if (p.isEmpty) return;
  try {
    await launchUrl(Uri.parse('tel:$p'));
  } catch (_) {}
}

class AdminCustomersScreen extends StatefulWidget {
  const AdminCustomersScreen({super.key});
  @override
  State<AdminCustomersScreen> createState() => _AdminCustomersScreenState();
}

class _AdminCustomersScreenState extends State<AdminCustomersScreen> {
  bool get ar => UellowApi.instance.lang == 'ar';
  final _searchC = TextEditingController();
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({String q = ''}) async {
    setState(() => _loading = true);
    try {
      final r = await AdminApi.instance.customers(q: q);
      _rows = ((r['customers'] as List?) ?? const [])
          .map((e) => (e as Map).cast<String, dynamic>())
          .toList();
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: UellowColors.bg,
      appBar: AppBar(title: Text(ar ? 'العملاء' : 'Customers')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
          child: TextField(
            controller: _searchC,
            textInputAction: TextInputAction.search,
            onSubmitted: (v) => _load(q: v.trim()),
            decoration: InputDecoration(
              hintText: ar
                  ? 'اسم · إيميل · رقم هاتف'
                  : 'name · email · phone',
              prefixIcon: const Icon(Icons.search_rounded),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none),
            ),
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: () => _load(q: _searchC.text.trim()),
                  child: _rows.isEmpty
                      ? ListView(children: [
                          const SizedBox(height: 120),
                          Center(
                              child: Text(ar ? 'لا نتائج' : 'No results',
                                  style: const TextStyle(
                                      color: UellowColors.muted))),
                        ])
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(14, 4, 14, 20),
                          children: [for (final c in _rows) _row(c)]),
                ),
        ),
      ]),
    );
  }

  Widget _chip(String t, Color bg, Color fg) => Container(
        margin: const EdgeInsets.only(left: 5),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration:
            BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
        child: Text(t,
            style: TextStyle(
                fontSize: 9.5, fontWeight: FontWeight.w800, color: fg)),
      );

  Widget _row(Map<String, dynamic> c) {
    final credit = (c['credit'] as num?) ?? 0;
    final points = (c['points'] as num?) ?? 0;
    return InkWell(
      onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => AdminCustomerDetailScreen(
                  customerId: c['id'] as int,
                  name: (c['name'] ?? '').toString()))),
      child: Container(
        margin: const EdgeInsets.only(bottom: 9),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: Colors.white, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          Container(
              width: 42,
              height: 42,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                  color: const Color(0xFFE3F2FB),
                  borderRadius: BorderRadius.circular(12)),
              child: Text(_first((c['name'] ?? '?').toString()),
                  style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0b6fa4)))),
          const SizedBox(width: 11),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text((c['name'] ?? '').toString(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 13,
                        color: UellowColors.darkBrown)),
                const SizedBox(height: 3),
                Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text((c['phone'] ?? '').toString(),
                      style: const TextStyle(
                          fontSize: 10, color: UellowColors.muted)),
                  if (credit > 0)
                    _chip(
                        '${ar ? 'كريدت' : 'credit'} ${credit.toStringAsFixed(3)}',
                        const Color(0xFFE3F3EA),
                        const Color(0xFF15803D)),
                  if (points > 0)
                    _chip('${points.toInt()} ${ar ? 'نقطة' : 'pts'}',
                        const Color(0xFFF1E9FC), const Color(0xFF6b28d9)),
                ]),
              ])),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(_m(c['spent'] as Map?),
                style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 12.5,
                    color: UellowColors.darkBrown)),
            Text('${c['orders'] ?? 0} ${ar ? 'طلب' : 'orders'}',
                style: const TextStyle(
                    fontSize: 9.5, color: UellowColors.muted)),
          ]),
        ]),
      ),
    );
  }
}

// ─────────────────────────── Customer file ─────────────────────────────
class AdminCustomerDetailScreen extends StatefulWidget {
  final int customerId;
  final String name;
  const AdminCustomerDetailScreen(
      {super.key, required this.customerId, required this.name});
  @override
  State<AdminCustomerDetailScreen> createState() =>
      _AdminCustomerDetailScreenState();
}

class _AdminCustomerDetailScreenState extends State<AdminCustomerDetailScreen> {
  bool get ar => UellowApi.instance.lang == 'ar';
  Map<String, dynamic>? _d;
  bool _loading = true;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      _d = await AdminApi.instance.customerDetail(widget.customerId);
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: UellowColors.bg,
      appBar: AppBar(title: Text(widget.name)),
      body: _loading || _d == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(14), children: [
                _stats(),
                const SizedBox(height: 12),
                _actions(),
                const SizedBox(height: 12),
                _tabs(),
                const SizedBox(height: 10),
                if (_tab == 0) ..._orders(),
                if (_tab == 1) ..._posOrders(),
              ]),
            ),
    );
  }

  Widget _stats() {
    final s = (_d!['stats'] as Map?) ?? const {};
    return Row(children: [
      _kpi(ar ? 'الطلبات' : 'Orders', '${s['orders'] ?? 0}',
          UellowColors.darkBrown),
      const SizedBox(width: 8),
      _kpi(ar ? 'الإنفاق' : 'Spent', _m(s['spent'] as Map?),
          UellowColors.darkBrown),
      const SizedBox(width: 8),
      _kpi(ar ? 'الكريدت' : 'Credit', _m(s['credit_total'] as Map?),
          const Color(0xFF15803D)),
      const SizedBox(width: 8),
      _kpi(ar ? 'النقاط' : 'Points', '${s['points'] ?? 0}',
          const Color(0xFF7C3AED)),
    ]);
  }

  Widget _kpi(String l, String v, Color c) => Expanded(
          child: Container(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 8),
        decoration: BoxDecoration(
            color: Colors.white, borderRadius: BorderRadius.circular(13)),
        child: Column(children: [
          Text(v,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 13.5, fontWeight: FontWeight.w900, color: c)),
          const SizedBox(height: 2),
          Text(l,
              style: const TextStyle(
                  fontSize: 9.5,
                  color: UellowColors.muted,
                  fontWeight: FontWeight.w700)),
        ]),
      ));

  Widget _actions() {
    final phone = (_d!['phone'] ?? '').toString();
    return Row(children: [
      _act(Icons.call_rounded, ar ? 'اتصال' : 'Call',
          UellowColors.darkBrown, Colors.white, () => _dial(phone)),
      const SizedBox(width: 9),
      _act(Icons.account_balance_wallet_rounded, ar ? 'المحفظة' : 'Wallet',
          Colors.white, UellowColors.darkBrown, () {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                '${ar ? 'رصيد الكريدت' : 'Credit'}: ${_m(((_d!['stats'] as Map?) ?? const {})['credit_total'] as Map?)}')));
      }),
    ]);
  }

  Widget _act(IconData ic, String l, Color bg, Color fg, VoidCallback onTap) =>
      Expanded(
          child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11),
          alignment: Alignment.center,
          decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: UellowColors.border)),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(ic, size: 18, color: fg),
            const SizedBox(width: 7),
            Text(l,
                style: TextStyle(
                    fontWeight: FontWeight.w800, fontSize: 12.5, color: fg)),
          ]),
        ),
      ));

  Widget _tabs() {
    final so = ((_d!['orders'] as List?) ?? const []).length;
    final pos = ((_d!['pos_orders'] as List?) ?? const []).length;
    final labels = [
      '${ar ? 'المشتريات' : 'Purchases'} $so',
      '${ar ? 'طلبات البوس' : 'POS'} $pos',
    ];
    return Row(
        children: List.generate(2, (i) {
      final on = _tab == i;
      return Expanded(
          child: GestureDetector(
        onTap: () => setState(() => _tab = i),
        child: Container(
          margin: EdgeInsets.only(left: i == 1 ? 0 : 6),
          padding: const EdgeInsets.symmetric(vertical: 9),
          alignment: Alignment.center,
          decoration: BoxDecoration(
              color: on ? UellowColors.darkBrown : Colors.white,
              borderRadius: BorderRadius.circular(10)),
          child: Text(labels[i],
              style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: on ? Colors.white : UellowColors.muted)),
        ),
      ));
    }));
  }

  (Color, Color, String) _statusStyle(String state, String deliv) {
    if (state == 'cancel') {
      return (const Color(0xFFFBE9E7), const Color(0xFFB91C1C),
          ar ? 'ملغي' : 'Cancelled');
    }
    if (deliv == 'delivered') {
      return (const Color(0xFFE3F3EA), const Color(0xFF15803D),
          ar ? 'مُسلَّم' : 'Delivered');
    }
    if (state == 'sale' || state == 'done') {
      return (const Color(0xFFE3F2FB), const Color(0xFF0b6fa4),
          ar ? 'مؤكَّد' : 'Confirmed');
    }
    return (const Color(0xFFFBEFD6), const Color(0xFFA9680A),
        ar ? 'مسودة' : 'Draft');
  }

  List<Widget> _orders() {
    final orders = ((_d!['orders'] as List?) ?? const [])
        .map((e) => (e as Map).cast<String, dynamic>());
    return [
      for (final o in orders)
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
              color: Colors.white, borderRadius: BorderRadius.circular(12)),
          child: Builder(builder: (_) {
            final st = _statusStyle((o['state'] ?? '').toString(),
                (o['delivery_status'] ?? '').toString());
            return Row(children: [
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text((o['name'] ?? '').toString(),
                        style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 12.5,
                            color: UellowColors.darkBrown)),
                    Text(
                        '${o['date'] ?? ''} · ${o['lines'] ?? 0} ${ar ? 'منتج' : 'items'}',
                        style: const TextStyle(
                            fontSize: 10, color: UellowColors.muted)),
                  ])),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                        color: st.$1,
                        borderRadius: BorderRadius.circular(999)),
                    child: Text(st.$3,
                        style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            color: st.$2))),
                const SizedBox(height: 3),
                Text(_m(o['total'] as Map?),
                    style: const TextStyle(
                        fontWeight: FontWeight.w900, fontSize: 12.5)),
              ]),
            ]);
          }),
        ),
      if (orders.isEmpty)
        Padding(
            padding: const EdgeInsets.all(24),
            child: Center(
                child: Text(ar ? 'لا مشتريات' : 'No purchases',
                    style: const TextStyle(color: UellowColors.muted)))),
    ];
  }

  List<Widget> _posOrders() {
    final pos = ((_d!['pos_orders'] as List?) ?? const [])
        .map((e) => (e as Map).cast<String, dynamic>());
    return [
      for (final o in pos)
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
              color: Colors.white, borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            const Icon(Icons.point_of_sale_rounded,
                size: 20, color: Color(0xFF0891B2)),
            const SizedBox(width: 10),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text((o['name'] ?? '').toString(),
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 12)),
                  Text('${o['date'] ?? ''} · ${o['state'] ?? ''}',
                      style: const TextStyle(
                          fontSize: 10, color: UellowColors.muted)),
                ])),
            Text(_m(o['total'] as Map?),
                style: const TextStyle(
                    fontWeight: FontWeight.w900, fontSize: 12.5)),
          ]),
        ),
      if (pos.isEmpty)
        Padding(
            padding: const EdgeInsets.all(24),
            child: Center(
                child: Text(ar ? 'لا طلبات بوس' : 'No POS orders',
                    style: const TextStyle(color: UellowColors.muted)))),
    ];
  }
}
