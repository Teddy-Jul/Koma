part of 'custom_source.dart';

extension _CustomSourceTransport on CustomSiteSource {
  Future<String> _fetchHtml(
    String url, {
    bool allowWebView = true,
    bool useCachedCookieOnly = false,
  }) async {
    final uri = SecurityGuard.validateExternalUrl(url);
    final cookie = useCachedCookieOnly
        ? _cachedCookie
        : await WebViewFetcher.instance.getCookiesForUrl(url);
    if (cookie.isNotEmpty) _cachedCookie = cookie;
    final headers = {
      ...imageHeaders,
      'Accept':
          'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
      'Accept-Language': 'id-ID,id;q=0.9,en-US;q=0.8,en;q=0.7',
      if (cookie.isNotEmpty) 'Cookie': cookie,
    };
    var skipWebView = false;
    try {
      var res = await AppHttpClient.instance.client
          .get(uri, headers: headers)
          .timeout(CustomSiteSource._timeout);
      if (res.statusCode == 403) {
        res = await AppHttpClient.instance.client
            .get(
              uri,
              headers: {...headers, 'User-Agent': CustomSiteSource._desktopUa},
            )
            .timeout(CustomSiteSource._timeout);
      }
      if (res.statusCode == 200) {
        return utf8.decode(res.bodyBytes, allowMalformed: true);
      }
      if (res.statusCode == 404 || res.statusCode == 500) {
        skipWebView = true;
      }
      if (allowWebView &&
          (res.statusCode == 403 || res.statusCode == 503) &&
          WebViewFetcher.instance.isSupported) {
        final rendered = await WebViewFetcher.instance.fetchRenderedHtml(url);
        if (rendered != null && rendered.isNotEmpty) return rendered;
      }
      throw Exception('${config.name} HTTP ${res.statusCode}');
    } catch (e) {
      if (!skipWebView && allowWebView && WebViewFetcher.instance.isSupported) {
        final rendered = await WebViewFetcher.instance.fetchRenderedHtml(url);
        if (rendered != null && rendered.isNotEmpty) return rendered;
      }
      rethrow;
    }
  }

  String _normalizeUrl(String? url) {
    if (url == null || url.isEmpty) return '';
    final normalized = url.trim().replaceAll(' ', '%20');
    if (normalized.startsWith('//')) return 'https:$normalized';
    if (normalized.startsWith('/')) return '$_base$normalized';
    return normalized;
  }
}
