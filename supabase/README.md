# IDMS Supabase Backend

Contains all PostgreSQL schema definitions, database functions, triggers, Row-Level Security (RLS) policies, and optional seed templates.

## Directory Layout

- `migrations/` — Ordered SQL migrations applied to PostgreSQL (Phase 2).
  - `0001_schema.sql` — Core tables: profiles, company_settings, brands, products, stock_batches, stock_ledger, beats, retailers, sales_orders, sales_order_items, invoices, invoice_items, payments, payment_allocations.
  - `0002_functions_fefo_gst.sql` — FEFO batch stock deduction, sequential FY invoice numbering, CGST/SGST vs IGST splitting, GSTR-1 / HSN summary views/RPCs, and idempotent mobile push sync RPCs.
  - `0003_rls_policies.sql` — Role-based access control (`owner`, `billing_clerk`, `salesman`) including column-level/view protection for purchase rates and profit margins.
- `seed/` — Optional sample/bootstrap SQL for local testing (no hardcoded business masters in app code).
- `functions/` — Reserved for Edge Functions if needed later (V1 uses PostgreSQL RPCs directly to stay within ₹0 limits).
