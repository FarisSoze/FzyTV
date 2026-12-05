import SwiftUI
import CoreImage.CIFilterBuiltins

/// App name on screen: "FzyTvOS" on Apple TV, "FzyTV" on iPad.
let appDisplayName = UI.isTV ? "FzyTvOS" : "FzyTV"

/// First launch: nothing set up yet.
/// Apple TV: QR code (typing with the remote is slow). iPad: type the subscription directly.
struct WelcomeView: View {
    @State private var eggBurst = TapBurst()
    @State private var showEgg = false

    var body: some View {
        ScrollView {
            VStack(spacing: 30.k) {
                HStack(spacing: 18.k) {
                    Image(systemName: "play.tv.fill").font(.system(size: 64.k)).foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                    Text(appDisplayName).font(.th(60, .medium))
                }
                #if !os(tvOS)
                .contentShape(Rectangle())
                .onTapGesture { if eggBurst.tap() { showEgg = true } }
                #endif
                Text("أضف اشتراكك عشان تبدأ".tw).font(.th(36)).foregroundStyle(.secondary)
                if UI.isTV {
                    PhoneLinkView(mode: .add)
                } else {
                    AccountForm()
                        .padding(28.k)
                        .glass(30)
                        .frame(maxWidth: 620)
                }
            }
            .padding(60.k)
            .frame(maxWidth: .infinity)
        }
        .eggCover($showEgg)
    }
}

/// Add an account. Apple TV: scan the QR with your phone (fast) or type it with the remote. iPad: the form only.
struct AddAccountView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if UI.isTV {
            HStack(alignment: .top, spacing: 80.k) {
                PhoneLinkView(mode: .add, onDone: { dismiss() })
                    .frame(width: 720.k)
                VStack(alignment: .leading, spacing: 24.k) {
                    Text("أو أدخلها بالريموت".tw).font(.th(36, .medium))
                    AccountForm { dismiss() }
                }
                .frame(maxWidth: 800.k)
            }
            .padding(60.k)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 24.k) {
                    Text("إضافة اشتراك".tw).font(.th(36, .medium))
                    AccountForm { dismiss() }
                }
                .padding(40)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
        }
    }
}

/// Xtream Codes (server + username + password) or an M3U link, typed in.
struct AccountForm: View {
    var onDone: (() -> Void)? = nil
    @ObservedObject private var store = AppStore.shared
    @State private var kind: AccountKind = .xtream
    @State private var name = ""
    @State private var server = ""
    @State private var user = ""
    @State private var pass = ""
    @State private var epg = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18.k) {
            Picker("النوع", selection: $kind) {
                Text("Xtream Codes").tag(AccountKind.xtream)
                Text("رابط M3U").tag(AccountKind.m3u)
            }
            .pickerStyle(.segmented)
            field("اسم الحساب (اختياري)", $name, url: false)
            field(kind == .xtream ? "رابط السيرفر  http://host:port" : "رابط M3U", $server, url: true)
            if kind == .xtream {
                field("اسم المستخدم", $user, url: true)
                SecureField("كلمة السر", text: $pass)
                    .modifier(FormFieldStyle())
                    .onSubmit(save)
            } else {
                field("رابط دليل البرامج XMLTV (اختياري)", $epg, url: true)
            }
            if let e = error {
                Label(e, systemImage: "exclamationmark.circle.fill").font(.th(25)).foregroundStyle(.red)
            }
            Button(action: save) {
                Label("حفظ", systemImage: "checkmark").frame(maxWidth: UI.isTV ? nil : .infinity)
            }
            #if os(iOS)
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            #endif
        }
    }

    private func field(_ title: String, _ text: Binding<String>, url: Bool) -> some View {
        TextField(title, text: text)
            .keyboardType(url ? .URL : .default)
            .textInputAutocapitalization(url ? .never : .sentences)
            .autocorrectionDisabled(url)
            .modifier(FormFieldStyle())
            .environment(\.layoutDirection, url ? .leftToRight : .rightToLeft)
    }

    private func save() {
        if let a = Account.make(name: name, kind: kind, server: server, username: user, password: pass, epg: epg) {
            store.add(a)
            onDone?()
        } else {
            error = kind == .xtream ? "تأكد من رابط السيرفر (يبدأ بـ http) واسم المستخدم وكلمة السر"
                                    : "تأكد من رابط M3U (يبدأ بـ http)"
        }
    }
}

/// Rounded text boxes on iPad (tvOS draws its own).
struct FormFieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .font(.th(20))
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
        #else
        content
        #endif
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
                    .padding(22.k).background(.white, in: RoundedRectangle(cornerRadius: 28.k, style: .continuous))
                    .accessibilityLabel("باركود صفحة الإعداد")
                Text(mode == .add ? "صوّر الباركود بكاميرا جوالك وأدخل بيانات الاشتراك" : "صوّر الباركود عشان تنزّل نسخة احتياطية أو ترجّعها")
                    .font(.th(29, .medium)).multilineTextAlignment(.center)
                Text(addr).font(.th(25)).foregroundStyle(.secondary).environment(\.layoutDirection, .leftToRight)
                Text("لازم الجوال والتلفزيون على نفس الواي فاي").font(.th(25)).foregroundStyle(.secondary)
            } else {
                // No address yet: the frame keeps its place so nothing jumps when the code arrives.
                RoundedRectangle(cornerRadius: 28.k, style: .continuous).fill(placeholderFill)
                    .frame(width: 424.k, height: 424.k)
                    .overlay(Image(systemName: "wifi.exclamationmark").font(.system(size: 80.k, weight: .light)).foregroundStyle(.tertiary))
                Text("ما قدرت أعرف عنوان الجهاز على الشبكة").font(.th(29, .medium)).multilineTextAlignment(.center)
                Text("تأكد إن الـ Apple TV متصل بالواي فاي أو بالكيبل، وارجع لهذي الصفحة.")
                    .font(.th(25)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            if let m = message {
                Label(m, systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.th(29, .medium))
            }
        }
        .onAppear {
            server.onAccount = { acc in
                AppStore.shared.add(acc)
                message = "تمت إضافة \(acc.name)"
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { onDone?() }
            }
            server.onRestore = { message = "رجعت إعداداتك" }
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
