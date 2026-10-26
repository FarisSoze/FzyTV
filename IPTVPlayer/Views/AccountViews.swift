import SwiftUI
import CoreImage.CIFilterBuiltins

/// First launch: nothing set up yet.
struct WelcomeView: View {
    var body: some View {
        VStack(spacing: 30.k) {
            HStack(spacing: 18.k) {
                Image(systemName: "play.tv.fill").font(.system(size: 70.k)).foregroundStyle(Theme.accent)
                Text("FzyTvOS").font(.th(64, .medium))
            }
            Text("أضف اشتراكك عشان تبدأ".tw).font(.th(36)).foregroundStyle(.secondary)
            PhoneLinkView(mode: .add)
        }
        .padding(60.k)
    }
}

/// Add an account: scan the QR with your phone (fast) or type it with the remote.
struct AddAccountView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = AppStore.shared
    @State private var kind: AccountKind = .xtream
    @State private var name = ""
    @State private var server = ""
    @State private var user = ""
    @State private var pass = ""
    @State private var epg = ""
    @State private var error: String?

    var body: some View {
        HStack(alignment: .top, spacing: 80.k) {
            PhoneLinkView(mode: .add, onDone: { dismiss() })
                .frame(width: 720.k)

            VStack(alignment: .leading, spacing: 24.k) {
                Text("أو أدخلها بالريموت".tw).font(.th(38, .medium))
                Picker("النوع", selection: $kind) {
                    Text("Xtream Codes").tag(AccountKind.xtream)
                    Text("رابط M3U").tag(AccountKind.m3u)
                }
                .pickerStyle(.segmented)
                TextField("اسم الحساب (اختياري)", text: $name)
                TextField(kind == .xtream ? "رابط السيرفر  http://host:port" : "رابط M3U", text: $server)
                    .keyboardType(.URL)
                if kind == .xtream {
                    TextField("اسم المستخدم", text: $user)
                    SecureField("كلمة السر", text: $pass)
                } else {
                    TextField("رابط دليل البرامج XMLTV (اختياري)", text: $epg).keyboardType(.URL)
                }
                if let e = error { Text(e).foregroundStyle(.red) }
                Button {
                    if let a = Account.make(name: name, kind: kind, server: server, username: user, password: pass, epg: epg) {
                        store.add(a); dismiss()
                    } else {
                        error = "تأكد من الرابط واسم المستخدم وكلمة السر"
                    }
                } label: { Label("حفظ", systemImage: "checkmark") }
            }
            .frame(maxWidth: 800.k)
        }
        .padding(60.k)
    }
}

/// QR code that opens a page on your phone (same Wi-Fi) served by the Apple TV itself.
/// There you add an account, or download / restore a backup of all your settings.
struct PhoneLinkView: View {
    enum Mode { case add, backup }
    let mode: Mode
    var onDone: (() -> Void)? = nil

    @StateObject private var server = LinkServer()
    @State private var message: String?

    var body: some View {
        VStack(spacing: 26.k) {
            if let addr = server.address {
                Image(uiImage: QR.make(addr + (mode == .backup ? "/#backup" : "")))
                    .interpolation(.none).resizable().frame(width: 380.k, height: 380.k)
                    .padding(22.k).background(.white, in: RoundedRectangle(cornerRadius: 28.k))
                Text(mode == .add ? "صوّر الباركود بكاميرا جوالك وأدخل بيانات الاشتراك" : "صوّر الباركود عشان تنزّل نسخة احتياطية أو ترجّعها")
                    .font(.th(30, .medium)).multilineTextAlignment(.center)
                Text(addr).font(.th(26)).foregroundStyle(.secondary).environment(\.layoutDirection, .leftToRight)
                Text("لازم الجوال والتلفزيون على نفس الواي فاي").font(.th(25)).foregroundStyle(.tertiary)
            } else {
                ProgressView()
                Text("ما قدرت أعرف عنوان الجهاز على الشبكة. تأكد إن الـ Apple TV متصل.").foregroundStyle(.secondary)
            }
            if let m = message {
                Label(m, systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.th(30, .medium))
            }
        }
        .onAppear {
            server.onAccount = { acc in
                AppStore.shared.add(acc)
                message = "تمت إضافة \(acc.name)"
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { onDone?() }
            }
            server.onRestore = { message = "رجعت إعداداتك ✓" }
            server.start()
        }
        .onDisappear { server.stop() }
    }
}

enum QR {
    static func make(_ text: String) -> UIImage {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return UIImage() }
        return UIImage(cgImage: cg)
    }
}
