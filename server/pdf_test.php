<?php
declare(strict_types=1);
require __DIR__ . '/api.php';
require __DIR__ . '/pdf.php';

function verifyPDF(bool $ok): void {
    if (!$ok) throw new RuntimeException('Unexpected PDF export.');
}

$plan = json_decode(file_get_contents(__DIR__ . '/seed.json'), false, 64, JSON_THROW_ON_ERROR);
applyChange($plan, (object)['kind' => 'person', 'original' => 'Sara', 'name' => 'Sara', 'color' => 6]);
applyChange($plan, (object)['kind' => 'person', 'original' => 'Sara', 'name' => 'Sølvi']);
verifyPDF($plan->colors->Sølvi === 6 && !isset($plan->colors->Sara));
$base = official($plan, 0);
$published = clone $base[0];
$published->person = 'Liv';
$internal = clone $published;
$internal->person = 'Sølvi';
$plan->exceptions->{0} = [$published, $base[1]];
$plan->internalDays->{0} = [$internal];
verifyPDF(printShifts($plan, 0, true) === [[[$base[0], $published]], [[$base[1], $base[1]]]]);
verifyPDF(printShifts($plan, 0, false) === [[[$published, $internal]], [[$base[1], null]]]);
verifyPDF(printShifts($plan, 42, false)[0] === [[$base[0], $base[0]]]);
$first = clone $published;
$first->end = 930;
$second = clone $internal;
$second->id = '05ee3915-6a80-42d8-b682-2f45d7fcb9ef';
$second->start = 930;
$night = clone $base[1];
$night->end = 240;
$late = clone $base[1];
$late->id = 'ef338d57-7a0b-49ab-860c-015dbda4969a';
$late->splitFrom = $night->id;
$late->start = 240;
$late->nextDay = true;
$late->person = 'Liv';
$plan->internalDays->{0} = [$first, $second, $late, $night];
verifyPDF(printShifts($plan, 0, false) === [[[$published, $first, $second, null]], [[$base[1], $night, $late, null]]]);
foreach ([true, false] as $official) {
    $bytes = schedulePDF($plan, -7, $official);
    verifyPDF(str_starts_with($bytes, '%PDF-') && preg_match_all('~/Type\s*/Page\b~', $bytes) === 1);
}
echo "PDF exports passed.\n";
