// =============================================================================
// ProductCard — borderless tile used in home rails, category grids,
// wishlist, vendor store, related, search.
//
// Layout per latest spec:
//   • Image with discount badge (top-left) + heart/share (bottom-right)
//   • Name (2 lines)
//   • Current price + crossed-out original price INLINE (same row)
//   • Availability pill (right) — discount % NOT repeated here
//   • Bottom: save amount + (optional) rating
// =============================================================================
import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../api/uellow_api.dart';
import '../../api/uellow_models.dart';
import '../router/uellow_router.dart';
import '../services/admin_mode.dart';
import '../theme/uellow_theme.dart';
import '../screens/admin/admin_product_sheet.dart';
import '../screens/product_screen.dart' show MidStrikePrice;

// v2.2.11 — per-element product-card display map. Designers toggle any
// element of the card per block in the page builder (b.props.card). The
// resolved block carries `props.card` to Flutter; blocks build a
// [CardDisplay] from it and pass it to every ProductCard. Every flag
// defaults to VISIBLE so untouched blocks render exactly as before.
class CardDisplay {
  const CardDisplay({
    this.name = true,
    this.brand = true,
    this.price = true,
    this.compare = true,
    this.discount = true,
    this.save = true,
    this.rating = true,
    this.wishlist = true,
    this.promo = true,
    this.rank = true,
    this.video = true,
    this.priceWatch = true,
    this.badges = true,
    this.infoHeight,
    this.infoBg,
  });

  final bool name, brand, price, compare, discount, save, rating, wishlist,
      promo, rank, video, priceWatch, badges;
  // v2.2.16 — per-block control of the card's BOTTOM (info) area: hiding
  // rows used to leave a blank white strip; now the builder can fix the
  // area's height (`_info_h`, px; null/0 = auto) and recolour it
  // (`_info_bg`, hex) — both live in the same `card` map.
  final double? infoHeight;
  final Color? infoBg;

  /// Build from the builder's `card` map. A missing key = visible (true).
  factory CardDisplay.fromMap(Map? m) {
    if (m == null || m.isEmpty) return const CardDisplay();
    bool v(String k) => m[k] == null ? true : m[k] == true;
    final h = (m['_info_h'] is num) ? (m['_info_h'] as num).toDouble() : 0.0;
    return CardDisplay(
      name: v('name'), brand: v('brand'), price: v('price'),
      compare: v('compare'), discount: v('discount'), save: v('save'),
      rating: v('rating'), wishlist: v('wishlist'), promo: v('promo'),
      rank: v('rank'), video: v('video'), priceWatch: v('price_watch'),
      badges: v('badges'),
      infoHeight: h > 0 ? h : null,
      infoBg: _hex(m['_info_bg']),
    );
  }

  static Color? _hex(dynamic s) {
    if (s is! String || s.isEmpty) return null;
    var h = s.replaceFirst('#', '');
    if (h.length == 6) h = 'FF$h';
    final v = int.tryParse(h, radix: 16);
    return v == null ? null : Color(v);
  }
}

/// v2.2.16 — wraps a card's info section per [CardDisplay]: fixed height
/// (overflow quietly clipped) and/or background colour. Identity when
/// neither is set, so untouched blocks render exactly as before.
Widget cardInfoWrap(CardDisplay d, Widget info) {
  var w = info;
  if (d.infoBg != null) w = ColoredBox(color: d.infoBg!, child: w);
  if (d.infoHeight != null) {
    w = SizedBox(
      height: d.infoHeight,
      child: SingleChildScrollView(
          physics: const NeverScrollableScrollPhysics(), child: w),
    );
  }
  return w;
}

class ProductCard extends StatefulWidget {
  const ProductCard({
    super.key,
    required this.product,
    this.showStockLabel = true,
    this.inFlashSale = false,
    this.onTap,
    this.compact = false,
    this.hideSavePill = false,
    this.hideDiscount = false,
    this.hideFreeShip = false,
    this.hideAvail = false,
    this.rich = false,
    this.surface = 'site',
    this.display = const CardDisplay(),
  });

  // v2.1.34 — backend-controlled "Best seller" placement. Loaded from
  // /app/settings (mobile.app.setting.rank_badge_scope):
  //   'off' (default) · 'category' · 'related' · 'all'.
  static String rankBadgeScope = 'off';

  final UellowProductCard product;
  final bool showStockLabel;
  final bool inFlashSale;
  final VoidCallback? onTap;
  // v2.0.79 — compact: smaller name + price + rating gap (shop screen
  // "All products" grid). hideSavePill: drop the bottom Save+Avail row.
  // v2.0.91 — hideDiscount: also drops the inline discount % pill, the
  // strikethrough compare price, AND the discount image badge for the
  // shop screen "Products" + "Recently arrived" rows per spec.
  final bool compact;
  final bool hideSavePill;
  final bool hideDiscount;
  // v2.1.56 — hideFreeShip: drops the free-shipping photo badge (shop
  // screen "All products" + "Recently arrived" per spec).
  final bool hideFreeShip;
  // v2.1.56 — hideAvail: drops the availability (متاح/نفد) pill — used by
  // the Discount Strip block per spec.
  final bool hideAvail;
  // v2.1.26 — rich layout (category page): coins row, rating+price-trend
  // row, auto-rotating info ticker, availability/FREE/video bottom row.
  final bool rich;
  // v2.1.34 — where this card lives: 'category' | 'related' | 'site'.
  // Matched against [rankBadgeScope] to decide if the quiet best-seller
  // line renders under the name.
  final String surface;
  // v2.2.11 — per-element visibility map from the page builder.
  final CardDisplay display;

  @override
  State<ProductCard> createState() => _ProductCardState();
}

class _ProductCardState extends State<ProductCard> {
  bool _faved = false;

  @override
  void initState() {
    super.initState();
    // v2.1.29 — heart survives navigation: read the session cache.
    _faved = UellowApi.instance.wishlist.isCached(widget.product.id);
  }

