const $ = selector => document.querySelector(selector);
const app = $('#app'), dialog = $('dialog'), editor = $('#editor');
const endpoint = '/assistia/';
const epoch = Date.UTC(2024, 0, 1), dayMs = 86400000;
const dayNumber = iso => (Date.parse(iso + 'T00:00:00Z') - epoch) / dayMs;
const date = day => new Date(epoch + day * dayMs);
const iso = day => date(day).toISOString().slice(0, 10);
const monday = day => Math.floor(day / 7) * 7;
const today = () => {
    const now = new Date();
    return (Date.UTC(now.getFullYear(), now.getMonth(), now.getDate()) - epoch) / dayMs;
};
const format = (day, options = {day: 'numeric', month: 'short', year: 'numeric'}) =>
    date(day).toLocaleDateString('nb-NO', {...options, timeZone: 'UTC'});
const weekday = day => format(day, {weekday: 'long'});
const clock = minutes => [Math.floor(minutes / 60), minutes % 60].map(n => String(n).padStart(2, '0')).join(':');
const hours = s => `${s.nextDay ? '+1 ' : ''}${clock(s.start)}–${clock(s.end)}${s.end < s.start ? ' +1' : ''}`;
const uid = () => crypto.randomUUID().toUpperCase();
const pending = r => r.status === 'Venter på svar';
const colors = ['Blå', 'Grønn', 'Gul', 'Rød', 'Lilla', 'Turkis', 'Oransje', 'Rosa'];
let session, plan, busy = false, polling = false, dirty = false;
let week = monday(today()), tab = 'Turnus', official = false, person = '';
let sixWeeks = false;
let swapSelection = null;
let replacing = false;
let invite = location.pathname === endpoint + 'invite' ? location.hash.slice(1) : '';
if (invite) history.replaceState(null, '', endpoint);

function el(tag, className, ...children) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    node.append(...children.flat().filter(child => child != null && child !== false));
    return node;
}
const stack = (...items) => el('div', 'stack', ...items);
const row = (...items) => el('div', 'cluster', ...items);
const spread = (...items) => el('div', 'cluster spread', ...items);
const grid = (...items) => el('div', 'grid', ...items);
const box = (...items) => el('section', 'box stack', ...items);
const muted = text => el('p', 'muted', text);
const heading = text => el('h2', '', text);
const label = (text, input) => el('label', '', text, input);
function button(text, action, style = '') {
    const b = el('button', style, text);
    b.type = 'button';
    b.onclick = () => run(action);
    return b;
}
function toggle(text, active, action) {
    const b = button(text, action);
    b.setAttribute('aria-pressed', String(active));
    return b;
}
function input(type, value = '', update) {
    const field = el('input');
    field.type = type;
    field.value = value;
    if (update) field.oninput = () => update(field.value);
    return field;
}
function check(text, checked, update) {
    const field = input('checkbox');
    field.checked = checked;
    field.onchange = () => update(field.checked);
    return el('label', 'cluster', field, text);
}
function select(options, current, update) {
    const field = el('select');
    for (const item of options) {
        const [value, name] = Array.isArray(item) ? item : [item, item];
        field.add(new Option(name, value));
    }
    field.value = current;
    field.onchange = () => update(field.value);
    return field;
}
const assistant = (current, update) => select([['', 'Ledig'], ...plan.people], current ?? '', update);
function dateInput(day, update) {
    const field = input('date', iso(day));
    field.required = true;
    field.onchange = () => { if (field.value) update(dayNumber(field.value)); };
    return field;
}
function fail(message) {
    (dialog.open ? $('#error') : $('#status')).textContent = message;
    if (dialog.open) dialog.scrollTop = 0;
}
async function run(action) {
    if (busy) return;
    $('#status').textContent = $('#error').textContent = '';
    try { await action(); } catch (error) { fail(error.message); }
}
function closeEditor() {
    dirty = false;
    dialog.close();
    editor.replaceChildren();
}
const decision = $('#decision');
function ask(question, action, style = 'primary', details = []) {
    $('#question').textContent = question;
    $('#details').replaceChildren(...details.map(muted));
    $('#accept').textContent = action;
    $('#accept').className = style;
    decision.returnValue = '';
    return new Promise(resolve => {
        decision.onclose = () => resolve(decision.returnValue === 'accept');
        decision.showModal();
    });
}
async function dismiss() {
    if (!busy && (!dirty || await ask('Forkaste endringene?', 'Forkast', 'danger'))) closeEditor();
}
$('#close').onclick = dismiss;
dialog.oncancel = event => { event.preventDefault(); dismiss(); };
editor.oninput = () => { dirty = true; };
function openEditor(title, ...items) {
    $('#title').textContent = title;
    $('#error').textContent = '';
    editor.replaceChildren(...items);
    if (!dialog.open) dialog.showModal();
    dialog.scrollTop = 0;
}

