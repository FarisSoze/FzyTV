import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/ui.dart';
import '../services/link_server.dart';

/// Samsung TV: a QR code that opens a page on the phone (same Wi-Fi) served by the TV itself.
/// There you add a subscription, or download / restore a backup. Same flow as the Apple TV.
/// The server runs only while this widget is on screen.
class PhoneLinkPanel extends StatefulWidget {
  const PhoneLinkPanel({super.key, this.backup = false, this.diagnostics = false, this.onAccount});
  final bool backup;
  final bool diagnostics;
  final VoidCallback? onAccount;
  @override
  State<PhoneLinkPanel> createState() => _PhoneLinkPanelState();
}

class _PhoneLinkPanelState extends State<PhoneLinkPanel> {
  late final LinkServer server = LinkServer(
    onAccount: (a) => _done('تمت إضافة ${a.name} ✓', widget.onAccount),
    onRestore: () => _done('رجعت إعداداتك ✓', null),
  );
  String? address, message;
  bool starting = true;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final a = await server.start();
    if (!mounted) {
      server.stop();
      return;
    }
    setState(() {
      address = a;
      starting = false;
    });
  }

  void _done(String m, VoidCallback? then) {
    if (!mounted) return;
    setState(() => message = m);
    if (then != null) Timer(const Duration(milliseconds: 1200), then);
  }

  @override
  void dispose() {
    // Give the phone's last request a moment to get its answer before closing.
    final s = server;
    Timer(const Duration(seconds: 2), s.stop);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = address;
    return Glass(
      radius: 26,
      padding: const EdgeInsets.all(26),
      child: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (a != null) ...[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
              child: QrImageView(
                data: widget.diagnostics ? '${a}api/diagnostics' : (widget.backup ? '$a#backup' : a),
                size: 300,
                padding: EdgeInsets.zero,
                backgroundColor: Colors.white,
                errorCorrectionLevel: QrErrorCorrectLevel.M,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              widget.diagnostics ? 'صوّر الباركود بكاميرا جوالك لتنزيل تقرير التشخيص، ثم أرسل الملف للدعم' : (widget.backup ? 'صوّر الباركود بكاميرا جوالك عشان تنزّل نسخة احتياطية أو ترجّعها' : 'صوّر الباركود بكاميرا جوالك وأدخل بيانات الاشتراك من الجوال'),
              textAlign: TextAlign.center,
              style: th(19, w: 500),
            ),
            const SizedBox(height: 10),
            Text('أو افتح هذا الرابط في متصفح الجوال:', style: th(15, color: AppColors.text2)),
            const SizedBox(height: 4),
            Directionality(textDirection: TextDirection.ltr, child: Text(widget.diagnostics ? '${a}api/diagnostics' : a, textAlign: TextAlign.center, style: th(17, color: AppColors.text2))),
            const SizedBox(height: 8),
            Text('لازم الجوال والتلفزيون على نفس الواي فاي', style: th(15, color: AppColors.text3)),
          ] else if (starting) ...[
            const SizedBox(height: 40),
            const CircularProgressIndicator(),
            const SizedBox(height: 40),
          ] else
            Text('ما قدرت أعرف عنوان التلفزيون على الشبكة. تأكد إن التلفزيون متصل بالواي فاي أو بالسلك.',
                textAlign: TextAlign.center, style: th(17, color: AppColors.text2)),
          if (message != null) ...[
            const SizedBox(height: 14),
            Text(message!, style: th(19, w: 500, color: Colors.greenAccent)),
          ],
        ]),
      ),
    );
  }
}

/// Settings on the TV: the backup QR in a dialog, so the server runs only while it is open.
Future<void> showPhoneBackup(BuildContext context) => showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const PhoneLinkPanel(backup: true),
          const SizedBox(height: 14),
          GlassButton(icon: Icons.close_rounded, label: 'إغلاق', size: 16, autofocus: true, onTap: () => Navigator.of(ctx).pop()),
        ]),
      ),
    );

/// Samsung Settings: scan to download the diagnostic report directly as a text file.
Future<void> showPhoneDiagnostics(BuildContext context) => showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const PhoneLinkPanel(diagnostics: true),
          const SizedBox(height: 14),
          GlassButton(icon: Icons.close_rounded, label: 'إغلاق', size: 16, autofocus: true, onTap: () => Navigator.of(ctx).pop()),
        ]),
      ),
    );
