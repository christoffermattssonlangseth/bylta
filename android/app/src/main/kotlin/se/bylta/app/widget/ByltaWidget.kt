package se.bylta.app.widget

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.LocalSize
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.action.actionStartActivity
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.appwidget.updateAll
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.layout.width
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import se.bylta.app.MainActivity
import se.bylta.app.ui.hex

class ByltaWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = ByltaWidget()
}

/** Small: the day, a big "feels like" and one row per child. Medium: weather on the left, the children on the right. */
class ByltaWidget : GlanceAppWidget() {
    override val sizeMode = SizeMode.Responsive(setOf(SMALL, MEDIUM))

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val day = WidgetPublisher.load(context)?.current()
        provideContent { Content(day) }
    }

    companion object {
        val SMALL = DpSize(150.dp, 150.dp)
        val MEDIUM = DpSize(300.dp, 150.dp)
        fun updateAll(context: Context) { CoroutineScope(Dispatchers.Default).launch { ByltaWidget().updateAll(context) } }
    }
}

private val white = ColorProvider(Color.White)
private fun dim(a: Float) = ColorProvider(Color.White.copy(alpha = a))

@Composable
private fun Content(day: WidgetSnapshot.Day?) {
    val bg = day?.mood?.getOrNull(1)?.let(::hex) ?: hex(0x111827)
    Box(GlanceModifier.fillMaxSize().background(bg).cornerRadius(22.dp).padding(14.dp)
            .clickable(actionStartActivity<MainActivity>())) {
        if (day == null || day.kids.isEmpty()) {
            Text("Bylta", style = TextStyle(color = white, fontWeight = FontWeight.Bold))
            return@Box
        }
        if (LocalSize.current.width >= ByltaWidget.MEDIUM.width) Medium(day) else Small(day)
    }
}

@Composable
private fun Headline(day: WidgetSnapshot.Day, big: Int) {
    Column {
        Text(day.title, style = TextStyle(color = dim(0.7f), fontSize = 12.sp, fontWeight = FontWeight.Medium))
        Text(day.feels, style = TextStyle(color = white, fontSize = big.sp, fontWeight = FontWeight.Medium))
        Text(day.feelsLabel, style = TextStyle(color = dim(0.5f), fontSize = 10.sp))
    }
}

@Composable
private fun KidRow(kid: WidgetSnapshot.Kid, tile: Int, showName: Boolean, note: Boolean) {
    Column {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(GlanceModifier.size(tile.dp).background(hex(kid.tint.first())).cornerRadius((tile * 0.3).dp), contentAlignment = Alignment.Center) {
                Text(kid.emoji, style = TextStyle(fontSize = (tile * 0.5).sp))
            }
            Spacer(GlanceModifier.width(9.dp))
            Column {
                Text(kid.outerwear, style = TextStyle(color = white, fontSize = 13.sp, fontWeight = FontWeight.Bold), maxLines = 1)
                if (showName) Text(kid.name, style = TextStyle(color = dim(0.55f), fontSize = 10.sp), maxLines = 1)
            }
        }
        if (note && kid.note != null) Text(kid.note, style = TextStyle(color = dim(0.6f), fontSize = 10.sp), maxLines = 1,
                                           modifier = GlanceModifier.padding(start = (tile + 9).dp))
    }
}

@Composable
private fun Small(day: WidgetSnapshot.Day) {
    Column(GlanceModifier.fillMaxSize()) {
        Headline(day, 28)
        Spacer(GlanceModifier.defaultWeight())
        day.kids.take(2).forEach { KidRow(it, 24, day.kids.size > 1, note = false); Spacer(GlanceModifier.height(6.dp)) }
    }
}

@Composable
private fun Medium(day: WidgetSnapshot.Day) {
    Row(GlanceModifier.fillMaxSize()) {
        Column(GlanceModifier.width(92.dp)) {
            Headline(day, 34)
            Spacer(GlanceModifier.defaultWeight())
            Text(day.range, style = TextStyle(color = dim(0.6f), fontSize = 11.sp))
        }
        Spacer(GlanceModifier.width(14.dp))
        Column(GlanceModifier.defaultWeight(), verticalAlignment = Alignment.CenterVertically) {
            day.kids.take(2).forEach { KidRow(it, 30, true, note = true); Spacer(GlanceModifier.height(10.dp)) }
        }
    }
}
