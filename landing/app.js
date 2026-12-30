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
const totalAmountEl = document.getElementById('demo-total-amount');
const changeAmountEl = document.getElementById('demo-change-amount');
const cashChips = document.querySelectorAll('.cash-chip');
const demoToastEl = document.getElementById('demo-toast');

function renderDemoCart() {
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
}

document.querySelectorAll('.demo-item-btn').forEach((btn) => {
  btn.addEventListener('click', () => {
    const name = btn.dataset.name;
    const price = Number(btn.dataset.price);
    const existing = cartState.find((i) => i.name === name);
    if (existing) {
      existing.qty += 1;
    } else {
      cartState.push({ name, price, qty: 1 });
    }
    renderDemoCart();
  });
});

document.getElementById('demo-clear')?.addEventListener('click', () => {
  cartState.length = 0;
  renderDemoCart();
});

cashChips.forEach((chip) => {
  chip.addEventListener('click', () => {
    cashChips.forEach((c) => c.classList.remove('active'));
    chip.classList.add('active');
    if (chip.dataset.cash !== 'exact') {
      paidCash = Number(chip.dataset.cash);
    }
    renderDemoCart();
  });
});

let toastTimer = null;
document.getElementById('demo-print-btn')?.addEventListener('click', () => {
  if (!demoToastEl) return;
  demoToastEl.textContent =
    currentLang === 'si'
      ? '✓ සිංහල Thermal බිල Print වී Cash Drawer එක විවෘත විය!'
      : '✓ Sinhala Thermal Receipt Printed & Cash Drawer Opened!';
  demoToastEl.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => {
    demoToastEl.hidden = true;
  }, 2600);
});

document.querySelector('.cash-chip[data-cash="500"]')?.classList.add('active');

// 5-Chapter Scrollytelling Sync
const storySteps = document.querySelectorAll('.story-step');
const storyStageImg = document.getElementById('story-stage-img');
const storyStageBadge = document.getElementById('story-stage-badge');
const storyShortcutPill = document.getElementById('story-shortcut-pill');
const storyKpiPill = document.getElementById('story-kpi-pill');
const storyDots = document.querySelectorAll('.story-progress-dots span');
let activeStoryIndex = 0;