async function api(action, fields = {}) {
    const background = action === 'changes';
    if (!background) {
        busy = true;
        app.inert = editor.inert = true;
    }
    try {
        const response = await fetch(endpoint, {
            method: 'POST', headers: {'Content-Type': 'application/json'},
            body: JSON.stringify({action, token: session?.token, revision: session?.revision, ...fields}),
            signal: AbortSignal.timeout(20000), redirect: 'error'
        });
        if (response.ok && action === 'pdf' && response.headers.get('content-type')?.startsWith('application/pdf')) {
            return response.blob();
        }
        const result = await response.json();
        if (!response.ok) {
            if (response.status === 401 && session && !background) signOut();
            const error = Error(result.error || 'Kunne ikke fullføre. Prøv igjen.');
            error.status = response.status;
            throw error;
        }
        return result;
    } finally {
        if (!background) {
            busy = false;
            app.inert = editor.inert = false;
        }
    }
}
function apply(result) {
    if (result.revision !== session?.revision) swapSelection = null;
    session = {...result, token: result.token ?? session?.token};
    plan = session.plan;
    if (!plan.people.includes(person)) person = session.employee || '';
    render();
}
async function save(action, fields) {
    const result = await api(action, fields);
    closeEditor();
    apply(result);
}
const change = command => save('change', {change: command});
function signOut() {
    swapSelection = null;
    session = plan = null;
    person = '';
    tab = 'Turnus';
    official = false;
    sixWeeks = false;
    week = monday(today());
    closeEditor();
    render();
}
async function poll() {
    if (!session || busy || polling || dialog.open || decision.open || document.hidden) return;
    const previous = session;
    polling = true;
    try {
        const result = await api('changes');
        if (session !== previous || busy || dialog.open || decision.open) return;
        if (!result.unchanged) apply(result);
        if ($('#status').dataset.offline) {
            $('#status').textContent = '';
            delete $('#status').dataset.offline;
        }
    } catch (error) {
        if (session !== previous || busy || dialog.open || decision.open) return;
        if (error.status === 401) signOut();
        $('#status').dataset.offline = 'true';
        fail(session ? 'Synkronisering satt på pause. Prøver igjen …' : error.message);
    } finally { polling = false; }
}
setInterval(poll, 3000);
document.addEventListener('visibilitychange', poll);

function login() {
    const form = el('form', 'box stack login');
    const name = input('text'), password = input('password'), repeat = input('password');
    name.autocomplete = 'username';
    name.autocapitalize = 'off';
    name.required = password.required = true;
    password.autocomplete = invite ? 'new-password' : 'current-password';
    form.append(el('div', 'brand', 'Assistia'), el('h1', '', invite ? 'Opprett konto' : 'Logg inn'),
        muted(invite ? 'Velg et brukernavn og et passord på minst 12 tegn. Kontoen virker også i appen.'
            : 'Bruk samme konto som i Assistia-appen.'),
        label('Brukernavn', name), label('Passord', password));
    if (invite) {
        repeat.autocomplete = 'new-password';
        repeat.required = true;
        form.append(label('Gjenta passord', repeat));
    }
    const submit = el('button', 'primary', invite ? 'Opprett konto' : 'Logg inn');
    form.append(submit);
    if (invite) form.append(button('Til innlogging', () => { invite = ''; render(); }));
    form.onsubmit = event => {
        event.preventDefault();
        run(async () => {
            if (invite && repeat.value !== password.value) throw Error('Passordene er ikke like.');
            submit.disabled = true;
            try {
                const result = await api(invite ? 'register' : 'login',
                    {login: name.value.trim(), password: password.value, invite});
                invite = '';
                apply(result);
            } finally { submit.disabled = false; }
        });
    };
    return form;
}

