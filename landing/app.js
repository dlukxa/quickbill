// Feature-detect native Popover API and load polyfill only when needed
if (!Object.hasOwn(HTMLElement.prototype, 'popover')) {
  import('https://unpkg.com/@oddbird/popover-polyfill@latest/dist/popover.min.js');
}

// Fallback for browsers without exclusive <details name="faq">
if (!Object.hasOwn(HTMLDetailsElement.prototype, 'name')) {
  document.addEventListener(
    'toggle',
    (event) => {
      const details = event.target;
      if (!(details instanceof HTMLDetailsElement) || !details.open || !details.hasAttribute('name')) {
        return;
      }
      const groupName = CSS.escape(details.getAttribute('name'));
      for (const other of document.querySelectorAll(`details[name="${groupName}"]`)) {
        if (other !== details) other.open = false;
      }
    },
    { capture: true },
  );
}

// Responsive Navbar measurement
const header = document.querySelector('.site-header');
const headerInner = document.querySelector('.header-inner');
const siteMenu = document.getElementById('site-menu');

function updateHeaderLayout() {
  if (!header || !headerInner || !siteMenu) return;
  const wasOpen = siteMenu.matches(':popover-open');

  header.classList.add('is-measuring', 'is-wide');
  siteMenu.removeAttribute('popover');

  const fits = headerInner.scrollWidth <= headerInner.clientWidth + 2;
  if (!fits) {
    header.classList.remove('is-wide');
    siteMenu.setAttribute('popover', 'auto');
    if (wasOpen && typeof siteMenu.showPopover === 'function') {
      siteMenu.showPopover();
    }
  }

  requestAnimationFrame(() => {
    header.classList.remove('is-measuring');
  });
}

if (headerInner && typeof ResizeObserver !== 'undefined') {
  const observer = new ResizeObserver(updateHeaderLayout);
  observer.observe(headerInner);
}
updateHeaderLayout();

siteMenu?.addEventListener('click', (event) => {
  if (event.target.closest('a') && !header?.classList.contains('is-wide')) {
    if (typeof siteMenu.hidePopover === 'function' && siteMenu.matches(':popover-open')) {
      siteMenu.hidePopover();
    }
  }
});

// Accessible Pause/Play Toggle for Kinetic Ticker (WCAG 2.2.2)
const tickerToggleBtn = document.getElementById('ticker-toggle');
const tickerTrack = document.getElementById('ticker-track');
tickerToggleBtn?.addEventListener('click', () => {
  if (!tickerTrack) return;
  const paused = tickerTrack.classList.toggle('is-paused');
  const label = tickerToggleBtn.querySelector('.pause-label');
  if (label) label.textContent = paused ? '▶' : '⏸';
  tickerToggleBtn.setAttribute('aria-label', paused ? 'චලනය අරඹන්න' : 'චලනය නවත්වන්න');
});

// Interactive Live POS Mini-Demo
let currentLang = 'si';
const cartState = [
  { name: 'සීනි (Sugar 1kg)', price: 240, qty: 1 },
  { name: 'පරිප්පු 500g', price: 180, qty: 1 },
];
let paidCash = 500;

const cartListEl = document.getElementById('demo-cart-list');
const demoUpsellStripEl = document.getElementById('demo-upsell-strip');
const demoUpsellPillsEl = document.getElementById('demo-upsell-pills');
const totalAmountEl = document.getElementById('demo-total-amount');
const changeAmountEl = document.getElementById('demo-change-amount');
const cashChips = document.querySelectorAll('.cash-chip');
const demoToastEl = document.getElementById('demo-toast');

// Companion product suggestions matching QuickBill's offline Market Basket engine
const DEMO_UPSELL_MAP = {
  'සීනි (Sugar 1kg)': [
    { name: 'තේ කොළ 100g', nameEn: 'Tea Leaves 100g', price: 290, pct: 91 },
    { name: 'කිරි පිටි 400g', nameEn: 'Milk Powder 400g', price: 1050, pct: 84 },
  ],
  'පරිප්පු 500g': [
    { name: 'සම්බා හාල් 1kg', nameEn: 'Samba Rice 1kg', price: 230, pct: 89 },
    { name: 'පොල් තෙල් 500ml', nameEn: 'Coconut Oil 500ml', price: 380, pct: 85 },
  ],
  'කිරි පැකට්': [
    { name: 'පාන් ගෙඩිය', nameEn: 'Bread Loaf', price: 140, pct: 86 },
    { name: 'බිස්කට් පැකට්', nameEn: 'Biscuit Pack', price: 50, pct: 82 },
  ],
  'බිස්කට් පැකට්': [
    { name: 'තේ කොළ 100g', nameEn: 'Tea Leaves 100g', price: 290, pct: 84 },
    { name: 'කිරි පැකට්', nameEn: 'Milk Packet', price: 120, pct: 81 },
  ],
};

function renderDemoUpsells() {
  if (!demoUpsellStripEl || !demoUpsellPillsEl) return;
  const inCartNames = new Set(cartState.map((item) => item.name));
  const suggestions = [];
  const seen = new Set();

  for (const item of cartState) {
    const companions = DEMO_UPSELL_MAP[item.name] || [];
    for (const comp of companions) {
      if (inCartNames.has(comp.name) || seen.has(comp.name)) continue;
      seen.add(comp.name);
      suggestions.push(comp);
    }
  }

  suggestions.sort((a, b) => b.pct - a.pct);
  const topSuggestions = suggestions.slice(0, 3);

  demoUpsellPillsEl.innerHTML = '';
  if (cartState.length === 0 || topSuggestions.length === 0) {
    demoUpsellStripEl.hidden = true;
    return;
  }

  demoUpsellStripEl.hidden = false;
  for (const sug of topSuggestions) {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'demo-upsell-pill';
    const labelText = currentLang === 'en' ? sug.nameEn : sug.name;
    const nameSpan = document.createElement('span');
    nameSpan.textContent = `+ ${labelText}`;
    const metaSpan = document.createElement('span');
    metaSpan.className = 'pill-meta';
    metaSpan.textContent = `Rs. ${sug.price}`;
    btn.append(nameSpan, metaSpan);
    btn.addEventListener('click', () => {
      if (autoDemoRunning) stopAutoBillingDemo(true);
      cartState.push({ name: sug.name, price: sug.price, qty: 1 });
      resetThermalPrint();
      renderDemoCart(sug.name);
    });
    demoUpsellPillsEl.appendChild(btn);
  }
}

function renderDemoCart(newestName = null) {
  if (!cartListEl || !totalAmountEl || !changeAmountEl) return;
  cartListEl.innerHTML = '';

  let total = 0;
  if (cartState.length === 0) {
    const emptyLi = document.createElement('li');
    emptyLi.textContent = currentLang === 'si' ? 'භාණ්ඩයක් Click කර බිලට එක් කරන්න...' : 'Click an item above to add...';
    cartListEl.appendChild(emptyLi);
  } else {
    for (const item of cartState) {
      const lineTotal = item.price * item.qty;
      total += lineTotal;
      const li = document.createElement('li');
      if (newestName && item.name === newestName) {
        li.className = 'is-new';
      }
      const label = document.createElement('span');
      label.textContent = `${item.name} × ${item.qty}`;
      const price = document.createElement('strong');
      price.textContent = `Rs. ${lineTotal.toFixed(2)}`;
      li.append(label, price);
      cartListEl.appendChild(li);
    }
  }

  totalAmountEl.textContent = `Rs. ${total.toFixed(2)}`;
  const activeChip = document.querySelector('.cash-chip.active');
  const cashVal = activeChip?.dataset.cash === 'exact' ? total : paidCash;
  const balance = Math.max(0, cashVal - total);
  changeAmountEl.textContent = `Rs. ${balance.toFixed(2)}`;
  renderDemoUpsells();
}