  @override
  Widget build(BuildContext context) {
    final product = widget.product;
    final lang = UellowApi.instance.lang;
    final hasDiscount = product.comparePrice != null &&
        product.comparePrice!.amount > product.price.amount;
    final discountPct = product.discountPct;
    final saveAmount = hasDiscount
        ? product.comparePrice!.amount - product.price.amount : 0.0;
    // v2.1.34 — quiet best-seller line under the name, gated by the
    // backend placement setting (off / category / related / all).
    final d = widget.display;
    final showRank = d.rank && product.rank != null &&
        (ProductCard.rankBadgeScope == 'all' ||
         ProductCard.rankBadgeScope == widget.surface);
    // v2.2.11 — fold the per-element map into the existing hide flags so
    // the discount badge/pill, struck price and save pill obey the toggles.
    final hideDiscount = widget.hideDiscount || !d.discount;
    final hideSavePill = widget.hideSavePill || !d.save;

    return GestureDetector(
      onTap: widget.onTap ?? () => UellowRouter.goProduct(context, product.id),
      child: Container(
        decoration: BoxDecoration(
          // v2.2.16 — bottom-area colour from the builder (also paints any
          // leftover space below the info rows in fixed-height grids).
          color: d.infoBg ?? Colors.white,
          borderRadius: UellowRadius.all_lg,
          boxShadow: const [
            BoxShadow(color: Color(0x0A000000), blurRadius: 8, offset: Offset(0, 2)),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: widget.rich
          ? _RichLayout(product: product, lang: lang,
              hasDiscount: hasDiscount, discountPct: discountPct,
              saveAmount: saveAmount, faved: _faved, onFav: _toggleFav,
              showRank: showRank, hideAvail: widget.hideAvail, display: d)
          : widget.inFlashSale
          ? _FlashLayout(product: product, lang: lang,
              hasDiscount: hasDiscount, discountPct: discountPct,
              saveAmount: saveAmount, faved: _faved, onFav: _toggleFav,
              display: d)
          : _StdLayout(product: product, lang: lang,
              // v2.0.91 — when hideDiscount is set, pretend there is no
              // discount AT ALL so the image badge + inline pill + struck
              // compare price all vanish.
              hasDiscount: hideDiscount ? false : hasDiscount,
              discountPct: hideDiscount ? 0 : discountPct,
              saveAmount: saveAmount,
              showStockLabel: hideSavePill ? false : widget.showStockLabel,
              hideSavePill: hideSavePill,
              hideFreeShip: widget.hideFreeShip,
              compact: widget.compact,
              faved: _faved, onFav: _toggleFav,
              showRank: showRank, display: d),
      ),
    );
  }

  Future<void> _toggleFav() async {
    final next = !_faved;
    setState(() => _faved = next);
    try {
      if (next) {
        await UellowApi.instance.wishlist.add(widget.product.id);
      } else {
        await UellowApi.instance.wishlist.remove(widget.product.id);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(next ? 'Added to wishlist' : 'Removed from wishlist'),
        duration: const Duration(seconds: 1),
      ));
    } on UellowApiException catch (e) {
      if (!mounted) return;
      setState(() => _faved = !next);   // revert
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}

// ─── Standard card layout ──────────────────────────────────────────

class _StdLayout extends StatelessWidget {
  const _StdLayout({
    required this.product, required this.lang,
    required this.hasDiscount, required this.discountPct,
    required this.saveAmount, required this.showStockLabel,
    required this.faved, required this.onFav,
    this.compact = false, this.hideSavePill = false,
    this.hideFreeShip = false,
    this.showRank = false,
    this.display = const CardDisplay(),
  });
  final CardDisplay display;
  final UellowProductCard product;
  final String lang;
  final bool hasDiscount;
  final int discountPct;
  final double saveAmount;
  final bool showStockLabel;
  final bool faved;
  final VoidCallback onFav;
  // v2.0.79 — compact: smaller name + price + tighter gap. hideSavePill
  // drops the Save+Avail bottom row entirely (shop "All products" grid).
  // v2.0.79 — discount % now sits next to the STRUCK-THROUGH compare
  // price (not the current price) so "what you save" reads as a unit.
  final bool compact;
  final bool hideSavePill;
  // v2.1.56 — suppress the free-shipping photo badge (shop screen rows).
  final bool hideFreeShip;
  // v2.1.34 — quiet best-seller line under the name (no background).
  final bool showRank;

  @override
  Widget build(BuildContext context) {
    final nameFs   = compact ? 10.5 : 11.0;
    final nameH    = compact ? 26.0 : 30.0;
    final priceFs  = compact ? 12.0 : 13.5;
    final symFs    = compact ? 8.5  : 9.0;
    final cmpFs    = compact ? 8.5  : 9.0;
    final discFs   = compact ? 8.0  : 8.5;
    final padBetweenPriceAndStats = compact ? 2.0 : 4.0;
    // v2.2.40 — bounded cell → photo Expands to absorb slack (no dead gap);
    // unbounded context → 1:1 square fallback so Expanded never asserts.
    return LayoutBuilder(builder: (context, c) {
      final bounded = c.hasBoundedHeight;
      final photo = _Image(product: product, hasDiscount: hasDiscount,
          discountPct: discountPct, faved: faved, onFav: onFav,
          hideFreeShip: hideFreeShip, fill: bounded, display: display);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          bounded ? Expanded(child: photo) : photo,
          // v2.2.16 — info area wrapped so the builder can fix its height
          // and colour (see cardInfoWrap).
          cardInfoWrap(display, Padding(
          padding: EdgeInsets.fromLTRB(8, compact ? 4 : 6, 8, compact ? 6 : 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (display.name) SizedBox(
                height: nameH,
                // v2.1.34 — when the rank line shows, the name drops to 1
                // line so the card's total height never changes.
                child: showRank
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(product.name.current(lang),
                              maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: nameFs, height: 1.25,
                                color: UellowColors.ink,
                                fontWeight: FontWeight.w700,
                              )),
                          const SizedBox(height: 1),
                          _RankLine(product: product),
                        ])
                    : Text(product.name.current(lang),
                        maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: nameFs, height: 1.25,
                          color: UellowColors.ink, fontWeight: FontWeight.w700,
                        )),
              ),
              SizedBox(height: compact ? 2 : 4),
              // Current price + currency, then (if discounted) compare price
              // with the -X% pill IMMEDIATELY adjacent — the user reads
              // "old price ̶7̶ -28%" together.
              // v2.1.87 — the whole price line auto-shrinks to fit the card
              // width (big-number currencies like EGP no longer overlap),
              // and amounts use the currency's own decimals (not hard 3).
              if (display.price) FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Row(crossAxisAlignment: CrossAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min, children: [
                Text(product.price.displayAmount(),
                    style: TextStyle(
                      fontSize: priceFs, fontWeight: FontWeight.w900,
                      color: UellowColors.ink, letterSpacing: -0.3,
                    )),
                const SizedBox(width: 3),
                Text(product.price.displaySymbol(lang),
                    style: TextStyle(
                      fontSize: symFs, fontWeight: FontWeight.w700,
                      color: UellowColors.muted,
                    )),
                if (hasDiscount) ...[
                  if (display.compare) ...[
                    const SizedBox(width: 5),
                    MidStrikePrice(
                        text: product.comparePrice!.displayAmount(),
                        fontSize: cmpFs, color: Colors.black87),
                  ],
                  const SizedBox(width: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: UellowColors.danger,
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: Text('-$discountPct%',
                        style: TextStyle(
                          color: Colors.white, fontSize: discFs,
                          fontWeight: FontWeight.w900, height: 1.0,
                        )),
                  ),
                ],
              ])),
              // v2.1.25 — price-intelligence indicator (drop / lowest-90d).
              if (display.priceWatch && product.priceTrend != null) Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Builder(builder: (_) {
                  final t = product.priceTrend!;
                  final ar2 = lang.toLowerCase().startsWith('ar');
                  final lowest = t['is_lowest'] == true;
                  final down = t['direction'] == 'down';
                  final color = lowest
                      ? const Color(0xFFB8860B)
                      : (down ? UellowColors.successDk : UellowColors.danger);
                  final icon = lowest
                      ? Icons.workspace_premium_outlined
                      : (down ? Icons.trending_down : Icons.trending_up);
                  return Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(icon, size: 11, color: color),
                    const SizedBox(width: 3),
                    Flexible(child: Text(
                        (((t['label'] as Map?)?[ar2 ? 'ar' : 'en']) ?? '')
                            .toString(),
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 9,
                            fontWeight: FontWeight.w800, color: color))),
                  ]);
                }),
              ),
              SizedBox(height: padBetweenPriceAndStats),
              if (display.rating) _StatsRow(product: product, lang: lang),
              if (!hideSavePill) ...[
                const SizedBox(height: 6),
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  if (hasDiscount)
                    Flexible(child: _SavePill(amount: saveAmount,
                        currency: product.price.displaySymbol(lang)))
                  else
                    const SizedBox.shrink(),
                  if (showStockLabel) _AvailPill(product: product),
                ]),
              ],
            ],
          ),
        )),
        ],
      );
    });
  }
}

