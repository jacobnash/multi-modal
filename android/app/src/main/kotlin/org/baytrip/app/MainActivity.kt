package org.baytrip.app

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import org.baytrip.app.ui.AppRoot

class MainActivity : ComponentActivity() {
    private val container: AppContainer get() = (application as BayTripApplication).container

    private val viewModel: TripViewModel by viewModels { TripViewModel.factory(container) }

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        setContent { AppRoot(viewModel, container.location, container.mapRenderer) }
    }
}