const active = day => plan.scheduled.findLast(r => r.start <= day) ?? plan.base;
const slot = (r, day) => ((day - monday(r.start)) % r.days.length + r.days.length) % r.days.length;
const template = day => active(day).days[slot(active(day), day)];
const published = day => plan.exceptions[day] ?? template(day);
const working = day => plan.internalDays[day] ?? published(day);
function shifts(items, selectable = null) {
    if (!items.length) return muted('Ingen vakter');
    return grid(items.map(s => {
        const card = selectable ? selectable(s) : el('div');
        card.className = plan.types.find(t => t.code === s.code)?.night ? 'shift night' : 'shift';
        card.append(el('strong', '', s.person || 'Ledig'), el('span', 'muted', `${s.code} · ${hours(s)}`));
        return card;
    }));
}
async function exportPDF() {
    const data = await api('pdf', {week, official});
    const link = el('a');
    link.href = URL.createObjectURL(data);
    link.download = `${official ? 'Offisiell-turnus' : 'Arbeidsplan'}-${iso(week)}.pdf`;
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 60000);
}
function periodStart(day, rotation, expanded) {
    const anchor = monday(rotation.start);
    return expanded ? anchor + 42 * Math.floor((day - anchor) / 42) : monday(day);
}
function navigate(day) {
    week = periodStart(day, active(day), sixWeeks);
    render();
}
function stepPeriod(direction) {
    week += direction * (sixWeeks ? 42 : 7);
    render();
}
function changePeriod(expanded) {
    if (sixWeeks === expanded) return;
    sixWeeks = expanded;
    navigate(!expanded && today() >= week && today() < week + 42 ? today() : week);
}
function periodControls(first, expanded, change, step, jump) {
    const picker = dateInput(first, jump);
    picker.oninput = event => event.stopPropagation();
    picker.setAttribute('aria-label', 'Gå til dato');
    return spread(row(toggle('1 uke', !expanded, () => change(false)), toggle('6 uker', expanded, () => change(true))),
        row(button('‹ Forrige', () => step(-1)), button('I dag', () => jump(today())),
            button('Neste ›', () => step(1)), picker));
}
function schedule() {
    const mine = tab === 'Mine vakter';
    const view = stack(
        !swapSelection && spread(row(toggle('Arbeidsplan', !official, () => { official = false; render(); }),
            toggle('Offisiell', official, () => { official = true; render(); })),
            mine ? el('label', 'cluster', 'Vis vakter for', select([['', 'Velg medarbeider'], ...plan.people], person, value => { person = value; render(); }))
                : button('Eksporter PDF · 6 uker', exportPDF)),
        periodControls(week, sixWeeks, changePeriod, stepPeriod, navigate),
        el('div', 'stack tight', el('h1', '', `${format(week, {day: 'numeric', month: 'short'})} – ${format(week + (sixWeeks ? 41 : 6))}`),
            !sixWeeks && muted(weekLabel(week))),
        el('p', official ? 'scope official' : 'scope internal', official
            ? 'Offisiell turnus · uten interne bytter'
            : 'Arbeidsplan · inkluderer godkjente interne endringer'));
    if (swapSelection) {
        view.append(replacing ? replacementBar(swapSelection, () => { swapSelection = null; render(); },
            recipient => save('swap', {change: {kind: 'reassign', id: uid(), recipient, official,
                picks: [...swapSelection.values()].map(({day, shift}) => ({day, id: shift.id}))}})) : swapBar());
    } else {
        const count = plan.requests.filter(r => pending(r) && (session.admin || r.recipient === session.employee)).length;
        function begin(replace) { replacing = replace; swapSelection = new Map(); render(); }
        view.append(row((session.admin || !official) && button('Bytt vakter', () => begin(false), 'primary'),
            session.admin && button('Erstatt assistent', () => begin(true)),
            mine && button(`Forespørsler (${count})`, () => { tab = 'Bytter'; render(); })));
    }
    for (let start = week; start < week + (sixWeeks ? 42 : 7); start += 7) {
        if (sixWeeks) view.append(el('h2', '', `${weekLabel(start)} · ${format(start, {day: 'numeric', month: 'short'})} – ${format(start + 6)}`));
        view.append(weekList(start, mine));
    }
    return view;
}

function weekLabel(day) {
    const rotation = active(day);
    return `${rotation.name} · Turnusuke ${Math.floor(slot(rotation, day) / 7) + 1} av ${rotation.days.length / 7}`;
}

function weekList(monday, mine) {
    const r = active(monday);
    const list = el('section', sixWeeks ? 'week box grid overview' : 'week box stack');
    for (let day = monday; day < monday + 7; day++) {
        const items = (official ? published(day) : working(day)).filter(s => swapSelection || !mine || (person && s.person === person));
        if (mine && !items.length) continue;
        const title = el('div', 'stack tight', el('strong', '', format(day, {weekday: sixWeeks ? 'short' : 'long', day: 'numeric', month: 'short'})));
        if (!official && plan.internalDays[day]) title.append(el('span', 'badge internal', 'Internt endret'));
        if (plan.exceptions[day]) title.append(el('span', 'badge official', 'Datoendring'));
        if (active(day) !== r) title.append(muted(active(day).name));
        const edit = session.admin || !official ? button(session.admin ? (sixWeeks ? 'Rediger' : official ? 'Rediger offisielt' : 'Rediger internt') : 'Foreslå',
            () => official ? editOfficial(day) : proposal(day)) : null;
        if (swapSelection && edit) edit.classList.add('reserved');
        list.append(el('article', `day${sixWeeks ? ' stack' : ''}${day === today() ? ' today' : ''}`, title,
            shifts(items, swapSelection ? shift => swapShift(day, shift) : null), edit));
    }
    if (!list.childElementCount) list.append(el('p', 'day', person ? 'Ingen vakter denne uken.' : 'Velg medarbeider.'));
    swipeWeeks(list, direction => {
        stepPeriod(direction);
        if (sixWeeks) $('.overview').previousElementSibling.scrollIntoView();
    });
    return list;
}

function swipeWeeks(list, step) {
    let start;
    list.addEventListener('touchstart', event => {
        start = event.touches.length === 1 && !event.target.closest('.editing-day') ? event.touches[0] : null;
    }, {passive: true});
    list.addEventListener('touchend', event => {
        if (!start || busy) return;
        const end = event.changedTouches[0], dx = end.clientX - start.clientX;
        if (Math.abs(dx) > Math.max(70, 2 * Math.abs(end.clientY - start.clientY))) step(-Math.sign(dx));
    }, {passive: true});
}

function render() {
    if (!session) return app.replaceChildren(login());
    const tabs = ['Turnus', 'Mine vakter', 'Bytter'];
    if (session.admin) tabs.push('Turnusmaler');
    tabs.push('Innstillinger');
    const count = plan.requests.filter(pending).length;
    app.replaceChildren(
        spread(el('div', 'brand', 'Assistia'), row(muted(session.admin ? 'Administrator' : session.employee),
            button('Oppdater', async () => apply(await api('load'))),
            button('Logg ut', async () => { try { await api('logout'); } finally { signOut(); } }))),
        el('nav', 'cluster', tabs.map(t => toggle(t === 'Bytter' && count ? `${t} (${count})` : t, t === tab,
            () => { if (tab !== t) swapSelection = null; tab = t; render(); }))),
        tab === 'Bytter' ? requests() : tab === 'Turnusmaler' ? rotations() : tab === 'Innstillinger' ? settings() : schedule());
}

