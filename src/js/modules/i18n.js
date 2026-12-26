/* =========================================
   i18n — Bilingual Translation System (English / Hindi)
   ========================================= */

const LANGUAGES = {
  en: 'English',
  hi: 'हिन्दी',
};

const DEFAULT_LANG = 'en';
const STORAGE_KEY = 'pharmacy-website-lang';

const translations = {
  en: {
    // Navigation
    nav_home: 'Home',
    nav_about: 'About Pharmacy',
    nav_stock: 'Medicine Stock',
    nav_contact: 'Contact',
    lang_en: 'English',
    lang_hi: 'हिन्दी',

    // Hero
    hero_title: 'Trusted Pharmacy Care in Lucknow',
    hero_intro: 'Your neighbourhood pharmacy for quality medicines, expert advice, and trusted care. Serving Lucknow, Uttar Pradesh with a registered pharmacist and verified drug licence.',
    hero_location: 'Lucknow, Uttar Pradesh',
    hero_cta_stock: 'View Medicine Stock',
    hero_cta_contact: 'Contact Pharmacy',

    // About Pharmacy
    about_title: 'About Pharmacy',
    about_pharmacy_name: 'Pharmacy Name',
    about_pharmacy_name_placeholder: 'Pharmacy name will be displayed here',
    about_address: 'Licensed Premises Address',
    about_address_placeholder: 'Full address will be displayed here',
    about_description: 'Pharmacy Description',
    about_description_placeholder: 'Description of the pharmacy will be provided by the owner.',
    about_licence: 'Drug Licence Information',
    about_licence_placeholder: 'Licence details will be updated by the pharmacy owner.',
    about_pharmacist: 'Registered Pharmacist Information',
    about_pharmacist_placeholder: 'Pharmacist name and credentials will be provided by the pharmacy owner.',

    // Medicine Stock
    stock_title: 'Medicine Stock',
    stock_subtitle: 'Search and check availability of medicines at our pharmacy.',
    stock_cta_description: 'Browse our available medicines and check stock status.',
    stock_label_name: 'Medicine Name',
    stock_label_salt: 'Salt / Composition',
    stock_label_company: 'Manufacturer / Company',
    stock_label_pack: 'Pack Size',
    stock_label_status: 'Availability',
    stock_label_updated: 'Last Updated',
    stock_search_placeholder: 'Search medicine name, salt, or company...',
    stock_filter_all: 'All Availability',
    stock_filter_in_stock: 'In Stock',
    stock_filter_low_stock: 'Low Stock',
    stock_filter_out_of_stock: 'Out of Stock',
    stock_empty_title: 'No medicines found',
    stock_empty_desc: 'Try adjusting your search or filter.',
    stock_empty_demo: 'This is a placeholder. Real medicine stock will appear here once the pharmacy owner imports the inventory.',
    stock_status_in_stock: 'In Stock',
    stock_status_low_stock: 'Low Stock',
    stock_status_out_of_stock: 'Out of Stock',

    // Contact
    contact_title: 'Contact Us',
    contact_subtitle: 'Get in touch or visit us at our pharmacy in Lucknow.',
    contact_phone: 'Phone',
    contact_phone_placeholder: 'Phone number will be displayed here',
    contact_email: 'Email',
    contact_email_placeholder: 'Email address will be displayed here',
    contact_address: 'Address',
    contact_address_placeholder: 'Full pharmacy address will be displayed here',
    contact_opening: 'Opening Hours',
    contact_closing: 'Weekly Closing Day',
    contact_closing_placeholder: 'Weekly closing day will be displayed here',
    contact_map: 'Location on Google Maps',
    contact_map_placeholder: 'Google Maps location will be displayed here',

    // Footer
    footer_address: 'Lucknow, Uttar Pradesh, India',
    footer_nav_home: 'Home',
    footer_nav_about: 'About Pharmacy',
    footer_nav_stock: 'Medicine Stock',
    footer_nav_contact: 'Contact',
    footer_copyright: '© 2026 Pharmacy Website. All rights reserved.',
  },

  hi: {
    // Navigation
    nav_home: 'होम',
    nav_about: 'फार्मेसी के बारे में',
    nav_stock: 'दवाओं का स्टॉक',
    nav_contact: 'संपर्क',
    lang_en: 'English',
    lang_hi: 'हिन्दी',

    // Hero
    hero_title: 'लखनऊ में विश्वसनीय फार्मेसी देखभाल',
    hero_intro: 'गुणवत्तापूर्ण दवाओं, विशेषज्ञ सलाह और विश्वसनीय देखभाल के लिए आपका पड़ोस का फार्मेसी। लखनऊ, उत्तर प्रदेश में एक पंजीकृत फार्मासिस्ट और सत्यापित दवा लाइसेंस के साथ सेवा।',
    hero_location: 'लखनऊ, उत्तर प्रदेश',
    hero_cta_stock: 'दवाओं का स्टॉक देखें',
    hero_cta_contact: 'फार्मेसी से संपर्क करें',

    // About Pharmacy
    about_title: 'फार्मेसी के बारे में',
    about_pharmacy_name: 'फार्मेसी का नाम',
    about_pharmacy_name_placeholder: 'यहां फार्मेसी का नाम प्रदर्शित किया जाएगा',
    about_address: 'लाइसेंस प्राप्त परिसर का पता',
    about_address_placeholder: 'पूर्ण पता यहां प्रदर्शित किया जाएगा',
    about_description: 'फार्मेसी का विवरण',
    about_description_placeholder: 'फार्मेसी का विवरण मालिक द्वारा प्रदान किया जाएगा।',
    about_licence: 'दवा लाइसेंस जानकारी',
    about_licence_placeholder: 'लाइसेंस विवरण फार्मेसी मालिक द्वारा अपडेट किया जाएगा।',
    about_pharmacist: 'पंजीकृत फार्मासिस्ट जानकारी',
    about_pharmacist_placeholder: 'फार्मासिस्ट का नाम और योग्यता फार्मेसी मालिक द्वारा प्रदान की जाएगी।',

    // Medicine Stock
    stock_title: 'दवाओं का स्टॉक',
    stock_subtitle: 'हमारे फार्मेसी में दवाओं की उपलब्धता खोजें और जांचें।',
    stock_cta_description: 'हमारी उपलब्ध दवाओं को ब्राउज़ करें और स्टॉक स्थिति जांचें।',
    stock_label_name: 'दवा का नाम',
    stock_label_salt: 'नमक / संरचना',
    stock_label_company: 'निर्माता / कंपनी',
    stock_label_pack: 'पैक आकार',
    stock_label_status: 'उपलब्धता',
    stock_label_updated: 'अंतिम अपडेट',
    stock_search_placeholder: 'दवा का नाम, नमक या कंपनी खोजें...',
    stock_filter_all: 'सभी उपलब्धता',
    stock_filter_in_stock: 'स्टॉक में उपलब्ध',
    stock_filter_low_stock: 'कम स्टॉक',
    stock_filter_out_of_stock: 'स्टॉक से बाहर',
    stock_empty_title: 'कोई दवा नहीं मिली',
    stock_empty_desc: 'अपनी खोज या फिल्टर को समायोजित करने का प्रयास करें।',
    stock_empty_demo: 'यह एक प्लेसहोल्डर है। फार्मेसी मालिक द्वारा इन्वेंट्री आयात करने के बाद यहां वास्तविक दवा स्टॉक दिखाई देगा।',
    stock_status_in_stock: 'स्टॉक में उपलब्ध',
    stock_status_low_stock: 'कम स्टॉक',
    stock_status_out_of_stock: 'स्टॉक से बाहर',

    // Contact
    contact_title: 'संपर्क करें',
    contact_subtitle: 'लखनऊ में हमारे फार्मेसी में संपर्क करें या आएं।',
    contact_phone: 'फोन',
    contact_phone_placeholder: 'फोन नंबर यहां प्रदर्शित किया जाएगा',
    contact_email: 'ईमेल',
    contact_email_placeholder: 'ईमेल पता यहां प्रदर्शित किया जाएगा',
    contact_address: 'पता',
    contact_address_placeholder: 'पूर्ण फार्मेसी पता यहां प्रदर्शित किया जाएगा',
    contact_opening: 'खुलने का समय',
    contact_closing: 'साप्ताहिक बंदी का दिन',
    contact_closing_placeholder: 'साप्ताहिक बंदी का दिन यहां प्रदर्शित किया जाएगा',
    contact_map: 'Google मैप्स पर स्थान',
    contact_map_placeholder: 'Google मैप्स स्थान यहां प्रदर्शित किया जाएगा',

    // Footer
    footer_address: 'लखनऊ, उत्तर प्रदेश, भारत',
    footer_nav_home: 'होम',
    footer_nav_about: 'फार्मेसी के बारे में',
    footer_nav_stock: 'दवाओं का स्टॉक',
    footer_nav_contact: 'संपर्क',
    footer_copyright: '© 2026 फार्मेसी वेबसाइट। सर्वाधिकार सुरक्षित।',
  },
};

