const el = selector => document.querySelector(selector);
const statusLine = el('#status');
const more = el('#more');
let query = '', page = 0, pending;
function append(parent, tag, text) {
    const node = document.createElement(tag);
    node.textContent = text;
    parent.append(node);
    return node;
}
function render(container, rows, game) {
    if (!page) container.replaceChildren();
    if (!page && !rows.length) append(container,'p','Станций не найдено');
    for (const row of rows) {
        const card = append(container,'article','');
        append(card,'small',game ? row.library : [row.country,row.language].filter(Boolean).join(' · '));
        append(card,'h3',row.name);
        append(card,'p',game ? [row.genre,row.host,row.frequency].filter(Boolean).join(' · ') : row.tags);
        if (game && row.description) {
            const details = append(card,'details','');
            append(details,'summary','Описание');
            append(details,'p',row.description);
        }
    }
}
async function load() {
    pending?.abort();
    pending = new AbortController();
    statusLine.textContent = 'Ищем станции…';
    more.hidden = true;
    try {
        const params = new URLSearchParams({q:query,page:page+1,limit:12});
        const response = await fetch('/api/search?' + params,{signal:pending.signal});
        if (!response.ok) throw Error();
        const data = await response.json();
        render(el('#real'),data.real_radio,false);
        render(el('#game'),data.game_radio,true);
        page++;
        more.hidden = Math.max(data.real_radio.length,data.game_radio.length) < 12;
        statusLine.textContent = '';
    } catch (error) {
        if (error.name !== 'AbortError') {
            statusLine.textContent = 'Каталог недоступен. Повторите поиск позже.';
            more.hidden = !page;
        }
    }
}
el('form').onsubmit = event => {
    event.preventDefault();
    query = el('input').value.trim();
    page = 0;
    el('#real').replaceChildren();
    el('#game').replaceChildren();
    load();
};
more.onclick = load;
load();
