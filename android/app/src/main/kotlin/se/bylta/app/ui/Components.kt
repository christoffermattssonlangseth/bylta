package se.bylta.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.Canvas
import androidx.compose.ui.graphics.drawscope.Stroke
import se.bylta.app.data.Settings.t
import se.bylta.engine.Outerwear
import se.bylta.engine.ReasonFormatter

/** Tap anything to explain it: screens provide this, and show the text in a dialog. */
val LocalExplain = compositionLocalOf<(String) -> Unit> { {} }

@Composable
fun ExplainDialog(text: String?, onDismiss: () -> Unit) {
    if (text == null) return
    AlertDialog(onDismissRequest = onDismiss, confirmButton = { TextButton(onClick = onDismiss) { Text("OK") } },
                text = { Text(text) })
}

@Composable
fun Modifier.explains(text: String): Modifier {
    val explain = LocalExplain.current
    return this.clickable { explain(text) }
}

@Composable
fun OutfitTile(o: Outerwear, size: Dp = 46.dp) {
    Box(Modifier.size(size).clip(RoundedCornerShape(size * 0.3f)).background(Look.brush(o)), contentAlignment = Alignment.Center) {
        Icon(Look.icon(o), contentDescription = null, tint = Color.White, modifier = Modifier.size(size * 0.5f))
    }
}

@Composable
fun Chip(text: String, modifier: Modifier = Modifier, emoji: String? = null, tint: Color? = null) {
    Row(modifier.clip(CircleShape).background((tint ?: Color.White).copy(alpha = if (tint != null) 0.25f else 0.08f))
            .padding(horizontal = 10.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
        if (emoji != null) Text(emoji, fontSize = 13.sp)
        Text(text, fontSize = 12.sp, fontWeight = FontWeight.Medium, color = Color.White)
    }
}

/** P(the chosen outfit is good enough), as a ring. */
@Composable
fun ConfidenceRing(value: Double, accent: Color, size: Dp = 46.dp) {
    Box(Modifier.size(size), contentAlignment = Alignment.Center) {
        Canvas(Modifier.size(size)) {
            val w = 4.dp.toPx()
            drawArc(Color.White.copy(alpha = 0.12f), 0f, 360f, false, style = Stroke(w))
            drawArc(accent, -90f, (360 * value).toFloat(), false, style = Stroke(w, cap = StrokeCap.Round))
        }
        Text("${Look.roundAway(value * 100)}", fontSize = 13.sp, fontWeight = FontWeight.Bold, color = Color.White)
    }
}

/** The share of scenarios in which each outfit is strictly best. */
@Composable
fun DecisionPosterior(shares: Map<Outerwear, Double>, chosen: Outerwear, accent: Color, f: ReasonFormatter) {
    Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
        Text(t("Bäst i andel av scenarierna", "Best in share of scenarios"), fontSize = 11.sp, color = Color.White.copy(alpha = 0.6f))
        shares.filterValues { it > 0.005 }.entries.sortedByDescending { it.value }.forEach { (o, p) ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(f.name(o), fontSize = 12.sp, color = Color.White, modifier = Modifier.width(150.dp))
                Box(Modifier.weight(1f).height(8.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.08f))) {
                    Box(Modifier.fillMaxWidth(p.toFloat()).height(8.dp).clip(CircleShape)
                        .background(if (o == chosen) accent else Color.White.copy(alpha = 0.35f)))
                }
                Text(Look.pct(p), fontSize = 11.sp, color = Color.White.copy(alpha = 0.7f), modifier = Modifier.padding(start = 8.dp).width(40.dp))
            }
        }
    }
}
