import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';

/// Lightweight local HTTP server powering a Dual-Screen / Tablet Customer Display.
/// Any second monitor browser (`http://localhost:8765`) or counter tablet on the
/// same shop Wi-Fi (`http://<PC-IP>:8765`) displays the live cart, Total Savings,
/// and Grand Total in real time.
class CustomerDisplayServer {
  CustomerDisplayServer._();
  static final CustomerDisplayServer instance = CustomerDisplayServer._();

  HttpServer? _server;
  int _port = 8765;
  Map<String, dynamic> _state = {
    'shopName': 'QuickBill POS',
    'currency': 'Rs.',
    'items': <Map<String, dynamic>>[],
    'subtotal': 0.0,
    'itemDiscount': 0.0,
    'billDiscount': 0.0,
    'savings': 0.0,
    'total': 0.0,
    'cashPaid': null,
    'change': null,
    'updatedAt': DateTime.now().millisecondsSinceEpoch,
  };

  bool get isRunning => _server != null;
  int get port => _port;

  /// Updates the live cart snapshot served to connected customer displays.
  void updateSnapshot({
    required String shopName,
    required String currency,
    required List<Map<String, dynamic>> items,
    required double subtotal,
    required double savings,
    required double total,
    double itemDiscount = 0.0,
    double billDiscount = 0.0,
    double? cashPaid,
    double? change,
  }) {
    final effectiveSavings =
        savings > 0 ? savings : (itemDiscount + billDiscount);
    _state = {
      'shopName': shopName,
      'currency': currency,
      'items': items,
      'subtotal': subtotal,
      'itemDiscount': itemDiscount,
      'billDiscount': billDiscount,
      'savings': effectiveSavings,
      'total': total,
      'cashPaid': cashPaid,
      'change': change,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    };
  }

