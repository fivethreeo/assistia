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
foreach ([true, false] as $official) {
    $bytes = schedulePDF($plan, -7, $official);
    verifyPDF(str_starts_with($bytes, '%PDF-') && preg_match_all('~/Type\s*/Page\b~', $bytes) === 1);
}
echo "PDF exports passed.\n";