// ── 3-Second Live Billing Auto-Demo & Thermal Receipt Printer ───────────────
const demoCardEl = document.querySelector('.pos-preview-card');
const demoTimerPillEl = document.getElementById('demo-timer-pill');
const demoAutoToggleBtn = document.getElementById('demo-auto-toggle');
const demoProgressFillEl = document.getElementById('demo-progress-fill');
const demoSpeedSteps = document.querySelectorAll('.demo-speed-step');
const demoChangeBannerEl = document.getElementById('demo-change-banner');
const demoPrinterDockEl = document.getElementById('demo-printer-dock');
const demoDrawerBadgeEl = document.getElementById('demo-drawer-badge');
const demoSlipItemsEl = document.getElementById('demo-slip-items');
const demoSlipSummaryEl = document.getElementById('demo-slip-summary');
const demoSlipStampEl = document.getElementById('demo-slip-stamp');
const demoPrintBtn = document.getElementById('demo-print-btn');

const prefersReducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
let toastTimer = null;
let autoDemoTimeouts = [];
let autoDemoRaf = null;
let autoDemoRunning = false;
let userPausedDemo = prefersReducedMotion;
let demoInView = true;
let lastPrintedElapsed = null;

function setDemoPhase(activePhase, allDone = false) {
  demoSpeedSteps.forEach((stepEl) => {
    const phase = Number(stepEl.dataset.phase);
    stepEl.classList.remove('is-active', 'is-done');
    if (allDone || phase < activePhase) {
      stepEl.classList.add('is-done');
    } else if (phase === activePhase) {
      stepEl.classList.add('is-active');
    }
  });
}

function setAutoToggleLabel() {
  if (!demoAutoToggleBtn) return;
  const isPlaying = autoDemoRunning && !userPausedDemo;
  demoAutoToggleBtn.setAttribute('aria-pressed', String(isPlaying));
  if (isPlaying) {
    demoAutoToggleBtn.textContent = currentLang === 'en' ? '⏸ Pause' : '⏸ නවත්වන්න';
  } else {
    demoAutoToggleBtn.textContent = currentLang === 'en' ? '▶ 3s Auto Demo' : '▶ තත්පර 3 Demo';
  }
}

function setDrawerState(isOpen) {
  if (!demoDrawerBadgeEl) return;
  demoDrawerBadgeEl.classList.toggle('is-open', isOpen);
  if (isOpen) {
    demoDrawerBadgeEl.textContent = currentLang === 'en' ? '🔓 Drawer Opened!' : '🔓 ලාච්චුව ඇරුණා!';
  } else {
    demoDrawerBadgeEl.textContent = currentLang === 'en' ? '🔒 Drawer Ready' : '🔒 ලාච්චුව සූදානම්';
  }
}

function flashTap(el) {
  if (!el) return;
  el.classList.remove('is-demo-tap');
  void el.offsetWidth;
  el.classList.add('is-demo-tap');
  setTimeout(() => el.classList.remove('is-demo-tap'), 340);
}

function populateReceiptSlip(elapsedSec) {
  if (!demoSlipItemsEl || !demoSlipSummaryEl) return;
  demoSlipItemsEl.innerHTML = '';
  demoSlipSummaryEl.innerHTML = '';

  let total = 0;
  for (const item of cartState) {
    const lineTotal = item.price * item.qty;
    total += lineTotal;
    const row = document.createElement('div');
    row.className = 'slip-row';
    const nameSpan = document.createElement('span');
    nameSpan.textContent = `${item.name} x${item.qty}`;
    const priceSpan = document.createElement('span');
    priceSpan.textContent = lineTotal.toFixed(0);
    row.append(nameSpan, priceSpan);
    demoSlipItemsEl.appendChild(row);
  }

  const activeChip = document.querySelector('.cash-chip.active');
  const cashVal = activeChip?.dataset.cash === 'exact' ? total : paidCash;
  const balance = Math.max(0, cashVal - total);

  const mkSummaryRow = (label, val, cls = '') => {
    const row = document.createElement('div');
    row.className = `slip-row ${cls}`.trim();
    const l = document.createElement('span');
    l.textContent = label;
    const r = document.createElement('span');
    r.textContent = val;
    row.append(l, r);
    return row;
  };

  demoSlipSummaryEl.append(
    mkSummaryRow(currentLang === 'en' ? 'TOTAL' : 'මුළු එකතුව', `Rs. ${total.toFixed(2)}`, 'slip-total'),
    mkSummaryRow(currentLang === 'en' ? 'PAID' : 'ගෙවූ මුදල', `Rs. ${cashVal.toFixed(2)}`),
    mkSummaryRow(currentLang === 'en' ? 'CHANGE' : 'ඉතිරිය', `Rs. ${balance.toFixed(2)}`),
  );

  if (demoSlipStampEl) {
    demoSlipStampEl.textContent = elapsedSec ? `${elapsedSec.toFixed(1)}s ✓` : 'PRINTED ✓';
  }
}

function triggerThermalPrint(elapsedSec = null) {
  lastPrintedElapsed = elapsedSec;
  populateReceiptSlip(elapsedSec);
  demoPrinterDockEl?.classList.add('is-printing');
  setDrawerState(true);

  if (demoToastEl) {
    if (elapsedSec) {
      demoToastEl.textContent =
        currentLang === 'si'
          ? `✓ තත්පර ${elapsedSec.toFixed(1)} න් බිල Print වී ලාච්චුව ඇරුණා!`
          : `✓ Receipt Printed & Cash Drawer Opened in ${elapsedSec.toFixed(1)}s!`;
    } else {
      demoToastEl.textContent =
        currentLang === 'si'
          ? '✓ සිංහල Thermal බිල Print වී Cash Drawer එක විවෘත විය!'
          : '✓ Sinhala Thermal Receipt Printed & Cash Drawer Opened!';
    }
    demoToastEl.hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => {
      demoToastEl.hidden = true;
    }, 2600);
  }
}

function resetThermalPrint() {
  lastPrintedElapsed = null;
  demoPrinterDockEl?.classList.remove('is-printing');
  setDrawerState(false);
}

function clearAutoDemoTimers() {
  for (const id of autoDemoTimeouts) {
    clearTimeout(id);
  }
  autoDemoTimeouts = [];
  if (autoDemoRaf !== null) {
    cancelAnimationFrame(autoDemoRaf);
    autoDemoRaf = null;
  }
}

function stopAutoBillingDemo(markUserPaused = false) {
  clearAutoDemoTimers();
  autoDemoRunning = false;
  if (markUserPaused) {
    userPausedDemo = true;
  }
  setAutoToggleLabel();
}

function scheduleDemo(fn, delayMs) {
  const id = setTimeout(fn, delayMs);
  autoDemoTimeouts.push(id);
}

function runAutoDemoCycle() {
  clearAutoDemoTimers();
  if (!autoDemoRunning || userPausedDemo || !demoInView) return;

  // 0ms: Reset counter, cart & thermal slip
  cartState.length = 0;
  paidCash = 500;
  cashChips.forEach((c) => c.classList.remove('active'));
  document.querySelector('.cash-chip[data-cash="500"]')?.classList.add('active');
  resetThermalPrint();
  if (demoToastEl) demoToastEl.hidden = true;
  demoTimerPillEl?.classList.remove('is-done');
  setDemoPhase(1, false);
  renderDemoCart();

  const cycleStart = performance.now();
  const cycleTargetMs = 2900;

  const tickStopwatch = (now) => {
    if (!autoDemoRunning || userPausedDemo) return;
    const elapsed = Math.min(cycleTargetMs, now - cycleStart);
    const ratio = elapsed / cycleTargetMs;
    if (demoProgressFillEl) {
      demoProgressFillEl.style.transform = `scaleX(${ratio.toFixed(4)})`;
    }
    if (demoTimerPillEl) {
      if (elapsed >= cycleTargetMs) {
        demoTimerPillEl.textContent = '⚡ 2.9s ✓';
        demoTimerPillEl.classList.add('is-done');
      } else {
        demoTimerPillEl.textContent = `⏱ ${(elapsed / 1000).toFixed(1)}s / 3.0s`;
      }
    }
    if (elapsed < cycleTargetMs) {
      autoDemoRaf = requestAnimationFrame(tickStopwatch);
    } else {
      autoDemoRaf = null;
    }
  };
  autoDemoRaf = requestAnimationFrame(tickStopwatch);

  const itemBtns = document.querySelectorAll('.demo-item-btn');
  const tapAdd = (idx) => {
    const btn = itemBtns[idx];
    if (!btn) return;
    flashTap(btn);
    cartState.push({ name: btn.dataset.name, price: Number(btn.dataset.price), qty: 1 });
    renderDemoCart(btn.dataset.name);
  };

  // Beat 1–3: Scan/Tap 3 items in ~1.45s
  scheduleDemo(() => tapAdd(0), 350);
  scheduleDemo(() => tapAdd(1), 900);
  scheduleDemo(() => tapAdd(3), 1450);

  // Beat 4: Phase 2 — Tap Rs. 500 cash chip
  scheduleDemo(() => {
    setDemoPhase(2, false);
    const chip500 = document.querySelector('.cash-chip[data-cash="500"]');
    flashTap(chip500);
    demoChangeBannerEl?.classList.remove('is-flash');
    void demoChangeBannerEl?.offsetWidth;
    demoChangeBannerEl?.classList.add('is-flash');
  }, 1950);

  // Beat 5: Phase 3 — Print thermal slip + open cash drawer
  scheduleDemo(() => {
    setDemoPhase(3, false);
    flashTap(demoPrintBtn);
    triggerThermalPrint(2.9);
  }, 2500);

  // Beat 6: Complete under 3 seconds
  scheduleDemo(() => {
    setDemoPhase(3, true);
  }, 2900);

  // Hold printed bill for ~2.7s so visitors can read it, then loop
  scheduleDemo(() => {
    if (autoDemoRunning && !userPausedDemo && demoInView) {
      runAutoDemoCycle();
    }
  }, 5600);
}

