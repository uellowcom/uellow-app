// =============================================================================
// Centralized routing for all v2 screens. Plain Navigator + named routes —
// no GoRouter dep needed. Push by name or factory: UellowRouter.go(...).
// =============================================================================
import 'package:flutter/material.dart';

import '../screens/splash_screen.dart';
import '../screens/home_screen.dart';
import '../screens/product_screen.dart';
import '../screens/cart_screen.dart';
import '../screens/checkout_screen.dart';
import '../screens/account_screen.dart';
import '../screens/category_screen.dart';
import '../screens/collection_screen.dart';
import 'package:uellow/api/uellow_api.dart';
import 'package:uellow/api/uellow_models.dart';
import '../screens/settings_screen.dart';
import '../screens/profile_screen.dart';
import '../screens/addresses_screen.dart';
import '../screens/order_confirmation_screen.dart';
import '../screens/recently_viewed_screen.dart';
import '../screens/bundles_screen.dart';
import '../screens/webview_screen.dart';
import '../screens/orders_list_screen.dart';
import '../screens/barcode_scan_screen.dart';
import '../screens/search_screen.dart';
import '../screens/auth_screen.dart';
import '../screens/order_screen.dart';
import '../screens/pickup_pass_screen.dart';
import '../screens/wishlist_screen.dart';
import '../screens/notifications_screen.dart';
import '../screens/affiliate_screen.dart';
import '../screens/compare_screen.dart';
import '../screens/loyalty_screen.dart';
import '../screens/my_warranties_screen.dart';
import '../screens/wallet_screen.dart';
import '../screens/coupons_screen.dart';
import '../screens/bestsellers_screen.dart';
import '../screens/brands_screen.dart';
import '../screens/my_reviews_screen.dart';
import '../screens/vendor_screen.dart';
import '../screens/flash_screen.dart';
import '../screens/tryon_screen.dart';
import '../screens/smart_fit_screen.dart';
import '../screens/beena_screen.dart';
import '../screens/helpdesk_screen.dart';
import '../screens/helpdesk_tickets_screen.dart';
import '../screens/my_returns_screen.dart';
import '../screens/dynamic_page_screen.dart';
import '../screens/reels_screen.dart';
import '../screens/free_shipping_screen.dart';
import '../screens/delivery_coverage_screen.dart';
import '../screens/admin/admin_dashboard_screen.dart';
import '../screens/new_customer_screen.dart';
import '../screens/campaign_screen.dart';
import '../screens/gift_screen.dart';

// Shared route observer so screens (e.g. Reels) can pause heavy work when a
// route is pushed on top of them and resume when it returns.
final RouteObserver<ModalRoute<void>> appRouteObserver =
    RouteObserver<ModalRoute<void>>();

class Routes {
  Routes._();
  static const splash        = '/';
  static const auth          = '/auth';
  static const home          = '/home';
  static const search        = '/search';
  static const category      = '/category';
  static const collection    = '/collection';  // single-category browse
  static const brands        = '/brands';
  static const bestsellers   = '/bestsellers';
  static const myReviews     = '/my-reviews';
  static const flash         = '/flash';
  static const product       = '/product';        // arg: productId (int)
  static const vendor        = '/vendor';         // arg: vendorId (int)
  static const tryOn         = '/tryon';          // arg: productId
  static const smartFit      = '/smart-fit';      // arg: productId (optional)
  static const cart          = '/cart';
  static const checkout      = '/checkout';
  static const order         = '/order';          // arg: orderId
  static const pickupPass    = '/pickup-pass';    // المعامل: تفاصيل الطلب UellowOrderDetail (استلام من المعرض)
  static const account       = '/account';
  static const loyalty       = '/loyalty';
  static const warranties    = '/warranties';
  static const affiliate     = '/affiliate';     // v2.1.58 partner center
  static const compare       = '/compare';       // v2.1.58 product compare
  static const wallet        = '/wallet';
  static const coupons       = '/coupons';
  static const wishlist      = '/wishlist';
  static const notifications = '/notifications';
  static const beena         = '/beena';
  static const settings      = '/settings';
  static const profile       = '/profile';
  static const addresses     = '/addresses';
  static const orderConfirm  = '/order-confirmation';
  static const webview       = '/webview';
  static const recentlyViewed = '/recently-viewed';
  static const bundles       = '/bundles';
  static const orders        = '/orders';
  static const scan          = '/scan';
  static const helpdesk      = '/helpdesk';
  static const dynPage       = '/dyn-page';   // arg: slug
  static const reels         = '/reels';      // v2.0.83 — vertical video feed
  static const freeShipping  = '/free-shipping'; // v2.0.89
  static const deliveryCoverage = '/delivery-coverage'; // v2.1.1 — Shipping Pro lookup
  static const admin         = '/admin';     // v2.2.10 — 🛡️ owner console
  static const newCustomer   = '/new-customer'; // v2.2.11 — 🌟 first-order zone
  static const campaign      = '/campaign';     // arg: slug — premium WebView page
  static const gift          = '/gift-zone';    // «هدية يلو» free-gift zone (WebView)
}

