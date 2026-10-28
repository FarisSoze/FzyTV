import 'package:flutter/material.dart';

import 'ui.dart';

/// Android TV text box. Moving over it with the remote does not open the keyboard (which would then
/// swallow the arrows); OK opens a small box with the keyboard, Back or ✓ closes it.
class TvField extends StatefulWidget {
  const TvField({
    super.key,
    required this.controller,
    required this.label,
    this.ltr = false,
    this.obscure = false,
    this.autofocus = false,
    this.onChanged,
    this.onSubmit,
  });
  final TextEditingController controller;
  final String label;
  final bool ltr, obscure, autofocus;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onSubmit;

  @override
  State<TvField> createState() => _TvFieldState();
}

class _TvFieldState extends State<TvField> {
  Future<void> _edit() async {
    final submitted = await showDialog<bool>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        alignment: Alignment.topCenter,
        insetPadding: const EdgeInsets.only(top: 60, left: 40, right: 40),
        child: SizedBox(
          width: 720,
          child: Glass(
            radius: 22,
            padding: const EdgeInsets.all(20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(widget.label, style: th(17, color: AppColors.text2)),
              const SizedBox(height: 10),
              TextField(
                controller: widget.controller,
                autofocus: true,
                obscureText: widget.obscure,
                textDirection: widget.ltr ? TextDirection.ltr : TextDirection.rtl,
                keyboardType: widget.ltr ? TextInputType.url : TextInputType.text,
                textInputAction: TextInputAction.done,
                style: th(20),
                onChanged: widget.onChanged,
                onSubmitted: (_) => Navigator.of(ctx).pop(true),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Colors.black.withValues(alpha: 0.35),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    if (submitted == true) widget.onSubmit?.call();
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.controller.text;
    final shown = text.isEmpty ? widget.label : (widget.obscure ? '•' * text.length : text);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Tap(
        onTap: _edit,
        radius: 14,
        scale: 1.02,
        autofocus: widget.autofocus,
        child: Container(
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(14)),
          child: Row(children: [
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (text.isNotEmpty) Text(widget.label, style: th(12, color: AppColors.text3)),
                Text(
                  shown,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: text.isNotEmpty && widget.ltr ? TextDirection.ltr : null,
                  style: th(16, color: text.isEmpty ? AppColors.text2 : Colors.white),
                ),
              ]),
            ),
            const Icon(Icons.keyboard_rounded, size: 20, color: AppColors.text3),
          ]),
        ),
      ),
    );
  }
}
