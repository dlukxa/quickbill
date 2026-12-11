import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import '../../config/theme.dart';

/// Pure-Flutter Desktop/Mobile interactive Store Logo Cropper Dialog.
/// Supports Mouse Drag (Pan), Zoom Slider (1x - 5x), and 1-Click Auto-Trim
/// Whitespace so logos look crisp and properly sized on thermal/PDF receipts.
class LogoCropDialog extends StatefulWidget {
  final File imageFile;
  final bool isSi;

  const LogoCropDialog({
    super.key,
    required this.imageFile,
    this.isSi = false,
  });

  static Future<File?> show(
    BuildContext context,
    File imageFile, {
    bool isSi = false,
  }) {
    return showDialog<File?>(
      context: context,
      barrierDismissible: false,
      builder: (_) => LogoCropDialog(imageFile: imageFile, isSi: isSi),
    );
  }

  @override
  State<LogoCropDialog> createState() => _LogoCropDialogState();
}

class _LogoCropDialogState extends State<LogoCropDialog> {
  final GlobalKey _cropKey = GlobalKey();
  final TransformationController _transformCtrl = TransformationController();

  Uint8List? _imageBytes;
  double _zoom = 1.0;
  bool _isProcessing = false;
  static const double _viewportSize = 280.0;

  @override
  void initState() {
    super.initState();
    _loadBytes();
  }

