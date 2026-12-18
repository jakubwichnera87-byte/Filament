package pl.nitka.filament

import android.Manifest
import android.app.*
import android.appwidget.*
import android.content.*
import android.content.pm.PackageManager
import android.os.Build
import android.os.IBinder
import android.widget.RemoteViews
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.view.View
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
private fun notification(ctx: Context, title: String, body: String, live: Boolean, expanded: String = body, progress: Int? = null): Notification {
    val nm = ctx.getSystemService(NotificationManager::class.java)
    val channel = if (live) LIVE else EVENTS
    val builder = if (Build.VERSION.SDK_INT >= 26) {
        nm.createNotificationChannel(NotificationChannel(channel,
            if (live) "Monitorowanie wydruku" else "Drukarka i suszenie",
            if (live) NotificationManager.IMPORTANCE_LOW else NotificationManager.IMPORTANCE_DEFAULT))
        Notification.Builder(ctx,channel)
    } else Notification.Builder(ctx)
    if (live) {
        builder.setCategory(Notification.CATEGORY_PROGRESS)
            .setProgress(100,progress ?: 0,progress == null)
            .setColor(Color.rgb(27,154,100))
    }
    return builder.setSmallIcon(R.drawable.ic_filament_status)
        .setContentTitle(title).setContentText(body).setStyle(Notification.BigTextStyle().bigText(expanded))
        .setContentIntent(openApp(ctx)).setAutoCancel(!live).setOngoing(live)
        .setOnlyAlertOnce(live).setVisibility(Notification.VISIBILITY_PRIVATE).build()
}

fun sendAlert(ctx: Context, title: String, body: String) {
    if (notificationsEnabled(ctx)) {
        ctx.getSystemService(NotificationManager::class.java).notify(
            (System.currentTimeMillis() % 1000000000L).toInt()+1000,notification(ctx,title,body,false))
    }
}

private fun ongoing(ctx: Context): Notification {
    val prefs = ctx.getSharedPreferences(PREFS,Context.MODE_PRIVATE)
    fun field(key: String) = prefs.getString(key,"").orEmpty()
    val pct = field("progress").toIntOrNull()?.coerceIn(0,100)
    val title = listOfNotNull(field("status"),pct?.let { "$it%" },
        field("finish").takeIf { it.isNotBlank() }?.let { "koniec ok. $it" }).joinToString(" • ")
    val eta = "Pozostało " + field("eta")
    val next = field("next").let {
        when {
            it.isBlank() -> ""
            it.startsWith("Bez") -> it
            else -> "Zmiana • $it"
        }
    }
    val lines = mutableListOf(eta + field("layer").let { if (it.isEmpty()) "" else "   •   Warstwa $it" })
    if (field("spool").isNotBlank() && field("spool") != "—") lines.add(field("spool"))
    val grams = listOf(field("mass"),field("after")).filter { it.isNotBlank() }
    if (grams.isNotEmpty()) lines.add(grams.joinToString("   •   "))
    if (next.isNotBlank()) lines.add(next)
    val updated = field("time").toLongOrNull()?.let { SimpleDateFormat("HH:mm",Locale.getDefault()).format(Date(it)) }
    if (updated != null) lines.add("Ostatni raport • $updated")
    val shortText = if (next.isBlank()) eta else "$eta   •   $next"
    return notification(ctx,title,shortText,true,lines.joinToString("\n"),pct)
}

class PrintService : Service() {
    companion object {
        var running = false
            private set
    }
    override fun onBind(intent: Intent?): IBinder? = null
    override fun onStartCommand(intent: Intent?, flags: Int, id: Int): Int {
        startForeground(LIVE_ID, ongoing(this))
        running = true
        return START_NOT_STICKY
    }
    override fun onTimeout(startId: Int, fgsType: Int) { stopSelf() }
    override fun onDestroy() { running = false; super.onDestroy() }
}

private fun strip(colors: String, pos: Int?): Bitmap? {
    if (colors.length != 400 * 6) return null
    val image = Bitmap.createBitmap(800,36,Bitmap.Config.ARGB_8888)
    val canvas = Canvas(image)
    val brush = Paint()
    for (x in 0 until 400) {
        val hex = colors.substring(x*6,x*6+6).toIntOrNull(16) ?: return null
        brush.color = hex or Color.BLACK
        canvas.drawRect(2f*x,4f,2f*x+2f,32f,brush)
    }
    if (pos != null) {
        val x = (pos.coerceIn(0,1000)*0.8f).coerceIn(5f,795f)
        brush.color=Color.BLACK
        canvas.drawRect(x-5,0f,x+5,36f,brush)
        brush.color=Color.WHITE
        canvas.drawRect(x-2,0f,x+2,36f,brush)
    }
    return image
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
    val bar = if (!spool && active) strip(field("strip"),field("position").toIntOrNull()) else null
    view.setViewVisibility(R.id.widgetStrip, if (bar == null) View.GONE else View.VISIBLE)
    if (bar != null) view.setImageViewBitmap(R.id.widgetStrip,bar)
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
            if (PrintService.running) {
                ctx.getSystemService(NotificationManager::class.java).notify(LIVE_ID,ongoing(ctx))
            } else if(Build.VERSION.SDK_INT>=26) ctx.startForegroundService(service) else ctx.startService(service)
        } catch (_: IllegalStateException) {
            // Android can restrict starts while the app is in the background.
        }
    } else ctx.stopService(service)
}