function activateStoryStep(stepEl) {
  if (!stepEl) return;
  const idx = Number(stepEl.dataset.step ?? 0);

  if (storyStageBadge) {
    storyStageBadge.textContent = currentLang === 'en' ? stepEl.dataset.badgeEn : stepEl.dataset.badgeSi;
  }
  if (storyKpiPill) {
    storyKpiPill.textContent = currentLang === 'en' ? stepEl.dataset.kpiEn : stepEl.dataset.kpiSi;
  }
  if (storyShortcutPill && stepEl.dataset.shortcut) {
    storyShortcutPill.textContent = stepEl.dataset.shortcut;
  }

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
    nav_story: 'Day Story',
    nav_modules: 'F1–F12 Features',
    nav_screens: 'Screenshots',
    nav_faq: 'FAQ',
    nav_download: 'Download',
    hero_badge: '30-DAY FREE TRIAL • Built for Sri Lankan Shop Owners',
    hero_title: 'Your Shop Counter —<br><span class="gradient-text">At 3-Second Speed.</span>',
    hero_sub: 'Simple POS software that <strong>works 100% offline</strong> on Windows & Mobile. Includes Light & Dark Modes, 58mm/80mm Sinhala bills, Cash Drawer, Excel Inventory, GRN & Live Profit.',
    hero_cta_dl: 'Download Windows v1.1.13',
    hero_cta_wa: 'WhatsApp (+94 74 013 6429)',
    hero_cta_story: 'Read the Story ↓',
    demo_bar: 'QuickBill POS • Live Mini-Demo (Click items)',
    demo_status: 'Ready',
    demo_quick_label: '⚡ Quick Items (Click to add)',
    demo_bill_title: '🧾 Current Bill',
    demo_clear: 'Clear',
    demo_total: 'Total',
    demo_cash_in: 'Cash Paid:',
    demo_exact: 'Exact',
    demo_balance: 'Balance:',
    demo_print: '🖨️ Print Bill & Open Drawer (F12)',
    story_eyebrow: 'CHAPTERS 01 — 05 • A DAY IN YOUR SHOP',
    story_title: 'From Opening at 7 AM to Closing at 9 PM',
    story_desc: 'Scroll down to watch how QuickBill transforms every stage of your daily counter.',
    st_t1: '🌅 7:00 AM — Opening the Shop',
    st_h1: 'Excel-Style Stock & Batch Inspection',
    st_p1: 'See low-stock and expiring batches first thing in the morning. Edit prices and quantities inline like Excel while separating old and new batches.',
    st_t2: '⚡ 10:30 AM — Peak Rush Hour',
    st_h2: 'Bill Customers in 3 Seconds Without Queues',
    st_p2: 'Scan barcodes or tap Drag-Drop Quick Pins for instant billing. Use <strong>⚡ Quick Bills</strong> rush mode (`Shift`) to track multiple customers’ change side-by-side and save each as a separate printable bill. Includes Singlish search ("seeni"), Hold Bills & Retail/Wholesale switch.',
    st_t3: '💵 1:00 PM — Fast Cash & Drawer',
    st_h3: 'Zero Change Mistakes — Drawer Opens Automatically',
    st_p3: 'Tap Rs.5, 10, 20, 50, 100 or Rs.500 / Rs.1,000 / Exact to compute change, print 58mm/80mm Sinhala bills, and pop the RJ11 cash drawer.',
    st_t4: '🔄 4:30 PM — Suppliers & Returns',
    st_h4: 'GRN, Credit Ledger & Returns Tracked Cleanly',
    st_p4: 'Receive supplier deliveries via GRN to auto-update stock, manage customer credit, process refunds, and review category profit margins.',
    st_t5: '🌙 9:00 PM — Closing Time',
    st_h5: 'Today vs Yesterday Profit & Cashier Watchdog',
    st_p5: 'Review daily revenue, gross profit, expenses deducted from Cash in Drawer, and Watchdog alerts — then copy your report straight to WhatsApp.',
    mod_eyebrow: 'COMPLETE SYSTEM • F1 TO F12',
    mod_heading: 'Total Shop Control in One Unified App',
    mod_sub: 'Works in both Light & Dark Modes across Windows PC and Mobile.',
    m1_t: 'POS Billing & Drag-Drop Quick Pins',
    m1_d: '⚡ Quick Bills (separate printable bill per group), Negative-Stock confirmation, Retail/Wholesale pricing, Hold Bills, Custom Item (F4), Scan Multiplier (5*) & 2-Column Cart.',
    m2_t: 'Smart Dashboard & Reports',
    m2_d: 'Today vs Yesterday Deep-Dive, P&L Statement, Z-Report, Peak Hours, Staff Sales, Category Intelligence & VAT Audit.',
    m3_t: 'Excel Stock & Barcode Print',
    m3_d: 'Inline Excel editing, Minimize Product Draft (pause & resume), CSV Import/Export, Barcode Label Print, New Stock vs Correction & Stock History.',
    m4_t: 'Invoices & Returns (Refunds)',
    m4_d: 'Search past bills, share via WhatsApp, and process Returns/Restocks cleanly.',
    m5_t: 'Customers & Credit Ledger',
    m5_d: 'Customer credit tracking, partial payments, credit risk alerts & purchase history.',
    m6_t: 'Suppliers & GRN',
    m6_d: 'Supplier directory & Purchase Orders (GRN) that auto-update stock and batches.',
    m7_t: 'Expense Management',
    m7_d: 'Track daily shop expenses and automatically deduct from Cash in Drawer.',
    m8_t: 'Batches & Expiry Clearance',
    m8_d: 'Separate old vs new price batches and get smart clearance discount suggestions.',
    m9_t: 'Activity Timeline & Watchdog',
    m9_d: 'Every sale, price edit & drawer open is logged — click any sale to jump straight to its bill.',
    m10_t: 'Light & Dark Mode, Staff & Hardware',
    m10_d: 'Light/Dark Themes, Multi-Branch, Cashier Permissions, Customer Display & Bluetooth/USB/LAN Printers.',
    scr_eyebrow: 'GALLERY • REAL APP SCREENSHOTS',
    scr_title: 'See How QuickBill Looks on Your Shop PC',
    scr_desc: 'Designed with crisp Sinhala & English typography across Light and Dark Modes.',
    tab_pos: '⚡ POS Billing Screen',
    tab_checkout: '💵 Fast Checkout (F12)',
    tab_dash: '📊 Smart Dashboard',
    tab_inv: '📦 Excel Stock & Batch',
    tab_ana: '📈 Profit Analytics',
    scr_zoom: '🔍 Zoom In',
    faq_eyebrow: 'FAQ • COMMON QUESTIONS',
    faq_title: 'Common Questions Answered',
    q1: 'Can I bill customers when there is no internet?',
    a1: 'Yes, 100%. QuickBill runs on a local offline database, so billing, stock updates, and printing work at full speed offline and sync to the cloud when internet returns.',
    q2: 'Does QuickBill support both Light Mode and Dark Mode?',
    a2: 'Yes! Switch between Light Mode for bright daytime counters and Dark Mode for comfortable night shifts with a single click.',
    q3: 'Does it work with standard 58mm / 80mm thermal printers & cash drawers?',
    a3: 'Yes. It supports USB, Bluetooth, and Network 58mm/80mm thermal printers and RJ11 cash drawers.',
    q4: 'What happens if my PC breaks? Will I lose my data?',
    a4: 'No. Your products, stock, sales, and customer credit records are backed up to the cloud so you can restore everything on a new PC.',
    q5: 'Can I bill from my phone during power cuts?',
    a5: 'Yes! Your products and exact PC receipt settings sync automatically to the Mobile App. Print via Bluetooth thermal printer or share PDF receipts on WhatsApp during power cuts, and everything syncs back to your PC once power returns.',
    q6: 'Does it run smoothly on older or low-spec PCs?',
    a6: 'Yes! QuickBill POS uses a low-RAM SQLite WAL engine with lazy loading and indexed analytics, so even with 5,000+ products it runs smoothly without freezing on modest PCs.',
    cta_title: 'Upgrade Your Shop Today!',
    cta_desc: 'Download QuickBill POS v1.1.13 for Windows (Installer or Portable) with a 30-day free trial, or message us on WhatsApp for assistance.',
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
  updateShowcaseCaption(document.querySelector('.showcase-tab.is-active'));
  activateStoryStep(document.querySelector('.story-step.is-active'));
  updateHeaderLayout();
});

renderDemoCart();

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
      siDefaults.hero_cta_dl = `Windows Setup ${tag} Download`;
      translations.en.hero_cta_dl = `Download Windows ${tag}`;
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
