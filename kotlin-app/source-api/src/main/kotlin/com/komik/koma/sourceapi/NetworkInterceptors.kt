@file:JvmName("RateLimitInterceptorKt")

package eu.kanade.tachiyomi.network.interceptor

import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Response
import java.io.IOException
import java.util.concurrent.TimeUnit

class UncaughtExceptionInterceptor : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        return try {
            chain.proceed(chain.request())
        } catch (e: IOException) {
            throw e
        } catch (e: Throwable) {
            throw IOException(e)
        }
    }
}

class UserAgentInterceptor(
    private val defaultUserAgentProvider: () -> String,
) : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val original = chain.request()
        val req = if (original.header("User-Agent") == null) {
            original.newBuilder()
                .header("User-Agent", defaultUserAgentProvider())
                .build()
        } else {
            original
        }
        return chain.proceed(req)
    }
}

class CloudflareInterceptor : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val response = chain.proceed(chain.request())
        if (response.code in listOf(403, 503) &&
            (response.header("Server") ?: "").lowercase().contains("cloudflare")
        ) {
            val bodyPeek = try {
                response.peekBody(4096).string()
            } catch (_: Throwable) {
                ""
            }
            if (bodyPeek.contains("cf-browser-verification") ||
                bodyPeek.contains("challenges.cloudflare.com") ||
                bodyPeek.contains("Just a moment")
            ) {
                response.close()
                throw IOException("Cloudflare verification required. Open in WebView.")
            }
        }
        return response
    }
}

fun OkHttpClient.Builder.rateLimit(
    permits: Int,
    period: Long = 1,
    unit: TimeUnit = TimeUnit.SECONDS,
): OkHttpClient.Builder {
    val delayMs = if (permits > 0) unit.toMillis(period) / permits else 0L
    if (delayMs <= 0L) return this
    return addInterceptor { chain ->
        Thread.sleep(delayMs.coerceAtMost(2000L))
        chain.proceed(chain.request())
    }
}
