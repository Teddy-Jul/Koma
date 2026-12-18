package eu.kanade.tachiyomi.network

import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.CacheControl
import okhttp3.Call
import okhttp3.Callback
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import rx.Observable
import java.io.IOException
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

class HttpException(val code: Int) : IllegalStateException("HTTP error $code")

fun OkHttpClient.newCachelessCallWithProgress(request: Request, listener: Any? = null): Call {
    val noCacheReq = request.newBuilder().cacheControl(CacheControl.FORCE_NETWORK).build()
    return newCall(noCacheReq)
}

fun Call.asObservable(): Observable<Response> =
    Observable.fromCallable { execute() }

fun Call.asObservableSuccess(): Observable<Response> =
    Observable.fromCallable {
        val res = execute()
        if (!res.isSuccessful) {
            res.close()
            throw HttpException(res.code)
        }
        res
    }

suspend fun Call.await(): Response = suspendCancellableCoroutine { cont ->
    cont.invokeOnCancellation { cancel() }
    enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) {
            if (cont.isActive) cont.resumeWithException(e)
        }

        override fun onResponse(call: Call, response: Response) {
            if (cont.isActive) {
                cont.resume(response)
            } else {
                response.close()
            }
        }
    })
}

suspend fun Call.awaitSuccess(): Response {
    val res = await()
    if (!res.isSuccessful) {
        res.close()
        throw HttpException(res.code)
    }
    return res
}
