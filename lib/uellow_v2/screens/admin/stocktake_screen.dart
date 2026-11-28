// StockTakeScreen — admin/staff fast physical inventory (جرد), per-color.
// Pick scope → scan/search → a product CARD with per-color qty → results →
// confirm (applies + optionally zeroes uncounted-in-scope). Variant-level.
import 'package:flutter/material.dart';
import '../../../api/uellow_api.dart';
import '../../services/admin_mode.dart';
import '../../theme/uellow_theme.dart';
import '../barcode_scan_screen.dart';

String _pname(Map p, bool ar) {
  final n = p['name'];
  if (n is Map) {
    return ((ar ? n['ar'] : n['en']) ?? n['en'] ?? n['ar'] ?? '').toString();
  }
  return (n ?? '').toString();
}

String _vcolor(Map v, bool ar) {
  final attrs = (v['attributes'] as List?) ?? const [];
  final parts = <String>[];
  for (final a in attrs) {
    final vn = (a as Map)['value_name'];
    final s = (vn is Map ? ((ar ? vn['ar'] : vn['en']) ?? vn['en']) : vn)
        ?.toString();
    if (s != null && s.isNotEmpty) parts.add(s);
  }
  return parts.join(' · ');
}

class _V {
  _V(this.vid, this.tid, this.name, this.color, this.image, this.qty);
  final int vid;
  final int tid;
  final String name;
  final String color;
  final String image;
  int qty;
}

class StockTakeScreen extends StatefulWidget {
  const StockTakeScreen({super.key});
  @override
  State<StockTakeScreen> createState() => _StockTakeScreenState();
}

class _StockTakeScreenState extends State<StockTakeScreen> {
  int _step = 0; // 0 scope · 1 counting · 2 results
  String _scopeType = 'category';
  int _scopeId = 0;
  List<Map<String, dynamic>> _cats = [];
  final Map<int, _V> _counts = {}; // keyed by variant id
  bool _busy = false;
  bool _zeroRest = true;
  int _willZero = -1;
  final _searchCtrl = TextEditingController();
  List<Map<String, dynamic>> _results = [];

  bool get ar => UellowApi.instance.lang == 'ar';

  @override
  void initState() {
    super.initState();
    _loadCats();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCats() async {
    try {
      final r = await UellowApi.instance
          .getRaw('/api/mobile/v2/admin/categories', auth: true);
      final list = ((r['data'] as Map?)?['categories'] as List?) ?? const [];
      if (mounted) {
        setState(() => _cats =
            list.map((e) => (e as Map).cast<String, dynamic>()).toList());
      }
    } catch (_) {}
  }

  void _snack(String m, {bool bad = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(m),
        backgroundColor: bad ? UellowColors.danger : const Color(0xFF15803D)));
  }