class UellowRouter {
  UellowRouter._();

  /// Routes registered for named navigation. Concrete pages that need
  /// arguments use [generate] below.
  static Map<String, WidgetBuilder> routes = {
    Routes.splash:        (ctx) => const SplashScreen(),
    Routes.auth:          (ctx) => const AuthScreen(),
    Routes.home:          (ctx) => const HomeScreen(),
    Routes.cart:          (ctx) => const CartScreen(),
    Routes.gift:          (ctx) => const GiftScreen(),
    Routes.checkout:      (ctx) {
      // Selective checkout: cart passes {'line_ids': [..]} to pay for
      // only the selected lines.
      final args = ModalRoute.of(ctx)?.settings.arguments;
      List<int>? lineIds;
      if (args is Map && args['line_ids'] is List) {
        lineIds = (args['line_ids'] as List)
            .map((e) => e is int ? e : int.tryParse('$e') ?? 0)
            .where((e) => e > 0)
            .toList();
        if (lineIds.isEmpty) lineIds = null;
      }
      return CheckoutScreen(lineIds: lineIds);
    },
    Routes.account:       (ctx) => const AccountScreen(),
    Routes.category:      (ctx) => const CategoryScreen(),
    Routes.search:        (ctx) => const SearchScreen(),
    Routes.wishlist:      (ctx) => const WishlistScreen(),
    Routes.notifications: (ctx) => const NotificationsScreen(),
    Routes.loyalty:       (ctx) => const LoyaltyScreen(),
    Routes.warranties:    (ctx) => const MyWarrantiesScreen(),
    Routes.affiliate:     (ctx) => const AffiliateScreen(),
    Routes.compare:       (ctx) => const CompareScreen(),
    Routes.wallet:        (ctx) => const WalletScreen(),
    Routes.coupons:       (ctx) => const CouponsScreen(),
    Routes.brands:        (ctx) {
      final a = ModalRoute.of(ctx)?.settings.arguments;
      final cid = (a is Map && a['category_id'] is int)
          ? a['category_id'] as int : 0;
      return BrandsScreen(categoryId: cid);
    },
    Routes.bestsellers:   (ctx) => const BestsellersScreen(),
    Routes.myReviews:     (ctx) => const MyReviewsScreen(),
    Routes.flash:         (ctx) => const FlashScreen(),
    // Routes.beena handled in generate() to accept product/category context.
    Routes.settings:      (ctx) => const SettingsScreen(),
    Routes.profile:       (ctx) => const ProfileScreen(),
    Routes.addresses:     (ctx) => const AddressesScreen(),
    Routes.scan:          (ctx) {
      final args = ModalRoute.of(ctx)?.settings.arguments;
      final raw = args is Map && args['return_raw'] == true;
      return BarcodeScanScreen(returnRaw: raw);
    },
    Routes.reels:         (ctx) => const ReelsScreen(),
    // v2.2.34 — free-shipping now uses the full collection screen
    // (categories + filters + infinite scroll + the standard product card).
    Routes.freeShipping:  (ctx) => CollectionScreen(
        filters: const {'free_shipping': 1, 'sort': 'newest'},
        feedTitle: UellowApi.instance.lang == 'ar' ? 'شحن مجاني' : 'Free Shipping'),
    Routes.deliveryCoverage: (ctx) => const DeliveryCoverageScreen(),
    Routes.admin:         (ctx) => const AdminDashboardScreen(),
    Routes.newCustomer:   (ctx) => const NewCustomerScreen(),
  };

