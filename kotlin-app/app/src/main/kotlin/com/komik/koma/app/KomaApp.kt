package com.komik.koma.app

import android.app.Application
import coil3.ImageLoader
import coil3.PlatformContext
import coil3.SingletonImageLoader
import coil3.network.okhttp.OkHttpNetworkFetcherFactory
import com.komik.koma.core.data.AppLogger
import com.komik.koma.core.data.KomaDatabase
import com.komik.koma.core.ext.ExtensionLoader

class KomaApp : Application(), SingletonImageLoader.Factory {
    lateinit var db: KomaDatabase
        private set
    lateinit var extLoader: ExtensionLoader
        private set

    override fun onCreate() {
        super.onCreate()
        db = KomaDatabase(this)
        extLoader = ExtensionLoader(this)
        AppLogger.info("APP", "Koma Kotlin initialized")
    }

    override fun newImageLoader(context: PlatformContext): ImageLoader {
        return ImageLoader.Builder(context)
            .components {
                add(OkHttpNetworkFetcherFactory(callFactory = { extLoader.httpClient }))
            }
            .build()
    }
}
