package com.forcefidele.akkhara

import android.app.Application

class AkkharaApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        CrashReports.install(this)
        DictationDonation.retire(this)
    }
}
