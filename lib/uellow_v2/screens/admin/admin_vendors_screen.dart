// AdminVendorsScreen — #9 vendor payables console.
// Receivables summary + vendor list (debtors first) + vendor file
// (purchased/paid/remaining, bills with pay, PO history, payments).
import 'package:flutter/material.dart';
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

class AdminVendorsScreen extends StatefulWidget {
  const AdminVendorsScreen({super.key});
  @override
  State<AdminVendorsScreen> createState() => _AdminVendorsScreenState();
}

class _AdminVendorsScreenState extends State<AdminVendorsScreen> {
  bool get ar => UellowApi.instance.lang == 'ar';
  final _searchC = TextEditingController();
  Map<String, dynamic>? _summary;
  List<Map<String, dynamic>> _vendors = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({String q = ''}) async {
    setState(() => _loading = true);
    try {
      final s = await AdminApi.instance.vendorsSummary();
      final v = await AdminApi.instance.vendors(q: q);
      _summary = s;
      _vendors = ((v['vendors'] as List?) ?? const [])
          .map((e) => (e as Map).cast<String, dynamic>())
          .toList();
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: UellowColors.bg,
      appBar: AppBar(title: Text(ar ? 'التجار' : 'Vendors')),
      body: RefreshIndicator(
        onRefresh: () => _load(q: _searchC.text.trim()),
        child: ListView(padding: const EdgeInsets.all(14), children: [
          if (_summary != null) _hero(),
          _searchBar(),
          const SizedBox(height: 10),
          if (_loading)
            const Padding(
                padding: EdgeInsets.all(28),
                child: Center(child: CircularProgressIndicator())),
          if (!_loading)
            for (final v in _vendors) _vendorRow(v),
          if (!_loading && _vendors.isEmpty)
            Padding(
                padding: const EdgeInsets.all(30),
                child: Center(
                    child: Text(ar ? 'لا نتائج' : 'No results',
                        style: const TextStyle(color: UellowColors.muted)))),
        ]),
      ),
    );
  }

  Widget _hero() {
    final debt = _summary!['debtor_count'] ?? 0;
    final bills = _summary!['open_bills'] ?? 0;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: const LinearGradient(
            colors: [Color(0xFFB91C1C), Color(0xFFE25822)],
            begin: Alignment.topRight,
            end: Alignment.bottomLeft),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(ar ? 'إجمالي المديونيات للموردين' : 'Total owed to suppliers',
            style: const TextStyle(
                color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(_m(_summary!['total_due'] as Map?),
            style: const TextStyle(
                color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900)),
        const SizedBox(height: 10),
        Row(children: [
          _heroChip(ar ? 'تجار مدينون' : 'Debtors', '$debt'),
          const SizedBox(width: 8),
          _heroChip(ar ? 'فواتير مستحقّة' : 'Open bills', '$bills'),
        ]),
      ]),
    );
  }

  Widget _heroChip(String l, String v) => Expanded(
      child: Container(
    padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 10),
    decoration: BoxDecoration(
        color: Colors.white24, borderRadius: BorderRadius.circular(10)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(l,
          style: const TextStyle(
              color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
      Text(v,
          style: const TextStyle(
              color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900)),
    ]),
  ));

  Widget _searchBar() => TextField(
        controller: _searchC,
        textInputAction: TextInputAction.search,
        onSubmitted: (v) => _load(q: v.trim()),
        decoration: InputDecoration(
          hintText: ar ? 'ابحث عن مورّد' : 'Search vendor',
          prefixIcon: const Icon(Icons.search_rounded),
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none),
        ),
      );

  Widget _vendorRow(Map<String, dynamic> v) {
    final residual = (v['residual'] as num?) ?? 0;
    final owes = residual > 0;
    const red = Color(0xFFB91C1C);
    const green = Color(0xFF15803D);
    return InkWell(
      onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => AdminVendorDetailScreen(
                  vendorId: v['id'] as int,
                  name: (v['name'] ?? '').toString()))),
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
                  color: owes ? const Color(0xFFFBE9E7) : const Color(0xFFE3F3EA),
                  borderRadius: BorderRadius.circular(12)),
              child: Text(_first((v['name'] ?? '?').toString()),
                  style: TextStyle(
                      fontWeight: FontWeight.w900,
                      color: owes ? red : green))),
          const SizedBox(width: 11),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text((v['name'] ?? '').toString(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 13,
                        color: UellowColors.darkBrown)),
                const SizedBox(height: 2),
                Text(
                    owes
                        ? '${v['open_bills']} ${ar ? 'فاتورة مستحقّة' : 'open bills'}'
                        : (ar ? 'مسدّد بالكامل' : 'settled'),
                    style: TextStyle(
                        fontSize: 10.5,
                        color: owes ? red : green,
                        fontWeight: FontWeight.w700)),
              ])),
          Text(_m(v['residual_money'] as Map?),
              style: TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 13.5,
                  color: owes ? red : green)),
          const Icon(Icons.chevron_left_rounded, color: UellowColors.muted),
        ]),
      ),
    );
  }
}

