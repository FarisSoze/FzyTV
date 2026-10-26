import Foundation
import Network

/// Tiny web server on the Apple TV (local Wi-Fi only, runs only while the QR screen is open).
/// The phone opens it by scanning the QR code to:
///  - add an account (no typing with the remote),
///  - download a backup of all settings, or restore one
///    (so reinstalling with a new certificate loses nothing).
final class LinkServer: ObservableObject {
    @Published var address: String?
    var onAccount: ((Account) -> Void)?
    var onRestore: (() -> Void)?

    private var listener: NWListener?
    private var buffers: [ObjectIdentifier: Data] = [:]

    func start() {
        guard listener == nil else { return }
        for port in [8686, 8687, 8688, 8689] {
            guard let p = NWEndpoint.Port(rawValue: UInt16(port)), let l = try? NWListener(using: .tcp, on: p) else { continue }
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.stateUpdateHandler = { [weak self] st in
                if case .failed = st { DispatchQueue.main.async { self?.address = nil } }
            }
            l.start(queue: .main)
            listener = l
            if let ip = LinkServer.localIP() { address = "http://\(ip):\(port)" }
            return
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    // MARK: HTTP
    private func accept(_ c: NWConnection) {
        c.start(queue: .main)
        receive(c, Data())
    }

    private func receive(_ c: NWConnection, _ soFar: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, err in
            guard let self = self else { return }
            var buf = soFar
            if let d = data { buf.append(d) }
            if let req = HTTPRequest.parse(buf) {
                self.respond(c, req)
            } else if done || err != nil || buf.count > 4 << 20 {
                c.cancel()
            } else {
                self.receive(c, buf)
            }
        }
    }

    private func respond(_ c: NWConnection, _ r: HTTPRequest) {
        var status = "200 OK", type = "text/html; charset=utf-8", body = Data(), extra = ""
        switch (r.method, r.path) {
        case ("GET", "/"), ("GET", "/index.html"):
            body = Data(LinkServer.page.utf8)
        case ("POST", "/api/account"):
            type = "application/json"
            if let j = try? JSONSerialization.jsonObject(with: r.body) as? [String: String],
               let a = Account.make(name: j["name"] ?? "", kind: AccountKind(rawValue: j["kind"] ?? "xtream") ?? .xtream,
                                    server: j["server"] ?? "", username: j["username"] ?? "", password: j["password"] ?? "",
                                    epg: j["epg"] ?? "") {
                onAccount?(a)
                body = Data(#"{"ok":true}"#.utf8)
            } else {
                status = "400 Bad Request"
                body = Data(#"{"ok":false}"#.utf8)
            }
        case ("GET", "/api/backup"):
            type = "application/json"
            extra = "Content-Disposition: attachment; filename=\"iptv-backup.json\"\r\n"
            body = AppStore.shared.exportJSON()
        case ("POST", "/api/restore"):
            type = "application/json"
            if AppStore.shared.importJSON(r.body) {
                onRestore?()
                Library.shared.load(AppStore.shared.active, force: true)
                body = Data(#"{"ok":true}"#.utf8)
            } else {
                status = "400 Bad Request"
                body = Data(#"{"ok":false}"#.utf8)
            }
        default:
            status = "404 Not Found"
            body = Data("not found".utf8)
        }
        let head = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\n\(extra)Cache-Control: no-store\r\nConnection: close\r\n\r\n"
        c.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in c.cancel() })
    }

    // MARK: Local IP (Wi-Fi or Ethernet)
    static func localIP() -> String? {
        var addr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addr) == 0, let first = addr else { return nil }
        defer { freeifaddrs(addr) }
        var best: String?
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            let ifa = cur.pointee
            if let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: ifa.ifa_name)
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: host)
                    if name.hasPrefix("en"), !ip.hasPrefix("169.254"), !ip.hasPrefix("127.") {
                        if best == nil || name == "en0" { best = ip }
                    }
                }
            }
            p = ifa.ifa_next
        }
        return best
    }

    // MARK: The phone page
    static let page = #"""
<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>IPTV Player</title>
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
input{width:100%;padding:13px 14px;border-radius:12px;border:1px solid var(--line);background:#0e0e14;color:#fff;font-size:16px;direction:ltr;text-align:left}
input.rtl{direction:rtl;text-align:right}
button.main{width:100%;margin-top:16px;padding:14px;border:0;border-radius:13px;background:var(--a);color:#1a0d00;font-size:17px;font-weight:800}
button.sec{width:100%;margin-top:10px;padding:13px;border:1px solid var(--line);border-radius:13px;background:#1f1f29;color:#fff;font-size:16px;font-weight:700}
.msg{margin-top:12px;font-weight:700;text-align:center}.ok{color:#5ee08a}.bad{color:#ff6b6b}
.hide{display:none}
</style></head><body>
<h1>📺 IPTV Player</h1><p class="s">الصفحة هذي من جهاز Apple TV حقك، وتشتغل على الواي فاي البيتي بس.</p>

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
<p class="s">تحفظ الحسابات والمفضلة ومكان التوقف في الأفلام والإعدادات. احتفظ فيها، وإذا ثبّت التطبيق من جديد رجّعها من هنا.</p>
<button class="sec" onclick="location.href='/api/backup'">⬇️ تنزيل نسخة احتياطية</button>
<button class="sec" onclick="document.getElementById('f').click()">⬆️ استرجاع من ملف</button>
<input type="file" id="f" accept=".json,application/json" class="hide" onchange="restore(this.files[0])">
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
try{const r=await fetch('/api/account',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)});
if(r.ok)msg('m1','✓ وصل للتلفزيون',true);else msg('m1','تأكد من البيانات',false);}catch(e){msg('m1','ما قدرت أوصل للتلفزيون',false)}}
async function restore(file){if(!file)return;const text=await file.text();
try{const r=await fetch('/api/restore',{method:'POST',headers:{'Content-Type':'application/json'},body:text});
if(r.ok)msg('m2','✓ رجعت الإعدادات',true);else msg('m2','الملف غير صالح',false);}catch(e){msg('m2','ما قدرت أوصل للتلفزيون',false)}}
if(location.hash==='#backup'){document.getElementById('backup').scrollIntoView();}
</script></body></html>
"""#
}

struct HTTPRequest {
    let method: String
    let path: String
    let body: Data

    /// Returns nil until the whole request (headers + body) has arrived.
    static func parse(_ data: Data) -> HTTPRequest? {
        let sep = Data("\r\n\r\n".utf8)
        guard let r = data.range(of: sep) else { return nil }
        guard let head = String(data: data[data.startIndex..<r.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        let parts = (lines.first ?? "").split(separator: " ")
        guard parts.count >= 2 else { return nil }
        var length = 0
        for l in lines.dropFirst() {
            let kv = l.split(separator: ":", maxSplits: 1)
            if kv.count == 2, kv[0].lowercased() == "content-length" { length = Int(kv[1].trimmingCharacters(in: .whitespaces)) ?? 0 }
        }
        let body = data[r.upperBound...]
        guard body.count >= length else { return nil }
        let path = String(parts[1]).components(separatedBy: "?").first ?? "/"
        return HTTPRequest(method: String(parts[0]), path: path, body: Data(body.prefix(length)))
    }
}
