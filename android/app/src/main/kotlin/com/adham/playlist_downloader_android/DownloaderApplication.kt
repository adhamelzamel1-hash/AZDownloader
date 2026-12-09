package com.adham.playlist_downloader_android

import android.app.Application
import com.chaquo.python.Python
import com.chaquo.python.android.AndroidPlatform

class DownloaderApplication : Application() {
    lateinit var backend: DownloaderBackend
        private set

    override fun onCreate() {
        super.onCreate()
        if (!Python.isStarted()) {
            Python.start(AndroidPlatform(this))
        }
        backend = DownloaderBackend(this)
    }
}
