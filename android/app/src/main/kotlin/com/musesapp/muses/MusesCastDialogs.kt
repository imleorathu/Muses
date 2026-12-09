package com.musesapp.muses

import android.content.Context
import android.os.Bundle
import androidx.annotation.Keep
import androidx.appcompat.view.ContextThemeWrapper
import androidx.mediarouter.app.MediaRouteChooserDialog
import androidx.mediarouter.app.MediaRouteChooserDialogFragment
import androidx.mediarouter.app.MediaRouteControllerDialog
import androidx.mediarouter.app.MediaRouteControllerDialogFragment
import androidx.mediarouter.app.MediaRouteDialogFactory
import androidx.mediarouter.app.MediaRouteDynamicChooserDialog
import androidx.mediarouter.app.MediaRouteDynamicControllerDialog

/** Flutter's Activity theme lacks the opaque AppCompat colors MediaRouter requires. */
internal object MusesCastDialogs : MediaRouteDialogFactory() {
    override fun onCreateChooserDialogFragment() = MusesCastChooserFragment()
    override fun onCreateControllerDialogFragment() = MusesCastControllerFragment()
}

private fun castDialogContext(context: Context): Context =
    ContextThemeWrapper(context, androidx.appcompat.R.style.Theme_AppCompat_DayNight)

@Keep
class MusesCastChooserFragment : MediaRouteChooserDialogFragment() {
    override fun onCreateChooserDialog(context: Context, savedInstanceState: Bundle?): MediaRouteChooserDialog =
        MediaRouteChooserDialog(castDialogContext(context))

    override fun onCreateDynamicChooserDialog(context: Context): MediaRouteDynamicChooserDialog =
        MediaRouteDynamicChooserDialog(castDialogContext(context))
}

@Keep
class MusesCastControllerFragment : MediaRouteControllerDialogFragment() {
    override fun onCreateControllerDialog(context: Context, savedInstanceState: Bundle?): MediaRouteControllerDialog =
        MediaRouteControllerDialog(castDialogContext(context))

    override fun onCreateDynamicControllerDialog(context: Context): MediaRouteDynamicControllerDialog =
        MediaRouteDynamicControllerDialog(castDialogContext(context))
}
