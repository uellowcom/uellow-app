// =============================================================================
// AdminMode (v2.2.27) — global "is this user an admin?" switch.
//
// SECURITY: this flag is **memory-only** and defaults to false on every
// cold start. It is NOT persisted — a persisted `true` used to survive an
// account switch on a shared device, exposing the admin console UI to a
// normal user (the data endpoints were always server-gated, but the
// console shell + entry chips must never appear). It is set true ONLY by a
// live server response (/account/overview is_admin, re-checked by
// /admin/check when the console opens) and is force-reset to false on every
// auth change (login / logout / 401). Every admin-only widget listens to
// [AdminMode.isAdmin].
// =============================================================================
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../api/uellow_api.dart';

class AdminMode {
  AdminMode._();

  static final ValueNotifier<bool> isAdmin = ValueNotifier<bool>(false);
  /// Stock-take + barcode tools permission (admin OR granted staff).
  static final ValueNotifier<bool> canStocktake = ValueNotifier<bool>(false);
  static const _legacyKey = 'uellow_is_admin_v1';

  /// Startup: always begin as a non-admin and scrub any legacy persisted
  /// flag from older builds (which is the cross-account leak vector).
  static Future<void> restore() async {
    isAdmin.value = false;
    try {
      final sp = await SharedPreferences.getInstance();
      if (sp.containsKey(_legacyKey)) await sp.remove(_legacyKey);
    } catch (_) {}
  }

  /// Called whenever /account/overview returns. Memory-only — never cached.
  static Future<void> set(bool value) async {
    if (isAdmin.value != value) isAdmin.value = value;
  }

  /// Force back to non-admin (auth change / logout / token cleared).
  static void reset() {
    if (isAdmin.value) isAdmin.value = false;
    if (canStocktake.value) canStocktake.value = false;
  }

  /// Defense-in-depth: ask the server directly. Returns true only when the
  /// authenticated caller really is an admin. Any error → false.
  static Future<bool> verify() async {
    try {
      final r = await UellowApi.instance
          .getRaw('/api/mobile/v2/admin/check', auth: true);
      final data = (r['data'] as Map?) ?? const {};
      final v = data['is_admin'] == true;
      canStocktake.value = v || data['can_stocktake'] == true;
      await set(v);
      return v;
    } catch (_) {
      reset();
      return false;
    }
  }
}

/// Thin typed wrapper over the admin endpoints (all `needAuth`).
class AdminApi {
  AdminApi._();
  static final AdminApi instance = AdminApi._();

