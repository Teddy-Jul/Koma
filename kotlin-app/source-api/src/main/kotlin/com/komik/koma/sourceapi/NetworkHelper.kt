@file:JvmName("RequestsKt")

package eu.kanade.tachiyomi.network

import android.webkit.CookieManager
import eu.kanade.tachiyomi.network.interceptor.CloudflareInterceptor
import eu.kanade.tachiyomi.network.interceptor.UncaughtExceptionInterceptor
import eu.kanade.tachiyomi.network.interceptor.UserAgentInterceptor
import okhttp3.CacheControl
import okhttp3.CompressionInterceptor
import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.FormBody
import okhttp3.Gzip
import okhttp3.Headers
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.Response
import okhttp3.brotli.Brotli
import okhttp3.zstd.Zstd
import rx.Observable
import java.util.concurrent.TimeUnit

class WebViewCookieJar : CookieJar {
    private val manager: CookieManager? = try {
        CookieManager.getInstance()
    } catch (_: Throwable) {
        null
    }

    override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
        val cm = manager ?: return
        val urlStr = url.toString()
        for (c in cookies) {
            cm.setCookie(urlStr, c.toString())
        }
    }

    override fun loadForRequest(url: HttpUrl): List<Cookie> {
        val cm = manager ?: return emptyList()
        val raw = cm.getCookie(url.toString()) ?: return emptyList()
        return raw.split(';').mapNotNull { Cookie.parse(url, it.trim()) }
    }
}

open class NetworkHelper {
    open val defaultUserAgentProvider: () -> String = {
        "Mozilla/5.0 (Linux; Android 14; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36"
    }

    open val client: OkHttpClient = OkHttpClient.Builder()
        .cookieJar(WebViewCookieJar())
        .addInterceptor(UncaughtExceptionInterceptor())
        .addInterceptor(UserAgentInterceptor { defaultUserAgentProvider() })
        .addInterceptor(CloudflareInterceptor())
        .addInterceptor(CompressionInterceptor(Gzip, Brotli, Zstd))
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .writeTimeout(15, TimeUnit.SECONDS)
        .build()

    open val cloudflareClient: OkHttpClient
        get() = client
}

@JvmOverloads
fun GET(
    url: String,
    headers: Headers = Headers.Builder().build(),
    cache: CacheControl? = null,
): Request {
    val builder = Request.Builder().url(url).headers(headers)
    if (cache != null) builder.cacheControl(cache)
    return builder.build()
}

@JvmOverloads
fun GET(
    url: HttpUrl,
    headers: Headers = Headers.Builder().build(),
    cache: CacheControl? = null,
): Request {
    val builder = Request.Builder().url(url).headers(headers)
    if (cache != null) builder.cacheControl(cache)
    return builder.build()
}

@JvmOverloads
fun POST(
    url: String,
    headers: Headers = Headers.Builder().build(),
    body: RequestBody = FormBody.Builder().build(),
    cache: CacheControl? = null,
): Request {
    val builder = Request.Builder().url(url).headers(headers).post(body)
    if (cache != null) builder.cacheControl(cache)
    return builder.build()
}

@JvmOverloads
fun POST(
    url: HttpUrl,
    headers: Headers = Headers.Builder().build(),
    body: RequestBody = FormBody.Builder().build(),
    cache: CacheControl? = null,
): Request {
    val builder = Request.Builder().url(url).headers(headers).post(body)
    if (cache != null) builder.cacheControl(cache)
    return builder.build()
}

@JvmOverloads
fun PUT(
    url: String,
    headers: Headers = Headers.Builder().build(),
    body: RequestBody = FormBody.Builder().build(),
    cache: CacheControl? = null,
): Request {
    val builder = Request.Builder().url(url).headers(headers).put(body)
    if (cache != null) builder.cacheControl(cache)
    return builder.build()
}

@JvmOverloads
fun DELETE(
    url: String,
    headers: Headers = Headers.Builder().build(),
    body: RequestBody = FormBody.Builder().build(),
    cache: CacheControl? = null,
): Request {
    val builder = Request.Builder().url(url).headers(headers).delete(body)
    if (cache != null) builder.cacheControl(cache)
    return builder.build()
}

@JvmOverloads
fun HEAD(
    url: String,
    headers: Headers = Headers.Builder().build(),
    cache: CacheControl? = null,
): Request {
    val builder = Request.Builder().url(url).headers(headers).head()
    if (cache != null) builder.cacheControl(cache)
    return builder.build()
}

@JvmOverloads
fun PATCH(
    url: String,
    headers: Headers = Headers.Builder().build(),
    body: RequestBody = FormBody.Builder().build(),
    cache: CacheControl? = null,
): Request {
    val builder = Request.Builder().url(url).headers(headers).patch(body)
    if (cache != null) builder.cacheControl(cache)
    return builder.build()
}

fun OkHttpClient.newCallWithProgress(request: Request, listener: Any? = null) = newCall(request)