// v2.0.73 — compact stats line (rating · sales · views). All three are
// optional; the row collapses when nothing relevant is set.
class _StatsRow extends StatelessWidget {
  const _StatsRow({required this.product, required this.lang});
  final UellowProductCard product;
  final String lang;

  String _fmtCount(int n) {
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(n >= 10000 ? 0 : 1)}k';
    return n.toString();
  }

  @override
  Widget build(BuildContext context) {
    final hasRating = product.rating.count > 0 || product.rating.avg > 0;
    final hasSold = product.soldCount > 0;
    final hasViews = product.viewCount > 0;
    if (!hasRating && !hasSold && !hasViews) return const SizedBox.shrink();
    final children = <Widget>[];
    if (hasRating) {
      children.addAll([
        const Icon(Icons.star_rounded, size: 11, color: Color(0xFFFFC107)),
        const SizedBox(width: 2),
        Text(product.rating.avg.toStringAsFixed(1),
            style: const TextStyle(fontSize: 9.5,
                fontWeight: FontWeight.w800, color: UellowColors.ink)),
        if (product.rating.count > 0) ...[
          const SizedBox(width: 2),
          Text('(${_fmtCount(product.rating.count)})',
              style: const TextStyle(fontSize: 9,
                  color: UellowColors.muted, fontWeight: FontWeight.w600)),
        ],
      ]);
    }
    if (hasSold) {
      if (children.isNotEmpty) children.add(const _Dot());
      children.addAll([
        const Icon(Icons.shopping_bag_outlined, size: 10,
            color: UellowColors.muted),
        const SizedBox(width: 2),
        Text(_fmtCount(product.soldCount),
            style: const TextStyle(fontSize: 9.5,
                fontWeight: FontWeight.w700, color: UellowColors.ink)),
      ]);
    }
    if (hasViews) {
      if (children.isNotEmpty) children.add(const _Dot());
      children.addAll([
        const Icon(Icons.visibility_outlined, size: 10,
            color: UellowColors.muted),
        const SizedBox(width: 2),
        Text(_fmtCount(product.viewCount),
            style: const TextStyle(fontSize: 9.5,
                fontWeight: FontWeight.w700, color: UellowColors.ink)),
      ]);
    }
    return Row(children: children);
  }
}

// v2.1.34 — quiet best-seller line: plain gold text under the product
// name, no background, no shadow. Placement controlled from the backend
// (ProductCard.rankBadgeScope).
class _RankLine extends StatelessWidget {
  const _RankLine({required this.product});
  final UellowProductCard product;
  @override
  Widget build(BuildContext context) {
    final ar = UellowApi.instance.lang.toLowerCase().startsWith('ar');
    final label = (((product.rank?['label'] as Map?)?[ar ? 'ar' : 'en'])
        ?? '').toString();
    if (label.isEmpty) return const SizedBox.shrink();
    return Text('🏆 $label',
        maxLines: 1, overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 8.5, height: 1.2,
            fontWeight: FontWeight.w700, color: Color(0xFFB8860B)));
  }
}