  Future<List<Map<String, dynamic>>> _fetchVariants(int tid) async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/products/$tid/variants', auth: true);
    final list = ((r['data'] as Map?)?['variants'] as List?) ?? const [];
    return list.map((e) => (e as Map).cast<String, dynamic>()).toList();
  }

  // open the per-color card for a product (template)
  Future<void> _openProduct(int tid, String name, String image,
      {String? scannedBarcode}) async {
    List<Map<String, dynamic>> vars;
    setState(() => _busy = true);
    try {
      vars = await _fetchVariants(tid);
    } catch (_) {
      vars = [];
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (vars.isEmpty) {
      _snack(ar ? 'لا توجد متغيّرات' : 'No variants', bad: true);
      return;
    }
    // fast path: a scanned variant barcode → +1 that color directly
    if (scannedBarcode != null && scannedBarcode.isNotEmpty) {
      final hit = vars.firstWhere(
          (v) => (v['barcode'] ?? '').toString() == scannedBarcode,
          orElse: () => {});
      if (hit.isNotEmpty) {
        final vid = (hit['id'] as num).toInt();
        setState(() {
          final cur = _counts[vid];
          _counts[vid] = _V(vid, tid, name, _vcolor(hit, ar),
              (hit['image'] ?? image).toString(), (cur?.qty ?? 0) + 1);
        });
        _snack(ar ? 'تمت +١' : 'Added +1');
        return;
      }
    }
    // show the product card with per-color steppers
    final initial = <int, int>{
      for (final v in vars)
        (v['id'] as num).toInt(): _counts[(v['id'] as num).toInt()]?.qty ?? 0
    };
    final result = await Navigator.push<Map<int, int>>(
        context,
        MaterialPageRoute(
            builder: (_) => _ProductCountScreen(
                name: name, image: image, variants: vars, initial: initial)));
    if (result == null) return;
    setState(() {
      for (final v in vars) {
        final vid = (v['id'] as num).toInt();
        final q = result[vid] ?? 0;
        if (q <= 0) {
          _counts.remove(vid);
        } else {
          _counts[vid] = _V(vid, tid, name, _vcolor(v, ar),
              (v['image'] ?? image).toString(), q);
        }
      }
    });
  }

  Future<void> _scan() async {
    final code = await Navigator.push<String>(context,
        MaterialPageRoute(builder: (_) => const BarcodeScanScreen(returnRaw: true)));
    if (code == null || code.isEmpty) return;
    setState(() => _busy = true);
    try {
      final r = await UellowApi.instance.getRaw(
          '/api/mobile/v2/search/barcode',
          query: {'barcode': code}, auth: true);
      final d = (r['data'] as Map?) ?? const {};
      final prod = (d['product'] as Map?) ?? (d['id'] != null ? d : null);
      if (prod == null) {
        _snack(ar ? 'باركود غير معروف' : 'Unknown barcode', bad: true);
      } else {
        final tid = (prod['id'] as num).toInt();
        await _openProduct(tid, _pname(prod, ar),
            (prod['image'] ?? '').toString(), scannedBarcode: code);
      }
    } catch (_) {
      _snack(ar ? 'فشل البحث' : 'Lookup failed', bad: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _search(String term) async {
    if (term.trim().isEmpty) {
      setState(() => _results = []);
      return;
    }
    try {
      final r = await UellowApi.instance.getRaw('/api/mobile/v2/search',
          query: {'q': term, 'per_page': '20'}, auth: true);
      final list = ((r['data'] as Map?)?['products'] as List?) ?? const [];
      if (mounted) {
        setState(() => _results =
            list.map((e) => (e as Map).cast<String, dynamic>()).toList());
      }
    } catch (_) {}
  }

  Future<void> _goResults() async {
    setState(() {
      _busy = true;
      _step = 2;
      _willZero = -1;
    });
    try {
      final r = await UellowApi.instance.getRaw(
          '/api/mobile/v2/admin/stocktake/scope-count',
          query: {'scope_type': _scopeType, 'scope_id': '$_scopeId'},
          auth: true);
      final d = (r['data'] as Map?) ?? const {};
      if (mounted) {
        setState(() => _willZero =
            (d['with_stock'] is num) ? (d['with_stock'] as num).toInt() : 0);
      }
    } catch (_) {
      if (mounted) setState(() => _willZero = 0);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply() async {
    setState(() => _busy = true);
    try {
      final r = await UellowApi.instance.postRaw(
          '/api/mobile/v2/admin/stocktake/apply',
          body: {
            'scope_type': _scopeType,
            'scope_id': _scopeId,
            'zero_rest': _zeroRest,
            'counts': _counts.values
                .map((c) => {'vid': c.vid, 'qty': c.qty})
                .toList(),
          },
          auth: true);
      final ok = r['success'] == true || r['data'] != null;
      if (ok) {
        _snack(ar ? 'تم تسجيل الجرد ✓' : 'Stock-take recorded ✓');
        if (mounted) Navigator.pop(context);
      } else {
        _snack(ar ? 'تعذّر تطبيق الجرد' : 'Apply failed', bad: true);
      }
    } catch (_) {
      _snack(ar ? 'تعذّر تطبيق الجرد' : 'Apply failed', bad: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // group counted variants by product (tid)
  Map<int, List<_V>> get _byProduct {
    final m = <int, List<_V>>{};
    for (final v in _counts.values) {
      (m[v.tid] ??= []).add(v);
    }
    return m;
  }

  @override
  Widget build(BuildContext context) {
    final title = _step == 0
        ? (ar ? 'جرد جديد' : 'New stock-take')
        : _step == 1
            ? (ar ? 'العدّ' : 'Counting')
            : (ar ? 'النتائج والتأكيد' : 'Results & confirm');
    return Scaffold(
      backgroundColor: UellowColors.bg,
      appBar: AppBar(
        title: Text('📋 $title'),
        leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () {
              if (_step == 0) {
                Navigator.pop(context);
              } else {
                setState(() => _step -= 1);
              }
            }),
        actions: [
          if (_step == 0)
            ValueListenableBuilder<bool>(
              valueListenable: AdminMode.isAdmin,
              builder: (_, isAdmin, __) => !isAdmin
                  ? const SizedBox.shrink()
                  : IconButton(
                      icon: const Icon(Icons.manage_accounts_outlined),
                      tooltip: ar ? 'صلاحيات الجرد' : 'Access',
                      onPressed: () => Navigator.push(context,
                          MaterialPageRoute(
                              builder: (_) => const StockTakeGrantScreen())),
                    ),
            ),
        ],
      ),
      body: _step == 0
          ? _scopeView()
          : _step == 1
              ? _countView()
              : _resultsView(),
    );
  }

  Widget _scopeView() {
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(ar ? 'نطاق الجرد' : 'Stock-take scope',
          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
      Text(
          ar
              ? 'كل لون في النطاق لم تجرده سيُصفَّر عند التأكيد.'
              : "Any variant in scope you don't count gets zeroed on confirm.",
          style: const TextStyle(fontSize: 12, color: UellowColors.muted)),
      const SizedBox(height: 14),
      _scopeOpt('category', ar ? 'قسم / فئة' : 'Category',
          ar ? 'الأأمن' : 'safest'),
      if (_scopeType == 'category')
        Padding(
          padding: const EdgeInsets.only(right: 28, left: 4, bottom: 8),
          child: DropdownButtonFormField<int>(
            value: _scopeId == 0 ? null : _scopeId,
            isExpanded: true,
            decoration: InputDecoration(
                border: const OutlineInputBorder(),
                hintText: ar ? 'اختر القسم' : 'Pick a category'),
            items: _cats
                .map((c) => DropdownMenuItem<int>(
                    value: (c['id'] as num).toInt(),
                    child: Text((c['name'] ?? '').toString(),
                        overflow: TextOverflow.ellipsis)))
                .toList(),
            onChanged: (v) => setState(() => _scopeId = v ?? 0),
          ),
        ),
      _scopeOpt('all', ar ? 'المتجر كامل ⚠️' : 'Whole store ⚠️',
          ar ? 'خطير' : 'risky'),
      const SizedBox(height: 18),
      ElevatedButton(
        style: ElevatedButton.styleFrom(
            backgroundColor: UellowColors.darkBrown,
            padding: const EdgeInsets.symmetric(vertical: 15)),
        onPressed: () {
          if (_scopeType == 'category' && _scopeId == 0) {
            _snack(ar ? 'اختر القسم أولاً' : 'Pick a category first', bad: true);
            return;
          }
          setState(() => _step = 1);
        },
        child: Text(ar ? 'ابدأ الجرد ←' : 'Start ←',
            style: const TextStyle(
                color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15)),
      ),
    ]);
  }

  Widget _scopeOpt(String val, String label, String hint) {
    final sel = _scopeType == val;
    final warn = val == 'all';
    return InkWell(
      onTap: () => setState(() => _scopeType = val),
      child: Container(
        margin: const EdgeInsets.only(bottom: 9),
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: sel
              ? (warn ? const Color(0xFFFDECEC) : const Color(0xFFF8F4EC))
              : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: sel
                  ? (warn ? UellowColors.danger : UellowColors.darkBrown)
                  : const Color(0xFFE5E5E5)),
        ),
        child: Row(children: [
          Icon(sel ? Icons.radio_button_checked : Icons.radio_button_off,
              color: sel
                  ? (warn ? UellowColors.danger : UellowColors.darkBrown)
                  : UellowColors.muted,
              size: 20),
          const SizedBox(width: 10),
          Expanded(
              child: Text(label,
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, fontSize: 13.5))),
          Text(hint,
              style: const TextStyle(fontSize: 10.5, color: UellowColors.muted)),
        ]),
      ),
    );
  }

  Widget _countView() {
    final groups = _byProduct;
    final totalUnits = _counts.values.fold<int>(0, (a, c) => a + c.qty);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
        child: Column(children: [
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                  backgroundColor: UellowColors.darkBrown,
                  padding: const EdgeInsets.symmetric(vertical: 14)),
              icon: const Icon(Icons.qr_code_scanner, color: Colors.white),
              onPressed: _busy ? null : _scan,
              label: Text(ar ? 'امسح الباركود' : 'Scan barcode',
                  style: const TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w800)),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _searchCtrl,
            onChanged: _search,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: ar ? 'أو ابحث بالاسم…' : 'Or search by name…',
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ]),
      ),
      if (_results.isNotEmpty)
        SizedBox(
          height: 140,
          child: ListView(
            children: _results
                .map((p) => ListTile(
                      dense: true,
                      leading: const Icon(Icons.add_circle_outline,
                          color: UellowColors.darkBrown),
                      title: Text(_pname(p, ar),
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      onTap: () {
                        _searchCtrl.clear();
                        setState(() => _results = []);
                        _openProduct((p['id'] as num).toInt(), _pname(p, ar),
                            (p['image'] ?? '').toString());
                      },
                    ))
                .toList(),
          ),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
        child: Row(children: [
          Text(ar ? 'المجرود' : 'Counted',
              style: const TextStyle(
                  fontWeight: FontWeight.w800, color: UellowColors.muted,
                  fontSize: 12)),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
                color: const Color(0xFFEAFAF1),
                borderRadius: BorderRadius.circular(999)),
            child: Text(
                ar
                    ? '${groups.length} منتج · $totalUnits قطعة'
                    : '${groups.length} products · $totalUnits units',
                style: const TextStyle(
                    color: Color(0xFF15803D),
                    fontWeight: FontWeight.w800, fontSize: 11)),
          ),
        ]),
      ),
      Expanded(
        child: groups.isEmpty
            ? Center(
                child: Text(ar ? 'امسح أو ابحث لتبدأ' : 'Scan or search to start',
                    style: const TextStyle(color: UellowColors.muted)))
            : ListView(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 90),
                children: groups.entries
                    .map((e) => _productCard(e.value))
                    .toList(),
              ),
      ),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF15803D),
                padding: const EdgeInsets.symmetric(vertical: 15)),
            onPressed: _counts.isEmpty ? null : _goResults,
            child: Text(ar ? 'النتائج والتأكيد ←' : 'Results & confirm ←',
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15)),
          ),
        ),
      ),
    ]);
  }

  Widget _productCard(List<_V> variants) {
    final first = variants.first;
    final total = variants.fold<int>(0, (a, v) => a + v.qty);
    return InkWell(
      onTap: () => _openProduct(first.tid, first.name, first.image),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: Colors.white, borderRadius: BorderRadius.circular(14)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: first.image.isNotEmpty
                ? Image.network(first.image,
                    width: 52, height: 52, fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => _imgFallback())
                : _imgFallback(),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(first.name,
                  maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, fontSize: 13)),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 5, children: [
                for (final v in variants)
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                        color: const Color(0xFFF3EFE4),
                        borderRadius: BorderRadius.circular(8)),
                    child: Text(
                        '${v.color.isEmpty ? (ar ? 'افتراضي' : 'default') : v.color}: ${v.qty}',
                        style: const TextStyle(
                            fontSize: 11, fontWeight: FontWeight.w700,
                            color: Color(0xFF6B5A37))),
                  ),
              ]),
            ]),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
                color: const Color(0xFFEAFAF1),
                borderRadius: BorderRadius.circular(9)),
            child: Text('$total',
                style: const TextStyle(
                    color: Color(0xFF15803D),
                    fontWeight: FontWeight.w900, fontSize: 15)),
          ),
        ]),
      ),
    );
  }

  Widget _imgFallback() => Container(
      width: 52, height: 52, color: const Color(0xFFF3EFE4),
      child: const Icon(Icons.inventory_2_outlined,
          color: UellowColors.muted, size: 24));

  Widget _resultsView() {
    final groups = _byProduct;
    return Column(children: [
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
          children: groups.values.map((v) => _productCard(v)).toList(),
        ),
      ),
      Container(
        margin: const EdgeInsets.fromLTRB(14, 0, 14, 0),
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
            color: const Color(0xFFFDECEC),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: const Color(0xFFf4b4b0))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(ar ? '⚠️ قبل التأكيد' : '⚠️ Before confirming',
              style: const TextStyle(
                  fontWeight: FontWeight.w900, color: UellowColors.danger)),
          const SizedBox(height: 6),
          Text(
              ar
                  ? '${_counts.length} لون تتحدّث كمياته.'
                  : '${_counts.length} variants will be updated.',
              style: const TextStyle(fontSize: 12)),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _zeroRest,
            activeColor: UellowColors.danger,
            onChanged: (v) => setState(() => _zeroRest = v),
            title: Text(
                ar ? 'صفّر غير المجرود في النطاق' : 'Zero uncounted in scope',
                style:
                    const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
            subtitle: _zeroRest && _willZero >= 0
                ? Text(
                    ar
                        ? 'سيُصفَّر $_willZero لون غير مجرود'
                        : '$_willZero stocked variants will be zeroed',
                    style: const TextStyle(
                        fontSize: 11, color: UellowColors.danger,
                        fontWeight: FontWeight.w700))
                : Text(ar ? 'حدّث الكميات فقط' : 'Update quantities only',
                    style:
                        const TextStyle(fontSize: 11, color: UellowColors.muted)),
          ),
        ]),
      ),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF15803D),
                padding: const EdgeInsets.symmetric(vertical: 15)),
            onPressed: _busy ? null : _apply,
            child: _busy
                ? const SizedBox(
                    width: 20, height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : Text(ar ? 'أكّد الجرد وسجّله' : 'Confirm & record',
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w900,
                        fontSize: 15)),
          ),
        ),
      ),
    ]);
  }
}