function startAutoBillingDemo() {
  userPausedDemo = false;
  autoDemoRunning = true;
  setAutoToggleLabel();
  runAutoDemoCycle();
}

demoAutoToggleBtn?.addEventListener('click', () => {
  if (autoDemoRunning && !userPausedDemo) {
    stopAutoBillingDemo(true);
  } else {
    startAutoBillingDemo();
  }
});

function handleManualInteraction() {
  if (autoDemoRunning) {
    stopAutoBillingDemo(true);
  }
  setDemoPhase(1, false);
}

document.querySelectorAll('.demo-item-btn').forEach((btn) => {
  btn.addEventListener('click', () => {
    handleManualInteraction();
    const name = btn.dataset.name;
    const price = Number(btn.dataset.price);
    const existing = cartState.find((i) => i.name === name);
    if (existing) {
      existing.qty += 1;
    } else {
      cartState.push({ name, price, qty: 1 });
    }
    resetThermalPrint();
    renderDemoCart(name);
  });
});

document.getElementById('demo-clear')?.addEventListener('click', () => {
  handleManualInteraction();
  cartState.length = 0;
  resetThermalPrint();
  if (demoProgressFillEl) demoProgressFillEl.style.transform = 'scaleX(0)';
  if (demoTimerPillEl) {
    demoTimerPillEl.textContent = '⏱ 0.0s / 3.0s';
    demoTimerPillEl.classList.remove('is-done');
  }
  renderDemoCart();
});

cashChips.forEach((chip) => {
  chip.addEventListener('click', () => {
    if (autoDemoRunning) stopAutoBillingDemo(true);
    setDemoPhase(2, false);
    cashChips.forEach((c) => c.classList.remove('active'));
    chip.classList.add('active');
    if (chip.dataset.cash !== 'exact') {
      paidCash = Number(chip.dataset.cash);
    }
    renderDemoCart();
  });
});

demoPrintBtn?.addEventListener('click', () => {
  if (autoDemoRunning) stopAutoBillingDemo(true);
  if (cartState.length === 0) return;
  setDemoPhase(3, true);
  if (demoProgressFillEl) demoProgressFillEl.style.transform = 'scaleX(1)';
  flashTap(demoPrintBtn);
  triggerThermalPrint(null);
});

document.querySelector('.cash-chip[data-cash="500"]')?.classList.add('active');

if (demoCardEl && typeof IntersectionObserver !== 'undefined') {
  const demoObserver = new IntersectionObserver(
    (entries) => {
      const visible = entries.some((e) => e.isIntersecting);
      demoInView = visible;
      if (visible && !userPausedDemo && !autoDemoRunning) {
        autoDemoRunning = true;
        setAutoToggleLabel();
        runAutoDemoCycle();
      } else if (!visible && autoDemoRunning) {
        clearAutoDemoTimers();
        autoDemoRunning = false;
      }
    },
    { threshold: 0.2 },
  );
  demoObserver.observe(demoCardEl);
}

if (!prefersReducedMotion) {
  autoDemoRunning = true;
  setAutoToggleLabel();
  runAutoDemoCycle();
} else {
  setAutoToggleLabel();
}

// ── Next-Level Smart Intelligence Interactive Widgets ──────────────────────

// 1. Stock Exhaustion & Run-Out Predictor Widget
const FORECAST_ITEMS = [
  {
    nameSi: 'සීනි (Sugar 1kg)',
    nameEn: 'Sugar 1kg',
    stock: 6,
    unit: 'kg',
    velocity: 3.5,
    daysLeft: 1.7,
    reorderQty: 43,
    barPct: 12,
    urgent: true,
  },
  {
    nameSi: 'පරිප්පු 500g',
    nameEn: 'Dhal 500g',
    stock: 9,
    unit: 'pkt',
    velocity: 4.0,
    daysLeft: 2.3,
    reorderQty: 47,
    barPct: 18,
    urgent: true,
  },
  {
    nameSi: 'කිරි පිටි 400g',
    nameEn: 'Milk Powder 400g',
    stock: 14,
    unit: 'pkt',
    velocity: 2.5,
    daysLeft: 5.6,
    reorderQty: 21,
    barPct: 40,
    urgent: false,
  },
  {
    nameSi: 'පොල් තෙල් 500ml',
    nameEn: 'Coconut Oil 500ml',
    stock: 18,
    unit: 'btl',
    velocity: 2.0,
    daysLeft: 9.0,
    reorderQty: 10,
    barPct: 64,
    urgent: false,
  },
];

let activeFcFilter = 'all';
const fcListEl = document.getElementById('fc-live-list');
const fcFilterBtns = document.querySelectorAll('[data-fc-filter]');
const fcWaBtn = document.getElementById('fc-wa-preview-btn');
const fcWaPreviewEl = document.getElementById('fc-wa-preview');

function getVisibleForecastItems() {
  return activeFcFilter === 'urgent'
    ? FORECAST_ITEMS.filter((item) => item.urgent)
    : FORECAST_ITEMS;
}

function buildWhatsAppPoText(items) {
  if (currentLang === 'en') {
    const lines = [
      '*Purchase Order — QuickBill Store*',
      'Date: Today (14-Day Smart Forecast)',
      '──────────────────',
      ...items.map(
        (it, idx) =>
          `${idx + 1}. ${it.nameEn} — *${it.reorderQty} ${it.unit}* (In Stock: ${it.stock})`,
      ),
      '──────────────────',
      'Please confirm prices & delivery date. Thank you!',
    ];
    return lines.join('\n');
  }
  const lines = [
    '*ඇණවුම් ලැයිස්තුව (Purchase Order) — QuickBill Store*',
    'දිනය: අද (දින 14 Smart අනාවැකිය)',
    '──────────────────',
    ...items.map(
      (it, idx) =>
        `${idx + 1}. ${it.nameSi} — *${it.reorderQty} ${it.unit}* (දැනට: ${it.stock})`,
    ),
    '──────────────────',
    'කරුණාකර මිල ගණන් සහ ලබා දිය හැකි දිනය දන්වන්න. ස්තූතියි!',
  ];
  return lines.join('\n');
}