  @override
  void dispose() {
    _transformCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadBytes() async {
    final bytes = await widget.imageFile.readAsBytes();
    if (mounted) {
      setState(() => _imageBytes = bytes);
    }
  }

  void _setZoom(double newZoom) {
    final clamped = newZoom.clamp(1.0, 5.0);
    final current = _transformCtrl.value.clone();
    final curScale = current.getMaxScaleOnAxis();
    final factor = curScale > 0 ? (clamped / curScale) : clamped;
    // Zoom around viewport center
    const center = _viewportSize / 2;
    final matrix = Matrix4.identity()
      ..translateByDouble(center, center, 0.0, 1.0)
      ..scaleByDouble(factor, factor, 1.0, 1.0)
      ..translateByDouble(-center, -center, 0.0, 1.0);
    _transformCtrl.value = matrix * current;
    setState(() => _zoom = clamped);
  }

  void _resetTransform() {
    _transformCtrl.value = Matrix4.identity();
    setState(() => _zoom = 1.0);
  }

  /// Automatically trims blank white / transparent margins around the logo
  /// while keeping a clean 4% breathing margin.
  Future<void> _autoTrimWhitespace() async {
    if (_imageBytes == null) return;
    setState(() => _isProcessing = true);
    try {
      final decoded = img.decodeImage(_imageBytes!);
      if (decoded == null) return;

      int minX = decoded.width;
      int minY = decoded.height;
      int maxX = 0;
      int maxY = 0;

      for (int y = 0; y < decoded.height; y++) {
        for (int x = 0; x < decoded.width; x++) {
          final p = decoded.getPixel(x, y);
          final a = p.a.toInt();
          final r = p.r.toInt();
          final g = p.g.toInt();
          final b = p.b.toInt();
          // Non-transparent AND not near-pure-white
          if (a > 20 && (r < 242 || g < 242 || b < 242)) {
            if (x < minX) minX = x;
            if (y < minY) minY = y;
            if (x > maxX) maxX = x;
            if (y > maxY) maxY = y;
          }
        }
      }

      if (maxX > minX && maxY > minY) {
        final contentW = maxX - minX + 1;
        final contentH = maxY - minY + 1;
        final pad = ((contentW > contentH ? contentW : contentH) * 0.05).round();
        final x0 = (minX - pad).clamp(0, decoded.width - 1);
        final y0 = (minY - pad).clamp(0, decoded.height - 1);
        final x1 = (maxX + pad).clamp(x0 + 1, decoded.width);
        final y1 = (maxY + pad).clamp(y0 + 1, decoded.height);

        final cropped = img.copyCrop(
          decoded,
          x: x0,
          y: y0,
          width: x1 - x0,
          height: y1 - y0,
        );
        final pngBytes = Uint8List.fromList(img.encodePng(cropped));
        if (mounted) {
          setState(() {
            _imageBytes = pngBytes;
            _transformCtrl.value = Matrix4.identity();
            _zoom = 1.0;
          });
        }
      }
    } catch (_) {
      // Ignore trim failures gracefully
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _saveCropped() async {
    setState(() => _isProcessing = true);
    try {
      final boundary =
          _cropKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) {
        if (mounted) Navigator.pop(context, widget.imageFile);
        return;
      }
      final uiImage = await boundary.toImage(pixelRatio: 2.0);
      final byteData = await uiImage.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        if (mounted) Navigator.pop(context, widget.imageFile);
        return;
      }
      final tempDir = await getTemporaryDirectory();
      final outFile = File(
        '${tempDir.path}/cropped_logo_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await outFile.writeAsBytes(byteData.buffer.asUint8List());
      if (mounted) Navigator.pop(context, outFile);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Crop failed: $e'), backgroundColor: Colors.redAccent),
        );
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);

    return Dialog(
      backgroundColor: bg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: SizedBox(
        width: 440,
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Icon(Icons.crop_rounded, color: AppTheme.primaryGreen, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.isSi ? 'Logo එක Crop කරන්න' : 'Crop Store Logo',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: textPrimary,
                          ),
                        ),
                        Text(
                          widget.isSi
                              ? 'Mouse එකෙන් ඇදලා / Zoom කරලා හෝ Auto-Trim ඔබලා ලස්සනට හදාගන්න'
                              : 'Drag to position, zoom in, or click Auto-Trim to remove extra white margins',
                          style: GoogleFonts.notoSansSinhala(fontSize: 11.5, color: textSecondary),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: _isProcessing ? null : () => Navigator.pop(context, null),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // ── Interactive Crop Frame ──
              Container(
                width: _viewportSize,
                height: _viewportSize,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.primaryGreen, width: 2),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Stack(
                    children: [
                      RepaintBoundary(
                        key: _cropKey,
                        child: Container(
                          width: _viewportSize,
                          height: _viewportSize,
                          color: Colors.white,
                          child: _imageBytes == null
                              ? const Center(child: CircularProgressIndicator())
                              : InteractiveViewer(
                                  transformationController: _transformCtrl,
                                  minScale: 1.0,
                                  maxScale: 5.0,
                                  boundaryMargin: const EdgeInsets.all(140),
                                  onInteractionUpdate: (_) {
                                    final s = _transformCtrl.value.getMaxScaleOnAxis();
                                    if ((s - _zoom).abs() > 0.02) {
                                      setState(() => _zoom = s.clamp(1.0, 5.0));
                                    }
                                  },
                                  child: Image.memory(
                                    _imageBytes!,
                                    width: _viewportSize,
                                    height: _viewportSize,
                                    fit: BoxFit.contain,
                                  ),
                                ),
                        ),
                      ),
                      // Subtle non-captured crop guide overlay
                      IgnorePointer(
                        child: CustomPaint(
                          size: const Size(_viewportSize, _viewportSize),
                          painter: _CropGridPainter(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // ── Zoom Slider ──
              Row(
                children: [
                  const Icon(Icons.zoom_out_rounded, size: 18),
                  Expanded(
                    child: Slider(
                      value: _zoom,
                      min: 1.0,
                      max: 5.0,
                      activeColor: AppTheme.primaryGreen,
                      onChanged: _setZoom,
                    ),
                  ),
                  const Icon(Icons.zoom_in_rounded, size: 18),
                  const SizedBox(width: 6),
                  Text(
                    '${_zoom.toStringAsFixed(1)}×',
                    style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: textPrimary),
                  ),
                ],
              ),
              const SizedBox(height: 6),

              // ── Quick Helpers: Auto-Trim & Reset ──
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: _isProcessing ? null : _autoTrimWhitespace,
                    icon: const Icon(Icons.auto_fix_high_rounded, size: 16, color: Colors.amber),
                    label: Text(
                      widget.isSi ? 'සුදු ඉඩ Auto-Crop කරන්න' : 'Auto-Trim White Space',
                      style: GoogleFonts.notoSansSinhala(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton.icon(
                    onPressed: _isProcessing ? null : _resetTransform,
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: Text(widget.isSi ? 'Reset' : 'Reset'),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // ── Actions ──
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _isProcessing ? null : () => Navigator.pop(context, null),
                    child: Text(widget.isSi ? 'අවලංගු කරන්න' : 'Cancel'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryGreen,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                    ),
                    onPressed: _isProcessing ? null : _saveCropped,
                    icon: _isProcessing
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.check_rounded, size: 18),
                    label: Text(
                      widget.isSi ? 'Crop කර සුරකින්න' : 'Crop & Save Logo',
                      style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CropGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Colors.black.withValues(alpha: 0.12)
      ..strokeWidth = 0.8;
    for (int i = 1; i <= 2; i++) {
      final dx = size.width * (i / 3);
      final dy = size.height * (i / 3);
      canvas.drawLine(Offset(dx, 0), Offset(dx, size.height), p);
      canvas.drawLine(Offset(0, dy), Offset(size.width, dy), p);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