class _Dot extends StatelessWidget {
  const _Dot();
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 5),
    child: Container(width: 2.5, height: 2.5,
        decoration: const BoxDecoration(
            color: UellowColors.muted, shape: BoxShape.circle)),
  );
}

// ─── Flash-sale layout — name hidden, big price row + save block ───

class _FlashLayout extends StatelessWidget {
  const _FlashLayout({
    required this.product, required this.lang,
    required this.hasDiscount, required this.discountPct, required this.saveAmount,
    required this.faved, required this.onFav,
    this.display = const CardDisplay(),
  });
  final CardDisplay display;
  final UellowProductCard product;
  final String lang;
  final bool hasDiscount;
  final int discountPct;
  final double saveAmount;
  final bool faved;
  final VoidCallback onFav;

  @override
  Widget build(BuildContext context) {
    // v2.0.62 — Compact pro design: smaller card, lighter typography,
    // styled "Save" pill, no bottom % badge.
    // v2.1.36 — price row reformatted: localized currency symbol (د.ك in
    // Arabic), baseline-tidy layout, old price pushed to the row end; the
    // discount % moved ONTO the photo as a small premium corner badge.
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // v2.1.39 — flash photo overlays rebuilt explicitly (clean image +
      // our own directional badges) so the free-shipping and video labels
      // ALWAYS render and never collide with the discount pill:
      //   discount → top-end · video → top-start · free ship → bottom-start.
      Stack(children: [
        _Image(product: product, hasDiscount: false,
            discountPct: 0, faved: faved, onFav: onFav, clean: true),
        if (discountPct > 0 && display.discount) PositionedDirectional(
          top: 6, end: 6,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                  colors: [Color(0xFFE53935), Color(0xFFB71C1C)]),
              borderRadius: BorderRadius.circular(999),
              boxShadow: const [BoxShadow(
                  color: Color(0x59B71C1C), blurRadius: 6,
                  offset: Offset(0, 2))],
            ),
            child: Text('-$discountPct%',
                style: const TextStyle(color: Colors.white, fontSize: 8.5,
                    fontWeight: FontWeight.w900, letterSpacing: 0.2,
                    height: 1.0)),
          ),
        ),
        if (product.hasVideo && display.video) PositionedDirectional(
          top: 6, start: 6,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2.5),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(5),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.play_arrow_rounded,
                  color: Colors.white, size: 11),
              const SizedBox(width: 2),
              Text(lang == 'ar' ? 'فيديو' : 'VIDEO',
                  style: const TextStyle(color: Colors.white, fontSize: 8,
                      fontWeight: FontWeight.w900, letterSpacing: 0.3)),
            ]),
          ),
        ),
        if (product.badges.contains('free_shipping') && display.badges) PositionedDirectional(
          bottom: 6, start: 6,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2.5),
            decoration: BoxDecoration(
              color: UellowColors.yellow,
              borderRadius: BorderRadius.circular(5),
              boxShadow: const [BoxShadow(
                  color: Color(0x33000000), blurRadius: 4,
                  offset: Offset(0, 2))],
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.local_shipping_outlined, size: 10,
                  color: UellowColors.darkBrown),
              const SizedBox(width: 3),
              Text(lang == 'ar' ? 'شحن مجاني' : 'FREE SHIP',
                  style: const TextStyle(color: UellowColors.darkBrown,
                      fontSize: 8, fontWeight: FontWeight.w900,
                      letterSpacing: 0.2)),
            ]),
          ),
        ),
        // v2.2.20 — bundle badge (purple) top-start.
        if (product.badges.contains('bundle') && display.badges)
          PositionedDirectional(top: 6, start: 6, child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
            decoration: BoxDecoration(
              color: const Color(0xFF7C3AED),
              borderRadius: BorderRadius.circular(5),
              boxShadow: const [BoxShadow(color: Color(0x33000000),
                  blurRadius: 4, offset: Offset(0, 2))],
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.inventory_2_rounded, size: 9,
                  color: Colors.white),
              const SizedBox(width: 3),
              Text(lang == 'ar' ? 'باقة' : 'BUNDLE',
                  style: const TextStyle(color: Colors.white, fontSize: 8,
                      fontWeight: FontWeight.w900, letterSpacing: 0.3)),
            ]),
          )),
        // v2.2.21 — bundle unavailable: dim veil + centered ribbon.
        if (product.badges.contains('bundle_unavailable'))
          Positioned.fill(child: IgnorePointer(child: Container(
            color: Colors.white.withValues(alpha: .55),
            alignment: Alignment.center,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(color: const Color(0xCC111111),
                  borderRadius: BorderRadius.circular(6)),
              child: Text(lang == 'ar' ? 'غير متوفر' : 'UNAVAILABLE',
                  style: const TextStyle(color: Colors.white, fontSize: 9.5,
                      fontWeight: FontWeight.w900, letterSpacing: 0.4)),
            ),
          ))),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // Price row — current price + localized symbol, old price at
          // the end of the row (never crowds the new price).
          // v2.1.56 — struck-through old price sits RIGHT NEXT to the
          // current price (tiny gap), no longer pushed to the row end.
          // v2.2.32 — auto-shrink the whole price row so long SAR/EGP amounts
          // never overlap/overflow in compact cards.
          FittedBox(fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Row(crossAxisAlignment: CrossAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min, children: [
            Text(product.price.amount.toStringAsFixed(3),
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900,
                    color: UellowColors.danger, letterSpacing: -0.2, height: 1.0)),
            const SizedBox(width: 3),
            Text(product.price.displaySymbol(lang),
                style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800,
                    color: Color(0xFFC62828))),
            if (hasDiscount && display.compare) ...[
              const SizedBox(width: 4),
              MidStrikePrice(
                  text: product.comparePrice!.amount.toStringAsFixed(3),
                  fontSize: 9, color: UellowColors.muted),
            ],
          ])),
          if (hasDiscount && display.save) ...[
            const SizedBox(height: 5),
            // v2.0.65 — centered "Save X.XXX KD" pill in the flash card.
            Align(alignment: Alignment.center, child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.centerLeft, end: Alignment.centerRight,
                  colors: [Color(0xFFE6F7EF), Color(0xFFD4F0DD)]),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                    color: UellowColors.successDk.withValues(alpha: 0.18),
                    width: 0.6),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.discount_outlined, size: 9,
                    color: UellowColors.successDk),
                const SizedBox(width: 3),
                Text(lang == 'ar' ? 'وفّر' : 'Save',
                    style: const TextStyle(fontSize: 8.5,
                        fontWeight: FontWeight.w700,
                        color: UellowColors.successDk,
                        letterSpacing: 0.3)),
                const SizedBox(width: 3),
                Text(saveAmount.toStringAsFixed(3),
                    style: const TextStyle(fontSize: 9.5,
                        fontWeight: FontWeight.w900,
                        color: UellowColors.successDk)),
                const SizedBox(width: 2),
                Text(product.price.displaySymbol(lang),
                    style: const TextStyle(fontSize: 7.5,
                        fontWeight: FontWeight.w700,
                        color: UellowColors.successDk)),
              ]),
            )),
          ],
        ]),
      ),
    ]);
  }
}