  /// Handles dynamic routes that take arguments (e.g. /product with id).
  static Route<dynamic>? generate(RouteSettings settings) {
    switch (settings.name) {
      case Routes.product:
        final id = (settings.arguments as Map?)?['id'] as int? ?? 0;
        return MaterialPageRoute(
          settings: settings,
          builder: (_) => ProductScreen(productId: id),
        );
      case Routes.order:
        final id = (settings.arguments as Map?)?['id'] as int? ?? 0;
        return MaterialPageRoute(
          settings: settings,
          builder: (_) => OrderScreen(orderId: id),
        );
      case Routes.pickupPass:
        // بطاقة الاستلام من المعرض — نمرّر تفاصيل الطلب كاملةً.
        final a = settings.arguments;
        final order = a is UellowOrderDetail ? a : null;
        final argId = (a is Map) ? (a['id'] as int? ?? 0) : 0;
        return MaterialPageRoute(
          settings: settings,
          builder: (_) => PickupPassScreen(order: order, orderId: argId),
        );
      case Routes.vendor:
        final id = (settings.arguments as Map?)?['id'] as int? ?? 0;
        return MaterialPageRoute(
          settings: settings,
          builder: (_) => VendorScreen(vendorId: id),
        );
      case Routes.tryOn:
        final id = (settings.arguments as Map?)?['id'] as int?;
        return MaterialPageRoute(
          settings: settings,
          builder: (_) => TryOnScreen(productId: id),
        );
      case Routes.smartFit:
        final id = (settings.arguments as Map?)?['id'] as int?;
        return MaterialPageRoute(
          settings: settings,
          builder: (_) => SmartFitScreen(productId: id),
        );
      case Routes.beena:
        final a = (settings.arguments as Map?) ?? const {};
        return MaterialPageRoute(
          settings: settings,
          builder: (_) => BeenaScreen(
            productId: a['product_id'] as int?,
            categoryId: a['category_id'] as int?,
          ),
        );
      case Routes.collection:
        final args = (settings.arguments as Map?) ?? const {};
        return MaterialPageRoute(
          settings: settings,
          builder: (_) => CollectionScreen(
            categoryId: args['category_id'] as int?,
            searchQuery: args['search'] as String?,
            brandValueId: args['brand_value_id'] as int?,
            brandName: args['brand_name'] as String?,
            feedSort: args['sort'] as String?,
            feedTitle: args['title'] as String?,
            filters: (args['filters'] as Map?)?.cast<String, dynamic>(),
          ),
        );
      case Routes.orderConfirm:
        final a = (settings.arguments as OrderConfirmationArgs?)
            ?? const OrderConfirmationArgs(success: true);
        return MaterialPageRoute(
          settings: settings,
          builder: (_) => OrderConfirmationScreen(args: a),
        );
      case Routes.recentlyViewed:
        return MaterialPageRoute(
          settings: settings,
          builder: (_) => const RecentlyViewedScreen(),
        );
      case Routes.bundles:
        return MaterialPageRoute(
          settings: settings,
          builder: (_) => const BundlesScreen(),
        );
      case Routes.webview:
        final args = (settings.arguments as Map?) ?? const {};
        // v2.1.13 — MUST be Route<bool>: checkout awaits pushNamed<bool> for
        // the payment result; an untyped MaterialPageRoute<dynamic> made that
        // cast throw at runtime and the payment webview silently never opened.
        return MaterialPageRoute<bool>(
          settings: settings,
          builder: (_) => WebViewScreen(
            url: (args['url'] as String?) ?? '',
            title: (args['title'] as String?) ?? '',
          ),
        );
      case Routes.orders:
        final args = (settings.arguments as Map?) ?? const {};
        return MaterialPageRoute(
          settings: settings,
          builder: (_) => OrdersListScreen(
            filterState: args['filter'] as String?,
          ),
        );
      case '/helpdesk-tickets':
        return MaterialPageRoute(
          settings: settings,
          builder: (_) => const HelpdeskTicketsScreen(),
        );
      case '/my-returns':
        return MaterialPageRoute(
          settings: settings,
          builder: (_) => const MyReturnsScreen(),
        );
      case Routes.helpdesk:
        final args = (settings.arguments as Map?) ?? const {};
        return MaterialPageRoute(
          settings: settings,
          builder: (_) => HelpdeskScreen(
            orderRef: args['order_ref'] as String?,
            category: args['category'] as String?,
          ),
        );
      case Routes.dynPage:
        final slug = (settings.arguments as Map?)?['slug'] as String? ?? '';
        return MaterialPageRoute(
          settings: settings,
          builder: (_) => DynamicPageScreen(slug: slug),
        );
      case Routes.campaign:
        final cslug = (settings.arguments as Map?)?['slug'] as String? ?? 'anker';
        return MaterialPageRoute(
          settings: settings,
          builder: (_) => CampaignScreen(slug: cslug),
        );
    }
    return null;
  }