function renderForecastWidget() {
  if (!fcListEl) return;
  const items = getVisibleForecastItems();
  fcListEl.innerHTML = '';

  for (const it of items) {
    const li = document.createElement('li');
    li.className = 'fc-row';

    const top = document.createElement('div');
    top.className = 'fc-row-top';

    const info = document.createElement('div');
    info.className = 'fc-item-info';

    const name = document.createElement('span');
    name.className = 'fc-item-name';
    name.textContent = currentLang === 'en' ? it.nameEn : it.nameSi;

    const sub = document.createElement('span');
    sub.className = 'fc-item-sub';
    sub.textContent =
      currentLang === 'en'
        ? `${it.stock} ${it.unit} left • ${it.velocity.toFixed(1)}/day`
        : `දැනට ${it.stock} ${it.unit} • ${it.velocity.toFixed(1)}/දින`;
    info.append(name, sub);

    const badge = document.createElement('span');
    badge.className = `fc-badge ${it.urgent ? 'fc-pill-urgent' : 'fc-pill-warn'}`;
    badge.textContent =
      currentLang === 'en'
        ? `${it.daysLeft.toFixed(1)}d left • +${it.reorderQty}`
        : `දින ${it.daysLeft.toFixed(1)} • +${it.reorderQty}`;

    top.append(info, badge);

    const track = document.createElement('div');
    track.className = 'fc-bar-track';
    const fill = document.createElement('div');
    fill.className = `fc-bar-fill ${it.urgent ? 'is-urgent' : 'is-warn'}`;
    fill.style.inlineSize = `${it.barPct}%`;
    track.appendChild(fill);

    li.append(top, track);
    fcListEl.appendChild(li);
  }

  if (fcWaPreviewEl && !fcWaPreviewEl.hidden) {
    fcWaPreviewEl.textContent = buildWhatsAppPoText(items);
  }
}

fcFilterBtns.forEach((btn) => {
  btn.addEventListener('click', () => {
    activeFcFilter = btn.dataset.fcFilter || 'all';
    fcFilterBtns.forEach((b) => {
      const isActive = b === btn;
      b.classList.toggle('is-active', isActive);
      b.setAttribute('aria-pressed', String(isActive));
    });
    renderForecastWidget();
  });
});

fcWaBtn?.addEventListener('click', () => {
  if (!fcWaPreviewEl) return;
  const isOpening = fcWaPreviewEl.hidden;
  fcWaPreviewEl.hidden = !isOpening;
  fcWaBtn.setAttribute('aria-expanded', String(isOpening));
  if (isOpening) {
    fcWaPreviewEl.textContent = buildWhatsAppPoText(getVisibleForecastItems());
  }
});

// 2. Interactive Smart Upsell Simulator (Market Basket Engine)
const UPSELL_SCENES = {
  tea: {
    anchorSi: 'තේ කොළ 100g',
    anchorEn: 'Tea Leaves 100g',
    anchorPrice: 290,
    items: [
      { si: 'සීනි 1kg', en: 'Sugar 1kg', price: 240, pct: 91 },
      { si: 'කිරි පිටි 400g', en: 'Milk Powder 400g', price: 1050, pct: 86 },
      { si: 'බිස්කට් පැකට්', en: 'Biscuit Pack', price: 120, pct: 82 },
    ],
  },
  rice: {
    anchorSi: 'සම්බා හාල් 5kg',
    anchorEn: 'Samba Rice 5kg',
    anchorPrice: 1150,
    items: [
      { si: 'පරිප්පු 500g', en: 'Dhal 500g', price: 180, pct: 92 },
      { si: 'පොල් තෙල් 500ml', en: 'Coconut Oil 500ml', price: 380, pct: 87 },
      { si: 'ලූනු 500g', en: 'Red Onions 500g', price: 190, pct: 83 },
    ],
  },
  bread: {
    anchorSi: 'පාන් ගෙඩිය',
    anchorEn: 'Bread Loaf',
    anchorPrice: 140,
    items: [
      { si: 'බටර් 200g', en: 'Butter 200g', price: 580, pct: 88 },
      { si: 'බිත්තර 6ක්', en: 'Eggs (Pack of 6)', price: 240, pct: 85 },
      { si: 'කිරි පැකට්', en: 'Milk Packet', price: 120, pct: 81 },
    ],
  },
};

let activeUpsellScene = 'tea';
const addedUpsellKeys = new Set();
const upsellSceneBtns = document.querySelectorAll('[data-upsell-scene]');
const upLiveStageEl = document.getElementById('up-live-stage');

function renderUpsellSimulator() {
  if (!upLiveStageEl) return;
  const scene = UPSELL_SCENES[activeUpsellScene] || UPSELL_SCENES.tea;
  upLiveStageEl.innerHTML = '';

  const cartChip = document.createElement('div');
  cartChip.className = 'up-cart-chip';
  const anchorName = document.createElement('span');
  anchorName.textContent = `🛒 ${currentLang === 'en' ? scene.anchorEn : scene.anchorSi}`;
  const anchorPrice = document.createElement('span');
  anchorPrice.textContent = `Rs. ${scene.anchorPrice.toFixed(0)}`;
  cartChip.append(anchorName, anchorPrice);

  const label = document.createElement('div');
  label.className = 'up-suggest-label';
  label.textContent =
    currentLang === 'en'
      ? '🗣️ Suggest to the customer ("Need this too?"):'
      : '🗣️ පාරිභෝගිකයාට යෝජනා කරන්න ("මෙයත් ගන්නවද?"):';

  const pillGrid = document.createElement('div');
  pillGrid.className = 'up-pill-grid';

  let extraLift = 0;
  scene.items.forEach((item, idx) => {
    const key = `${activeUpsellScene}:${idx}`;
    const isAdded = addedUpsellKeys.has(key);
    if (isAdded) extraLift += item.price;

    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = `up-pill${isAdded ? ' is-added' : ''}`;
    btn.setAttribute('aria-pressed', String(isAdded));

    const left = document.createElement('span');
    const title = currentLang === 'en' ? item.en : item.si;
    left.textContent = isAdded
      ? currentLang === 'en'
        ? `✓ ${title} (Added)`
        : `✓ ${title} (එක් විය)`
      : `+ ${title}`;

    const right = document.createElement('span');
    right.className = 'up-pill-meta';
    const conf = document.createElement('span');
    conf.className = 'up-conf';
    conf.textContent = `${item.pct}%`;
    const price = document.createElement('span');
    price.textContent = `Rs. ${item.price}`;
    right.append(conf, price);

    btn.append(left, right);
    btn.addEventListener('click', () => {
      if (addedUpsellKeys.has(key)) {
        addedUpsellKeys.delete(key);
      } else {
        addedUpsellKeys.add(key);
      }
      renderUpsellSimulator();
    });
    pillGrid.appendChild(btn);
  });

  const liftBar = document.createElement('div');
  liftBar.className = 'up-lift-bar';
  const liftText = document.createElement('span');
  liftText.textContent =
    currentLang === 'en' ? 'Extra lift:' : 'අමතර විකුණුම:';
  const liftValue = document.createElement('strong');
  liftValue.textContent =
    extraLift > 0
      ? `+Rs. ${extraLift.toFixed(0)}`
      : `Rs. 0`;
  liftBar.append(liftText, liftValue);

  upLiveStageEl.append(cartChip, label, pillGrid, liftBar);
}

upsellSceneBtns.forEach((btn) => {
  btn.addEventListener('click', () => {
    activeUpsellScene = btn.dataset.upsellScene || 'tea';
    addedUpsellKeys.clear();
    upsellSceneBtns.forEach((b) => {
      const isActive = b === btn;
      b.classList.toggle('is-active', isActive);
      b.setAttribute('aria-pressed', String(isActive));
    });
    renderUpsellSimulator();
  });
});

// 3. Interactive "Ask QuickBill" Mini-NLP Card
const ASK_DEMOS = {
  profit: {
    headSi: 'අද ලාභය: Rs. 18,450',
    headEn: "Today's profit: Rs. 18,450",
    bodySi: 'විකුණුම් Rs. 74,200 • වියදම් Rs. 3,100',
    bodyEn: 'Sales Rs. 74,200 • Expenses Rs. 3,100',
    meta: '⚡ 9ms • Offline',
  },
  topstock: {
    headSi: 'සම්බා හාල් 5kg',
    headEn: 'Samba Rice 5kg',
    bodySi: '84 pkt • Rs. 88,200',
    bodyEn: '84 pkt • Rs. 88,200',
    meta: '⚡ 11ms • Offline',
  },
  deadstock: {
    headSi: 'නොවිකුණුනු භාණ්ඩ: 7',
    headEn: 'Unsold (30d): 7 items',
    bodySi: 'Rs. 14,650 හිරවී ඇත',
    bodyEn: 'Rs. 14,650 tied up',
    meta: '⚡ 12ms • Offline',
  },
};

