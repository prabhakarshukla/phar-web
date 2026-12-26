/* =========================================
   main.js — Application entry point
   ========================================= */

import { initI18n } from './modules/i18n.js';
import { initNav } from './modules/nav.js';
import { initStock } from './modules/stock.js';

document.addEventListener('DOMContentLoaded', () => {
  initI18n();
  initNav();
  initStock();
});
