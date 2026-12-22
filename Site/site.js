const $ = selector => document.querySelector(selector);
const all = selector => Array.from(document.querySelectorAll(selector));
const paper = $('#paper');
const sheet = $('#paper img');
const samples = all('[data-ticket]');
const colors = all('[data-color]');
const reduce = matchMedia('(prefers-reduced-motion: reduce)');
const sounds = {feed: new Audio('assets/feed.wav'), tear: new Audio('assets/tear.wav')};
const strings = all('[data-en]').map(node => [node, node.textContent]);
const labels = [
  ['#other', 'Show plan balances and the last seven days'], ['#paper', 'Pull down to tear or tap for the next sample'],
  ['.help', 'Help'], ['.refresh', 'Next sample'], ['.skin', 'Change printer color'],
  ['.print', 'Reprint'], ['.meter', 'Trip receipt'], ['#samples', 'Samples'],
  ['[data-color="ivory"]', 'Porcelain'], ['[data-color="metal"]', 'Graphite'], ['[data-color="sea"]', 'Seafoam'],
].map(([selector, english]) => [$(selector), $(selector).ariaLabel, english]);

let english = false;
let audible = false;
let selected = 'rich';
let skin = 'ivory';
let generation = 0;
let drag;
let copyTimer;
const local = (zh, en) => english ? en : zh;
const asset = name => 'assets/' + name + '-' + local('zh', 'en') + '.webp';
const next = (items, key, current) => items[(items.findIndex(item => item.dataset[key] === current) + 1) % items.length].dataset[key];

function play(name) {
  if (!audible) return;
  for (const sound of Object.values(sounds)) sound.pause();
  const sound = sounds[name];
  sound.volume = 0.24;
  sound.currentTime = 0;
  sound.play().catch(() => {});
}

function setSkin(name) {
  skin = name;
  $('#head').src = asset(name);
  for (const button of colors) button.ariaPressed = String(button.dataset.color === name);
}

function stopMotion() {
  for (const motion of paper.getAnimations()) motion.cancel();
  paper.style.removeProperty('transform');
  paper.style.removeProperty('--pressure');
}

async function print(name) {
  const id = ++generation;
  const image = new Image();
  image.src = asset(name);
  try {
    await image.decode();
  } catch {
    $('#announce').textContent = local('图片未加载，请重试', 'Could not load sample. Please retry.');
    return;
  }
  if (generation !== id) return;
  stopMotion();
  selected = name;
  sheet.src = image.src;
  sheet.width = image.naturalWidth;
  sheet.height = image.naturalHeight;
  paper.classList.toggle('long', name === 'plans');
  $('.panel').classList.toggle('pair', name === 'rich');
  $('#other img').src = asset('week');
  for (const button of samples) {
    const current = button.dataset.ticket === name;
    button.ariaPressed = String(current);
    if (current) $('#announce').textContent = button.textContent + local('样票', ' sample');
  }
  play('feed');
  if (reduce.matches) return;
  paper.animate([
    {transform: 'translateY(-101%)'},
    {transform: 'translateY(-60%)', offset: .38},
    {transform: 'translateY(-59%)', offset: .43},
    {transform: 'translateY(-14%)', offset: .80},
    {transform: 'translateY(-13%)', offset: .85},
    {transform: 'translateY(0)'}
  ], {duration: 1060, easing: 'cubic-bezier(.3,.1,.35,1)'});
}

function language(en) {
  english = en;
  clearTimeout(copyTimer);
  document.documentElement.lang = local('zh-Hans', 'en');
  $('#language').textContent = local('EN', '中文');
  $('#language').ariaLabel = local('Switch to English', '切换到简体中文');
  for (const [element, chinese] of strings) element.textContent = local(chinese, element.dataset.en);
  for (const [element, zh, en] of labels) element.ariaLabel = local(zh, en);
  setSkin(skin);
  print(selected);
}

