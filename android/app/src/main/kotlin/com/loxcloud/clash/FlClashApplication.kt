package com.loxcloud.clash

import android.app.Application
import android.content.Context
import com.loxcloud.clash.common.GlobalState

class FlClashApplication : Application() {
    override fun attachBaseContext(base: Context?) {
        super.attachBaseContext(base)
        GlobalState.init(this)
    }

    override fun onCreate() {
        super.onCreate()
        UsageCollector.launch()
    }
}
