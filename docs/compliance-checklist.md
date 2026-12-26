# Compliance Checklist

Purpose: track regulatory items for the Lucknow, Uttar Pradesh pharmacy website. Nothing
here is claimed as verified legal compliance until checked against original sources.

## Item 1 — UP FSDA order dated 1 October 2026 (reported effective 1 November 2026)

Status: PENDING VERIFICATION

The client referred to an Uttar Pradesh Food Safety and Drug Administration (FSDA)
order reportedly dated 1 October 2026 and effective 1 November 2026. The original
circular has not been seen.

Actions before production:
- Obtain the official UP FSDA circular/order document.
- Verify the order date, effective date, and applicability to independent retail
  pharmacies in Lucknow, UP.
- Verify which website disclosures it mandates (e.g. drug licence display, registered
  pharmacist details, medicine stock display).
- Update this checklist and the site once verified.

Source to verify: official UP FSDA website / government gazette (URL to be filled in
once located).

## Item 2 — Purchase-rate disclosure

Status: FLAGGED FOR DRUG INSPECTOR CONFIRMATION

Open question: whether medicine purchase rates must be disclosed publicly (website or
counter poster) under the reported UP FSDA order or any other applicable rule.

Decision taken: no purchase-rate or selling-price field exists anywhere in the proposed
database schema (`supabase/migrations/001_initial_schema.sql`), and none is displayed
publicly, pending confirmation from the relevant Drug Inspector.

Action: ask the assigned Drug Inspector before production; add fields and UI only if
directed.

## Item 3 — Information awaiting client documents

All real values below remain placeholders until supplied by the client. Nothing is
fabricated:

- Pharmacy name, address, city, pincode
- Phone number and email
- Opening hours
- Google Maps place ID / location
- Drug licence number, issuing authority, validity dates
- Licence document scans (staff-only)
- Registered pharmacist name, registration number, photograph, qualification
- Pharmacist contact details (staff-only)
- Real medicine stock list (items supplied by the client; quantity not pre-determined) and prices policy confirmation
- Owner and staff names for admin accounts
- WhatsApp Business number (if used on site)
- Social media URLs (if used on site)

## Item 4 — Features required before production

- [ ] Client-supplied pharmacy, licence and pharmacist details entered
- [ ] Real medicine stock imported via Excel/CSV with preview and validation
- [ ] Owner and staff admin accounts created (first owner promoted manually via SQL)
- [ ] RLS policies enabled and reviewed on every exposed table
- [ ] Public "last updated" date verified working
- [ ] UP FSDA order verified against official circular (Item 1)
- [ ] Purchase-rate disclosure confirmed or ruled out with Drug Inspector (Item 2)
- [ ] QR code and printable counter poster generated
- [ ] Google Maps location and directions verified
- [ ] English/Hindi translations reviewed by a fluent speaker
- [ ] Mobile-responsive check completed
- [ ] .env with real Supabase URL/anon key configured on Cloudflare Pages
- [ ] SUPABASE_SERVICE_ROLE_KEY confirmed absent from frontend env

## Notes

- Do not claim legal compliance in marketing or on the site until Items 1 and 2 are
  verified.
- Supabase free project pauses after one week of inactivity (2 active project limit);
  plan reactivation if the site is unattended.
- Cloudflare Pages free plan: up to 20,000 files per site (official doc); builds and
  custom-domain counts are account-wide limits (third-party figures pending
  verification).