// ─── Image + badges (shared) ───────────────────────────────────────

class _Image extends StatelessWidget {
  const _Image({
    required this.product, required this.hasDiscount,
    required this.discountPct, required this.faved, required this.onFav,
    this.clean = false,
    this.hideFreeShip = false,
    this.extraBadges = const [],
    this.display = const CardDisplay(),
    this.fill = false,
  });
  final CardDisplay display;
  final UellowProductCard product;
  final bool hasDiscount;
  final int discountPct;
  final bool faved;
  final VoidCallback onFav;
  // v2.2.40 — when true the photo fills the height it's given (e.g. inside an
  // Expanded) instead of forcing a 1:1 square. This lets the card absorb any
  // grid-cell slack into the photo so there's no dead space below the badges.
  final bool fill;
  // v2.1.56 — suppress the free-shipping badge only (shop rows).
  final bool hideFreeShip;
  // v2.1.28 — clean image for the rich card: discount %, free-shipping
  // and rank badges all moved off the photo per design.
  final bool clean;
  // v2.1.32 — overflow badges (beyond the 3-per-bottom-row cap) render
  // ON the photo at the bottom-end (right in EN, left in AR).
  final List<Widget> extraBadges;
  @override
  Widget build(BuildContext context) {
    final content = Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(
            color: const Color(0xFFFAFAFA),
            child: CachedNetworkImage(
              imageUrl: product.image,
              fit: BoxFit.cover,
              // v2.2.37 perf — decode at card resolution, not the full source.
              // A 2-col card is ~half screen; 450px covers high-DPI without
              // holding full-size bitmaps in memory (huge scroll-jank win).
              memCacheWidth: 450,
              placeholder: (_, __) => const ColoredBox(color: UellowColors.border),
              errorWidget: (_, __, ___) => const ColoredBox(color: UellowColors.border),
            ),
          ),
          if (extraBadges.isNotEmpty) PositionedDirectional(
            bottom: 6, end: 6,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              for (var i = 0; i < extraBadges.length; i++) Padding(
                padding: EdgeInsetsDirectional.only(
                    start: i == 0 ? 0 : 3),
                child: extraBadges[i],
              ),
            ]),
          ),
          if (discountPct > 0 && !clean && display.discount) Positioned(
            top: 8, left: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: UellowColors.danger,
                borderRadius: BorderRadius.circular(6),
                boxShadow: [BoxShadow(
                  color: UellowColors.danger.withValues(alpha: 0.5),
                  blurRadius: 8, offset: const Offset(0, 3),
                )],
              ),
              child: Text('-$discountPct%',
                  style: const TextStyle(
                    color: Colors.white, fontSize: 10,
                    fontWeight: FontWeight.w800, letterSpacing: 0.3,
                  )),
            ),
          ),
          if (product.hasVideo && !clean && display.video) Positioned(
            top: 8, right: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(6),
                boxShadow: const [BoxShadow(
                  color: Color(0x40000000), blurRadius: 4, offset: Offset(0, 2),
                )],
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 12),
                const SizedBox(width: 2),
                Text(UellowApi.instance.lang.toLowerCase().startsWith('ar')
                    ? 'فيديو' : 'VIDEO',
                    style: const TextStyle(color: Colors.white, fontSize: 9,
                        fontWeight: FontWeight.w900, letterSpacing: 0.4)),
              ]),
            ),
          ),
          // v2.1.34 — rank badge REMOVED from the photo: it now renders as
          // a quiet text line under the name (see _RankLine), gated by the
          // backend rank_badge_scope setting.
          // v2.0.82 — Free shipping badge (when the product is tagged)
          if (product.badges.contains('free_shipping') && !clean
              && !hideFreeShip && display.badges) Positioned(
            bottom: 8, left: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: UellowColors.yellow,
                borderRadius: BorderRadius.circular(6),
                boxShadow: const [BoxShadow(
                  color: Color(0x33000000), blurRadius: 4, offset: Offset(0, 2),
                )],
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.local_shipping_outlined, size: 11,
                    color: UellowColors.darkBrown),
                const SizedBox(width: 3),
                Text(UellowApi.instance.lang.toLowerCase().startsWith('ar')
                    ? 'شحن مجاني' : 'FREE SHIP',
                    style: const TextStyle(
                      color: UellowColors.darkBrown, fontSize: 9,
                      fontWeight: FontWeight.w900, letterSpacing: 0.3,
                    )),
              ]),
            ),
          ),
          if (display.wishlist) Positioned(bottom: 8, right: 8,
            child: _HeartBtn(filled: faved, onTap: onFav)),
          // شارة صغيرة في الركن تدل على توفّر المنتج للاستلام من المعرض.
          if (product.pickup?.available == true && !clean)
            PositionedDirectional(bottom: 8, start: 8,
              child: Container(
                width: 24, height: 24,
                decoration: BoxDecoration(
                  color: const Color(0xFF2E7D32),
                  shape: BoxShape.circle,
                  boxShadow: const [BoxShadow(color: Color(0x33000000),
                      blurRadius: 4, offset: Offset(0, 2))],
                ),
                child: const Icon(Icons.storefront_outlined,
                    size: 13, color: Colors.white),
              )),
          // v2.2.10 — 🛡️ admin-only chip: opens the product admin
          // dialog (cost / variants / stock / barcode / prices).
          ValueListenableBuilder<bool>(
            valueListenable: AdminMode.isAdmin,
            builder: (ctx, isAdmin, _) => !isAdmin
                ? const SizedBox.shrink()
                // fixed top-right; drops below the VIDEO label when present
                : Positioned(top: product.hasVideo && !clean ? 34 : 6,
                    right: 6,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () =>
                          showAdminProductSheet(ctx, product.id),
                      child: Container(
                        width: 26, height: 26,
                        decoration: BoxDecoration(
                          color: const Color(0xE6241302),
                          shape: BoxShape.circle,
                          border: Border.all(
                              color: const Color(0x66F5C320)),
                          boxShadow: const [BoxShadow(
                              color: Color(0x33000000), blurRadius: 4,
                              offset: Offset(0, 2))],
                        ),
                        child: const Icon(Icons.shield_outlined,
                            size: 13, color: UellowColors.yellow),
                      ),
                    )),
          ),
        ],
      );
    return fill
        ? content
        : AspectRatio(aspectRatio: 1, child: content);
  }
}