$('#other').onclick = () => $('#inspect').click();
$('#inspect').onclick = () => {
  const details = {rich: ['week', 'rich'], agents: ['agents', 'chart']};
  const tickets = details[selected] ?? [selected];
  const previews = tickets.map(ticket => {
    const image = new Image();
    image.src = asset(ticket);
    image.alt = local('演示小票', 'Sample receipt');
    return image;
  });
  $('#sheets').replaceChildren(...previews);
  $('#reader').showModal();
  $('#reader').scrollTop = 0;
};
$('#reader').onclick = event => {
  if (event.target === $('#reader')) $('#reader').close();
};

$('#language').onclick = () => language(!english);
$('.help').onclick = () => { location.hash = 'faq'; };
$('.refresh').onclick = () => print(next(samples, 'ticket', selected));
$('.print').onclick = () => print(selected);
$('.skin').onclick = () => setSkin(next(colors, 'color', skin));
$('.meter').onclick = () => print('meter');
for (const button of samples) button.onclick = () => print(button.dataset.ticket);
for (const button of colors) button.onclick = () => setSkin(button.dataset.color);
$('#sound').onclick = () => {
  audible = !audible;
  $('#sound').ariaPressed = String(audible);
  $('#sound b').textContent = audible ? 'ON' : 'OFF';
  if (audible) print(selected);
  else for (const sound of Object.values(sounds)) sound.pause();
};

// Pin the top of the strip to the slot. Drag adds tension until release.
// Pointer capture keeps the gesture alive outside the paper and on touch screens.
paper.onpointerdown = event => {
  if (!event.isPrimary || event.button !== 0) return;
  ++generation;
  stopMotion();
  paper.setPointerCapture(event.pointerId);
  drag = {id: event.pointerId, x: event.clientX, y: event.clientY};
};
paper.onpointermove = event => {
  if (event.pointerId !== drag?.id || reduce.matches) return;
  const pull = Math.max(0, event.clientY - drag.y);
  const angle = Math.max(-9, Math.min(9, (drag.x - event.clientX) / 10));
  const stretch = 1 + Math.min(pull / 850, .06);
  paper.style.transform = 'rotate(' + angle + 'deg) scaleY(' + stretch + ')';
  paper.style.setProperty('--pressure', String(Math.max(.2, 1 - pull / 100)));
};
function release(event) {
  if (event.pointerId !== drag?.id) return;
  const x = event.clientX - drag.x;
  const y = event.clientY - drag.y;
  const from = paper.style.transform || 'none';
  drag = null;
  stopMotion();
  if (event.type === 'pointerup' && y > Math.min(60, sheet.clientHeight * .18)) {
    const id = ++generation;
    play('tear');
    const destination = 'translate(' + (x * .55) + 'px,100%) rotate(9deg)';
    const motion = paper.animate([{transform: from}, {transform: destination, opacity: 0}],
      {duration: reduce.matches ? 0 : 410, easing: 'cubic-bezier(.32,0,.7,.4)', fill: 'forwards'});
    motion.onfinish = () => { if (id === generation) print(next(samples, 'ticket', selected)); };
  } else if (event.type === 'pointerup' && Math.hypot(x, y) < 7) {
    print(next(samples, 'ticket', selected));
  } else if (!reduce.matches) {
    paper.animate([{transform: from}, {transform: 'none'}], {duration: 230, easing: 'ease-out'});
  }
}
paper.onpointerup = paper.onpointercancel = paper.onlostpointercapture = release;
paper.onclick = event => { if (event.detail === 0) print(next(samples, 'ticket', selected)); };

$('#copy').onclick = async () => {
  const code = $('code');
  clearTimeout(copyTimer);
  try {
    await navigator.clipboard.writeText(code.textContent.trim());
    $('#copy').textContent = local('已复制 ✓', 'Copied ✓');
  } catch {
    const selection = window.getSelection();
    selection.selectAllChildren(code);
    $('#copy').textContent = local('请手动复制', 'Copy selection');
  }
  copyTimer = setTimeout(() => {
    $('#copy').textContent = local('复制命令', 'Copy');
  }, 2300);
};

language(!navigator.language.startsWith('zh'));
