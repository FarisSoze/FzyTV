import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../core/models.dart';
import '../core/net.dart';
import '../core/platform.dart';
import 'library.dart';
import 'store.dart';

/// Small web server on the TV (home network only, runs only while the QR screen is open).
/// The phone opens it by scanning the QR code to add a subscription without typing with the
/// remote, or to download or restore a backup. Same page and backup file as the Apple TV.
///
/// Every address carries a random token, so only the phone that scanned the QR can use it.
class LinkServer {
  LinkServer({this.onAccount, this.onRestore, AppStore? store, this.reloadLibrary = true}) : _store = store ?? AppStore.shared;

  final void Function(Account a)? onAccount;
  final void Function()? onRestore;
  final AppStore _store;
  final bool reloadLibrary;

  HttpServer? _server;
  final String token = _randomToken();

  /// http://<tv ip>:<port>/<token>/ once started, null while starting or when the TV has no
  /// home-network address.
  String? address;

  static const ports = [8686, 8687, 8688, 8689];
  static const _maxBody = 4 << 20;

  static String _randomToken() {
    final r = Random.secure();
    return List.generate(12, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  /// Starts listening. [host] is only for tests; the TV uses its own home-network address.
  Future<String?> start({String? host}) async {
    if (_server != null) return address;
    final ip = host ?? await localIP();
    if (ip == null) return null;
    for (final port in ports) {
      try {
        final s = await HttpServer.bind(InternetAddress.anyIPv4, port);
        _server = s;
        address = 'http://$ip:$port/$token/';
        s.listen(_handle, onError: (_) {});
        return address;
      } catch (_) {}
    }
    return null;
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    address = null;
    await s?.close(force: true);
  }

  /// The TV's address on the home network (Wi-Fi or cable).
  static Future<String?> localIP() async {
    try {
      final list = await NetworkInterface.list(type: InternetAddressType.IPv4);
      String? best;
      for (final i in list) {
        for (final a in i.addresses) {
          if (a.isLoopback || !isPrivate(a)) continue;
          // Prefer the usual home ranges over anything else private.
          if (best == null || a.address.startsWith('192.168.')) best = a.address;
        }
      }
      return best;
    } catch (_) {
      return null;
    }
  }

  /// Home-network (private) IPv4 address, or loopback.
  static bool isPrivate(InternetAddress a) {
    if (a.type != InternetAddressType.IPv4) return a.isLoopback;
    final b = a.rawAddress;
    return b[0] == 10 ||
        b[0] == 127 ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168) ||
        (b[0] == 169 && b[1] == 254);
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    res.headers.set('Cache-Control', 'no-store');
    try {
      final remote = req.connectionInfo?.remoteAddress;
      if (remote == null || !isPrivate(remote)) return await _send(res, 403, 'text/plain', 'forbidden');
      final segs = req.uri.pathSegments;
      if (segs.isEmpty || segs.first != token) return await _send(res, 404, 'text/plain', 'not found');
      // Without the trailing slash the page's relative "api/..." links would miss the token.
      if (segs.length == 1 && !req.uri.path.endsWith('/')) {
        res.statusCode = 302;
        res.headers.set('Location', '/$token/');
        return await res.close();
      }
      final path = segs.skip(1).where((s) => s.isNotEmpty).join('/');
      switch ((req.method, path)) {
        case ('GET', ''):
        case ('GET', 'index.html'):
          return await _send(res, 200, 'text/html; charset=utf-8', phonePage);
        case ('POST', 'api/account'):
          final body = await _read(req);
          final j = body == null ? null : jsonDecode(body);
          if (j is! Map) return await _json(res, 400, false);
          String s(String k) => j[k] is String ? j[k] as String : '';
          final a = Account.make(
            name: s('name'),
            kind: s('kind') == 'm3u' ? AccountKind.m3u : AccountKind.xtream,
            server: s('server'),
            username: s('username'),
            password: s('password'),
            epg: s('epg'),
          );
          if (a == null) return await _json(res, 400, false);
          _store.add(a);
          onAccount?.call(a);
          return await _json(res, 200, true);
        case ('GET', 'api/backup'):
          res.headers.set('Content-Disposition', 'attachment; filename="fzytv-backup.json"');
          return await _send(res, 200, 'application/json; charset=utf-8', _store.exportJson());
        case ('GET', 'api/diagnostics'):
          if (!isTizen) return await _send(res, 404, 'text/plain', 'not found');
          res.headers.set('Content-Disposition', 'attachment; filename="fzytv-diagnostics.txt"');
          return await _send(res, 200, 'text/plain; charset=utf-8', Net.diagnosticReport());
        case ('POST', 'api/restore'):
          final body = await _read(req);
          if (body == null || !_store.importJson(body)) return await _json(res, 400, false);
          if (reloadLibrary) Library.shared.load(_store.active, force: true);
          onRestore?.call();
          return await _json(res, 200, true);
      }
      return await _send(res, 404, 'text/plain', 'not found');
    } catch (_) {
      try {
        await _json(res, 400, false);
      } catch (_) {}
    }
  }

  static Future<String?> _read(HttpRequest req) async {
    final bytes = <int>[];
    await for (final chunk in req) {
      bytes.addAll(chunk);
      if (bytes.length > _maxBody) return null;
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  static Future<void> _json(HttpResponse res, int status, bool ok) =>
      _send(res, status, 'application/json', ok ? '{"ok":true}' : '{"ok":false}');

  static Future<void> _send(HttpResponse res, int status, String type, String body) async {
    res.statusCode = status;
    res.headers.contentType = ContentType.parse(type);
    res.write(body);
    await res.close();
  }

  /// The phone page (Arabic). Same as the Apple TV's, plus pasting a backup as text.
  /// Links are relative so they keep the token.
  static const phonePage = r'''
<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>FzyTV</title>
<style>
:root{--a:#ff8c38;--bg:#0b0b10;--card:#17171f;--t:#fff;--t2:#a0a0ad;--line:#2a2a35}
*{box-sizing:border-box}body{margin:0;font-family:-apple-system,system-ui,sans-serif;background:var(--bg);color:var(--t);padding:20px 16px 40px}
h1{font-size:24px;margin:6px 0 2px}p.s{color:var(--t2);margin:0 0 18px;font-size:14px}
.card{background:var(--card);border-radius:18px;padding:18px;margin-bottom:16px;border:1px solid var(--line)}
h2{font-size:17px;margin:0 0 12px}
.seg{display:flex;background:#0e0e14;border-radius:12px;padding:3px;margin-bottom:12px}
.seg button{flex:1;border:0;background:none;color:var(--t2);padding:10px;border-radius:9px;font:inherit;font-weight:700}
.seg button.on{background:#2c2c38;color:#fff}
label{display:block;font-size:13px;color:var(--t2);margin:10px 0 6px}
input,textarea{width:100%;padding:13px 14px;border-radius:12px;border:1px solid var(--line);background:#0e0e14;color:#fff;font-size:16px;direction:ltr;text-align:left}
textarea{height:110px;font-size:13px;font-family:monospace}
input.rtl{direction:rtl;text-align:right}
button.main{width:100%;margin-top:16px;padding:14px;border:0;border-radius:13px;background:var(--a);color:#1a0d00;font-size:17px;font-weight:800}
button.sec{width:100%;margin-top:10px;padding:13px;border:1px solid var(--line);border-radius:13px;background:#1f1f29;color:#fff;font-size:16px;font-weight:700}
.msg{margin-top:12px;font-weight:700;text-align:center}.ok{color:#5ee08a}.bad{color:#ff6b6b}
.hide{display:none}
</style></head><body>
<h1>📺 FzyTV</h1><p class="s">الصفحة هذي من التلفزيون نفسه، وتشتغل على الواي فاي البيتي بس، وتقفل لما تطلع من شاشة الباركود.</p>

<div class="card" id="add">
<h2>إضافة اشتراك</h2>
<div class="seg"><button id="kx" class="on" onclick="k('xtream')">Xtream Codes</button><button id="km" onclick="k('m3u')">رابط M3U</button></div>
<label>اسم الحساب (اختياري)</label><input id="name" class="rtl" placeholder="مثلاً: اشتراك البيت">
<label id="sl">رابط السيرفر</label><input id="server" inputmode="url" placeholder="http://example.com:8080">
<div id="xf"><label>اسم المستخدم</label><input id="username" autocapitalize="off" autocorrect="off">
<label>كلمة السر</label><input id="password" autocapitalize="off" autocorrect="off"></div>
<div id="mf" class="hide"><label>رابط دليل البرامج XMLTV (اختياري)</label><input id="epg" inputmode="url"></div>
<button class="main" onclick="send()">أرسل للتلفزيون</button>
<div class="msg" id="m1"></div>
</div>

<div class="card" id="backup">
<h2>النسخة الاحتياطية</h2>
<p class="s">تحفظ الحسابات والمفضلة ومكان التوقف في الأفلام والإعدادات. نفس الملف يشتغل على Apple TV وويندوز والتلفزيون.</p>
<button class="sec" onclick="location.href='api/backup'">⬇️ تنزيل نسخة احتياطية</button>
<button class="sec" onclick="document.getElementById('f').click()">⬆️ استرجاع من ملف</button>
<input type="file" id="f" accept=".json,application/json" class="hide" onchange="pick(this.files[0])">
<label>أو الصق محتوى الملف هنا</label><textarea id="paste" placeholder='{"backupVersion":2, ...}'></textarea>
<button class="sec" onclick="restore(document.getElementById('paste').value)">استرجاع النص الملصوق</button>
<div class="msg" id="m2"></div>
</div>

<script>
let kind='xtream';
function k(v){kind=v;document.getElementById('kx').classList.toggle('on',v==='xtream');document.getElementById('km').classList.toggle('on',v==='m3u');
document.getElementById('xf').classList.toggle('hide',v!=='xtream');document.getElementById('mf').classList.toggle('hide',v==='xtream');
document.getElementById('sl').textContent=v==='xtream'?'رابط السيرفر':'رابط قائمة M3U';}
function msg(id,t,ok){const e=document.getElementById(id);e.textContent=t;e.className='msg '+(ok?'ok':'bad');}
async function send(){const v=id=>document.getElementById(id).value.trim();
const body={kind,name:v('name'),server:v('server'),username:v('username'),password:v('password'),epg:v('epg')};
if(!body.server){msg('m1','اكتب الرابط',false);return}
try{const r=await fetch('api/account',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)});
if(r.ok)msg('m1','✓ وصل للتلفزيون',true);else msg('m1','تأكد من البيانات',false);}catch(e){msg('m1','ما قدرت أوصل للتلفزيون. افتح شاشة الباركود في التلفزيون وصوّره من جديد',false)}}
async function pick(file){if(file)restore(await file.text());}
async function restore(text){if(!text||!text.trim()){msg('m2','الصق محتوى الملف أول',false);return}
try{const r=await fetch('api/restore',{method:'POST',headers:{'Content-Type':'application/json'},body:text});
if(r.ok)msg('m2','✓ رجعت الإعدادات',true);else msg('m2','الملف غير صالح',false);}catch(e){msg('m2','ما قدرت أوصل للتلفزيون',false)}}
if(location.hash==='#backup'){document.getElementById('backup').scrollIntoView();}
</script></body></html>
''';
}