function timeField(title, minutes, update) {
    const options = count => Array.from({length: count}, (_, n) => [n, String(n).padStart(2, '0')]);
    const changed = () => set(Number(hour.value) * 60 + Number(minute.value));
    const hour = select(options(24), Math.floor(minutes / 60), changed);
    const minute = select(options(60), minutes % 60, changed);
    hour.setAttribute('aria-label', `${title} · time`);
    minute.setAttribute('aria-label', `${title} · minutt`);
    const exact = el('div', 'clock', hour, ':', minute);
    exact.hidden = true;
    const expand = button('Nøyaktig', () => {
        exact.hidden = !exact.hidden;
        expand.setAttribute('aria-expanded', String(!exact.hidden));
        expand.textContent = exact.hidden ? 'Nøyaktig' : 'Skjul';
    });
    expand.setAttribute('aria-expanded', 'false');
    const output = el('strong', '', `${title} · ${clock(minutes)}`);
    const slider = input('range');
    slider.max = 1425;
    slider.step = 15;
    slider.value = minutes;
    slider.setAttribute('aria-label', title);
    slider.setAttribute('aria-valuetext', clock(minutes));
    slider.oninput = () => set(slider.valueAsNumber);
    function set(value) {
        minutes = value;
        output.textContent = `${title} · ${clock(value)}`;
        slider.value = value;
        slider.setAttribute('aria-valuetext', clock(value));
        hour.value = Math.floor(value / 60);
        minute.value = value % 60;
        dirty = true;
        update(value);
    }
    const track = el('div', 'time-track', slider);
    let drag;
    track.onpointerdown = event => {
        if (!event.isPrimary || event.button !== 0) return;
        track.setPointerCapture(event.pointerId);
        drag = {id: event.pointerId, x: event.clientX, moving: false};
        slider.focus({preventScroll: true});
    };
    track.onpointermove = event => {
        if (drag?.id !== event.pointerId) return;
        const dx = event.clientX - drag.x;
        if (Math.abs(dx) >= 5) drag.moving = true;
        const ticks = Math.trunc(dx / 10);
        if (!ticks) return;
        drag.x += ticks * 10;
        set(Math.max(0, Math.min(1425, (Math.round(minutes / 15) + ticks) * 15)));
    };
    track.onpointerup = event => {
        if (drag?.id !== event.pointerId) return;
        if (!drag.moving) {
            const rect = slider.getBoundingClientRect();
            const position = (event.clientX - rect.left - 8) / (rect.width - 16);
            set(Math.max(0, Math.min(1425, Math.round(position * 1425 / 60) * 60)));
        }
        drag = null;
    };
    track.onlostpointercapture = () => { drag = null; };
    return el('div', 'stack tight', spread(output, expand), track,
        el('div', 'cluster spread muted', ...['00', '06', '12', '18', '24'].map(t => el('span', '', t))), exact);
}
function validate(items) {
    if (items.some(s => s.start === s.end) || editor.querySelector(':invalid')) {
        throw Error('Kontroller dato og klokkeslett. Start og slutt må være ulike.');
    }
}
function shiftEditor(items) {
    const list = stack();
    function draw() {
        list.replaceChildren();
        items.forEach((s, index) => {
            const type = select(plan.types.map(t => [t.code, `${t.code} · ${t.name} · ${hours(t)}`]), s.code, code => {
                const previous = plan.types.find(t => t.code === s.code);
                const next = plan.types.find(t => t.code === code);
                if (!s.nextDay && !s.splitFrom && s.start === previous.start && s.end === previous.end) {
                    s.start = next.start;
                    s.end = next.end;
                }
                s.code = code;
                draw();
            });
            const assign = value => { if (value) s.person = value; else delete s.person; };
            const card = box(
                grid(label('Vakttype', type), label('Medarbeider', assistant(s.person, assign))),
                grid(timeField('Fra', s.start, value => { s.start = value; }),
                    timeField('Til', s.end, value => { s.end = value; })),
                check('Starter neste dag', s.nextDay, value => { s.nextDay = value; }));
            const split = button('Del vakt', () => {
                validate(items);
                const duration = (s.end - s.start + 1440) % 1440;
                let cut = (s.start + Math.floor(duration / 2)) % 1440;
                const panel = stack(heading('Del vakt'), timeField('Tid for bytte', cut, value => { cut = value; }),
                    muted('Velg medarbeider for hver del etter deling.'));
                panel.append(row(button('Del i to', () => {
                    validate(items);
                    const offset = (cut - s.start + 1440) % 1440;
                    if (!offset || offset >= duration) throw Error('Byttet må være innenfor vakten.');
                    const second = {...s, id: uid(), splitFrom: s.id, start: cut, nextDay: s.nextDay || cut < s.start};
                    delete second.person;
                    s.end = cut;
                    items.splice(index + 1, 0, second);
                    dirty = true;
                    draw();
                }, 'primary'), button('Avbryt deling', draw)));
                card.replaceChildren(panel);
            });
            card.append(spread(split, button('Fjern vakt', () => {
                items.splice(index, 1);
                dirty = true;
                draw();
            }, 'danger')));
            list.append(card);
        });
        if (!items.length) list.append(muted('Ingen vakter'));
        list.append(row(button('+ Legg til vakt', () => {
            const t = plan.types[0];
            items.push({id: uid(), code: t.code, start: t.start, end: t.end, nextDay: false});
            dirty = true;
            draw();
        })));
    }
    draw();
    return list;
}

