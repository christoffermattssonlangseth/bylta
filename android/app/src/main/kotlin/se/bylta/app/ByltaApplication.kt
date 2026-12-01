package se.bylta.app

import android.app.Application
import se.bylta.app.data.Settings
import se.bylta.app.data.Store
import se.bylta.app.data.WeatherRepository
import se.bylta.app.widget.WidgetPublisher
import se.bylta.app.work.RefreshWorker

class ByltaApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        Settings.init(this)
        Store.init(this)
        WeatherRepository.init(this)
        WidgetPublisher.init(this)
        RefreshWorker.schedule(this)
    }
}
