package no.assistia.android

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import kotlin.math.roundToInt

private const val LAST = 23 * 60 + 45

internal fun dragTime(time: Int, ticks: Int, elapsed: Long): Int {
    val step = when {
        elapsed < 800 -> 15
        elapsed < 1800 -> 30
        else -> 60
    }
    return ((time + 7) / 15 * 15 + ticks * step).coerceIn(0, LAST)
}

@Composable
fun TimeSlider(title: String, time: Int, select: (Int) -> Unit) {
    val current by rememberUpdatedState(time)
    val update by rememberUpdatedState(select)
    var exact by remember { mutableStateOf(false) }
    val active = MaterialTheme.colorScheme.primary
    val inactive = MaterialTheme.colorScheme.outlineVariant
    Column {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("$title · ${clock(time)}", Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
            TextButton(onClick = { exact = !exact }) { Text(if (exact) "Skjul" else "Nøyaktig") }
        }
        Canvas(Modifier.fillMaxWidth().height(44.dp)
            .semantics {
                contentDescription = title
                stateDescription = clock(time)
                progressBarRangeInfo = ProgressBarRangeInfo(time.coerceAtMost(LAST).toFloat(), 0f..LAST.toFloat(), 94)
                setProgress { update((it / 15).roundToInt().coerceIn(0, 95) * 15); true }
            }
            .pointerInput(Unit) {
                detectTapGestures { point ->
                    val inset = 12.dp.toPx()
                    val fraction = (point.x - inset) / (size.width - 2 * inset).coerceAtLeast(1f)
                    update(((fraction * LAST / 60).roundToInt() * 60).coerceIn(0, LAST))
                }
            }
            .pointerInput(Unit) {
                val tick = 10.dp.toPx()
                var offset = 0f
                var started = 0L
                var value = 0
                detectHorizontalDragGestures(onDragStart = {
                    offset = 0f
                    started = 0L
                    value = current
                }) { change, dx ->
                    if (started == 0L) started = change.uptimeMillis
                    offset += dx
                    val ticks = (offset / tick).toInt()
                    if (ticks != 0) {
                        offset -= ticks * tick
                        value = dragTime(value, ticks, change.uptimeMillis - started)
                        update(value)
                    }
                }
            }) {
            val inset = 12.dp.toPx()
            val start = Offset(inset, center.y)
            val end = Offset(size.width - inset, center.y)
            val thumb = Offset(inset + (end.x - inset) * time.coerceAtMost(LAST) / LAST, center.y)
            drawLine(inactive, start, end, 5.dp.toPx(), StrokeCap.Round)
            drawLine(active, start, thumb, 5.dp.toPx(), StrokeCap.Round)
            drawCircle(active, inset, thumb)
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            listOf("00", "06", "12", "18", "24").forEach { Text(it) }
        }
        if (exact) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            val choices = (0..59).map { it.toString().padStart(2, '0') }
            Choice(choices[time / 60], choices.take(24)) { select(it * 60 + time % 60) }
            Choice(choices[time % 60], choices) { select(time / 60 * 60 + it) }
        }
    }
}