  Future<Map<String, dynamic>> dashboard(
      {String period = '30d', String? from, String? to}) async {
    final r = await UellowApi.instance.getRaw(
        '/api/mobile/v2/admin/dashboard',
        query: {
          'period': period,
          if (from != null) 'from': from,
          if (to != null) 'to': to,
        },
        auth: true);
    return (r['data'] as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> orders(
      {int page = 1, String q = '', String state = '',
      String prep = ''}) async {
    final r = await UellowApi.instance.getRaw('/api/mobile/v2/admin/orders',
        query: {
          'page': '$page',
          if (q.isNotEmpty) 'q': q,
          if (state.isNotEmpty) 'state': state,
          if (prep.isNotEmpty) 'prep': prep,
        },
        auth: true);
    return (r['data'] as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> orderDetail(int id) async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/admin/order/$id', auth: true);
    return (r['data'] as Map).cast<String, dynamic>();
  }

  /// v2.2.146 — تحليلات التطبيق الشاملة. period = today|7d|30d|all.
  Future<Map<String, dynamic>> storeSync(int downloads, int uninstalls) =>
      _post('/api/mobile/v2/admin/analytics/store-sync',
          {'downloads': downloads, 'uninstalls': uninstalls});

  Future<Map<String, dynamic>> appAnalytics(
      {String period = '30d', String? dateFrom, String? dateTo}) async {
    final r = await UellowApi.instance.getRaw(
        '/api/mobile/v2/admin/app-analytics',
        query: {
          'period': period,
          if (dateFrom != null) 'date_from': dateFrom,
          if (dateTo != null) 'date_to': dateTo,
        },
        auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  /// v2.2.147 — قائمة حملات الفلاش/العروض (الحالة + الجدولة).
  Future<Map<String, dynamic>> campaigns() async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/admin/campaigns', auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  /// v2.2.147 — تشغيل/إيقاف حملة فوريًا.
  Future<Map<String, dynamic>> campaignCreate(Map<String, dynamic> body) =>
      _post('/api/mobile/v2/admin/campaign/create', body);

  Future<Map<String, dynamic>> campaignStyle(int id, Map<String, dynamic> body) =>
      _post('/api/mobile/v2/admin/campaign/$id/style', body);

  Future<Map<String, dynamic>> campaignSchedule(int id, Map<String, dynamic> body) =>
      _post('/api/mobile/v2/admin/campaign/$id/schedule', body);

  Future<Map<String, dynamic>> campaignProducts(int id) async {
    final r = await UellowApi.instance.getRaw(
        '/api/mobile/v2/admin/campaign/$id/products', auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> campaignToggle(int id, bool active) =>
      _post('/api/mobile/v2/admin/campaign/$id/toggle', {'active': active});

  /// v2.2.148 — ضبط صورة المنتج: kind = 'main' | 'catalog' (image = base64).
  Future<Map<String, dynamic>> reorderProductImages(int tmplId, List<int> order) =>
      _post('/api/mobile/v2/admin/product/$tmplId/images/reorder', {'order': order});

  Future<Map<String, dynamic>> productSetImage(
          int id, String imageB64, String kind) =>
      _post('/api/mobile/v2/admin/product/$id/image',
          {'image': imageB64, 'kind': kind});

  /// v2.2.148 — حذف صورة كتالوج.
  Future<Map<String, dynamic>> productDeleteImage(int id, int imgId) =>
      _post('/api/mobile/v2/admin/product/$id/image/$imgId/delete', null);

  Future<Map<String, dynamic>> posSessions(
      {int page = 1, String state = '', String? dateFrom,
      String? dateTo}) async {
    final q = <String, dynamic>{'page': '$page'};
    if (state.isNotEmpty) q['state'] = state;
    if (dateFrom != null) q['date_from'] = dateFrom;
    if (dateTo != null) q['date_to'] = dateTo;
    final r = await UellowApi.instance.getRaw(
        '/api/mobile/v2/admin/pos/sessions', query: q, auth: true);
    return (r['data'] as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> posSessionDetail(int id) async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/admin/pos/session/$id', auth: true);
    return (r['data'] as Map).cast<String, dynamic>();
  }

  /// Aggregate POS report (sales/profit/margin by day, cashier, payment,
  /// top products) over the last [days].
  Future<Map<String, dynamic>> posReport(
      {String? period, int days = 30, String? dateFrom, String? dateTo}) async {
    final r = await UellowApi.instance.getRaw(
        '/api/mobile/v2/admin/pos/report',
        query: {
          if (period != null) 'period': period,
          if (period == null) 'days': '$days',
          if (dateFrom != null) 'date_from': dateFrom,
          if (dateTo != null) 'date_to': dateTo,
        }, auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> posOrders({int page = 1, int? sessionId,
      String? dateFrom, String? dateTo, String? q, String? cashier,
      String? paymentMethod}) async {
    final r = await UellowApi.instance.getRaw(
        '/api/mobile/v2/admin/pos/orders',
        query: {
          'page': '$page',
          if (sessionId != null) 'session_id': '$sessionId',
          if (dateFrom != null) 'date_from': dateFrom,
          if (dateTo != null) 'date_to': dateTo,
          if (q != null && q.isNotEmpty) 'q': q,
          if (cashier != null && cashier.isNotEmpty) 'cashier': cashier,
          if (paymentMethod != null && paymentMethod.isNotEmpty)
            'payment_method': paymentMethod,
        },
        auth: true);
    return (r['data'] as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> products({int page = 1, String q = ''}) async {
    final r = await UellowApi.instance.getRaw('/api/mobile/v2/admin/products',
        query: {'page': '$page', if (q.isNotEmpty) 'q': q}, auth: true);
    return (r['data'] as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> productDetail(int id) async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/admin/product/$id', auth: true);
    return (r['data'] as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> productUpdate(Map<String, dynamic> body) async {
    final r = await UellowApi.instance
        .postRaw('/api/mobile/v2/admin/product/update', body: body, auth: true);
    if (r['success'] != true) {
      throw Exception(
          (r['error'] ?? r['code'] ?? 'update failed').toString());
    }
    return (r['data'] as Map).cast<String, dynamic>();
  }

  // ── v2.2.60 — stock ledger + inventory adjustment (with reason) ──────
  Future<Map<String, dynamic>> productStock(int tmplId) async {
    final r = await UellowApi.instance.getRaw(
        '/api/mobile/v2/admin/product/$tmplId/stock', auth: true);
    return (r['data'] as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> stockAdjust(int tmplId,
      {required double qty, required String reason, int? variantId}) async {
    final r = await UellowApi.instance.postRaw(
        '/api/mobile/v2/admin/product/$tmplId/stock/adjust',
        body: {
          'qty': qty,
          'reason': reason,
          if (variantId != null) 'variant_id': variantId,
        },
        auth: true);
    if (r['success'] != true) {
      throw Exception((r['error'] ?? r['code'] ?? 'adjust failed').toString());
    }
    return (r['data'] as Map).cast<String, dynamic>();
  }

  // ── v2.2.41 — eCommerce category picker + sales actions ──────────────
  Future<List<Map<String, dynamic>>> categories() async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/admin/categories', auth: true);
    final list = ((r['data'] as Map?)?['categories'] as List?) ?? const [];
    return list.map((e) => (e as Map).cast<String, dynamic>()).toList();
  }

  // ── new product: metadata for pickers + create ───────────────────────
  Future<Map<String, dynamic>> productMeta() async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/admin/product/meta', auth: true);
    return (r['data'] as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> productCreate(Map<String, dynamic> body) async {
    final r = await UellowApi.instance
        .postRaw('/api/mobile/v2/admin/product/create', body: body, auth: true);
    if (r['success'] != true) {
      throw Exception(
          (r['error'] ?? r['code'] ?? 'create failed').toString());
    }
    return (r['data'] as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> _post(String path,
      [Map<String, dynamic>? body]) async {
    final r = await UellowApi.instance
        .postRaw(path, body: body ?? const {}, auth: true);
    if (r['success'] != true) {
      throw Exception((r['error'] ?? r['code'] ?? 'failed').toString());
    }
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> orderApprove(int id) =>
      _post('/api/mobile/v2/admin/order/$id/approve');

  Future<Map<String, dynamic>> orderCancel(int id, {bool silent = false}) =>
      _post('/api/mobile/v2/admin/order/$id/cancel',
          silent ? {'silent': 1} : null);

  Future<Map<String, dynamic>> deliveryOptions() async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/admin/delivery/options', auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> assignDelivery(int id,
          Map<String, dynamic> body) =>
      _post('/api/mobile/v2/admin/order/$id/assign-delivery', body);

  Future<Map<String, dynamic>> orderCreate(Map<String, dynamic> body) =>
      _post('/api/mobile/v2/admin/order/create', body);

  /// المحافظات ومدنها (لنموذج طلب جديد).
  Future<Map<String, dynamic>> geoAreas() async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/admin/geo/areas', auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  /// بحث العملاء الحاليين (اسم/هاتف/بريد).
  Future<List<Map<String, dynamic>>> customersSearch(String q) async {
    final r = await UellowApi.instance.getRaw(
        '/api/mobile/v2/admin/customers/search',
        query: {'q': q}, auth: true);
    final list = ((r['data'] as Map?)?['customers'] as List?) ?? const [];
    return list.map((e) => (e as Map).cast<String, dynamic>()).toList();
  }

  // ── v2.2.54 — full order action set from the admin console ───────────
  Future<Map<String, dynamic>> orderLock(int id) =>
      _post('/api/mobile/v2/admin/order/$id/lock');

  Future<Map<String, dynamic>> orderUnlock(int id) =>
      _post('/api/mobile/v2/admin/order/$id/unlock');

  /// Create + post the customer invoice.
  Future<Map<String, dynamic>> orderInvoice(int id) =>
      _post('/api/mobile/v2/admin/order/$id/invoice');

  /// Validate the delivery (mark the picking done).
  Future<Map<String, dynamic>> orderDeliver(int id) =>
      _post('/api/mobile/v2/admin/order/$id/deliver');

  /// Register a payment on the posted unpaid invoice.
  Future<Map<String, dynamic>> orderRegisterPayment(int id,
          [Map<String, dynamic>? body]) =>
      _post('/api/mobile/v2/admin/order/$id/register-payment', body);

  /// Reconcile an online (UPayments) charge against the gateway — captures
  /// the order if the customer actually paid (heals a missed webhook).
  Future<Map<String, dynamic>> orderVerifyPayment(int id) =>
      _post('/api/mobile/v2/admin/order/$id/verify-payment');

  /// إتمام الطلب دفعة واحدة: تسليم + فاتورة + دفع + قفل (زر Complete).
  Future<Map<String, dynamic>> orderComplete(int id) =>
      _post('/api/mobile/v2/admin/order/$id/complete');

  /// تعيين حالة تجهيز الطلب (preparation_state).
  Future<Map<String, dynamic>> orderSetPrepState(int id, String state) =>
      _post('/api/mobile/v2/admin/order/$id/prep-state', {'state': state});

  /// وضع الطلب على قائمة الانتظار (سبب + رسالة اختيارية + إشعار).
  Future<Map<String, dynamic>> orderHold(int id, Map<String, dynamic> body) =>
      _post('/api/mobile/v2/admin/order/$id/hold', body);

  /// استئناف الطلب من قائمة الانتظار.
  Future<Map<String, dynamic>> orderResume(int id, {bool notify = true}) =>
      _post('/api/mobile/v2/admin/order/$id/resume', {'notify': notify});

  /// طلبات ربط العملاء السابقين (دمج العضوية).
  Future<Map<String, dynamic>> mergeRequests() =>
      UellowApi.instance.getRaw(
          '/api/mobile/v2/admin/merge-requests', auth: true);
  Future<Map<String, dynamic>> mergeApprove(int id) =>
      _post('/api/mobile/v2/admin/merge-request/$id/approve');
  Future<Map<String, dynamic>> mergeReject(int id) =>
      _post('/api/mobile/v2/admin/merge-request/$id/reject');

  /// منح/سحب صلاحية الجرد لمستخدم بالهاتف.
  Future<Map<String, dynamic>> stocktakeGrant(String phone, bool allow) =>
      _post('/api/mobile/v2/admin/stocktake/grant',
          {'phone': phone, 'allow': allow});
  Future<Map<String, dynamic>> stocktakeGranted() =>
      UellowApi.instance.getRaw(
          '/api/mobile/v2/admin/stocktake/granted', auth: true);
  Future<Map<String, dynamic>> stocktakeUsers(String q) =>
      UellowApi.instance.getRaw('/api/mobile/v2/admin/stocktake/users',
          query: {'q': q}, auth: true);
  Future<Map<String, dynamic>> stocktakeGrantById(int partnerId, bool allow) =>
      _post('/api/mobile/v2/admin/stocktake/grant',
          {'partner_id': partnerId, 'allow': allow});
  Future<Map<String, dynamic>> staffSetBarcode(int tmplId, String barcode) =>
      _post('/api/mobile/v2/staff/product/$tmplId/barcode',
          {'barcode': barcode});

  // ── v2.2.151 — إشعار مخصّص / تعديل أصناف / مستندات طلب ──
  Future<Map<String, dynamic>> orderNotify(
          int id, Map<String, dynamic> body) =>
      _post('/api/mobile/v2/admin/order/$id/notify', body);

  Future<Map<String, dynamic>> orderEditLine(
          int id, Map<String, dynamic> body) =>
      _post('/api/mobile/v2/admin/order/$id/edit-line', body);

  /// يرجّع رابط PDF عام (فاتورة/ضمان/إيصال) يُفتح في المتصفّح.
  Future<String?> orderDocumentUrl(int id, String kind) async {
    final r = await UellowApi.instance.getRaw(
        '/api/mobile/v2/admin/order/$id/document',
        query: {'kind': kind}, auth: true);
    return ((r['data'] as Map?)?['url'])?.toString();
  }

  // ── v2.2.56 — customer journey / activity ────────────────────────────
  Future<Map<String, dynamic>> activityRecent(
      {int page = 1, String q = '', int? partnerId, String event = ''}) async {
    final r = await UellowApi.instance.getRaw(
        '/api/mobile/v2/admin/activity/recent',
        query: {
          'page': '$page',
          if (q.isNotEmpty) 'q': q,
          if (partnerId != null) 'partner_id': '$partnerId',
          if (event.isNotEmpty) 'event': event,
        },
        auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> customerActivity(int partnerId,
      {int page = 1}) async {
    final r = await UellowApi.instance.getRaw(
        '/api/mobile/v2/admin/customer/$partnerId/activity',
        query: {'page': '$page'}, auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  // ── v2.2.53 — Helpdesk (support tickets) ─────────────────────────────
  /// KPIs + stages + teams + priorities (filter chips on the list screen).
  Future<Map<String, dynamic>> helpdeskMeta() async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/admin/helpdesk/meta', auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  /// Paginated ticket list. `status` = open|closed|all; optional filters by
  /// stage / team / priority / unassigned.
  Future<Map<String, dynamic>> tickets({
    int page = 1,
    String q = '',
    String status = 'open',
    int? stageId,
    int? teamId,
    String priority = '',
    bool unassigned = false,
  }) async {
    final r = await UellowApi.instance.getRaw(
        '/api/mobile/v2/admin/helpdesk/tickets',
        query: {
          'page': '$page',
          if (q.isNotEmpty) 'q': q,
          if (status.isNotEmpty) 'status': status,
          if (stageId != null) 'stage_id': '$stageId',
          if (teamId != null) 'team_id': '$teamId',
          if (priority.isNotEmpty) 'priority': priority,
          if (unassigned) 'unassigned': '1',
        },
        auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> ticketDetail(int id) async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/admin/helpdesk/ticket/$id', auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  /// Post a customer reply (emails followers) or a private internal note.
  Future<Map<String, dynamic>> ticketReply(int id, String body,
          {bool internal = false}) =>
      _post('/api/mobile/v2/admin/helpdesk/ticket/$id/reply',
          {'body': body, 'internal': internal});

  Future<Map<String, dynamic>> ticketStage(int id, int stageId) =>
      _post('/api/mobile/v2/admin/helpdesk/ticket/$id/stage',
          {'stage_id': stageId});

  /// Assign to a user id, or pass `'me'` / `0` (unassign).
  Future<Map<String, dynamic>> ticketAssign(int id, dynamic userId) =>
      _post('/api/mobile/v2/admin/helpdesk/ticket/$id/assign',
          {'user_id': userId});

  Future<List<Map<String, dynamic>>> helpdeskAgents() async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/admin/helpdesk/agents', auth: true);
    final list = ((r['data'] as Map?)?['agents'] as List?) ?? const [];
    return list.map((e) => (e as Map).cast<String, dynamic>()).toList();
  }

  // ── v2.2.57 — Purchase (procurement) manager (v2.2.58 adds create/pay/edit/stats) ─────────────────────────
  /// State counts for the filter chips (rfq / to_approve / purchase / …).
  Future<Map<String, dynamic>> purchaseMeta() async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/admin/purchase/meta', auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  /// Paginated purchase-order / RFQ list. `state` =
  /// rfq|to_approve|purchase|to_receive|to_bill|cancel|'' (all).
  Future<Map<String, dynamic>> purchases(
      {int page = 1, String q = '', String state = ''}) async {
    final r = await UellowApi.instance.getRaw(
        '/api/mobile/v2/admin/purchases',
        query: {
          'page': '$page',
          if (q.isNotEmpty) 'q': q,
          if (state.isNotEmpty) 'state': state,
        },
        auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> purchaseDetail(int id) async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/admin/purchase/$id', auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  /// Confirm an RFQ → purchase order.
  Future<Map<String, dynamic>> purchaseConfirm(int id) =>
      _post('/api/mobile/v2/admin/purchase/$id/confirm');

  Future<Map<String, dynamic>> purchaseCancel(int id) =>
      _post('/api/mobile/v2/admin/purchase/$id/cancel');

  /// Validate the incoming receipt (set the goods received in stock).
  Future<Map<String, dynamic>> purchaseReceive(int id) =>
      _post('/api/mobile/v2/admin/purchase/$id/receive');

  /// Create + post the vendor bill.
  Future<Map<String, dynamic>> purchaseBill(int id) =>
      _post('/api/mobile/v2/admin/purchase/$id/bill');

  /// Register a payment on the posted unpaid vendor bill.
  Future<Map<String, dynamic>> purchasePay(int id,
          [Map<String, dynamic>? body]) =>
      _post('/api/mobile/v2/admin/purchase/$id/pay', body);

  /// Send the RFQ/PO to the vendor. channel = 'email' | 'whatsapp'.
  /// Email → sends the purchase email (PDF attached). WhatsApp → returns
  /// {wa_url, pdf_url} for the app to open in WhatsApp.
  Future<Map<String, dynamic>> purchaseSend(int id, String channel) =>
      _post('/api/mobile/v2/admin/purchase/$id/send', {'channel': channel});

  /// رابط PDF عام لطلب الشراء (للطباعة/المشاركة).
  Future<Map<String, dynamic>> purchasePdfUrl(int id) async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/admin/purchase/$id/pdf', auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  /// رابط PDF لكشف حساب مورّد طلب الشراء.
  Future<Map<String, dynamic>> purchaseStatementUrl(int id,
      {String? dateFrom, String? dateTo}) async {
    final r = await UellowApi.instance.getRaw(
        '/api/mobile/v2/admin/purchase/$id/statement',
        query: {
          if (dateFrom != null) 'date_from': dateFrom,
          if (dateTo != null) 'date_to': dateTo,
        },
        auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  /// Purchases summary (month spend, RFQ/to-receive/to-bill counts, top
  /// vendors).
  Future<Map<String, dynamic>> purchaseStats() async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/admin/purchase/stats', auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  /// Vendor picker for a new RFQ (search by name / phone / email).
  Future<List<Map<String, dynamic>>> purchaseVendors({String q = ''}) async {
    final r = await UellowApi.instance.getRaw(
        '/api/mobile/v2/admin/purchase/vendors',
        query: {if (q.isNotEmpty) 'q': q}, auth: true);
    final list = ((r['data'] as Map?)?['vendors'] as List?) ?? const [];
    return list.map((e) => (e as Map).cast<String, dynamic>()).toList();
  }

  /// Product search for adding RFQ lines (name / code / barcode).
  Future<List<Map<String, dynamic>>> purchaseProducts({String q = ''}) async {
    final r = await UellowApi.instance.getRaw(
        '/api/mobile/v2/admin/purchase/products',
        query: {if (q.isNotEmpty) 'q': q}, auth: true);
    final list = ((r['data'] as Map?)?['products'] as List?) ?? const [];
    return list.map((e) => (e as Map).cast<String, dynamic>()).toList();
  }

  /// Create a new RFQ. body = {vendor_id, lines:[{product_id, qty,
  /// price_unit?}]}.
  Future<Map<String, dynamic>> purchaseCreate(Map<String, dynamic> body) =>
      _post('/api/mobile/v2/admin/purchase/create', body);

  /// Edit lines on a draft RFQ. body = {lines:[{id?, product_id?, qty,
  /// price_unit?}], remove:[ids]}.
  Future<Map<String, dynamic>> purchaseUpdateLines(int id,
          Map<String, dynamic> body) =>
      _post('/api/mobile/v2/admin/purchase/$id/update-lines', body);

  /// Edit lines on a draft/sent SALE order (add / qty / price / discount
  /// / remove). body = {lines:[{id?, product_id?, qty, price_unit?,
  /// discount?}], remove:[ids]}. (#6)
  Future<Map<String, dynamic>> orderUpdateLines(int id,
          Map<String, dynamic> body) =>
      _post('/api/mobile/v2/admin/order/$id/update-lines', body);

  /// Revert a confirmed order to draft so products can be added (#6).
  Future<Map<String, dynamic>> orderSetDraft(int id) =>
      _post('/api/mobile/v2/admin/order/$id/draft');

  /// Sellable product search for adding lines to a draft order (#6).
  Future<List<Map<String, dynamic>>> orderProducts({String q = ''}) async {
    final r = await UellowApi.instance.getRaw(
        '/api/mobile/v2/admin/order/products',
        query: {if (q.isNotEmpty) 'q': q}, auth: true);
    final list = ((r['data'] as Map?)?['products'] as List?) ?? const [];
    return list.map((e) => (e as Map).cast<String, dynamic>()).toList();
  }

  /// Set/confirm the customer-facing delivery date (#7). body =
  /// {date:'YYYY-MM-DD', from?, to?, notify?}.
  Future<Map<String, dynamic>> orderSetDeliveryDate(int id,
          Map<String, dynamic> body) =>
      _post('/api/mobile/v2/admin/order/$id/set-delivery-date', body);

  // ── Push Notifications (broadcast) ──────────────────────────────────
  /// Form options (categories/audiences/segments/actions), audience reach
  /// counts, and aggregate broadcast stats.
  Future<Map<String, dynamic>> notifyMeta() async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/admin/notify/meta', auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  /// Estimate how many devices/customers a target would reach (no send).
  Future<Map<String, dynamic>> notifyEstimate(Map<String, dynamic> body) =>
      _post('/api/mobile/v2/admin/notify/estimate', body);

  /// Create + send (or schedule) a broadcast with all options.
  Future<Map<String, dynamic>> notifySend(Map<String, dynamic> body) =>
      _post('/api/mobile/v2/admin/notify/send', body);

  /// Paginated history of past broadcasts + per-broadcast stats.
  Future<Map<String, dynamic>> notifyHistory(
      {int page = 1, String state = '', String category = ''}) async {
    final r = await UellowApi.instance.getRaw(
        '/api/mobile/v2/admin/notify/history',
        query: {
          'page': '$page',
          if (state.isNotEmpty) 'state': state,
          if (category.isNotEmpty) 'category': category,
        },
        auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  /// One broadcast detail + recipients + by-platform breakdown.
  Future<Map<String, dynamic>> notifyDetail(int id) async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/admin/notify/$id', auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  /// Customer picker for 'specific' targeting (customers with a device).
  Future<List<Map<String, dynamic>>> notifyCustomers({String q = ''}) async {
    final r = await UellowApi.instance.getRaw(
        '/api/mobile/v2/admin/notify/customers',
        query: {if (q.isNotEmpty) 'q': q}, auth: true);
    final list = ((r['data'] as Map?)?['items'] as List?) ?? const [];
    return list.map((e) => (e as Map).cast<String, dynamic>()).toList();
  }

  // ── #9 Vendors console (payables / bills / POs / pay a bill) ─────────
  /// Home receivables tile: total owed to suppliers + debtor/open counts.
  Future<Map<String, dynamic>> vendorsSummary() async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/admin/vendors/summary', auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  /// Vendor list (debtors first). Search by name / email / phone.
  Future<Map<String, dynamic>> vendors({String q = ''}) async {
    final r = await UellowApi.instance.getRaw('/api/mobile/v2/admin/vendors',
        query: {if (q.isNotEmpty) 'q': q}, auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  /// Vendor file: totals + bills + PO history + payments + journals.
  Future<Map<String, dynamic>> vendorDetail(int id) async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/admin/vendor/$id', auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  /// Register a payment on a vendor bill (full residual by default).
  Future<Map<String, dynamic>> vendorPayBill(int billId,
          {double? amount, int? journalId}) =>
      _post('/api/mobile/v2/admin/vendor/bill/$billId/pay', {
        if (amount != null) 'amount': amount,
        if (journalId != null) 'journal_id': journalId,
      });

  // ── #10 Customers console (search + full customer file) ─────────────
  /// Search customers by name / email / phone (empty q = most recent).
  Future<Map<String, dynamic>> customers({String q = ''}) async {
    final r = await UellowApi.instance.getRaw('/api/mobile/v2/admin/customers',
        query: {if (q.isNotEmpty) 'q': q}, auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }

  /// Full customer file: stats + credit + points + orders + POS orders.
  Future<Map<String, dynamic>> customerDetail(int id) async {
    final r = await UellowApi.instance
        .getRaw('/api/mobile/v2/admin/customer/$id', auth: true);
    return ((r['data'] as Map?) ?? const {}).cast<String, dynamic>();
  }
}