function editOfficial(day, repeating = false) {
    const r = active(day);
    const items = structuredClone(repeating ? template(day) : published(day));
    const scope = repeating ? `Fast turnus · ${r.name}, uke ${Math.floor(slot(r, day) / 7) + 1}, hver ${weekday(day)}`
        : `Kun denne datoen · ${format(day)}`;
    const switchScope = button(repeating ? 'Bytt til kun denne datoen' : 'Rediger fast turnus', async () => {
        if (dirty && !await ask('Forkaste endringene og bytte omfang?', 'Forkast og bytt', 'danger')) return;
        dirty = false;
        editOfficial(day, !repeating);
    });
    const actions = el('footer', 'cluster', button(repeating ? 'Lagre fast turnus' : 'Lagre offisielt', async () => {
        validate(items);
        if (repeating && !await ask(`Endre ${scope}? Datoendringer beholdes.`, 'Lagre fast turnus')) return;
        return change({kind: repeating ? 'template' : 'date', day, shifts: items});
    }, 'primary'));
    if (!repeating && plan.exceptions[day]) actions.append(button('Gjenopprett fast turnus', async () => {
        if (await ask('Fjerne den offisielle datoendringen?', 'Gjenopprett', 'danger')) return change({kind: 'reset', day});
    }, 'danger'));
    openEditor('Offisiell turnus', el('p', 'scope official', scope), row(switchScope), shiftEditor(items), actions);
}

function proposal(day, request = null) {
    const direct = session.admin && !request;
    const days = structuredClone(request?.after ?? {[day]: working(day)});
    const note = el('textarea');
    note.value = request?.note || '';
    const list = stack();
    function draw() {
        list.replaceChildren();
        for (const key of Object.keys(days).map(Number).sort((a, b) => a - b)) {
            const actions = row(button('Fjern dato', () => {
                delete days[key];
                dirty = true;
                draw();
            }));
            if (direct && plan.internalDays[key]) actions.append(button('Tilbakestill til offisiell', async () => {
                if (!await ask(`Tilbakestill kun ${format(key)} til offisiell turnus? Andre datoer beholdes.`, 'Tilbakestill', 'danger')) return;
                const result = await api('change', {change: {kind: 'resetInternal', id: uid(), day: key}});
                apply(result);
                days[key] = structuredClone(working(key));
                if (Object.keys(days).length === 1 && !note.value) closeEditor();
                else draw();
            }, 'danger'));
            list.append(spread(heading(format(key)), actions), shiftEditor(days[key]));
        }
    }
    draw();
    let extra = day + 1;
    const add = dateInput(extra, value => { extra = value; });
    openEditor(direct ? 'Intern endring' : request ? 'Rediger forslag' : 'Nytt forslag',
        el('p', 'scope internal', direct ? 'Lagres direkte i arbeidsplanen. Offisiell turnus endres ikke.'
            : `Forslag fra ${request?.author ?? session.employee} · Ingen vakter endres før godkjenning.`),
        label('Kommentar', note), list, row(label('Annen dato', add), button('+ Legg til dato', () => {
            if (!add.reportValidity()) return;
            if (days[extra]) throw Error('Datoen er allerede med.');
            days[extra] = structuredClone(working(extra));
            dirty = true;
            draw();
        })),
        el('footer', 'cluster', button(direct ? 'Lagre internt' : request ? 'Lagre forslag' : 'Send til godkjenning', () => {
            validate(Object.values(days).flat());
            const after = Object.fromEntries(Object.entries(days).filter(([key, items]) =>
                JSON.stringify(items) !== JSON.stringify(working(Number(key)))));
            if (!Object.keys(after).length) throw Error('Endre minst én vakt.');
            return save(request ? 'revise' : direct ? 'internal' : 'propose',
                {request: {id: request?.id ?? uid(), note: note.value, after}});
        }, 'primary')));
}

function swapParties() {
    const names = new Set(session.admin ? [] : [session.employee]);
    for (const {shift} of swapSelection.values()) names.add(shift.person ?? '');
    return [...names].sort((a, b) => Number(!a) - Number(!b));
}

function selectableShift(day, shift, selection, redraw, displayDay = day) {
    const key = `${day}:${shift.id}`, chosen = selection.has(key);
    const b = toggle('', chosen, () => {
        if (chosen) selection.delete(key);
        else selection.set(key, {day, shift});
        redraw();
        document.getElementById(b.id)?.focus({preventScroll: true});
    });
    b.id = `${displayDay}:${shift.id}`;
    return b;
}

