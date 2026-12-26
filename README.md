# Pharmacy Website — Lucknow, Uttar Pradesh

Public pharmacy information and medicine-stock website with a private admin dashboard.
Bilingual (English / Hindi), mobile-first, static frontend. Backend is Supabase
(PostgreSQL, Authentication, Row Level Security). Hosting target: Cloudflare Pages.

No online ordering, cart, payments, or medicine delivery.

## Status

Phase 2.2 complete: multi-page frontend with dedicated Medicine Stock page.
No Supabase connection. Not connected to any external service.

## Features

Public
- Pharmacy information and drug licence details
- Registered pharmacist profile with photograph
- Searchable medicine stock list: name, salt, company, pack size, availability
  (no purchase rate or selling price displayed)
- Opening hours and contact details
- Google Maps location and directions
- QR code and printable counter poster (Phase 3/4)
- Visible last-updated date
- English / Hindi language toggle

Admin (owner and staff accounts)
- Excel/CSV stock import with preview and validation (Phase 3/4)
- Weekly stock updates (Phase 3/4)
- Stock management (Phase 3/4)
- Staff management (owner only) (Phase 3/4)

Placeholders only
- All pharmacy, drug licence and pharmacist information remains a placeholder until
  supplied by the client. Nothing is fabricated.

## Technology stack

- Vite, Vanilla JavaScript, HTML5, CSS3 — no React, Next.js or unnecessary frameworks
- Supabase — PostgreSQL database, Authentication, Row Level Security (Phase 3/4)
- Cloudflare Pages — static hosting
- All tools free-tier and commercially usable

See docs/decisions.md for alternatives considered and trade-offs.

## Prerequisites

- Node.js (Vite dev server and build)
- A Supabase project on the free tier (for Phase 3/4; this repository creates no accounts)
- A Cloudflare Pages account (free tier; for deployment)

## Local setup

1. Install dependencies:
   ```
   npm install
   ```
2. Start the development server:
   ```
   npm run dev
   ```
   Open http://localhost:5173 in your browser.
3. Create a production build:
   ```
   npm run build
   ```
   Output goes to `dist/` with both `index.html` and `medicine-stock.html`.
4. Preview the production build locally:
   ```
   npm run preview
   ```

## Page structure

- `index.html` — Homepage: Hero, About Pharmacy, Contact, Footer. Medicine Stock CTA
  links to the stock page.
- `medicine-stock.html` — Medicine Stock page: heading, search, availability filter,
  medicine cards, empty state. Demo data only, clearly labelled.

Both pages share the same header, navigation, footer, CSS, and JavaScript modules.

## Frontend folder structure

```
pharmacy-website/
├── index.html            # Homepage (single-page sections + stock CTA)
├── medicine-stock.html   # Medicine Stock page (search, filter, cards)
├── vite.config.js        # Vite configuration with two HTML entry points
├── package.json          # Dependencies and scripts
├── public/               # Static assets (Vite public directory)
├── src/
│   ├── css/
│   │   ├── design-tokens.css   # CSS design tokens (colors, spacing, typography)
│   │   ├── style.css           # Base reset, typography, utilities
│   │   └── components.css      # Component styles (nav, hero, cards, etc.)
│   ├── js/
│   │   ├── main.js             # Application entry point (shared by both pages)
│   │   └── modules/
│   │       ├── i18n.js         # Bilingual translation system (English / Hindi)
│   │       ├── nav.js          # Navigation and hamburger menu
│   │       └── stock.js        # Medicine stock rendering, search, filter
│   └── assets/                 # Images, fonts, icons (source assets)
├── supabase/
│   └── migrations/
│       └── 001_initial_schema.sql
├── tests/
└── docs/
    ├── architecture.md
    ├── decisions.md
    ├── frontend.md
    ├── owner-stock-update-guide.md
    └── compliance-checklist.md
```

## Navigation behavior

| From | Link | Destination |
|---|---|---|
| index.html | Home | `/` (homepage) |
| index.html | About Pharmacy | `#about` (scroll on homepage) |
| index.html | Medicine Stock | `medicine-stock.html` |
| index.html | Contact | `#contact` (scroll on homepage) |
| medicine-stock.html | Home | `index.html` |
| medicine-stock.html | About Pharmacy | `index.html#about` |
| medicine-stock.html | Medicine Stock | `#stock` (scroll on stock page) |
| medicine-stock.html | Contact | `index.html#contact` |

## Bilingual translation system

- Translations are stored in `src/js/modules/i18n.js` as a centralized dictionary.
- Supported languages: English (`en`) and Hindi (`hi`).
- All user-facing HTML elements use `data-i18n` attributes; the system swaps text
  when the language changes.
- Language selection is persisted in `localStorage` under `pharmacy-website-lang`
  and survives navigation between pages and page refreshes.
- The `<html>` `lang` attribute updates with the selected language.
- No automatic browser translation is used.

## Placeholders pending owner-supplied information

The following remain placeholders and must be replaced by the pharmacy owner:

- Pharmacy name, address, phone, email
- Drug licence number, issuing authority, validity dates
- Registered pharmacist name, registration number, photograph, qualification
- Opening hours and weekly closing day
- Google Maps place ID / location
- Real medicine stock (imported via Excel/CSV in Phase 3/4)
- WhatsApp Business number and social media URLs (if used)

## Environment variables

See `.env.example`. Only placeholder variable names; no real credentials.
Supabase integration (URL, anon key) is configured in Phase 3/4.

## Security warnings

- Never commit `.env` or any file containing real keys or passwords.
- Never hardcode the Supabase service-role key in frontend code.
- No purchase-rate or selling-price fields are displayed anywhere.
- No online ordering, cart, payments, or medicine delivery.
- Do not claim legal compliance (e.g. UP FSDA order) until verified — see
  docs/compliance-checklist.md.