  /// Open a premium campaign / brand page (server-rendered) in a WebView,
  /// with native product taps.
  static void goGift(BuildContext context) =>
      Navigator.of(context).pushNamed(Routes.gift);

  static void goCampaign(BuildContext context, {String slug = 'anker'}) =>
      Navigator.of(context).pushNamed(Routes.campaign, arguments: {'slug': slug});

  static void goDynPage(BuildContext context, String slug) =>
      Navigator.of(context).pushNamed(Routes.dynPage, arguments: {'slug': slug});

  static void goVendor(BuildContext context, int vendorId) =>
      Navigator.of(context).pushNamed(Routes.vendor, arguments: {'id': vendorId});

  static void goTryOn(BuildContext context, {int? productId}) =>
      Navigator.of(context).pushNamed(Routes.tryOn, arguments: {'id': productId});

  /// Convenience helpers — strongly-typed nav wrappers.
  static Future<T?> push<T>(BuildContext context, Widget page) =>
      Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => page));

  static Future<T?> pushNamed<T>(BuildContext context, String name,
          {Object? arguments}) =>
      Navigator.of(context).pushNamed<T>(name, arguments: arguments);

  static void goProduct(BuildContext context, int productId) =>
      Navigator.of(context).pushNamed(Routes.product, arguments: {'id': productId});

  /// Open the SHOP browser (sidebar of all categories).
  static void goShop(BuildContext context) =>
      Navigator.of(context).pushNamed(Routes.category);

  /// Open a dedicated single-category page (subcats + sort + grid).
  static void goCategory(BuildContext context, int categoryId) =>
      Navigator.of(context).pushNamed(Routes.collection,
          arguments: {'category_id': categoryId});

  /// Alias used by the home `_CategoryStrip`.
  static void goCollection(BuildContext context, int categoryId) =>
      Navigator.of(context).pushNamed(Routes.collection,
          arguments: {'category_id': categoryId});

  static void goSearchResults(BuildContext context, String query) =>
      Navigator.of(context).pushNamed(Routes.collection,
          arguments: {'search': query});

  /// v2.2.21 — open the shop pre-filtered to a builder "Filtered set" link.
  static void goFilteredCollection(BuildContext context,
      Map<String, dynamic> filters, [String? title]) =>
      Navigator.of(context).pushNamed(Routes.collection, arguments: {
        'filters': filters,
        if (filters['category_id'] != null)
          'category_id': (filters['category_id'] as num).toInt(),
        if (title != null) 'title': title,
      });

  static void goBrand(BuildContext context, int brandValueId, String name) {
    // Anker gets the premium campaign page instead of the plain collection.
    if (name.trim().toLowerCase() == 'anker') {
      goCampaign(context, slug: 'anker');
      return;
    }
    Navigator.of(context).pushNamed(Routes.collection,
        arguments: {'brand_value_id': brandValueId, 'brand_name': name});
  }
}
