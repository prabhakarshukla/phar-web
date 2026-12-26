/* =========================================
   Medicine Stock — Rendering, Search, Filter
   Demo data is clearly labelled and NOT real inventory.
   ========================================= */

import { applyTranslations } from './i18n.js';

const DEMO_STOCK = [
  {
    name: 'Paracetamol',
    salt: 'Paracetamol',
    company: 'Demo Pharma Ltd',
    pack_size: '10 tablets',
    status: 'in_stock',
  },
  {
    name: 'Amoxicillin',
    salt: 'Amoxicillin Trihydrate',
    company: 'Demo HealthCare',
    pack_size: '500 mg capsule',
    status: 'in_stock',
  },
  {
    name: 'Omeprazole',
    salt: 'Omeprazole',
    company: 'Demo Chem Works',
    pack_size: '20 mg tablet',
    status: 'low_stock',
  },
  {
    name: 'Cetirizine',
    salt: 'Cetirizine Hydrochloride',
    company: 'Demo Pharma Ltd',
    pack_size: '10 mg tablet',
    status: 'out_of_stock',
  },
];

const STATUS_LABEL_KEYS = {
  in_stock: 'stock_status_in_stock',
  low_stock: 'stock_status_low_stock',
  out_of_stock: 'stock_status_out_of_stock',
};

const stockContainer = document.getElementById('stock-grid');
const stockCountEl = document.getElementById('stock-count');
const searchInput = document.getElementById('stock-search');
const filterSelect = document.getElementById('stock-filter');

let currentFilter = 'all';
let currentSearch = '';

function statusBadgeHtml(statusKey) {
  const labelKey = STATUS_LABEL_KEYS[statusKey] || 'stock_status_in_stock';
  const classes = `badge badge--${statusKey}`;
  return `<span class="${classes}" data-i18n="${labelKey}"></span>`;
}

function renderStock() {
  if (!stockContainer) return;

  const filtered = DEMO_STOCK.filter((item) => {
    const matchesSearch =
      currentSearch === '' ||
      item.name.toLowerCase().includes(currentSearch) ||
      item.salt.toLowerCase().includes(currentSearch) ||
      item.company.toLowerCase().includes(currentSearch);

    const matchesFilter =
      currentFilter === 'all' || item.status === currentFilter;

    return matchesSearch && matchesFilter;
  });

  if (stockCountEl) {
    stockCountEl.textContent = filtered.length;
  }

  if (filtered.length === 0) {
    stockContainer.innerHTML = `
      <div class="empty-state" style="grid-column: 1 / -1;">
        <p data-i18n="stock_empty_title"></p>
        <p data-i18n="stock_empty_desc"></p>
        <p class="placeholder-text" data-i18n="stock_empty_demo"></p>
      </div>
    `;
    applyTranslations();
    return;
  }

  stockContainer.innerHTML = filtered
    .map(
      (item) => `
      <article class="stock-card">
        <h3>${escapeHtml(item.name)}</h3>
        <div class="stock-field">
          <strong data-i18n="stock_label_salt"></strong>
          <span>${escapeHtml(item.salt)}</span>
        </div>
        <div class="stock-field">
          <strong data-i18n="stock_label_company"></strong>
          <span>${escapeHtml(item.company)}</span>
        </div>
        <div class="stock-field">
          <strong data-i18n="stock_label_pack"></strong>
          <span>${escapeHtml(item.pack_size)}</span>
        </div>
        <div class="stock-field">
          <strong data-i18n="stock_label_status"></strong>
          <span>${statusBadgeHtml(item.status)}</span>
        </div>
        <div class="stock-footer">
          <strong data-i18n="stock_label_updated"></strong>
          <span class="placeholder-text">—</span>
        </div>
      </article>
    `
    )
    .join('');
  applyTranslations();
}

function escapeHtml(text) {
  const div = document.createElement('div');
  div.textContent = text;
  return div.innerHTML;
}

export function initStock() {
  if (!stockContainer && !searchInput && !filterSelect) return;

  if (searchInput) {
    searchInput.addEventListener('input', (e) => {
      currentSearch = e.target.value.toLowerCase().trim();
      renderStock();
    });
  }

  if (filterSelect) {
    filterSelect.addEventListener('change', (e) => {
      currentFilter = e.target.value;
      renderStock();
    });
  }

  renderStock();
}
