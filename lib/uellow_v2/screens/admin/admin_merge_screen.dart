// AdminMergeScreen — pending returning-customer merge requests.
// The admin reviews a sign-up whose phone matched an existing customer and
// approves (links the login to the old partner) or rejects. Phone-only, no
// SMS/email — approval is the security gate.
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../api/uellow_api.dart';
import '../../services/admin_mode.dart';
import '../../theme/uellow_theme.dart';

class AdminMergeScreen extends StatefulWidget {
  const AdminMergeScreen({super.key});
  @override
  State<AdminMergeScreen> createState() => _AdminMergeScreenState();
}

class _AdminMergeScreenState extends State<AdminMergeScreen> {
  late Future<List<Map<String, dynamic>>> _future;
  final Set<int> _busy = {};
  bool get ar => UellowApi.instance.lang == 'ar';

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final r = await AdminApi.instance.mergeRequests();
    final list = ((r['data'] as Map?)?['requests'] as List?) ?? const [];
    return list.map((e) => (e as Map).cast<String, dynamic>()).toList();
  }

  void _reload() => setState(() => _future = _load());

  void _snack(String m, {bool bad = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(m),
        backgroundColor: bad ? UellowColors.danger : const Color(0xFF15803D)));
  }

  Future<void> _approve(int id) async {
    setState(() => _busy.add(id));
    try {
      await AdminApi.instance.mergeApprove(id);
      _snack(ar ? 'تم ربط العميل ✓' : 'Customer merged ✓');
      _reload();
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '');
      _snack(ar ? 'تعذّر الربط: $msg' : 'Merge failed: $msg', bad: true);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _reject(int id) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(ar ? 'رفض الطلب؟' : 'Reject request?'),
        content: Text(ar
            ? 'سيبقى العميل بحسابه الجديد المنفصل.'
            : 'The customer keeps their separate new account.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: Text(ar ? 'إلغاء' : 'Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(d, true),
              child: Text(ar ? 'رفض' : 'Reject',
                  style: const TextStyle(color: UellowColors.danger))),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy.add(id));
    try {
      await AdminApi.instance.mergeReject(id);
      _snack(ar ? 'تم الرفض' : 'Rejected');
      _reload();
    } catch (_) {
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _call(String phone) async {
    final uri = Uri.parse('tel:${phone.replaceAll(' ', '')}');
    try {
      await launchUrl(uri);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: UellowColors.bg,
      appBar: AppBar(title: Text(ar ? 'طلبات ربط العضوية' : 'Merge requests')),
      body: RefreshIndicator(
        onRefresh: () async => _reload(),
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: _future,
          builder: (_, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final reqs = snap.data ?? const [];
            if (reqs.isEmpty) {
              return ListView(children: [
                const SizedBox(height: 120),
                const Center(
                    child: Icon(Icons.inbox_outlined, size: 54,
                        color: UellowColors.muted)),
                const SizedBox(height: 12),
                Center(
                    child: Text(ar ? 'لا توجد طلبات ربط' : 'No merge requests',
                        style: const TextStyle(color: UellowColors.muted))),
              ]);
            }
            return ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: reqs.length,
              itemBuilder: (_, i) => _card(reqs[i]),
            );
          },
        ),
      ),
    );
  }

  Widget _card(Map<String, dynamic> r) {
    final id = (r['id'] is num) ? (r['id'] as num).toInt() : 0;
    final busy = _busy.contains(id);
    final phone = (r['phone'] ?? '').toString();
    final orders = (r['orders'] is num) ? (r['orders'] as num).toInt() : 0;
    final points = (r['points'] is num) ? (r['points'] as num).toInt() : 0;
    return Container(
      margin: const EdgeInsets.only(bottom: 11),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: Colors.white, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.person_pin_circle_outlined,
              color: Color(0xFFF26A2E)),
          const SizedBox(width: 8),
          Expanded(
              child: Text((r['name'] ?? '').toString(),
                  style: const TextStyle(
                      fontWeight: FontWeight.w900, fontSize: 15))),
        ]),
        const SizedBox(height: 8),
        _kv(ar ? 'الهاتف' : 'Phone', phone),
        _kv(ar ? 'اسم السجل' : 'On record', (r['old_name'] ?? '').toString()),
        _kv(ar ? 'سجل سابق' : 'History',
            ar ? '$orders طلب · $points نقطة' : '$orders orders · $points pts'),
        if ((r['requested_at'] ?? '').toString().isNotEmpty)
          _kv(ar ? 'بتاريخ' : 'At', (r['requested_at']).toString()),
        const SizedBox(height: 12),
        if (busy)
          const Center(
              child: Padding(
                  padding: EdgeInsets.all(6),
                  child: SizedBox(
                      width: 22, height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2))))
        else
          Row(children: [
            if (phone.isNotEmpty)
              OutlinedButton.icon(
                onPressed: () => _call(phone),
                icon: const Icon(Icons.call, size: 16),
                label: Text(ar ? 'اتصال' : 'Call'),
                style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF2563EB)),
              ),
            const Spacer(),
            TextButton(
                onPressed: () => _reject(id),
                child: Text(ar ? 'رفض' : 'Reject',
                    style: const TextStyle(color: UellowColors.danger))),
            const SizedBox(width: 6),
            ElevatedButton(
              onPressed: () => _approve(id),
              style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF15803D)),
              child: Text(ar ? 'موافقة وربط' : 'Approve',
                  style: const TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w800)),
            ),
          ]),
      ]),
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2.5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 92,
              child: Text(k,
                  style: const TextStyle(
                      fontSize: 12, color: UellowColors.muted))),
          Expanded(
              child: Text(v,
                  style: const TextStyle(
                      fontSize: 12.5, fontWeight: FontWeight.w700))),
        ]),
      );
}