// ─────────────────────────── Vendor file ───────────────────────────────
class AdminVendorDetailScreen extends StatefulWidget {
  final int vendorId;
  final String name;
  const AdminVendorDetailScreen(
      {super.key, required this.vendorId, required this.name});
  @override
  State<AdminVendorDetailScreen> createState() =>
      _AdminVendorDetailScreenState();
}

class _AdminVendorDetailScreenState extends State<AdminVendorDetailScreen> {
  bool get ar => UellowApi.instance.lang == 'ar';
  Map<String, dynamic>? _d;
  bool _loading = true;
  int _tab = 0;
  final Set<int> _paying = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      _d = await AdminApi.instance.vendorDetail(widget.vendorId);
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  void _snack(String m, {bool bad = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(m),
        backgroundColor: bad ? UellowColors.danger : const Color(0xFF15803D)));
  }

  Future<void> _payBill(Map<String, dynamic> b) async {
    final id = b['id'] as int;
    final go = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: Text(ar ? 'دفع الفاتورة؟' : 'Pay bill?'),
              content: Text(ar
                  ? 'سيُسجَّل دفع ${_m(b['residual'] as Map?)} للفاتورة ${b['name']}.'
                  : 'Register ${_m(b['residual'] as Map?)} payment for ${b['name']}.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: Text(ar ? 'إلغاء' : 'Cancel')),
                TextButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: Text(ar ? 'دفع' : 'Pay')),
              ],
            ));
    if (go != true) return;
    setState(() => _paying.add(id));
    try {
      await AdminApi.instance.vendorPayBill(id);
      _snack(ar ? 'تم تسجيل الدفع ✓' : 'Payment registered ✓');
      await _load();
    } catch (e) {
      _snack(
          (ar ? 'تعذّر الدفع: ' : 'Payment failed: ') +
              e.toString().replaceFirst('Exception: ', ''),
          bad: true);
    } finally {
      if (mounted) setState(() => _paying.remove(id));
    }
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
                _totals(),
                const SizedBox(height: 12),
                _tabs(),
                const SizedBox(height: 10),
                if (_tab == 0) ..._bills(),
                if (_tab == 1) ..._pos(),
                if (_tab == 2) ..._payments(),
              ]),
            ),
    );
  }

  Widget _totals() {
    final t = (_d!['totals'] as Map?) ?? const {};
    return Column(children: [
      Row(children: [
        _tile(ar ? 'المشتريات' : 'Purchased', _m(t['purchased'] as Map?),
            UellowColors.darkBrown),
        const SizedBox(width: 9),
        _tile(ar ? 'المدفوع' : 'Paid', _m(t['paid'] as Map?),
            const Color(0xFF15803D)),
      ]),
      const SizedBox(height: 9),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            gradient: const LinearGradient(
                colors: [Color(0xFFB91C1C), Color(0xFFE25822)])),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(ar ? 'المتبقّي (مديونية)' : 'Remaining (owed)',
              style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800)),
          Text(_m(t['remaining'] as Map?),
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w900)),
        ]),
      ),
    ]);
  }

  Widget _tile(String l, String v, Color c) => Expanded(
          child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: Colors.white, borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(v,
              style: TextStyle(
                  fontSize: 15, fontWeight: FontWeight.w900, color: c)),
          const SizedBox(height: 1),
          Text(l,
              style: const TextStyle(
                  fontSize: 10.5,
                  color: UellowColors.muted,
                  fontWeight: FontWeight.w700)),
        ]),
      ));

  Widget _tabs() {
    final bills = ((_d!['bills'] as List?) ?? const []).length;
    final pos = ((_d!['purchase_orders'] as List?) ?? const []).length;
    final pays = ((_d!['payments'] as List?) ?? const []).length;
    final labels = [
      '${ar ? 'الفواتير' : 'Bills'} $bills',
      '${ar ? 'أوامر الشراء' : 'POs'} $pos',
      '${ar ? 'المدفوعات' : 'Payments'} $pays',
    ];
    return Row(
        children: List.generate(3, (i) {
      final on = _tab == i;
      return Expanded(
          child: GestureDetector(
        onTap: () => setState(() => _tab = i),
        child: Container(
          margin: EdgeInsets.only(left: i == 2 ? 0 : 6),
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

  List<Widget> _bills() {
    final bills = ((_d!['bills'] as List?) ?? const [])
        .map((e) => (e as Map).cast<String, dynamic>());
    return [
      for (final b in bills)
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
              color: Colors.white, borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text((b['name'] ?? '').toString(),
                      style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 12.5,
                          color: UellowColors.darkBrown)),
                  const SizedBox(height: 2),
                  Text(
                      '${ar ? 'استحقاق' : 'Due'} ${b['due'] ?? '-'} · ${_payLabel(b['payment_state'])}',
                      style: const TextStyle(
                          fontSize: 10, color: UellowColors.muted)),
                ])),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(_m(b['residual'] as Map?),
                  style: TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 13,
                      color: (b['can_pay'] == true)
                          ? const Color(0xFFB91C1C)
                          : const Color(0xFF15803D))),
              if (b['can_pay'] == true) ...[
                const SizedBox(height: 4),
                _paying.contains(b['id'])
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : GestureDetector(
                        onTap: () => _payBill(b),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 5),
                          decoration: BoxDecoration(
                              color: const Color(0xFF15803D),
                              borderRadius: BorderRadius.circular(8)),
                          child: Text(ar ? 'دفع' : 'Pay',
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 11)),
                        )),
              ],
            ]),
          ]),
        ),
    ];
  }

  String _payLabel(dynamic s) {
    switch (s) {
      case 'paid':
        return ar ? 'مدفوعة' : 'paid';
      case 'partial':
        return ar ? 'جزئية' : 'partial';
      case 'not_paid':
        return ar ? 'غير مدفوعة' : 'unpaid';
      default:
        return (s ?? '').toString();
    }
  }

  List<Widget> _pos() {
    final pos = ((_d!['purchase_orders'] as List?) ?? const [])
        .map((e) => (e as Map).cast<String, dynamic>());
    return [
      for (final p in pos)
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
              color: Colors.white, borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text((p['name'] ?? '').toString(),
                      style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 12.5,
                          color: UellowColors.darkBrown)),
                  Text('${p['date'] ?? ''} · ${p['state'] ?? ''}',
                      style: const TextStyle(
                          fontSize: 10, color: UellowColors.muted)),
                ])),
            Text(_m(p['total'] as Map?),
                style: const TextStyle(
                    fontWeight: FontWeight.w900, fontSize: 13)),
          ]),
        ),
    ];
  }

  List<Widget> _payments() {
    final pays = ((_d!['payments'] as List?) ?? const [])
        .map((e) => (e as Map).cast<String, dynamic>());
    return [
      for (final p in pays)
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
              color: Colors.white, borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            const Icon(Icons.payments_rounded,
                size: 20, color: Color(0xFF15803D)),
            const SizedBox(width: 10),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text((p['name'] ?? '').toString(),
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 12)),
                  Text('${p['date'] ?? ''} · ${p['journal'] ?? ''}',
                      style: const TextStyle(
                          fontSize: 10, color: UellowColors.muted)),
                ])),
            Text(_m(p['amount'] as Map?),
                style: const TextStyle(
                    fontWeight: FontWeight.w900, fontSize: 13)),
          ]),
        ),
    ];
  }
}