let currentLang = DEFAULT_LANG;

function getStoredLang() {
  try {
    const stored = localStorage.getItem(STORAGE_KEY);
    if (stored && translations[stored]) {
      return stored;
    }
  } catch (e) {
    // localStorage unavailable — ignore
  }
  return DEFAULT_LANG;
}

function setStoredLang(lang) {
  try {
    localStorage.setItem(STORAGE_KEY, lang);
  } catch (e) {
    // localStorage unavailable — ignore
  }
}

export function initI18n() {
  currentLang = getStoredLang();
  // Delegated click listener for all [data-lang] buttons (desktop + mobile menu).
  // Works regardless of which container the buttons are in.
  document.addEventListener('click', (e) => {
    const btn = e.target.closest('[data-lang]');
    if (!btn) return;
    const lang = btn.getAttribute('data-lang');
    if (lang && lang !== currentLang) {
      setLang(lang);
    }
  });
  applyTranslations();
  updateLangButtons();
}

export function getLang() {
  return currentLang;
}

export function setLang(lang) {
  if (!translations[lang]) return;
  currentLang = lang;
  setStoredLang(lang);
  applyTranslations();
  updateLangButtons();
  document.documentElement.lang = lang;
  document.documentElement.dir = lang === 'hi' ? 'auto' : 'ltr';
}