// ── product card with per-color qty steppers ──────────────────────────
class _ProductCountScreen extends StatefulWidget {
  const _ProductCountScreen(
      {required this.name,
      required this.image,
      required this.variants,
      required this.initial});
  final String name;
  final String image;
  final List<Map<String, dynamic>> variants;
  final Map<int, int> initial;
  @override
  State<_ProductCountScreen> createState() => _ProductCountScreenState();
}

class _ProductCountScreenState extends State<_ProductCountScreen> {
  late final Map<int, int> _q = Map<int, int>.from(widget.initial);

  @override
  Widget build(BuildContext context) {
    final ar = UellowApi.instance.lang == 'ar';
    return Scaffold(
      backgroundColor: UellowColors.bg,
      appBar: AppBar(title: Text(ar ? 'الكمية حسب اللون' : 'Qty by color')),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: widget.image.isNotEmpty
                        ? Image.network(widget.image,
                            width: 72, height: 72, fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => _fb())
                        : _fb(),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                      child: Text(widget.name,
                          maxLines: 3, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontWeight: FontWeight.w800, fontSize: 15))),
                ]),
                const SizedBox(height: 18),
                for (final v in widget.variants) _row(v, ar),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF15803D),
                      padding: const EdgeInsets.symmetric(vertical: 15)),
                  onPressed: () => Navigator.pop(context, _q),
                  child: Text(ar ? 'تم ✓' : 'Done ✓',
                      style: const TextStyle(
                          color: Colors.white, fontWeight: FontWeight.w900,
                          fontSize: 16)),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _fb() => Container(
      width: 72, height: 72, color: const Color(0xFFF3EFE4),
      child: const Icon(Icons.inventory_2_outlined,
          color: UellowColors.muted, size: 30));

  Widget _row(Map<String, dynamic> v, bool ar) {
    final vid = (v['id'] as num).toInt();
    final color = _vcolor(v, ar);
    final stock = v['qty_available'];
    final qty = _q[vid] ?? 0;
    final ctrl = TextEditingController(text: '$qty');
    ctrl.selection =
        TextSelection.collapsed(offset: ctrl.text.length);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
          color: Colors.white, borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFECECEC))),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(color.isEmpty ? (ar ? 'افتراضي' : 'Default') : color,
                style: const TextStyle(
                    fontWeight: FontWeight.w800, fontSize: 13.5)),
            if (stock != null)
              Text(ar ? 'بالنظام: $stock' : 'System: $stock',
                  style: const TextStyle(
                      fontSize: 10.5, color: UellowColors.muted)),
          ]),
        ),
        _step('−', () => setState(() => _q[vid] = (qty - 1).clamp(0, 999999))),
        SizedBox(
          width: 52,
          child: TextField(
            controller: ctrl,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 20, fontWeight: FontWeight.w900,
                color: UellowColors.darkBrown),
            decoration: const InputDecoration(
                border: InputBorder.none, isDense: true),
            onChanged: (s) => _q[vid] = int.tryParse(s.trim()) ?? 0,
          ),
        ),
        _step('+', () => setState(() => _q[vid] = qty + 1), primary: true),
      ]),
    );
  }

  Widget _step(String s, VoidCallback onTap, {bool primary = false}) =>
      InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: 42, height: 42,
          decoration: BoxDecoration(
            color: primary ? const Color(0xFF15803D) : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: primary
                    ? const Color(0xFF15803D)
                    : const Color(0xFFE5E5E5),
                width: 1.4),
          ),
          child: Center(
              child: Text(s,
                  style: TextStyle(
                      fontSize: 22, fontWeight: FontWeight.w900,
                      color: primary ? Colors.white : UellowColors.darkBrown))),
        ),
      );
}