  /// Starts the local HTTP server and returns the best LAN/localhost URL.
  Future<String> start({int preferredPort = 8765}) async {
    if (_server != null) {
      return await getDisplayUrl();
    }
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, preferredPort);
      _port = _server!.port;
    } catch (_) {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      _port = _server!.port;
    }

    _server!.listen((HttpRequest req) async {
      try {
        if (req.uri.path == '/api/state') {
          req.response.headers.contentType = ContentType.json;
          req.response.headers.set('Cache-Control', 'no-store');
          req.response.write(jsonEncode(_state));
        } else {
          req.response.headers.contentType = ContentType.html;
          req.response.write(_buildCustomerHtml());
        }
      } catch (e) {
        debugPrint('CustomerDisplayServer request error: $e');
      } finally {
        await req.response.close();
      }
    });

    return await getDisplayUrl();
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  Future<String> getDisplayUrl() async {
    try {
      final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && !addr.address.startsWith('169.254.')) {
            return 'http://${addr.address}:$_port';
          }
        }
      }
    } catch (_) {}
    return 'http://localhost:$_port';
  }

  String _buildCustomerHtml() {
    return '''<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8"/>
<meta name="viewport" content="width=device-width,initial-scale=1"/>
<title>QuickBill Customer Display</title>
<style>
  *{box-sizing:border-box;margin:0;padding:0;font-family:system-ui,-apple-system,sans-serif;}
  body{background:#0F172A;color:#F8FAFC;height:100vh;display:flex;flex-direction:column;padding:28px;}
  .header{display:flex;justify-content:space-between;align-items:center;border-bottom:1px solid #334155;padding-bottom:16px;margin-bottom:20px;}
  .shop{font-size:28px;font-weight:800;color:#10B981;}
  .badge{background:#10B98122;color:#34D399;padding:6px 14px;border-radius:999px;font-size:14px;font-weight:700;}
  .items{flex:1;overflow-y:auto;display:flex;flex-direction:column;gap:10px;}
  .row{display:flex;justify-content:space-between;align-items:center;background:#1E293B;padding:14px 18px;border-radius:12px;border:1px solid #334155;gap:16px;}
  .row-left{min-width:0;flex:1;}
  .name{font-size:20px;font-weight:700;word-break:break-word;}
  .meta-line{display:flex;flex-wrap:wrap;align-items:center;gap:8px;margin-top:4px;}
  .meta{font-size:15px;color:#94A3B8;}
  .disc-pill{background:#10B98126;border:1px solid #10B98166;color:#34D399;padding:2px 9px;border-radius:999px;font-size:13px;font-weight:700;}
  .price-col{text-align:right;flex-shrink:0;}
  .old-price{font-size:14px;color:#94A3B8;text-decoration:line-through;font-weight:600;}
  .price{font-size:22px;font-weight:800;color:#34D399;}
  .empty{flex:1;display:flex;flex-direction:column;align-items:center;justify-content:center;color:#94A3B8;text-align:center;}
  .empty h1{font-size:40px;color:#F8FAFC;margin-bottom:10px;}
  .footer{margin-top:20px;border-top:2px solid #334155;padding-top:18px;display:flex;justify-content:space-between;align-items:flex-end;gap:24px;flex-wrap:wrap;}
  .breakdown{display:flex;flex-direction:column;gap:6px;min-width:260px;}
  .b-row{display:flex;justify-content:space-between;gap:20px;font-size:16px;color:#CBD5E1;font-weight:600;}
  .b-row.disc{color:#34D399;}
  .savings{margin-top:4px;background:#10B98122;border:1px solid #10B98188;color:#34D399;padding:10px 16px;border-radius:12px;font-size:19px;font-weight:800;}
  .total-box{text-align:right;margin-left:auto;}
  .total-label{font-size:15px;color:#94A3B8;text-transform:uppercase;letter-spacing:1px;}
  .total-val{font-size:46px;font-weight:900;color:#F59E0B;line-height:1.1;}
  .pay-strip{margin-top:8px;display:flex;justify-content:flex-end;gap:12px;flex-wrap:wrap;}
  .pay-pill{background:#1E293B;border:1px solid #334155;color:#E2E8F0;padding:6px 12px;border-radius:10px;font-size:15px;font-weight:700;}
  .pay-pill.change{background:#3B82F622;border-color:#3B82F688;color:#93C5FD;}
</style>
</head>
<body>
  <div class="header">
    <div id="shop" class="shop">QuickBill POS</div>
    <div class="badge">LIVE CUSTOMER DISPLAY</div>
  </div>
  <div id="items" class="items"></div>
  <div id="footer" class="footer" style="display:none;">
    <div id="breakdown" class="breakdown"></div>
    <div class="total-box">
      <div class="total-label">Total / මුළු එකතුව</div>
      <div id="total" class="total-val">Rs. 0.00</div>
      <div id="payStrip" class="pay-strip" style="display:none;"></div>
    </div>
  </div>
<script>
  let lastTs = 0;
  function esc(s) {
    return String(s ?? '').replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;');
  }
  function money(cur, v) {
    return cur + ' ' + Number(v || 0).toFixed(2);
  }
  async function poll() {
    try {
      const r = await fetch('/api/state', {cache:'no-store'});
      const d = await r.json();
      if (d.updatedAt === lastTs) return;
      lastTs = d.updatedAt;
      document.getElementById('shop').textContent = d.shopName || 'QuickBill POS';
      const cur = d.currency || 'Rs.';
      const itemsEl = document.getElementById('items');
      const footerEl = document.getElementById('footer');
      if (!d.items || d.items.length === 0) {
        itemsEl.innerHTML = '<div class="empty"><h1>Welcome! / ආයුබෝවන්!</h1><p style="font-size:20px;">Ready for your next purchase</p></div>';
        footerEl.style.display = 'none';
      } else {
        itemsEl.innerHTML = d.items.map(it => {
          const disc = Number(it.discount || 0);
          const tot = Number(it.total || 0);
          const gross = Number(it.grossTotal != null ? it.grossTotal : (tot + disc));
          const pct = Number(it.discountPercent || 0);
          const pctTxt = pct > 0.05 ? ' (' + pct.toFixed(pct % 1 === 0 ? 0 : 1) + '% OFF)' : '';
          const discBadge = disc > 0.005
            ? '<span class="disc-pill">වට්ටම / Disc: -' + money(cur, disc) + pctTxt + '</span>'
            : '';
          const oldPriceHtml = disc > 0.005
            ? '<div class="old-price">' + money(cur, gross) + '</div>'
            : '';
          return '<div class="row">'
            + '<div class="row-left">'
              + '<div class="name">' + esc(it.name) + '</div>'
              + '<div class="meta-line">'
                + '<span class="meta">' + esc(it.qty) + ' × ' + money(cur, it.unitPrice) + '</span>'
                + discBadge
              + '</div>'
            + '</div>'
            + '<div class="price-col">'
              + oldPriceHtml
              + '<div class="price">' + money(cur, tot) + '</div>'
            + '</div>'
          + '</div>';
        }).join('');
        itemsEl.scrollTop = itemsEl.scrollHeight;
        footerEl.style.display = 'flex';
        document.getElementById('total').textContent = money(cur, d.total);

        const itemDisc = Number(d.itemDiscount || 0);
        const billDisc = Number(d.billDiscount || 0);
        const savings = Number(d.savings || (itemDisc + billDisc));
        const breakdownEl = document.getElementById('breakdown');
        let bHtml = '';
        if (savings > 0.005) {
          bHtml += '<div class="b-row"><span>Subtotal / උප එකතුව</span><span>' + money(cur, d.subtotal) + '</span></div>';
          if (itemDisc > 0.005) {
            bHtml += '<div class="b-row disc"><span>Item Discount / භාණ්ඩ වට්ටම්</span><span>-' + money(cur, itemDisc) + '</span></div>';
          }
          if (billDisc > 0.005) {
            bHtml += '<div class="b-row disc"><span>Bill Discount / බිල් වට්ටම</span><span>-' + money(cur, billDisc) + '</span></div>';
          }
          bHtml += '<div class="savings">සම්පූර්ණ ලාභය / Total Savings: ' + money(cur, savings) + '</div>';
        }
        breakdownEl.innerHTML = bHtml;
        breakdownEl.style.display = bHtml ? 'flex' : 'none';

        const payEl = document.getElementById('payStrip');
        if (d.cashPaid != null && Number(d.cashPaid) > 0) {
          let pHtml = '<div class="pay-pill">Cash / දුන් මුදල: ' + money(cur, d.cashPaid) + '</div>';
          if (d.change != null && Number(d.change) >= 0) {
            pHtml += '<div class="pay-pill change">Change / ඉතිරි මුදල: ' + money(cur, d.change) + '</div>';
          }
          payEl.innerHTML = pHtml;
          payEl.style.display = 'flex';
        } else {
          payEl.innerHTML = '';
          payEl.style.display = 'none';
        }
      }
    } catch (_) {}
  }
  setInterval(poll, 350);
  poll();
</script>
</body>
</html>''';
  }
}