let activeAskKey = 'profit';
const askChips = document.querySelectorAll('[data-ask-q]');
const askAnswerEl = document.getElementById('ask-live-answer');

function renderAskDemo() {
  if (!askAnswerEl) return;
  const demo = ASK_DEMOS[activeAskKey] || ASK_DEMOS.profit;
  askAnswerEl.innerHTML = '';

  const strong = document.createElement('strong');
  strong.textContent = currentLang === 'en' ? demo.headEn : demo.headSi;
  const body = document.createElement('div');
  body.textContent = currentLang === 'en' ? demo.bodyEn : demo.bodySi;
  const meta = document.createElement('span');
  meta.className = 'ask-answer-meta';
  meta.textContent = demo.meta;

  askAnswerEl.append(strong, body, meta);
}

askChips.forEach((chip) => {
  chip.addEventListener('click', () => {
    activeAskKey = chip.dataset.askQ || 'profit';
    askChips.forEach((c) => {
      const isActive = c === chip;
      c.classList.toggle('is-active', isActive);
      c.setAttribute('aria-pressed', String(isActive));
    });
    renderAskDemo();
  });
});

// 8-Hour Sri Lankan Shop Timeline Sync
const storySteps = document.querySelectorAll('.story-step');
const storyHourBtns = document.querySelectorAll('[data-jump-step]');
const storyStageImg = document.getElementById('story-stage-img');
const storyStageBadge = document.getElementById('story-stage-badge');
const storyShortcutPill = document.getElementById('story-shortcut-pill');
const storySpotlight = document.getElementById('story-spotlight');
const storySpotlightLabel = document.getElementById('story-spotlight-label');
const storyDots = document.querySelectorAll('.story-progress-dots span');
let activeStoryIndex = 0;

function activateStoryStep(stepEl) {
  if (!stepEl) return;
  const idx = Number(stepEl.dataset.step ?? 0);

  if (storyStageBadge) {
    storyStageBadge.textContent = currentLang === 'en' ? stepEl.dataset.badgeEn : stepEl.dataset.badgeSi;
  }
  if (storySpotlight) {
    if (stepEl.dataset.hlLeft) storySpotlight.style.setProperty('--hl-left', `${stepEl.dataset.hlLeft}%`);
    if (stepEl.dataset.hlTop) storySpotlight.style.setProperty('--hl-top', `${stepEl.dataset.hlTop}%`);
    if (stepEl.dataset.hlW) storySpotlight.style.setProperty('--hl-w', `${stepEl.dataset.hlW}%`);
    if (stepEl.dataset.hlH) storySpotlight.style.setProperty('--hl-h', `${stepEl.dataset.hlH}%`);
    storySpotlight.dataset.pos = stepEl.dataset.hlPos || 'bottom';
    storySpotlight.dataset.align = stepEl.dataset.hlAlign || 'center';
  }
  if (storySpotlightLabel) {
    storySpotlightLabel.textContent = currentLang === 'en' ? stepEl.dataset.hlEn : stepEl.dataset.hlSi;
  }
  if (storyShortcutPill && stepEl.dataset.shortcut) {
    storyShortcutPill.textContent = stepEl.dataset.shortcut;
  }

  storyHourBtns.forEach((btn, i) => {
    const isActive = i === idx;
    btn.classList.toggle('is-active', isActive);
    btn.setAttribute('aria-pressed', String(isActive));
  });

  if (idx === activeStoryIndex && stepEl.classList.contains('is-active')) return;
  activeStoryIndex = idx;

  storySteps.forEach((s) => s.classList.remove('is-active'));
  stepEl.classList.add('is-active');
  storyDots.forEach((d, i) => d.classList.toggle('is-active', i === idx));

  if (storyStageImg && stepEl.dataset.src && !storyStageImg.src.endsWith(stepEl.dataset.src)) {
    storyStageImg.classList.add('is-swapping');
    setTimeout(() => {
      storyStageImg.src = stepEl.dataset.src;
      storyStageImg.classList.remove('is-swapping');
    }, 120);
  }
}

storySteps.forEach((step) => {
  step.addEventListener('click', () => activateStoryStep(step));
});

storyHourBtns.forEach((btn) => {
  btn.addEventListener('click', () => {
    const targetIdx = Number(btn.dataset.jumpStep ?? 0);
    const targetStep = storySteps[targetIdx];
    if (!targetStep) return;
    activateStoryStep(targetStep);
    targetStep.scrollIntoView({ behavior: 'smooth', block: 'center' });
  });
});

storyStageImg?.addEventListener('click', () => {
  if (!lightboxDialog || !lightboxImg) return;
  lightboxImg.src = storyStageImg.src;
  lightboxImg.alt = storyStageBadge?.textContent || 'QuickBill POS';
  if (lightboxCaption) {
    lightboxCaption.textContent = storyStageBadge?.textContent || 'QuickBill POS';
  }
  lightboxDialog.showModal();
});

if (storySteps.length > 0 && typeof IntersectionObserver !== 'undefined') {
  const isCompactViewport = window.innerWidth < 940;
  const storyObserver = new IntersectionObserver(
    (entries) => {
      for (const entry of entries) {
        if (entry.isIntersecting) {
          activateStoryStep(entry.target);
        }
      }
    },
    {
      rootMargin: isCompactViewport ? '-45% 0px -28% 0px' : '-34% 0px -42% 0px',
      threshold: 0.15,
    },
  );
  storySteps.forEach((step) => storyObserver.observe(step));
}

// Fallback for scroll-entry animations when CSS view() timeline is unsupported
if (
  !CSS.supports('(animation-timeline: view()) and (animation-range: entry)') &&
  matchMedia('(prefers-reduced-motion: no-preference)').matches &&
  typeof IntersectionObserver !== 'undefined'
) {
  const revealTargets = document.querySelectorAll('.reveal-row');
  revealTargets.forEach((el) => el.classList.add('scroll-reveal-fallback'));

  const revealObserver = new IntersectionObserver(
    (entries, obs) => {
      for (const entry of entries) {
        if (entry.isIntersecting) {
          entry.target.classList.add('is-visible');
          obs.unobserve(entry.target);
        }
      }
    },
    { threshold: 0.12 },
  );
  revealTargets.forEach((el) => revealObserver.observe(el));
}

// Real App Screenshots Showcase & Lightbox
const showcaseTabs = document.querySelectorAll('.showcase-tab');
const showcaseImg = document.getElementById('showcase-main-img');
const showcaseCaption = document.getElementById('showcase-caption');
const lightboxDialog = document.getElementById('lightbox-dialog');
const lightboxImg = document.getElementById('lightbox-img');
const lightboxCaption = document.getElementById('lightbox-caption');

function updateShowcaseCaption(tab) {
  if (!tab || !showcaseCaption) return;
  const caption = currentLang === 'en' ? tab.dataset.captionEn : tab.dataset.captionSi;
  if (caption) showcaseCaption.textContent = caption;
}

showcaseTabs.forEach((tab) => {
  tab.addEventListener('click', () => {
    showcaseTabs.forEach((t) => {
      t.classList.remove('is-active');
      t.setAttribute('aria-selected', 'false');
    });
    tab.classList.add('is-active');
    tab.setAttribute('aria-selected', 'true');
    if (showcaseImg && tab.dataset.src) {
      showcaseImg.src = tab.dataset.src;
      showcaseImg.alt = tab.textContent.trim();
    }
    updateShowcaseCaption(tab);
  });
});

function openLightbox() {
  if (!lightboxDialog || !lightboxImg || !showcaseImg) return;
  lightboxImg.src = showcaseImg.src;
  lightboxImg.alt = showcaseImg.alt;
  if (lightboxCaption && showcaseCaption) {
    lightboxCaption.textContent = showcaseCaption.textContent;
  }
  lightboxDialog.showModal();
}

document.getElementById('open-lightbox')?.addEventListener('click', openLightbox);
document.getElementById('showcase-img-btn')?.addEventListener('click', openLightbox);

