# Frontend Documentation — Pharmacy Website

## 1. Page Structure

The website has exactly two public pages:

| Page | File | Purpose |
|---|---|---|
| Homepage | `index.html` | Hero, About Pharmacy, Contact, Footer, Medicine Stock CTA |
| Medicine Stock | `medicine-stock.html` | Medicine search, availability filter, medicine cards, empty state |

Both pages share the same header, navigation, footer, CSS design tokens, and
JavaScript modules. No routing framework is used — Vite treats each HTML file
as a separate entry point.

### Homepage sections

| Section | ID | Purpose |
|---|---|---|
| Navigation | `#site-header` | Sticky header with brand, nav links, language switcher, hamburger menu |
| Hero / Homepage | `#hero` | Pharmacy name placeholder, introduction, location, primary/secondary CTAs |
| About Pharmacy | `#about` | Pharmacy details, drug licence, pharmacist information placeholders |
| Medicine Stock CTA | `#stock-cta` | Promotional section with "View Medicine Stock" button linking to stock page |
| Contact | `#contact` | Phone, email, address, opening hours, Google Maps placeholder |
| Footer | `site-footer` | Brand, contact, quick links, copyright |

### Medicine Stock page sections

| Section | ID | Purpose |
|---|---|---|
| Navigation | `#site-header` | Same header as homepage |
| Medicine Stock | `#stock` | Page heading, search input, availability filter, medicine cards, empty state |
| Footer | `site-footer` | Same footer as homepage |

Navigation links between pages use full URLs (`index.html`, `medicine-stock.html`).
Anchor links (`#about`, `#contact`, `#stock`) are used for same-page scrolling and
cross-page anchor navigation (e.g. `index.html#about` from the stock page).

## 2. CSS Design System

### Design tokens (`src/css/design-tokens.css`)

CSS custom properties define:

- **Colors**: primary pharmacy green (`#1b7f4a`), accent blue (`#2a7fbb`),
  neutrals for background, text, borders
- **Typography**: system font stack with Devanagari fallback for Hindi,
  fluid heading sizes using `clamp()`
- **Spacing**: `--space-1` through `--space-12` (0.25rem to 3rem)
- **Borders & radius**: 1px border, 8px default radius
- **Shadows**: subtle elevations for cards and header
- **Transitions**: fast (150ms) and base (250ms)

### Base styles (`src/css/style.css`)

Reset, typography, utilities (`.container`, `.section`, `.btn`, `.badge`,
`.placeholder-text`, `.img-placeholder`, focus-visible styles,
`prefers-reduced-motion` support), skip-to-content link.

### Component styles (`src/css/components.css`)

Styles for navigation (desktop + mobile hamburger), hero, about grids,
stock cards/grid, contact info/table/map placeholder, footer, plus
`@media (max-width: 768px)` mobile overrides.

### Design principles

- White / very light background (`#ffffff`, `#f7faf8`)
- Subtle green/blue accents — no gradients, no glassmorphism
- Clean, medical/professional visual identity
- Touch-friendly buttons (min 44px touch target)
- Sufficient color contrast

## 3. Translation Architecture

### File: `src/js/modules/i18n.js`

- Centralized translation dictionary with `en` (English) and `hi` (Hindi) keys
- Default language: `en`, stored in `localStorage` under `pharmacy-website-lang`
- Language persists across page navigation and page refreshes (same origin)
- All user-facing HTML elements use `data-i18n` attribute with a translation key
- `<input>`/`<textarea>` elements use `data-i18n` for placeholder text
- ARIA labels use `data-i18n-aria` attribute
- `<html>` `lang` attribute updates on language change (`dir` set to `auto` for Hindi)
- No automatic browser translation used

### Usage in HTML

```html
<h2 data-i18n="about_title">About Pharmacy</h2>
<button data-i18n="nav_stock">Medicine Stock</button>
<input data-i18n="stock_search_placeholder" placeholder="..." />
```

### Language switcher

Buttons with `data-lang="en"` or `data-lang="hi"` in the navigation call
`setLang(lang)` which re-applies all translations and updates active button
states. Persisted via `localStorage`, so language survives page navigation.

## 4. Responsive Behavior

### Breakpoints (design tokens)

| Viewport | Width | Target |
|---|---|---|
| Mobile | 320–430px | Single column, hamburger menu |
| Tablet | 768px | Two-column grids where appropriate |
| Laptop | 1024px | Full desktop layout |
| Desktop | 1440px | Max-width constrained layout |

### Navigation

- Desktop: horizontal nav list with language switcher
- Mobile (< ~768px): hamburger menu opens full-height overlay drawer,
  body scroll disabled, escape key closes, menu closes on nav link click

### Layouts

- Hero: 2 columns desktop, 1 column mobile
- About: 2 columns desktop, 1 column mobile
- Contact: 2 columns desktop, 1 column mobile
- Medicine stock: CSS Grid `auto-fill` with `minmax(280px, 1fr)` cards —
  columns adapt to available width; single column on mobile
- Footer: 3 columns desktop, stacks on mobile

### Verified viewports

320px, 360px, 375px, 390px, 430px (mobile), 768px (tablet), 1024px (laptop), 1440px (desktop).
No horizontal overflow at any tested breakpoint.

## 5. Medicine Stock — Frontend Only (Phase 2.2)

### File: `src/js/modules/stock.js`

- Demo data in `DEMO_STOCK` constant — **clearly labelled as placeholder, not real inventory**
- Search: filters by medicine name, salt, or company (case-insensitive)
- Filter: availability status (all / in_stock / low_stock / out_of_stock)
- Empty state: shown when no results match, with placeholder demo message
- Status badges: color-coded (green / amber / red)
- `updated_by` and "last updated" fields shown as placeholders (`—`)

### Connection to Supabase (Phase 3/4)

In Phase 3/4, the frontend will:

1. Initialize Supabase client with `SUPABASE_URL` and `SUPABASE_ANON_KEY`
2. Fetch medicines from `public_info.medicines` table (RLS allows anonymous SELECT)
3. Replace `DEMO_STOCK` with live data from the database
4. Display `last_stocked_at` / `updated_at` as the "last updated" date
5. Search and filter will be applied client-side on the fetched dataset
6. No purchase-rate or selling-price fields will ever be displayed
7. No cart, ordering, payment, or delivery functionality

## 6. Accessibility

- Semantic HTML5 (`<header>`, `<nav>`, `<main>`, `<section>`, `<footer>`)
- Skip-to-content link for keyboard users
- Visible focus states (`:focus-visible` with 3px outline)
- Proper heading hierarchy (h1 → h2 → h3)
- ARIA labels on language switcher buttons (`aria-pressed`)
- Mobile menu uses `role="dialog"`, `aria-modal`, `aria-hidden`
- Hamburger button uses `aria-expanded`, `aria-controls`
- All images have `role="img"` and `aria-label`
- Form inputs have associated labels via `aria-label`
- `prefers-reduced-motion` respected
- `<html>` `lang` attribute set correctly per language

## 7. What is NOT in Phase 2.2

- No Supabase connection, authentication, or database queries
- No admin dashboard, login/signup, or owner/staff roles
- No Excel/CSV uploads, QR code generation, or deployment
- No real medicine inventory — demo data only, clearly labelled
- No invented pharmacy details (name, address, phone, licence, pharmacist)

