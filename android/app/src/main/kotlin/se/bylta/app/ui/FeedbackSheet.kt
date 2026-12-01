package se.bylta.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import se.bylta.app.data.ChildRecord
import se.bylta.app.data.FeedbackRecord
import se.bylta.app.data.LearningService
import se.bylta.app.data.Settings
import se.bylta.app.data.Settings.t
import se.bylta.app.data.Store
import se.bylta.engine.FeedbackAnswer
import se.bylta.engine.FeedbackSource
import se.bylta.engine.Outerwear

private val peerOptions = listOf(Outerwear.winterOverall, Outerwear.overallRainPants, Outerwear.linedRainGear, Outerwear.rainGear,
                                 Outerwear.softshell, Outerwear.midseasonOverall, Outerwear.lightJacket)

/** "How did the day go?": who says it, the answer, what the other kids wore, and a note. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FeedbackSheet(child: ChildRecord, onDismiss: () -> Unit) {
    val f = Settings.formatter
    var source by remember { mutableStateOf(FeedbackSource.parent) }
    var note by remember { mutableStateOf("") }
    var peers by remember {
        mutableStateOf(Store.data.value.feedback.filter { it.day == Store.today() && it.sourceRaw == FeedbackRecord.PEERS }
                           .maxByOrNull { it.createdAt }?.peersWore)
    }
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
                     containerColor = Color(0xFF161B24)) {
        Column(Modifier.padding(horizontal = 22.dp).padding(bottom = 32.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
            Text(t("Hur var dagen för ${child.name}?", "How was the day for ${child.name}?"), fontSize = 22.sp, fontWeight = FontWeight.Bold, color = Color.White)
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(t("Vem säger det?", "Who says so?"), color = Color.White.copy(alpha = 0.6f), fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                Row(Modifier.fillMaxWidth().glass(26.dp).padding(4.dp)) {
                    FeedbackSource.entries.forEach { s ->
                        Box(Modifier.weight(1f).clip(CircleShape).background(if (s == source) Color.White.copy(alpha = 0.18f) else Color.Transparent)
                                .clickable { source = s }.padding(vertical = 10.dp), contentAlignment = Alignment.Center) {
                            Text(f.name(s), color = if (s == source) Color.White else Color.White.copy(alpha = 0.6f), fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
            }
            FeedbackAnswer.entries.chunked(2).forEach { row ->
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    row.forEach { a ->
                        Column(Modifier.weight(1f).heightIn(min = 100.dp).glass(24.dp, Look.answerColor(a)).clickable {
                                LearningService.addFeedback(child, source, a, note.ifBlank { null })
                                onDismiss()
                            }.padding(12.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                            Text(Look.emoji(a), fontSize = 40.sp)
                            Text(f.name(a), color = Color.White, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
            }
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(t("Vad hade de flesta andra barn på?", "What did most of the other kids wear?"),
                     color = Color.White.copy(alpha = 0.6f), fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    peerOptions.forEach { o ->
                        Row(Modifier.clip(CircleShape).background(if (peers == o) Look.brush(o) else androidx.compose.ui.graphics.SolidColor(Color.White.copy(alpha = 0.08f)))
                                .clickable { peers = o; LearningService.setPeers(o, child) }.padding(horizontal = 12.dp, vertical = 9.dp)) {
                            Text(Look.emoji(o) + " " + f.name(o), color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
                Text(t("Lär Bylta var förskolans gränser går, inte hur varmt ${child.name} går. Räknas svagare än en pedagogs svar.",
                       "Teaches Bylta where your preschool's limits are, not how warm ${child.name} runs. Counts for less than a teacher's answer."),
                     color = Color.White.copy(alpha = 0.5f), fontSize = 12.sp)
            }
            OutlinedTextField(note, { note = it }, Modifier.fillMaxWidth(),
                placeholder = { Text(t("Anteckning, t.ex. ”blöt om knäna efter sandlådan”", "Note, e.g. “wet knees after the sandpit”")) },
                maxLines = 3, shape = RoundedCornerShape(18.dp))
        }
    }
}