// Open real app screenshots directly from Smart Intelligence flagship cards
document.querySelectorAll('[data-open-shot]').forEach((btn) => {
  btn.addEventListener('click', () => {
    if (!lightboxDialog || !lightboxImg) return;
    const src = btn.dataset.openShot;
    if (!src) return;
    const caption = currentLang === 'en' ? btn.dataset.shotCaptionEn : btn.dataset.shotCaptionSi;
    lightboxImg.src = src;
    lightboxImg.alt = caption || 'QuickBill POS';
    if (lightboxCaption) {
      lightboxCaption.textContent = caption || 'QuickBill POS';
    }
    lightboxDialog.showModal();
  });
});

// Theme Toggle (Dark <-> Light Mode)
const themeToggleBtn = document.getElementById('theme-toggle');
const savedTheme = localStorage.getItem('qb_landing_theme');
if (savedTheme === 'light') {
  document.documentElement.setAttribute('data-theme', 'light');
  if (themeToggleBtn) {
    themeToggleBtn.textContent = '🌙 Dark';
    themeToggleBtn.setAttribute('aria-pressed', 'true');
  }
}

themeToggleBtn?.addEventListener('click', () => {
  const isLight = document.documentElement.getAttribute('data-theme') === 'light';
  if (isLight) {
    document.documentElement.removeAttribute('data-theme');
    localStorage.setItem('qb_landing_theme', 'dark');
    themeToggleBtn.textContent = '☀️ Light';
    themeToggleBtn.setAttribute('aria-pressed', 'false');
  } else {
    document.documentElement.setAttribute('data-theme', 'light');
    localStorage.setItem('qb_landing_theme', 'light');
    themeToggleBtn.textContent = '🌙 Dark';
    themeToggleBtn.setAttribute('aria-pressed', 'true');
  }
  updateHeaderLayout();
});

