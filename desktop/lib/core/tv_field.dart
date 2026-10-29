import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'platform.dart';

import 'ui.dart';

/// TV text box (Samsung and Android TV). Moving over it with the remote does not open the keyboard
/// (a focused text box would swallow the arrows); OK opens a small typing box. In the typing box,
/// OK/Enter, ✓, Back, Up or Down close it and focus returns to this field, so the arrows move on.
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
  final _focus = FocusNode(debugLabel: 'TvField');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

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
              Row(children: [
                Expanded(
                  // Single-line box: Up/Down have no use while typing, so they close it.
                  child: CallbackShortcuts(
                    bindings: {
                      const SingleActivator(LogicalKeyboardKey.arrowUp): () => Navigator.of(ctx).pop(false),
                      const SingleActivator(LogicalKeyboardKey.arrowDown): () => Navigator.of(ctx).pop(false),
                      ...backBindings(() => Navigator.of(ctx).pop(false)),
                    },
                    child: TextField(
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
                  ),
                ),
                const SizedBox(width: 12),
                // ✓ to close by touch or pointer; on the remote OK/Enter or Down does the same.
                IconButton.filled(
                  tooltip: 'تم',
                  onPressed: () => Navigator.of(ctx).pop(true),
                  style: IconButton.styleFrom(backgroundColor: AppColors.accent, foregroundColor: Colors.black),
                  icon: const Icon(Icons.check_rounded),
                ),
              ]),
            ]),
          ),
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    // Back to navigating: the field itself has focus again, never the text box.
    _focus.requestFocus();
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
        focusNode: _focus,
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