class _HeartBtn extends StatelessWidget {
  const _HeartBtn({required this.filled, required this.onTap});
  final bool filled;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      // v2.1.56 — smaller heart per spec (was 32/16).
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 26, height: 26,
        decoration: BoxDecoration(
          color: filled ? UellowColors.danger : const Color(0xF2FFFFFF),
          shape: BoxShape.circle,
          boxShadow: const [BoxShadow(color: Color(0x14000000),
              blurRadius: 6, offset: Offset(0, 2))],
        ),
        child: Icon(filled ? Icons.favorite : Icons.favorite_border,
            size: 13,
            color: filled ? Colors.white : UellowColors.muted),
      ),
    );
  }
}

class _RatingRow extends StatelessWidget {
  const _RatingRow({required this.rating});
  final UellowRating rating;
  @override
  Widget build(BuildContext context) {
    final avgRounded = rating.avg.round();
    return Row(children: [
      for (var i = 0; i < 5; i++) Padding(
        padding: const EdgeInsets.only(right: 1),
        child: Icon(
          i < avgRounded ? Icons.star : Icons.star_border,
          size: 11,
          color: i < avgRounded ? UellowColors.yellow
                                : const Color(0xFFCFCFCF),
        ),
      ),
      const SizedBox(width: 3),
      Text(rating.count > 0 ? rating.avg.toStringAsFixed(1) : '0.0',
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800,
              color: UellowColors.ink)),
      const SizedBox(width: 3),
      Text('(${rating.count})',
          style: const TextStyle(fontSize: 10.5, color: UellowColors.muted)),
    ]);
  }
}

class _SavePill extends StatelessWidget {
  const _SavePill({required this.amount, required this.currency});
  final double amount;
  final String currency;
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: UellowColors.successBg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.local_offer_outlined, size: 10,
            color: UellowColors.successDk),
        const SizedBox(width: 3),
        Text('${amount.toStringAsFixed(3)} $currency',
            style: const TextStyle(fontSize: 10,
                fontWeight: FontWeight.w900, color: UellowColors.successDk)),
      ]),
    );
  }
}

class _AvailPill extends StatelessWidget {
  const _AvailPill({required this.product});
  final UellowProductCard product;
  @override
  Widget build(BuildContext context) {
    final qty = product.qtyAvailable;
    final allowOos = product.allowOutOfStockOrder;
    final ar = UellowApi.instance.lang.toLowerCase().startsWith('ar');
    Color bg, fg; String text;
    if (allowOos) {
      bg = UellowColors.successBg; fg = UellowColors.successDk;
      text = ar ? 'متاح' : 'Available';
    } else if (qty != null && qty <= 0) {
      bg = UellowColors.dangerBg; fg = UellowColors.dangerDk;
      text = ar ? 'نفد' : 'OUT';
    } else if (qty != null && qty <= 5) {
      bg = UellowColors.warnBg; fg = UellowColors.warn;
      text = ar ? 'بقي $qty' : 'Only $qty';
    } else {
      bg = UellowColors.successBg; fg = UellowColors.successDk;
      text = ar ? 'متاح' : 'Available';
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4)),
      child: Text(text,
          style: TextStyle(color: fg, fontSize: 9.5,
              fontWeight: FontWeight.w900, letterSpacing: 0.5)),
    );
  }
}


// ─── Rich layout (v2.1.26 — category page) ──────────────────────────
// image → promo coins → name(2) → price row → rating + price-trend →
// rotating info ticker → availability / FREE / video bottom row.

class _RichLayout extends StatelessWidget {
  const _RichLayout({
    required this.product, required this.lang,
    required this.hasDiscount, required this.discountPct,
    required this.saveAmount, required this.faved, required this.onFav,
    this.showRank = false,
    this.hideAvail = false,
    this.display = const CardDisplay(),
  });
  final CardDisplay display;
  final UellowProductCard product;
  final String lang;
  final bool hasDiscount;
  final int discountPct;
  final double saveAmount;
  final bool faved;
  final VoidCallback onFav;
  // v2.1.34 — quiet best-seller line under the name (no background).
  final bool showRank;
  // v2.1.56 — drop the availability pill (Discount Strip block).
  final bool hideAvail;