export function t(key) {
  const strings = translations[currentLang];
  if (strings && strings[key]) {
    return strings[key];
  }
  const fallback = translations[DEFAULT_LANG];
  return fallback && fallback[key] ? fallback[key] : key;
}

export function applyTranslations() {
  document.querySelectorAll('[data-i18n]').forEach((el) => {
    const key = el.getAttribute('data-i18n');
    const value = t(key);
    if (value === undefined) return;
    if (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA') {
      el.placeholder = value;
    } else {
      el.textContent = value;
    }
  });

  // Update title — page-specific based on current URL
  const isStockPage = window.location.pathname.includes('medicine-stock');
  document.title = isStockPage
    ? t('stock_title') + ' — Pharmacy Website'
    : t('nav_home') + ' — Pharmacy Website';

  // Update ARIA labels
  document.querySelectorAll('[data-i18n-aria]').forEach((el) => {
    const key = el.getAttribute('data-i18n-aria');
    el.setAttribute('aria-label', t(key));
  });
}

function updateLangButtons() {
  document.querySelectorAll('[data-lang]').forEach((btn) => {
    const lang = btn.getAttribute('data-lang');
    if (lang === currentLang) {
      btn.classList.add('active');
      btn.setAttribute('aria-pressed', 'true');
    } else {
      btn.classList.remove('active');
      btn.setAttribute('aria-pressed', 'false');
    }
  });
}
