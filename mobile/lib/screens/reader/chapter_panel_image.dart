import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

class ChapterPanelImage extends StatefulWidget {
  const ChapterPanelImage({
    super.key,
    required this.url,
    required this.headers,
    required this.panelNumber,
    required this.fit,
    required this.vertical,
  });

  final String url;
  final Map<String, String> headers;
  final int panelNumber;
  final BoxFit fit;
  final bool vertical;

  @override
  State<ChapterPanelImage> createState() => _ChapterPanelImageState();
}

class _ChapterPanelImageState extends State<ChapterPanelImage> {
  int _retryCount = 0;
  bool _autoRetried = false;

  Future<void> _retry() async {
    await CachedNetworkImage.evictFromCache(widget.url);
    if (mounted) {
      setState(() => _retryCount++);
    }
  }

  void _scheduleAutoRetry() {
    if (_autoRetried) return;
    _autoRetried = true;
    Future<void>.delayed(const Duration(milliseconds: 650), () {
      if (mounted) {
        _retry();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return CachedNetworkImage(
      key: ValueKey('${widget.url}#$_retryCount'),
      imageUrl: widget.url,
      httpHeaders: widget.headers,
      fit: widget.fit,
      placeholder: (_, __) => SizedBox(
        height: widget.vertical ? 360 : 240,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 8),
              Text(
                'Loading Panel ${widget.panelNumber}...',
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
      errorWidget: (_, __, error) {
        if (!_autoRetried) {
          _scheduleAutoRetry();
          return SizedBox(
            height: widget.vertical ? 260 : 240,
            child: const Center(child: CircularProgressIndicator()),
          );
        }
        debugPrint(
          '[Reader] Panel ${widget.panelNumber} failed (${error.runtimeType}): $error',
        );
        return Container(
          height: widget.vertical ? 260 : 240,
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.all(16),
          color: Colors.grey.shade900,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.broken_image, color: Colors.white54, size: 36),
              const SizedBox(height: 8),
              Text(
                'Panel ${widget.panelNumber} failed to load',
                style: const TextStyle(
                  color: Colors.white70,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _retry,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Retry'),
              ),
            ],
          ),
        );
      },
    );
  }
}