  // v2.1.32 — ALL bottom badges in priority order. The first 3 live in
  // the bottom row; everything beyond overflows onto the photo
  // (bottom-end, language-aware).
  List<Widget> _allBadges(bool ar) {
    final out = <Widget>[];
    Widget coin(String emoji, String label, Color bg, Color fg) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
          color: bg, borderRadius: BorderRadius.circular(999),
          boxShadow: const [BoxShadow(color: Color(0x14000000),
              blurRadius: 3, offset: Offset(0, 1))]),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(emoji, style: const TextStyle(fontSize: 8)),
        const SizedBox(width: 2),
        Text(label, style: TextStyle(fontSize: 7.5,
            fontWeight: FontWeight.w900, color: fg, letterSpacing: 0.2)),
      ]),
    );
    if (!hideAvail) out.add(_AvailPill(product: product));
    if (display.priceWatch && product.priceTrend?['is_lowest'] == true) {
      out.add(coin('🔥', ar ? 'أقل سعر' : 'LOWEST',
          const Color(0xFFFFF3E0), const Color(0xFFBF360C)));
    }
    if (display.badges && product.badges.contains('sale')) {
      out.add(coin('⚡', ar ? 'عرض' : 'SALE',
          const Color(0xFFFFEBEE), const Color(0xFFC62828)));
    }
    // v2.1.34 — 🏆 BEST coin removed: the rank now renders as a quiet
    // text line under the name (backend-controlled placement).
    if (display.badges && product.badges.contains('new')) {
      out.add(coin('✨', ar ? 'جديد' : 'NEW',
          const Color(0xFFE3F2FD), const Color(0xFF1565C0)));
    }
    if (display.badges && product.badges.contains('free_shipping')) {
      out.add(Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        decoration: BoxDecoration(color: UellowColors.yellow,
            borderRadius: BorderRadius.circular(4)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.local_shipping_outlined, size: 10,
              color: UellowColors.darkBrown),
          const SizedBox(width: 2),
          Text(ar ? 'شحن مجاني' : 'FREE',
              style: const TextStyle(fontSize: 7.5,
                  fontWeight: FontWeight.w900,
                  color: UellowColors.darkBrown, letterSpacing: 0.2)),
        ]),
      ));
    }
    if (display.video && product.hasVideo) {
      out.add(Container(
        padding: const EdgeInsets.all(2.5),
        decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.75),
            shape: BoxShape.circle),
        child: const Icon(Icons.play_arrow_rounded,
            size: 10, color: Colors.white),
      ));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final ar = lang.toLowerCase().startsWith('ar');
    final badges = _allBadges(ar);
    final bottom = badges.take(3).toList();
    final overflow = badges.skip(3).toList();
    // v2.2.40 — in a bounded-height cell (grids, rails) the photo Expands to
    // absorb slack so there's no dead gap under the badges; in an unbounded
    // context it falls back to a 1:1 square (Expanded would otherwise assert).
    return LayoutBuilder(builder: (context, c) {
      final bounded = c.hasBoundedHeight;
      final photo = _Image(product: product, hasDiscount: hasDiscount,
          discountPct: discountPct, faved: faved, onFav: onFav,
          clean: true, fill: bounded, extraBadges: overflow, display: display);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // v2.1.28 — clean photo; overflow badges land on it bottom-end.
          bounded ? Expanded(child: photo) : photo,
          // v2.2.16 — info area wrapped for builder height/colour control.
          cardInfoWrap(display, Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // ── name (2 lines) — promo coin inline BEFORE the name.
            // v2.1.34 — with the rank line shown, the name drops to 1
            // line so the card height never changes.
            if (display.name) SizedBox(height: 30, child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
              Text.rich(TextSpan(children: [
              if (product.promo != null && display.promo) WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Container(
                  margin: const EdgeInsetsDirectional.only(end: 4),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: _hex(product.promo!['bg'], const Color(0xFFFFF8E1)),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${product.promo!['emoji'] ?? ''} '
                    '${((product.promo!['label'] as Map?)?[lang.toLowerCase().startsWith('ar') ? 'ar' : 'en'] ?? '')}',
                    style: TextStyle(fontSize: 7.5,
                        fontWeight: FontWeight.w900,
                        color: _hex(product.promo!['fg'],
                            const Color(0xFF8B6508))),
                  ),
                ),
              ),
              TextSpan(text: product.name.current(lang)),
            ]),
                  maxLines: showRank ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, height: 1.25,
                      color: UellowColors.ink, fontWeight: FontWeight.w700)),
              if (showRank) ...[
                const SizedBox(height: 1),
                _RankLine(product: product),
              ],
            ])),
            const SizedBox(height: 2),
            // ── price row ── v2.2.32: auto-shrink so long SAR/EGP amounts
            // don't overlap/overflow.
            if (display.price) FittedBox(fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Row(crossAxisAlignment: CrossAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min, children: [
              Text(product.price.amount.toStringAsFixed(3),
                  style: const TextStyle(fontSize: 13.5,
                      fontWeight: FontWeight.w900,
                      color: UellowColors.ink, letterSpacing: -0.3)),
              const SizedBox(width: 3),
              Text(product.price.displaySymbol(lang),
                  style: const TextStyle(fontSize: 9,
                      fontWeight: FontWeight.w700, color: UellowColors.muted)),
              if (hasDiscount) ...[
                if (display.compare) ...[
                  const SizedBox(width: 5),
                  MidStrikePrice(
                      text: product.comparePrice!.amount.toStringAsFixed(3),
                      fontSize: 9, color: Colors.black87),
                ],
                if (display.discount) ...[
                  const SizedBox(width: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
                    decoration: BoxDecoration(color: UellowColors.danger,
                        borderRadius: BorderRadius.circular(3)),
                    child: Text('-$discountPct%', style: const TextStyle(
                        color: Colors.white, fontSize: 8.5,
                        fontWeight: FontWeight.w900, height: 1.0)),
                  ),
                ],
              ],
            ])),
            const SizedBox(height: 2),
            // ── FULL 5 stars + (count) + price-intelligence indicator ──
            if (display.rating) SizedBox(height: 14, child: Row(children: [
              for (var i = 0; i < 5; i++) Icon(
                i < product.rating.avg.round()
                    ? Icons.star_rounded : Icons.star_outline_rounded,
                size: 11,
                color: i < product.rating.avg.round()
                    ? const Color(0xFFFFC107) : const Color(0xFFCFCFCF),
              ),
              const SizedBox(width: 3),
              Text('(${product.rating.count})', style: const TextStyle(
                  fontSize: 9, color: UellowColors.muted,
                  fontWeight: FontWeight.w600)),
              if (display.priceWatch && product.priceTrend != null) ...[
                const SizedBox(width: 6),
                Builder(builder: (_) {
                  final t = product.priceTrend!;
                  final dir = (t['direction'] ?? 'stable').toString();
                  final lowest = t['is_lowest'] == true;
                  final down = dir == 'down' || lowest;
                  final stable = dir == 'stable' && !lowest;
                  // v2.1.28 — stable gets its OWN look (flat blue icon).
                  final color = stable
                      ? const Color(0xFF1565C0)
                      : (down ? UellowColors.successDk : UellowColors.danger);
                  final icon = stable
                      ? Icons.trending_flat
                      : (down ? Icons.arrow_downward : Icons.arrow_upward);
                  final pct = (t['change_pct'] as num?)?.toDouble() ?? 0;
                  return Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(icon, size: 11, color: color),
                    if (!stable && pct > 0) Text('${pct.toStringAsFixed(0)}%',
                        style: TextStyle(fontSize: 9,
                            fontWeight: FontWeight.w800, color: color)),
                  ]);
                }),
              ],
            ])),
            const SizedBox(height: 2),
            // ── rotating info ticker ──
            SizedBox(height: 14, child: _InfoTicker(
                product: product, ar: ar,
                saveAmount: hasDiscount ? saveAmount : 0,
                showRank: showRank)),
            const SizedBox(height: 3),
            // ── bottom: max 3 badges; the rest moved onto the photo ──
            SizedBox(height: 17, child: Row(children: [
              for (var i = 0; i < bottom.length; i++) Padding(
                padding: EdgeInsetsDirectional.only(start: i == 0 ? 0 : 4),
                child: bottom[i],
              ),
            ])),
          ]),
        )),
        ],
      );
    });
  }
}