// ── admin: grant stock-take access — search by email/name + toggle ────
class StockTakeGrantScreen extends StatefulWidget {
  const StockTakeGrantScreen({super.key});
  @override
  State<StockTakeGrantScreen> createState() => _StockTakeGrantScreenState();
}

class _StockTakeGrantScreenState extends State<StockTakeGrantScreen> {
  final _q = TextEditingController();
  List<Map<String, dynamic>> _users = [];
  bool _loading = false;
  final Set<int> _busy = {};
  bool get ar => UellowApi.instance.lang == 'ar';

  @override
  void initState() {
    super.initState();
    _search('');
  }

  Future<void> _search(String q) async {
    setState(() => _loading = true);
    try {
      final r = await AdminApi.instance.stocktakeUsers(q);
      final list = ((r['data'] as Map?)?['users'] as List?) ?? const [];
      if (mounted) {
        setState(() => _users =
            list.map((e) => (e as Map).cast<String, dynamic>()).toList());
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _snack(String m, {bool bad = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(m),
        backgroundColor: bad ? UellowColors.danger : const Color(0xFF15803D)));
  }

  Future<void> _toggle(int pid, bool allow) async {
    setState(() => _busy.add(pid));
    try {
      await AdminApi.instance.stocktakeGrantById(pid, allow);
      setState(() {
        final i = _users.indexWhere((u) => (u['id'] as num).toInt() == pid);
        if (i >= 0) _users[i]['can_stocktake'] = allow;
      });
      _snack(allow
          ? (ar ? 'تم المنح ✓' : 'Granted ✓')
          : (ar ? 'تم السحب' : 'Revoked'));
    } catch (_) {
      _snack(ar ? 'تعذّر' : 'Failed', bad: true);
    } finally {
      if (mounted) setState(() => _busy.remove(pid));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: UellowColors.bg,
      appBar: AppBar(title: Text(ar ? 'صلاحيات الجرد' : 'Stock-take access')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: TextField(
            controller: _q,
            onChanged: _search,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText:
                  ar ? 'ابحث بالإيميل أو الاسم…' : 'Search by email or name…',
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
                ar
                    ? 'امنح أي مستخدم (حتى بورتال) صلاحية الجرد + الباركود.'
                    : 'Grant any user (even portal) stock-take + barcode.',
                style:
                    const TextStyle(fontSize: 11.5, color: UellowColors.muted)),
          ),
        ),
        if (_loading) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: _users.isEmpty
              ? Center(
                  child: Text(ar ? 'لا نتائج' : 'No users',
                      style: const TextStyle(color: UellowColors.muted)))
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: _users.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final u = _users[i];
                    final pid = (u['id'] as num).toInt();
                    final on = u['can_stocktake'] == true;
                    final busy = _busy.contains(pid);
                    return Container(
                      decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12)),
                      child: ListTile(
                        title: Text((u['name'] ?? '').toString(),
                            style:
                                const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(
                            [(u['email'] ?? '').toString(),
                             (u['phone'] ?? '').toString()]
                                .where((x) => x.isNotEmpty).join(' · '),
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: busy
                            ? const SizedBox(
                                width: 20, height: 20,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2))
                            : Switch(
                                value: on,
                                activeColor: const Color(0xFF15803D),
                                onChanged: (v) => _toggle(pid, v)),
                      ),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}
