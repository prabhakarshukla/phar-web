# Owner Stock Update Guide

Simple instructions for pharmacy owners (non-technical). Keep this guide at the counter.

## 1. What this does

Updates the medicine stock list shown on the public pharmacy website. Each update
records what is in stock, low stock, or out of stock, plus batch and expiry details for
your internal reference. Customers never see purchase rates or selling prices.

Updates are expected weekly. The website shows a "last updated" date so customers know
how current the stock list is.

## 2. Excel/CSV file expectations

Prepare one file (`.xlsx` or `.csv`) with these columns:

| Column | Required | Example | Notes |
|---|---|---|---|
| medicine name | Yes | Paracetamol | |
| salt | Yes | Paracetamol | |
| company | Yes | Cipla Ltd | |
| pack size | Yes | 10 tablets | e.g. "10 tablets", "500 ml" |
| stock status | Yes | in_stock | Use exactly: in_stock, low_stock, or out_of_stock |
| quantity on hand | No | 24 | Whole number, 0 or more |
| batch number | No | BATCH-2026-01 | Internal reference only |
| expiry date | No | 2027-06-30 | Format YYYY-MM-DD |

Rules:
- One row per medicine + pack size combination.
- Do not change column headings between uploads.
- Do not include prices or purchase rates.
- Save as `.csv` (UTF-8) or `.xlsx`.

## 3. Weekly update process

1. Sign in to the admin dashboard with your owner/staff account.
2. Go to Stock Import.
3. Upload your Excel/CSV file.
4. Review the preview: the system shows how many rows will be imported and flags any
   errors before anything is saved.
5. Fix flagged rows in your file and re-upload, or confirm to import.
6. After import, check "Import history" for status: Completed, Failed or Partial.
7. Visit the public website and confirm the "last updated" date and stock statuses look
   right.

## 4. Common import errors

| Error | Cause | Fix |
|---|---|---|
| Missing required column | medicine name, salt, company, pack size or stock status missing | Add the column with the exact heading |
| Invalid stock status | Value is not in_stock, low_stock, or out_of_stock | Correct spelling; use lowercase exactly as listed |
| Negative quantity | Quantity below zero | Enter 0 or a positive whole number |
| Bad expiry date | Date not in YYYY-MM-DD format | Rewrite as YYYY-MM-DD |
| Duplicate row | Same medicine name, salt, company and pack size already present | Remove the duplicate from the file |
| File too large / wrong type | Not .xlsx or .csv, or too many rows | Save as CSV and retry |

## 5. How to verify a successful update

- Import history shows status "Completed" and "rows imported" matches your file.
- Public website medicine list shows the updated stock statuses.
- "Last updated" date on the public site reflects today's date.
- If anything looks wrong, re-upload a corrected file; imports are additive and do not
  delete existing stock.

## 6. Help

Contact your developer or the admin panel support contact if imports repeatedly fail.
Do not edit the database directly.
