<?php
declare(strict_types=1);
require_once __DIR__ . '/vendor/autoload.php';

const ASSISTANT_COLORS = [
    [170, 218, 255], [171, 230, 177], [255, 221, 122], [255, 175, 180],
    [210, 183, 255], [142, 229, 221], [255, 192, 138], [245, 185, 227]
];

function printShifts(object $plan, int $day, bool $official): array {
    $rotation = activeRotation($plan, $day);
    $baseline = $official ? $rotation->days[slot($rotation, $day)] : official($plan, $day);
    $current = $official ? official($plan, $day) : working($plan, $day);
    $old = array_column($baseline, null, 'id');
    $night = array_column($plan->types, 'night', 'code');
    $columns = [[], []];
    $used = [];
    $parts = array_column($current, null, 'id');
    foreach ($current as $part) {
        if (isset($part->splitFrom, $parts[$part->splitFrom]) && $part->splitFrom !== $part->id) {
            $parent = $parts[$part->splitFrom];
            if ($parent->end === $part->start && $parent->code === $part->code) {
                unset($parts[$part->id]);
                $parts[$part->id] = $part;
            }
        }
    }
    foreach ($parts as $shift) {
        if (isset($used[$shift->id])) continue;
        $used[$shift->id] = true;
        $previous = $old[$shift->id] ?? null;
        if ($previous && $night[$previous->code] !== $night[$shift->code]) $previous = null;
        if ($previous) unset($old[$shift->id]);
        $column = (int)$night[$shift->code];
        foreach ($current as $second) {
            if (isset($used[$second->id]) || $second->id === $shift->id || $second->code !== $shift->code
                || $second->start !== $shift->end || $second->nextDay !== ($shift->nextDay || $shift->end < $shift->start)) continue;
            // Older app versions only retained the original ID on the first segment.
            $legacy = !isset($second->splitFrom) && $previous && !isset($old[$second->id])
                && $previous->start === $shift->start && $previous->end === $second->end
                && $previous->code === $shift->code && $previous->nextDay === $shift->nextDay;
            if (!$legacy && ($second->splitFrom ?? null) !== $shift->id) continue;
            $columns[$column][] = [$previous, $shift, $second, $old[$second->id] ?? null];
            unset($old[$second->id]);
            $used[$second->id] = true;
            continue 2;
        }
        if ($previous && ($previous->code !== $shift->code || $previous->start !== $shift->start
            || $previous->end !== $shift->end || $previous->nextDay !== $shift->nextDay)) {
            $columns[$column][] = [$previous, null];
            $previous = null;
        }
        $columns[$column][] = [$previous, $shift];
    }
    foreach ($old as $shift) $columns[(int)$night[$shift->code]][] = [$shift, null];
    return $columns;
}