Color _hex(Object? raw, Color fallback) {
  try {
    var s = (raw ?? '').toString().replaceAll('#', '');
    if (s.length == 6) s = 'FF$s';
    return Color(int.parse(s, radix: 16));
  } catch (_) {
    return fallback;
  }
}

/// Vertically rotating one-line ticker (slides up every ~2.4 s) with the
/// card's soft facts: save amount, fast delivery, views, sales, rank.
class _InfoTicker extends StatefulWidget {
  const _InfoTicker({required this.product, required this.ar,
      required this.saveAmount, this.showRank = false});
  final UellowProductCard product;
  final bool ar;
  final double saveAmount;
  // v2.1.34 — rank phrase obeys the backend placement setting too.
  final bool showRank;
  @override
  State<_InfoTicker> createState() => _InfoTickerState();
}

class _InfoTickerState extends State<_InfoTicker> {
  late final List<String> _items;
  int _i = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    final p = widget.product;
    final ar = widget.ar;
    // v2.1.30 — views + cart-adds added; trimmed phrases; ENDLESS loop.
    _items = [
      if (widget.saveAmount > 0)
        (ar ? '💰 وفّر ${widget.saveAmount.toStringAsFixed(3)} ${p.price.displaySymbol("ar")} الآن'
            : '💰 Save ${widget.saveAmount.toStringAsFixed(3)} ${p.price.displaySymbol("en")} now'),
      // World (China dropship) ships in days — never "in hours". Local Kuwait
      // stock keeps the fast-delivery line.
      p.isWorld
          ? (ar ? '🚚 شحن دولي سريع من الصين' : '🚚 Fast worldwide shipping')
          : (ar ? '🚚 توصيل سريع خلال ساعات' : '🚚 Fast delivery in hours'),
      if (p.viewCount > 0)
        (ar ? '👁 شاهده ${_fmt(p.viewCount)} شخص'
            : '👁 Viewed by ${_fmt(p.viewCount)} people'),
      if (p.cartAdds > 0)
        (ar ? '🛒 أضافه ${_fmt(p.cartAdds)} شخص للسلة'
            : '🛒 ${_fmt(p.cartAdds)} people added to cart'),
      if (p.soldCount > 0)
        (ar ? '✅ أكثر من ${_fmt(p.soldCount)} عملية شراء'
            : '✅ Over ${_fmt(p.soldCount)} purchases'),
      if (p.rank != null && widget.showRank)
        (ar ? '🏆 الأفضل مبيعاً في ${_short((p.rank!['category'] as Map?)?['ar'] ?? '')}'
            : '🏆 Best seller in ${_short((p.rank!['category'] as Map?)?['en'] ?? '')}'),
    ];
    _scheduleNext();
  }

  // Self-rescheduling chain — survives anything Timer.periodic might
  // silently drop; the rotation NEVER stops.
  void _scheduleNext() {
    if (_items.length <= 1) return;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 2400), () {
      if (!mounted) return;
      setState(() => _i = (_i + 1) % _items.length);
      _scheduleNext();
    });
  }

  String _fmt(int n) => n >= 1000
      ? '${(n / 1000).toStringAsFixed(n >= 10000 ? 0 : 1)}K' : '$n';
  String _short(Object s) {
    final t = s.toString();
    return t.length > 16 ? '${t.substring(0, 15)}…' : t;
  }

  @override
  void dispose() { _timer?.cancel(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const SizedBox.shrink();
    return ClipRect(child: AnimatedSwitcher(
      duration: const Duration(milliseconds: 380),
      transitionBuilder: (child, anim) => SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 1), end: Offset.zero).animate(anim),
        child: FadeTransition(opacity: anim, child: child),
      ),
      child: Align(
        key: ValueKey(_i),
        alignment: AlignmentDirectional.centerStart,
        child: Text(_items[_i],
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 9.5,
                fontWeight: FontWeight.w500,   // deliberately NOT bold
                color: UellowColors.text)),
      ),
    ));
  }
}