function replacementBar(selection, cancel, apply, draft = false) {
    const items = [...selection.values()].sort((a, b) => a.day - b.day);
    const target = select([['-', 'Velg assistent'], ['', 'Ledig'], ...plan.people], '-', () => {
        replace.disabled = target.selectedIndex === 0 || !items.some(({shift}) => (shift.person ?? '') !== target.value);
    });
    const replace = button(draft ? 'Endre i utkast' : official ? 'Erstatt offisielt' : 'Erstatt internt', async () => {
        const lines = items.map(({day, shift}) =>
            `${draft ? `Uke ${Math.floor(day / 7) + 1} ${weekday(day)}` : format(day)} · ${shift.code} ${hours(shift)} · ${shift.person || 'Ledig'}`);
        if (await ask(`${items.length} vakter → ${target.value || 'Ledig'}?`, replace.textContent, 'primary', lines)) {
            return apply(target.value);
        }
    }, 'primary');
    replace.disabled = true;
    return el('div', 'swap-bar box cluster spread', items.length ? `${items.length} valgt` : 'Trykk på vaktene du vil endre',
        row(el('label', 'cluster', 'Erstatt med', target), replace, button('Avbryt', cancel)));
}

function swapShift(day, shift) {
    const b = selectableShift(day, shift, swapSelection, render);
    if (replacing) return b;
    const parties = swapParties();
    b.disabled = (parties.length === 2 && !parties.includes(shift.person ?? '')) ||
        (!session.admin && (!shift.person || (shift.person !== session.employee && !plan.swapPartners?.includes(shift.person))));
    return b;
}

function swapBar() {
    const items = [...swapSelection.values()].sort((a, b) => a.day - b.day);
    const [first, partner] = swapParties();
    const give = items.filter(({shift}) => (shift.person ?? '') === first).length;
    const review = button(`Se bytte (${items.length})`, () => {
        const picks = items.map(({day, shift}) => ({day, id: shift.id}));
        const send = button(!session.admin ? 'Send forespørsel' : official ? 'Bytt offisielt' : 'Bytt internt',
            () => save('swap', {change: {kind: 'swap', id: uid(), original: first, recipient: partner, official, picks}}), 'primary');
        openEditor('Bytt vakter', ...items.map(({day, shift}) => stack(
            el('strong', '', `${shift.person || 'Ledig'} → ${shift.person === first ? partner || 'Ledig' : first}`),
            `${format(day)} · ${shift.code} ${hours(shift)}`)), send);
    }, 'primary');
    review.disabled = !give || give === items.length;
    const hint = session.admin ? 'Velg vakter for to assistenter, eller bytt med Ledig' : 'Trykk på egne vakter og en kollegas vakter';
    const other = partner === undefined ? 'Velg motpart' : partner || 'Ledig';
    return el('div', 'swap-bar box cluster spread', items.length ? `${first || 'Ledig'}: ${give} ↔ ${other}: ${items.length - give}` : hint,
        row(button('Avbryt', () => { swapSelection = null; render(); }), review));
}

function requests() {
    const view = stack(el('h1', '', 'Bytter og endringer'));
    for (const waiting of [true, false]) {
        const entries = plan.requests.filter(r => pending(r) === waiting).reverse();
        if (!entries.length) continue;
        view.append(heading(waiting ? 'Til behandling' : 'Historikk'));
        for (const r of entries) {
            const status = r.status === 'Godkjent' ? (r.official ? 'Godkjent · offisiell' : r.direct ? 'Direkte · internt' : 'Godkjent · internt') : r.status;
            const card = box(spread(heading(r.recipient != null ? `${r.author} → ${r.recipient || 'Ledig'}` : r.author), el('span', 'badge', status)));
            if (r.revised) card.append(muted('Forslaget er redigert.'));
            if (r.note) card.append(el('p', '', r.note));
            const keys = Object.keys(r.after).map(Number).sort((a, b) => a - b);
            for (const key of keys) {
                card.append(el('h3', '', format(key)), grid(
                    stack(muted('Før'), shifts(r.before[key])),
                    stack(muted(r.status === 'Godkjent' ? 'Etter' : 'Forslag'), shifts(r.after[key]))));
            }
            if (!session.admin && waiting && r.recipient && r.recipient === session.employee) {
                const answer = approve => save('swap', {change: {kind: 'answerSwap', id: r.id, approve}});
                card.append(row(button('Godkjenn alle · kun internt', () => answer(true), 'primary'),
                    button('Avslå', () => answer(false), 'danger')));
            }
            if (session.admin && waiting) {
                async function decide(approve, official = false) {
                    const text = !approve ? 'Avslå forslaget?' : official
                        ? 'Endre offisiell turnus for de foreslåtte vaktene på alle viste datoer?'
                        : 'Godkjenn alle viste datoer kun i arbeidsplanen?';
                    const action = !approve ? 'Avslå' : official ? 'Godkjenn offisielt' : 'Godkjenn internt';
                    if (await ask(text, action, approve ? 'primary' : 'danger')) return change({kind: 'decision', id: r.id, approve, official});
                }
                card.append(row(!r.recipient && button('Rediger forslag', () => proposal(keys[0], r)),
                    button('Godkjenn kun internt', () => decide(true), 'internal'),
                    button('Godkjenn som offisiell', () => decide(true, true), 'official'),
                    button('Avslå', () => decide(false), 'danger')));
            }
            view.append(card);
        }
    }
    if (!plan.requests.length) view.append(muted('Ingen forslag eller endringer ennå.'));
    return view;
}