function schedulePDF(object $plan, int $week, bool $official): string {
    $pdf = new TCPDF('P', 'pt', 'A4', true, 'UTF-8', false);
    $pdf->setPrintHeader(false);
    $pdf->setPrintFooter(false);
    $pdf->SetAutoPageBreak(false);
    $pdf->SetMargins(0, 0, 0);
    $pdf->setCellPaddings(2, 0, 2, 0);
    $colors = assistantColors($plan);
    $epoch = new DateTimeImmutable('2024-01-01');
    $start = $epoch->modify("$week days");
    $title = ($official ? 'Offisiell turnus' : 'Arbeidsplan') . '   ' . $start->format('d.m.Y')
        . ' – ' . $start->modify('+41 days')->format('d.m.Y');
    $pdf->SetTitle($title);
    $cell = function ($x, $y, $w, $text, $style = '', $size = 9, $fill = null, $align = 'L', $height = 16) use ($pdf) {
        $pdf->SetFont('dejavusans', $style, $size);
        $pdf->SetXY($x, $y);
        if ($fill) $pdf->SetFillColor(...$fill);
        $pdf->Cell($w, $height, $text, 0, 0, $align, $fill !== null, '', 1);
    };
    $page = function () use ($pdf, $cell, $title, $official) {
        $pdf->AddPage();
        $cell(22, 21, 551, $title, 'B', 14, null, 'C');
        $cell(22, 42, 551, 'Farge = endring fra ' . ($official ? 'aktiv fast turnus' : 'offisiell turnus')
            . '   ·   Overstrøket = tidligere vakt   ·   +1 = neste dag', '', 8, null, 'C');
        foreach ([[22, 'Uke'], [68, 'Ukedag'], [160, 'Dag'], [337, 'Natt'], [514, 'Bytte']] as [$x, $label]) {
            $cell($x, 65, 85, $label, 'B', 10);
        }
        $cell(22, 805, 551, 'Side ' . $pdf->getPage(), '', 8, null, 'C');
        return 82;
    };
    $clock = fn($m) => sprintf('%02d:%02d', intdiv($m, 60), $m % 60);
    $color = fn($s) => isset($s->person) ? ASSISTANT_COLORS[$colors->{$s->person}] : [225, 225, 225];
    $weekdays = ['Mandag', 'Tirsdag', 'Onsdag', 'Torsdag', 'Fredag', 'Lørdag', 'Søndag'];
    $y = $page();
    for ($i = 0; $i < 42; $i++) {
        $day = $week + $i;
        $date = $start->modify("+$i days");
        $rotation = activeRotation($plan, $day);
        $cycle = intdiv(slot($rotation, $day), 7) + 1;
        $columns = printShifts($plan, $day, $official);
        $rows = max(1, count($columns[0]), count($columns[1]));
        if ($y + 16 * $rows > 797 && $rows <= 44) $y = $page();
        for ($row = 0; $row < $rows; $row++) {
            if ($y + 16 > 797) $y = $page();
            $newWeek = ($i % 7 === 0 && $row === 0) || $y === 82;
            $pdf->Line(22, $y, 573, $y, ['width' => $newWeek ? 2.5 : 0.3,
                'color' => $newWeek ? [20, 20, 20] : [210, 210, 210]]);
            if ($newWeek || ($row === 0 && $rotation->start === $day)) {
                $cell(22, $y, 46, $date->format('W') . ' / #' . $cycle, 'B', 8);
            }
            if ($row === 0 || $y === 82) {
                $cell(68, $y, 51, $weekdays[$i % 7], 'B', 8);
                $cell(119, $y, 39, $date->format('d.m'), '', 8);
            }
            $notes = [];
            foreach ($columns as $side => $entries) {
                if (!isset($entries[$row])) continue;
                [$old, $new] = $entries[$row];
                $shift = $new ?? $old;
                $x = 160 + $side * 177;
                $second = $entries[$row][2] ?? null;
                $end = $second->end ?? $shift->end;
                $last = $second ?? $shift;
                $overnight = $end < $last->start || ($last->nextDay && !$shift->nextDay);
                $time = ($shift->nextDay ? '+1 ' : '') . $clock($shift->start) . '–' . $clock($end)
                    . ($overnight ? ' +1' : '');
                $cell($x, $y, 23, $shift->code, $new ? '' : 'D', 8);
                if ($second) {
                    $oldSecond = $entries[$row][3];
                    $prior = [];
                    if ($old && $old != $shift) $prior[] = $old->person ?? 'Ledig';
                    if ($oldSecond && $oldSecond != $second) $prior[] = $oldSecond->person ?? 'Ledig';
                    $cell($x + 23, $y, 60, $time, '', 7, null, 'L', $prior ? 8 : 16);
                    if ($prior) $cell($x + 23, $y + 8, 60, implode(' / ', $prior), 'D', 7, null, 'L', 8);
                    foreach ([$shift, $second] as $part => $segment) {
                        $cell($x + 83 + 46 * $part, $y, 46, $segment->person ?? 'Ledig', 'B', 8, $color($segment), 'C');
                    }
                    $notes[] = ($side ? 'Natt ' : 'Dag ') . $clock($second->start) . ($second->nextDay ? ' +1' : '');
                    continue;
                }
                $cell($x + 23, $y, 60, $time, $new ? '' : 'D', 7.5);
                $changed = $old != $new;
                $width = $old && $new && $changed ? 46 : 92;
                if ($old && $changed) $cell($x + 83, $y, $width, $old->person ?? 'Ledig', 'D');
                if ($new) {
                    $cell($x + 175 - $width, $y, $width, $new->person ?? 'Ledig',
                        $changed ? 'B' : '', 9, $changed ? $color($new) : null);
                }
            }
            foreach ($notes as $line => $note) {
                $cell(514, $y + 8 * $line, 59, $note, 'B', 7, null, 'L', 16 / count($notes));
            }
            $y += 16;
        }
    }
    $pdf->Line(22, $y, 573, $y, ['width' => 2.5, 'color' => [20, 20, 20]]);
    return $pdf->Output('', 'S');
}