// Language Toggle (Sinhala <-> English)
const translations = {
  en: {
    skip: 'Skip to main content',
    nav_menu: 'Menu',
    nav_intel: '⚡ Smart AI',
    nav_story: 'Day Story',
    nav_modules: 'F1–F12 Features',
    nav_screens: 'Screenshots',
    nav_faq: 'FAQ',
    nav_download: 'Download',
    hero_badge: '30-DAY FREE • 100% Offline POS',
    hero_title: 'Your Shop Counter —<br><span class="gradient-text">3-Second Speed, Simple.</span>',
    hero_sub: 'Fast billing, early stock-out alerts, and smart add-on suggestions — <strong>100% offline.</strong>',
    hero_cta_dl: 'Download Windows (v1.1.13)',
    hero_cta_wa: 'WhatsApp Us',
    hero_cta_story: 'See How ↓',
    demo_bar: 'QuickBill POS • Try It Live',
    demo_status: 'Ready',
    demo_auto_pause: '⏸ Pause',
    demo_step_1: '1. Tap / Scan Items',
    demo_step_2: '2. Cash Paid',
    demo_step_3: '3. Print + Drawer',
    demo_printer_label: '🖨️ 58/80mm Thermal Printer',
    demo_drawer_closed: '🔒 Drawer Ready',
    demo_printer_idle: '⚡ Receipt prints out here in 3s',
    demo_quick_label: '📌 Pinned Items (No Barcode — 1-Tap)',
    demo_upsell_label: '💡 Suggest to customer:',
    demo_upsell_badge: 'Smart AI',
    demo_bill_title: '🧾 Current Bill',
    demo_clear: 'Clear',
    demo_total: 'Total',
    demo_cash_in: 'Cash Paid:',
    demo_exact: 'Exact',
    demo_balance: 'Change:',
    demo_print: '🖨️ Print + Drawer (F12)',
    intel_eyebrow: 'SMART POS • 100% OFFLINE',
    intel_title: 'Simple. Yet <span class="gradient-text">Next-Level Smart.</span>',
    intel_desc: 'Zero internet or AI fees — learns straight from your shop’s own data.',
    fc_tag: '📉 STOCK FORECAST',
    fc_title: 'Know what runs out early',
    fc_desc: 'See days left and send a 1-click WhatsApp supplier order.',
    fc_filter_all: 'All',
    fc_filter_urgent: '🔴 Urgent (≤ 3d)',
    fc_wa_btn: '💬 Preview WhatsApp Order',
    intel_view_screen: '📸 App Screen',
    up_tag: '💡 BUYING PATTERN • SMART SUGGESTIONS',
    up_title: 'Suggests extra items to offer',
    up_desc: 'Learns buying patterns so you can suggest "Need this too?" right at the counter.',
    up_pick_label: '🛒 Customer is buying:',
    up_scene_tea: 'Tea Leaves 100g',
    up_scene_rice: 'Samba Rice 5kg',
    up_scene_bread: 'Bread Loaf',
    intel_ask_tag: '<15MS • OFFLINE',
    intel_ask_title: 'Ask in Sinhala',
    intel_ask_desc: 'Ask about profit, stock, or dead items — instant answers.',
    ask_q1: "Today's profit?",
    ask_q2: 'Top stock?',
    ask_q3: 'Dead Stock?',
    intel_exp_tag: 'CLEARANCE',
    intel_exp_title: 'Expiry Clearance',
    intel_exp_desc: 'Apply 1-click 10%–25% discounts before items expire.',
    intel_exp_pill: 'Yogurt × 18 • 3d left → 25% OFF',
    intel_guard_tag: 'LOSS GUARD',
    intel_guard_title: 'Price Guard',
    intel_guard_desc: 'Stops selling below cost or catching typo prices.',
    intel_guard_pill: '⚠️ Rs. 45 below cost price',
    intel_brief_tag: 'DAILY',
    intel_brief_title: 'Daily Smart Summary',
    intel_brief_desc: 'Today vs yesterday profit and peak hour on the dashboard.',
    intel_brief_pill: '📈 +18% vs yesterday • Peak 6–7 PM',
    intel_watch_tag: 'OWNER ONLY',
    intel_watch_title: 'Cashier Watchdog',
    intel_watch_desc: 'Flags no-sale drawer opens, cart clears & big discounts.',
    intel_watch_pill: '🔓 F9 Opens • Cart Clear • Discounts',
    intel_credit_tag: 'RADAR',
    intel_credit_title: 'Credit & Dead Stock',
    intel_credit_desc: '1-click WhatsApp credit reminders & unsold item alerts.',
    intel_credit_pill: '💬 Credit Reminder • 30/60/90d Dead Stock',
    story_eyebrow: '7:00 AM — 9:00 PM • A DAY IN YOUR SHOP',
    story_title: '7 AM to 9 PM, Made Simple',
    story_desc: 'Hour-by-hour, the right QuickBill feature for every moment.',
    st_nav_0: '🌅 7:00',
    st_nav_staff: '👤 7:30',
    st_nav_sup: '🚚 8:00',
    st_nav_1: '📦 8:30',
    st_nav_excel: '📊 9:00',
    st_nav_2: '📌 9:30',
    st_nav_3: '⚖️ 10:00',
    st_nav_4: '⚡ 10:30',
    st_nav_5: '💡 11:30',
    st_nav_disc: '🏷️ 12:00',
    st_nav_6: '💵 1:00',
    st_nav_billcustom: '🖨️ 1:30',
    st_nav_7: '☀️ 2:30',
    st_nav_lang: '🌐 3:00',
    st_nav_8: '🧾 3:30',
    st_nav_9: '📒 4:30',
    st_nav_10: '🤖 5:30',
    st_nav_exp: '💸 6:30',
    st_nav_daybyday: '📈 7:30',
    st_nav_branch: '🏢 8:15',
    st_nav_11: '🌙 9:00',
    st_t1: '🌅 7:00 AM • Opening the Shop',
    st_h1: 'Which items are running out?',
    st_p1: 'Spot items running out in 2–3 days and send a 1-click WhatsApp order.',
    st_tags1: '<span>📉 Stock Run-Out</span><span>💬 WhatsApp Order</span>',
    st_t_staff: '👤 7:30 AM • Cashier & Staff Accounts',
    st_h_staff: 'Cashier Accounts, PIN & Permission Control',
    st_p_staff: 'Create separate Cashier, Manager & Owner PIN accounts with discount caps, cost hiding & delete protection.',
    st_tags_staff: '<span>👤 Cashier &amp; Owner PIN</span><span>🔐 11 Controls</span><span>🔄 Switch Account</span>',
    st_t_sup: '🚚 8:00 AM • Suppliers & Orders (F6)',
    st_h_sup: 'Suppliers, GRN & Payable Balances',
    st_p_sup: 'Keep every vendor, supplied item, GRN, return & pending payable organized in one place.',
    st_tags_sup: '<span>🚚 Suppliers</span><span>📦 GRN &amp; Returns</span><span>💰 Payable Balance</span>',
    st_t2: '📦 8:30 AM • Delivery Arrives',
    st_h2: 'Old & new prices never mix up',
    st_p2: 'Add GRN and keep old & new price batches separate so stock prices never mix up.',
    st_tags2: '<span>🚚 Supplier GRN</span><span>🏷️ Multi-Batch</span><span>📅 Expiry</span>',
    st_t_excel: '📊 9:00 AM • Quick Price Update (Excel View)',
    st_h_excel: 'Update prices fast in an Excel view',
    st_p_excel: 'No opening forms one by one — click any cell like Excel, type the new price/stock, and hit Enter.',
    st_tags_excel: '<span>📊 Excel View</span><span>⚡ Fast Price Edit</span><span>⌨️ Enter / Tab</span>',
    st_t3: '📌 9:30 AM • No-Barcode Items',
    st_h3: 'Never search for barcode-less goods',
    st_p3: 'Pin staples like sugar, dhal, bread & eggs on top for instant 1-tap billing.',
    st_tags3: '<span>📌 Top Quick Pins</span><span>⚡ 1-Tap Billing</span><span>🖐️ Drag &amp; Reorder</span>',
    st_t4: '⚖️ 10:00 AM • Weighed Loose Goods',
    st_h4: 'Sugar, rice & dhal in g / kg instantly',
    st_p4: 'Tap 100g, 250g, 500g or 1kg — price calculates and deducts stock in kg.',
    st_tags4: '<span>⚖️ g / kg Loose</span><span>📦 Loose &amp; Pack</span><span>🧮 Auto Price</span>',
    st_t5: '⚡ 10:30 AM • Counter Rush',
    st_h5: '5 customers at once — 3-sec billing',
    st_p5: 'Barcodes, Quick Pins, Singlish ("seeni") & Quick Bills clear lines fast.',
    st_tags5: '<span>⚡ Quick Pins</span><span>🔤 Singlish Search</span><span>📋 Hold &amp; Quick Bills</span>',
    st_t6: '💡 11:30 AM • Customer Buys Tea',
    st_h6: 'Offer "Need sugar or biscuits too?"',
    st_p6: 'Buying-pattern suggestions appear inside the bill — add in 1 click.',
    st_tags6: '<span>💡 Buying Pattern AI</span><span>🛡️ Price Guard</span>',
    st_t_disc: '🏷️ 12:00 PM • Giving Discounts',
    st_h_disc: 'Discounts by Rs., %, or Per-Unit',
    st_p_disc: 'Give 1-tap Rs., %, per-unit, or whole-bill discounts — with automatic below-cost guard & cashier limits.',
    st_tags_disc: '<span>🏷️ Rs. / % / Per-Unit</span><span>🧾 Whole Bill</span><span>🛡️ Cost &amp; PIN Limit</span>',
    st_t7: '💵 1:00 PM • Fast Checkout',
    st_h7: 'Zero change mistakes — auto drawer',
    st_p7: 'Tap Rs.500 / 1,000 / Exact to print 58/80mm Sinhala bills & pop the drawer.',
    st_tags7: '<span>🖨️ Sinhala Thermal</span><span>🔓 RJ11 Drawer</span><span>💳 Cash / Card / Credit</span>',
    st_t_billcustom: '🖨️ 1:30 PM • Custom Receipt Designer',
    st_h_billcustom: 'Customize Your Bill Exactly How You Want',
    st_p_billcustom: 'Adjust logo, font sizes, margins, 58/80mm width & visible fields with a live thermal preview and save custom presets.',
    st_tags_billcustom: '<span>🖨️ Live Bill Preview</span><span>🔤 Fonts &amp; Margins</span><span>⭐ Custom Presets</span>',
    st_t8: '☀️ 2:30 PM • Bright Sun / Power Cut',
    st_h8: 'Light Mode, Expiry Off & Phone POS',
    st_p8: 'Switch to Light Mode & set 15–25% expiry markdowns. Bill from phone in power cuts!',
    st_tags8: '<span>☀️ Light Mode</span><span>🏷️ Expiry Clearance</span><span>📱 Power-Cut Phone</span>',
    st_t_lang: '🌐 3:00 PM • Switch Language (Sinhala / EN / Tamil)',
    st_h_lang: 'Switch App & Receipt Language in 1 Click',
    st_p_lang: 'Change the app UI to Sinhala, English or Tamil — and set thermal receipt language separately.',
    st_tags_lang: '<span>🌐 Sinhala / EN / Tamil</span><span>🧾 Separate Bill Lang</span><span>🖨️ 58mm / 80mm</span>',
    st_t9: '🧾 3:30 PM • Check Past Bills',
    st_h9: 'Find any old bill anytime later',
    st_p9: 'Search by bill number or customer — reprint, save A4 PDF, or process returns.',
    st_tags9: '<span>🧾 Any Past Bill</span><span>🖨️ Reprint / A4 PDF</span><span>🔄 Return &amp; Refund</span>',
    st_t10: '📒 4:30 PM • Credit Ledger',
    st_h10: 'Manage credit buyers & partial payments',
    st_p10: 'See who owes what, overdue days, and send polite 1-click WhatsApp reminders.',
    st_tags10: '<span>📒 Credit Ledger</span><span>💵 Partial Payments</span><span>💬 WhatsApp Reminder</span>',
    st_t11: '🤖 5:30 PM • Owner Quick Check',
    st_h11: 'Ask "Today’s profit?" in plain Sinhala',
    st_p11: 'Skip menus — ask about profit, stock, or dead stock and get instant answers.',
    st_tags11: '<span>🤖 Ask QuickBill</span><span>🧊 Dead Stock</span><span>🔄 Returns &amp; Credit</span>',
    st_t_exp: '💸 6:30 PM • Misc Shop Expenses (F7)',
    st_h_exp: 'Log Misc Expenses — See True Monthly Costs',
    st_p_exp: 'Record rent, electricity, salaries, transport & petty cash to track monthly totals and true net profit.',
    st_tags_exp: '<span>💸 Daily &amp; Monthly</span><span>📊 True Net Profit</span><span>📄 CSV Export</span>',
    st_t_daybyday: '📈 7:30 PM • Day-by-Day Analytics',
    st_h_daybyday: 'Today vs Yesterday — Sales, Profit & Hourly Flow',
    st_p_daybyday: 'Pick any date to compare sales, net profit & hourly trends against yesterday and last week — plus 1-click WhatsApp summary.',
    st_tags_daybyday: '<span>📈 Today vs Yesterday</span><span>💡 Money Flow</span><span>⏰ Hourly Chart</span>',
    st_t_branch: '🏢 8:15 PM • Multi-Branch Management',
    st_h_branch: 'Control Multiple Branches from One App',
    st_p_branch: 'Separate or shared stock pools, branch-to-branch stock transfers & branch bill prefixes (B1-, B2-) in one view.',
    st_tags_branch: '<span>🏢 Multi-Branch</span><span>🔄 Stock Transfer</span><span>📦 Shared / Separate Stock</span>',
    st_t12: '🌙 9:00 PM • Closing Time',
    st_h12: 'Cash in drawer & cashier safety',
    st_p12: 'Check profit, cash after expenses & Watchdog alerts — copy to WhatsApp.',
    st_tags12: '<span>👁️ Cashier Watchdog</span><span>💵 Cash in Drawer</span><span>📊 WhatsApp Report</span>',
    mod_eyebrow: 'F1 — F12 FEATURES',
    mod_heading: 'Everything in One Simple App',
    mod_sub: 'Windows PC & Phone • Light & Dark Modes.',
    m1_t: 'POS Billing',
    m1_d: 'Quick Pins, g/kg Loose, Rs./% discounts, 1-click suggestions, Quick Bills & Hold Bills.',
    m_ai_t: 'Smart AI (Offline)',
    m_ai_d: 'Stock forecast, add-on suggestions, Ask Q&A, Expiry Clearance & Price Guard.',
    m2_t: 'Dashboard & Reports',
    m2_d: 'Day-by-Day analytics (Today vs Yesterday), P&L, Z-Report, Peak Hours & VAT Audit.',
    m3_t: 'Excel View Stock & Prices',
    m3_d: 'Click any cell like Excel to update prices/stock fast, plus Reorder Predictor & Barcode Print.',
    m4_t: 'Invoices & Returns',
    m4_d: 'Past bills, WhatsApp receipts, Returns & Refunds.',
    m5_t: 'Customer Credit',
    m5_d: 'Credit ledger, partial payments & 1-click WhatsApp reminders.',
    m6_t: 'Suppliers & GRN',
    m6_d: 'Vendors, supplied items, payable balances, returns & GRN auto-stock.',
    m7_t: 'Expenses & Monthly Totals',
    m7_d: 'Track rent, bills, salaries & misc costs to see true monthly expenses & net profit.',
    m8_t: 'Batches & Expiry',
    m8_d: 'Separate old/new batches & smart clearance markdowns.',
    m9_t: 'Timeline & Watchdog',
    m9_d: 'Logs every sale, price edit & manual drawer open.',
    m_staff_t: 'Cashier Accounts & Branches',
    m_staff_d: 'Cashier/Manager/Owner PINs, 11 permission limits, multi-branch, shared stock & stock transfers.',
    m10_t: 'Language, Themes & Hardware',
    m10_d: 'Sinhala/EN/Tamil UI, custom receipt designer & live preview, Light/Dark & USB/BT/LAN printers.',
    scr_eyebrow: 'SCREENSHOTS',
    scr_title: 'How QuickBill Looks',
    scr_desc: 'Sinhala & English • Light & Dark Modes.',
    tab_upsell: '💡 1-Click Suggestions',
    tab_reorder: '📉 Stock Forecast',
    tab_ketibill: '⚡ Quick Bills Mode',
    tab_pins: '📌 Top Quick Pins',
    tab_loose: '⚖️ Loose Weight (g/kg)',
    tab_bills: '🧾 Past Bills (F4)',
    tab_credit: '📒 Credit Ledger (F5)',
    tab_ask: '🤖 Ask QuickBill',
    tab_staff: '👤 Cashier Accounts & Access',
    tab_branch: '🏢 Branch Management',
    tab_billcustom: '🖨️ Custom Bill Designer',
    tab_lang: '🌐 Language (SI/EN/TA)',
    tab_sup: '🚚 Suppliers (F6)',
    tab_exp: '💸 Monthly Expenses (F7)',
    tab_light: '☀️ Light Mode',
    tab_pos: '⚡ POS Billing Screen',
    tab_disc: '🏷️ Discounts (Rs. / %)',
    tab_checkout: '💵 Fast Checkout (F12)',
    tab_daybyday: '📅 Day-by-Day Analytics',
    tab_dash: '📊 Smart Dashboard',
    tab_excel: '📊 Excel Price Edit',
    tab_inv: '📦 Excel Stock & Batch',
    tab_ana: '📈 Profit Analytics',
    scr_zoom: '🔍 Zoom In',
    faq_eyebrow: 'FAQ • COMMON QUESTIONS',
    faq_title: 'Common Questions Answered',
    q1: 'Works without internet?',
    a1: 'Yes, 100% offline. Backs up to the cloud automatically when online.',
    q_ai: 'Any extra fees for Smart AI?',
    a_ai: 'No. Forecasting, suggestions, expiry clearance & Q&A are 100% offline and free.',
    q2: 'Light & Dark Mode included?',
    a2: 'Yes — switch in one click.',
    q3: 'Works with 58mm / 80mm printers & drawers?',
    a3: 'Yes — USB, Bluetooth, LAN printers & RJ11 cash drawers.',
    q4: 'What if my PC breaks?',
    a4: 'Cloud backup restores everything when you sign in on a new PC.',
    q5: 'Can I bill from my phone in power cuts?',
    a5: 'Yes — Bluetooth print or WhatsApp PDF, auto-synced back to PC.',
    q6: 'Fast on older PCs?',
    a6: 'Yes — our low-RAM SQLite engine runs smoothly with zero lag.',
    cta_title: 'Try Free for 30 Days',
    cta_desc: 'Download the Windows Setup — or message us on WhatsApp.',
    cta_btn_exe: '⬇️ QuickBill Setup (Windows)',
    cta_btn_wa: '💬 WhatsApp (+94 74 013 6429)',
  },
};