function rotations() {
    const view = stack(el('h1', '', 'Turnusmaler'), heading('Publiserte turnuser'));
    for (const r of [plan.base, ...plan.scheduled]) {
        const actions = row(button('Kopier til utkast', () => {
            const draft = structuredClone(r);
            Object.assign(draft, {id: uid(), name: r.name + ' – kopi', start: today()});
            editDraft(draft, false);
        }));
        if (r !== plan.base) actions.append(button('Tilbake til utkast', async () => {
            if (await ask(`Trekk tilbake ${r.name} fra ${format(r.start)}? Dette endrer offisiell turnus.`, 'Trekk tilbake', 'danger')) {
                return change({kind: 'withdraw', id: r.id});
            }
        }));
        view.append(box(spread(stack(heading(r.name), muted(`${r === plan.base ? 'Grunnturnus' : 'Fra'} ${format(r.start)} · ${r.days.length / 7} uker`)), actions)));
    }
    view.append(spread(heading('Utkast'), button('+ Nytt utkast', () => editDraft({
        id: uid(), name: 'Ny turnus', start: today(), days: Array.from({length: 7}, () => [])
    }, false), 'primary')));
    for (const draft of plan.drafts) {
        view.append(box(spread(stack(heading(draft.name), muted(`${format(draft.start)} · ${draft.days.length / 7} uker`)),
            button('Rediger utkast', () => editDraft(structuredClone(draft), true)))));
    }
    return view;
}

function editDraft(draft, existing) {
    const name = input('text', draft.name, value => { draft.name = value; });
    name.required = true;
    const start = dateInput(draft.start, day => { draft.start = day; jump(day); });
    const calendar = stack();
    calendar.classList.add('draft-calendar');
    let selection = null;
    let expanded = true;
    let first = monday(draft.start);
    function jump(day) {
        first = periodStart(day, draft, expanded);
        draw();
    }
    function step(direction) {
        first += direction * (expanded ? 42 : 7);
        draw();
        dialog.scrollTop = 0;
    }
    function changeSpan(expand) {
        if (expand === expanded) return;
        expanded = expand;
        jump(!expand && today() >= first && today() < first + 42 ? today() : first);
    }
    function draw() {
        const weeks = draft.days.length / 7;
        const index = slot(draft, first) / 7;
        const controls = row();
        if (!selection && weeks < 52) controls.append(button('+ Uke', () => {
            draft.days.push(...Array.from({length: 7}, () => []));
            dirty = true;
            jump(monday(draft.start) + weeks * 7);
        }));
        if (!selection && weeks > 1) controls.append(button('Fjern siste uke', async () => {
            if (!await ask(`Slett uke ${weeks} fra utkastet?`, 'Slett uke', 'danger')) return;
            draft.days.splice(-7);
            dirty = true;
            jump(monday(draft.start) + Math.min(index, weeks - 2) * 7);
        }));
        if (!selection) controls.append(button('Erstatt assistent', () => { selection = new Map(); draw(); }));
        calendar.replaceChildren(periodControls(first, expanded, changeSpan, step, jump), controls,
            muted('Forhåndsvisning av utkast. Endringer gjelder samme turnusuke hver gang den gjentas.'));
        actions.hidden = !!selection;
        if (selection) {
            const finish = () => { selection = null; draw(); };
            calendar.append(replacementBar(selection, finish, recipient => {
                for (const {shift} of selection.values()) {
                    if (recipient) shift.person = recipient;
                    else delete shift.person;
                }
                dirty = true;
                finish();
            }, true));
        }
        for (let from = first; from < first + (expanded ? 42 : 7); from += 7) {
            const list = el('section', expanded ? 'week box grid overview' : 'week box stack');
            swipeWeeks(list, step);
            calendar.append(heading(`Turnusuke ${slot(draft, from) / 7 + 1} av ${weeks} · ${format(from)} – ${format(from + 6)}`), list);
            for (let date = from; date < from + 7; date++) list.append(draftDay(date));
        }
    }
    function draftDay(date) {
        const day = slot(draft, date);
        const items = draft.days[day];
        const title = format(date, {weekday: expanded ? 'short' : 'long', day: 'numeric', month: 'short'});
        const line = el('article', `day${expanded ? ' stack' : ''}${date === today() ? ' today' : ''}`);
        const edit = button(expanded ? 'Rediger' : 'Rediger vakter', () => {
            line.classList.add('stack', 'editing-day');
            line.replaceChildren(heading(title), shiftEditor(items),
                button('Ferdig med dagen', () => { validate(items); draw(); }));
        });
        if (selection) edit.classList.add('reserved');
        line.append(el('strong', '', title),
            shifts(items, selection ? shift => selectableShift(day, shift, selection, draw, date) : null), edit);
        return line;
    }
    function saveDraft(publish) {
        validate(draft.days.flat());
        if (!draft.name.trim()) throw Error('Gi turnusen et navn.');
        if (!publish) return change({kind: 'draft', draft});
        let all = false, keep = true;
        openEditor('Publiser offisiell turnus', heading(draft.name),
            el('p', 'scope official', `Start ${format(draft.start)} · ${draft.days.length / 7} uker`),
            check('Erstatt hele grunnturnusen og alle planlagte bytter', false, value => { all = value; }),
            check('Behold offisielle datoendringer', true, value => { keep = value; }),
            muted('Uten erstatning starter turnusen på valgt dato og gjelder frem til neste planlagte bytte.'),
            row(button('Tilbake', () => editDraft(draft, existing)), button('Publiser offisielt', async () => {
                if (await ask(all ? 'Erstatt alle publiserte turnuser?' : `Endre turnusen fra ${format(draft.start)}?`, 'Publiser offisielt')) {
                    return change({kind: 'publish', draft, all, keep});
                }
            }, 'primary')));
    }
    const actions = el('footer', 'cluster', button('Lagre utkast', () => saveDraft(false), 'primary'),
        button('Publiser …', () => saveDraft(true)));
    if (existing) actions.append(button('Slett utkast', async () => {
        if (await ask('Slette utkastet?', 'Slett utkast', 'danger')) return change({kind: 'removeDraft', id: draft.id});
    }, 'danger'));
    draw();
    openEditor('Utkast · ikke publisert', grid(label('Navn', name), label('Startdato', start)), calendar, actions);
}

