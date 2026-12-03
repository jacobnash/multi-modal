package org.baytrip.app

import android.app.Application

open class BayTripApplication : Application() {
    /** Created on first use, so that tests can supply their own before the activity starts. */
    open val container: AppContainer by lazy { ProductionContainer(this) }
}
