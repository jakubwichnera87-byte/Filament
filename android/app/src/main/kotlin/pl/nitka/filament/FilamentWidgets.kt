package pl.nitka.filament

import android.Manifest
import android.app.*
import android.appwidget.*
import android.content.*
import android.content.pm.PackageManager
import android.os.Build
import android.os.IBinder
import android.widget.RemoteViews
import java.text.SimpleDateFormat
import java.util.*

private const val EVENTS = "filament_events"
private const val LIVE = "filament_live"
private const val LIVE_ID = 130
private const val PREFS = "filament_widgets"

private fun openApp(ctx: Context): PendingIntent = PendingIntent.getActivity(ctx,0,
    Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

fun notificationsEnabled(ctx: Context): Boolean {
    val allowed = Build.VERSION.SDK_INT < 33 ||
        ctx.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
    return allowed && ctx.getSystemService(NotificationManager::class.java).areNotificationsEnabled()
}

@Suppress("DEPRECATION")
private fun notification(ctx: Context, title: String, body: String, live: Boolean): Notification {
    val nm = ctx.getSystemService(NotificationManager::class.java)
    val channel = if (live) LIVE else EVENTS
    val builder = if (Build.VERSION.SDK_INT >= 26) {
        nm.createNotificationChannel(NotificationChannel(channel,
            if (live) "Monitorowanie wydruku" else "Drukarka i suszenie",
            if (live) NotificationManager.IMPORTANCE_LOW else NotificationManager.IMPORTANCE_DEFAULT))
        Notification.Builder(ctx,channel)
    } else Notification.Builder(ctx)
    return builder.setSmallIcon(R.drawable.ic_filament_status)
        .setContentTitle(title).setContentText(body).setStyle(Notification.BigTextStyle().bigText(body))
        .setContentIntent(openApp(ctx)).setAutoCancel(!live).setOngoing(live)
        .setOnlyAlertOnce(live).setVisibility(Notification.VISIBILITY_PRIVATE).build()
}

fun sendAlert(ctx: Context, title: String, body: String) {
    if (notificationsEnabled(ctx)) {
        ctx.getSystemService(NotificationManager::class.java).notify(
            (System.currentTimeMillis() % 1000000000L).toInt()+1000,notification(ctx,title,body,false))
    }
}

class PrintService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null
    override fun onStartCommand(intent: Intent?, flags: Int, id: Int): Int {
        val prefs = getSharedPreferences(PREFS, MODE_PRIVATE)
        val pct = prefs.getString("progress","").orEmpty()
        val title = if (pct.isEmpty()) "Filament" else "Filament • $pct%"
        val text = prefs.getString("status","").orEmpty() + " • " + prefs.getString("next","Oczekiwanie na plan")
        startForeground(LIVE_ID, notification(this,title,text,true))
        return START_NOT_STICKY
    }
    override fun onTimeout(startId: Int, fgsType: Int) { stopSelf() }
}

open class PrintWidget : AppWidgetProvider() {
    override fun onUpdate(ctx: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) manager.updateAppWidget(id,render(ctx,this is SpoolWidget))
    }
}
class SpoolWidget : PrintWidget()

private fun render(ctx: Context, spool: Boolean): RemoteViews {
    val p = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    fun field(key: String) = p.getString(key,"").orEmpty()
    val view = RemoteViews(ctx.packageName,R.layout.filament_widget)
    val time = field("time").toLongOrNull()
    val stamp = time?.let { SimpleDateFormat("dd.MM HH:mm",Locale.getDefault()).format(Date(it)) }
    val pct = field("progress").toIntOrNull()
    val active = field("active")=="1"
    val status = field("status").ifEmpty { "Otwórz Filament" }
    val title = if(spool && active) field("spool").ifEmpty { status }
        else if(!spool && pct!=null) "$status • $pct%" else status
    val first = if (!active) "" else if(spool) field("mass").ifEmpty { "Sprawdź przypisanie w AMS Lite" }
        else "Pozostało " + field("eta")
    val second = if (!active) "" else if(spool) field("after")
        else field("next").let { if(it.isEmpty()) "Czekam na plan" else if(it.startsWith("Bez")) it else "Zmiana • $it" }
    view.setTextViewText(R.id.widgetLabel, if(spool) "FILAMENT   /   SZPULA" else "FILAMENT   /   WYDRUK")
    view.setTextViewText(R.id.widgetTitle,title)
    view.setTextViewText(R.id.widgetLine,first)
    view.setTextViewText(R.id.widgetDetail,second)
    view.setTextViewText(R.id.widgetTime,stamp?.let{"Raport • $it"}?:"Dotknij, aby otworzyć")
    view.setOnClickPendingIntent(R.id.widgetRoot,openApp(ctx))
    return view
}

fun updateWidgets(ctx: Context, data: Map<String,String>) {
    val edit=ctx.getSharedPreferences(PREFS,Context.MODE_PRIVATE).edit().clear()
    for ((k,v) in data) edit.putString(k,v)
    edit.apply()
    val mgr=AppWidgetManager.getInstance(ctx)
    for (cls in listOf(PrintWidget::class.java,SpoolWidget::class.java)) {
        val ids=mgr.getAppWidgetIds(ComponentName(ctx,cls))
        if(ids.isNotEmpty()) mgr.updateAppWidget(ids,render(ctx,cls==SpoolWidget::class.java))
    }
    val service=Intent(ctx,PrintService::class.java)
    if(data["background"]=="1" && data["active"]=="1" && notificationsEnabled(ctx)){
        try {
            if(Build.VERSION.SDK_INT>=26) ctx.startForegroundService(service) else ctx.startService(service)
        } catch (_: IllegalStateException) {
            // Android can restrict starts while the app is in the background.
        }
    } else ctx.stopService(service)
}
