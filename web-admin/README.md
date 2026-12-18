# IDMS Web Admin (Office Billing Desk & Owner Dashboard)

Next.js (App Router) + TypeScript + Tailwind CSS frontend hosted on Vercel Free Tier, communicating directly with Supabase PostgreSQL & Auth.

## Planned Structure (`src/`)

- `app/` — App Router pages (Phase 4 minimal unstyled shells for Stitch UI integration)
  - `(auth)/login/` — Staff login (`owner`, `billing_clerk`)
  - `(dashboard)/` — Role-aware overview
  - `masters/` — Dynamic Brands, Products (HSN/GST/2-level UOM), Beats, Retailers
  - `inventory/` — Stock inward by batch/expiry & immutable `stock_ledger` viewer
  - `orders/` — Synced field orders from salesmen ready for conversion
  - `billing/` — Sequential GST invoicing (FEFO deduction, CGST+SGST / IGST, free qty)
  - `collections/` — Bill-by-bill payment allocation & credit limit/days alerts
  - `reports/` — GSTR-1 & HSN summary CSV/JSON exports, profit reports (`owner` only)
  - `backup/` — Full JSON/CSV backup export (`owner` only)
- `lib/supabase/` — Browser, Server, and Middleware Supabase clients (Phase 3)
- `services/` — Domain service modules calling Supabase tables & RPCs (Phase 3)
- `types/` — Shared TypeScript interfaces matching PostgreSQL schema (Phase 3)
- `components/` — Minimal unstyled UI shells for Stitch replacement (Phase 4)