function passwordEditor() {
    const old = input('password'), next = input('password'), repeated = input('password');
    old.autocomplete = 'current-password';
    next.autocomplete = repeated.autocomplete = 'new-password';
    old.required = next.required = repeated.required = true;
    const form = el('form', 'stack', label('Nåværende passord', old), label('Nytt passord', next),
        label('Gjenta nytt passord', repeated), muted('Bruk 12–72 byte. Andre økter avsluttes.'),
        el('button', 'primary', 'Endre passord'));
    form.onsubmit = event => {
        event.preventDefault();
        run(async () => {
            if (next.value !== repeated.value) throw Error('Passordene er ikke like.');
            await api('password', {password: old.value, newPassword: next.value});
            closeEditor();
            alert('Passordet er endret.');
        });
    };
    openEditor('Endre passord', form);
}
function settings() {
    const view = stack(el('h1', '', 'Innstillinger'), row(button('Endre passord', passwordEditor)));
    if (!session.admin) return view;
    const people = box(spread(heading('Medarbeidere'), button('+ Ny medarbeider', () => entry('person'))));
    for (const employee of plan.people) {
        people.append(spread(stack(el('strong', '', employee), muted(`PDF: ${colors[plan.colors[employee]]}`)),
            row(button('Invitasjon', () => invitation(employee)), button('Rediger', () => entry('person', employee)))));
    }
    const types = box(spread(heading('Vakttyper'), button('+ Ny vakttype', () => entry('type'))));
    for (const t of plan.types) {
        types.append(spread(stack(el('strong', '', `${t.code} · ${t.name}`), muted(`${t.night ? 'Natt' : 'Dag'} · ${hours(t)}`)),
            button('Rediger', () => entry('type', t.code))));
    }
    view.append(people, types);
    return view;
}
function entry(kind, original = null) {
    const isPerson = kind === 'person';
    const type = plan.types.find(t => t.code === original);
    const name = input('text', isPerson ? original || '' : type?.name || '');
    const code = input('text', type?.code || '');
    let night = type?.night ?? false;
    const times = {start: type?.start ?? 600, end: type?.end ?? 1320};
    const controls = grid();
    function drawTimes() {
        controls.replaceChildren(timeField('Fra', times.start, v => { times.start = v; }),
            timeField('Til', times.end, v => { times.end = v; }));
    }
    if (!isPerson) drawTimes();
    let color = plan.colors[original] ?? plan.people.length % colors.length;
    const fields = isPerson ? label('Endringsfarge i PDF', select(colors.map((c, i) => [i, c]), color, v => { color = Number(v); }))
        : stack(label('Kode', code), check('Natt', night, v => {
            if (times.start === (night ? 1320 : 600) && times.end === (night ? 600 : 1320)) {
                [times.start, times.end] = [times.end, times.start];
                drawTimes();
            }
            night = v;
        }), controls, muted('Tidene gjelder bare nye vakter. Slutt før start betyr neste dag.'));
    const actions = row(button('Lagre', () => {
        if (!name.value.trim() || (!isPerson && !code.value.trim())) throw Error('Fyll ut alle feltene.');
        if (!isPerson) validate([times]);
        return change({kind, original, name: name.value.trim(), code: code.value.trim().toUpperCase(), night, color,
            ...(!isPerson && times), delete: false});
    }, 'primary'));
    if (original) actions.append(button('Slett', async () => {
        if (await ask(isPerson ? `Slette ${original} og kontoen? Alle vaktene blir ledige.` : `Slette vakttypen ${original}?`, 'Slett', 'danger')) {
            return change({kind, original, delete: true});
        }
    }, 'danger'));
    openEditor(isPerson ? 'Medarbeider' : 'Vakttype', label('Navn', name), fields, actions);
}
function invitation(employee) {
    openEditor('Inviter medarbeider', heading(employee),
        muted('Lenken kan brukes én gang i løpet av sju dager. Ny lenke erstatter den forrige.'),
        row(button('Lag invitasjonslenke', async () => {
            const {link} = await api('invite', {employee});
            const field = input('text', link);
            field.readOnly = true;
            const copy = button('Kopier lenke', async () => {
                field.select();
                await navigator.clipboard.writeText(link);
                copy.textContent = 'Kopiert';
            });
            openEditor('Invitasjon', label(`Del kun med ${employee}`, field), row(copy));
        }, 'primary'), button('Trekk tilbake lenke', async () => {
            await api('revoke', {employee});
            closeEditor();
        }, 'danger')));
}

render();
