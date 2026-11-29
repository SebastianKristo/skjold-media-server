package no.skjold.app

import no.skjold.app.cast.CastController
import no.skjold.core.SkjoldApplication

class SkjoldPhoneApp : SkjoldApplication() {
    override val isTv: Boolean = false

    override fun onCreate() {
        super.onCreate()
        // Chromecast (Default Media Receiver): CastContext + CastPlayer; null without Google Play Services.
        CastController.get(this)
    }
}