const siDefaults = {};
document.querySelectorAll('[data-i18n]').forEach((el) => {
  siDefaults[el.dataset.i18n] = el.innerHTML;
});

const langToggleBtn = document.getElementById('lang-toggle');
langToggleBtn?.addEventListener('click', () => {
  currentLang = currentLang === 'si' ? 'en' : 'si';
  document.documentElement.lang = currentLang;
  langToggleBtn.setAttribute('aria-pressed', String(currentLang === 'en'));

  document.querySelectorAll('[data-i18n]').forEach((el) => {
    const key = el.dataset.i18n;
    el.innerHTML = currentLang === 'en' ? translations.en[key] ?? siDefaults[key] : siDefaults[key];
  });

  renderDemoCart();
  setAutoToggleLabel();
  setDrawerState(Boolean(demoPrinterDockEl?.classList.contains('is-printing')));
  if (demoPrinterDockEl?.classList.contains('is-printing')) {
    populateReceiptSlip(lastPrintedElapsed);
  }
  renderForecastWidget();
  renderUpsellSimulator();
  renderAskDemo();
  updateShowcaseCaption(document.querySelector('.showcase-tab.is-active'));
  activateStoryStep(document.querySelector('.story-step.is-active'));
  updateHeaderLayout();
});

const yearEl = document.getElementById('year');
if (yearEl) yearEl.textContent = String(new Date().getFullYear());

renderDemoCart();
renderForecastWidget();
renderUpsellSimulator();
renderAskDemo();

// Keep direct Windows Setup .exe link synced with latest GitHub Release (falls back to v1.1.13)
(async function syncLatestSetupDownload() {
  const links = document.querySelectorAll('[data-download-setup]');
  if (!links.length) return;
  try {
    const res = await fetch('https://api.github.com/repos/dlukxa/quickbill/releases/latest', {
      headers: { Accept: 'application/vnd.github+json' },
    });
    if (!res.ok) return;
    const release = await res.json();
    const exeAsset = Array.isArray(release.assets)
      ? release.assets.find((a) => /^QuickBill-Setup-.*\.exe$/i.test(a.name || ''))
      : null;
    if (!exeAsset?.browser_download_url) return;

    for (const link of links) {
      link.href = exeAsset.browser_download_url;
      link.setAttribute('download', exeAsset.name);
    }

    const tag = typeof release.tag_name === 'string' ? release.tag_name.trim() : '';
    if (tag) {
      siDefaults.hero_cta_dl = `Windows Download (${tag})`;
      translations.en.hero_cta_dl = `Download Windows (${tag})`;
      const heroLabel = document.querySelector('[data-i18n="hero_cta_dl"]');
      if (heroLabel) {
        heroLabel.textContent = currentLang === 'en' ? translations.en.hero_cta_dl : siDefaults.hero_cta_dl;
      }
      const headerBadge = document.querySelector('[data-release-badge="header"]');
      if (headerBadge) {
        headerBadge.textContent = `POS SUITE • ${tag}`;
      }
      const ctaBadge = document.querySelector('[data-release-badge="cta"]');
      if (ctaBadge) {
        ctaBadge.textContent = `30-DAY FREE TRIAL • ${tag}`;
      }
    }
  } catch {
    // Silent fallback to hardcoded direct setup EXE URL in index.html
  }
})();
