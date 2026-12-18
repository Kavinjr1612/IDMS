# IDMS System & Sync Architecture Map

## 1. High-Level System Topology (₹0 Free-Tier Stack)

```mermaid
flowchart LR
    subgraph Field["Field Salesman (Android App)"]
        UI_M["Flutter UI Shells (Stitch-ready)"]
        DRIFT["SQLite / Drift Local DB"]
        SYNC["Pull & Push Sync Engine"]
        UI_M <--> DRIFT
        DRIFT <--> SYNC
    end

    subgraph Cloud["Supabase Free Tier (PostgreSQL + Auth + RLS)"]
        AUTH["Supabase Auth (JWT + Role Claims)"]
        RLS["Row-Level Security (owner / billing_clerk / salesman)"]
        DB[("PostgreSQL Core Tables & Views")]
        RPC["Transactional RPCs (FEFO, GST Invoice, Sync)"]
        AUTH --> RLS --> DB
        RPC --> DB
    end

    subgraph Office["Office Billing Desk & Owner (Vercel Hobby)"]
        UI_W["Next.js App Router (Stitch-ready)"]
        SVC["Web Admin Service Layer"]
        UI_W <--> SVC
    end

    SYNC <-->|"HTTPS / PostgREST + RPC (Morning Pull & Push Sync)"| AUTH
    SVC <-->|"HTTPS / PostgREST + RPC (Real-time Online)"| AUTH
```

---

## 2. Core Data & Sync Flows

### A. Morning Pull Sync (Android App: Online → Local SQLite)
1. Salesman logs in via Supabase Auth (`salesman` role).
2. App calls Supabase RPC / filtered RLS queries to pull ONLY:
   - Assigned **Beats** (`beat_assignments` / `beats` where `salesman_id = auth.uid()`)
   - **Retailers** on those Beats (including running outstanding balance, `credit_limit`, `credit_days`, `gstin`)
   - Active **Brands** & **Products** (only selling fields: `id`, `name`, `hsn_code`, `gst_percent`, `mrp`, `selling_rate`, `primary_uom`, `secondary_uom`, `conversion_factor`, `track_expiry` — **never** `purchase_rate`)
   - Aggregated **Available Stock** per product (sum of positive batch balances)
3. Local Drift tables are updated transactionally inside SQLite; salesman can now go offline for the entire Beat.

### B. Offline Field Mode (Android App: Zero Internet)
- **Order Booking:** Salesman selects Retailer → adds Products (by Case or Piece, optional free qty / item discount) → saved locally in `local_orders` & `local_order_items` with:
  - Client-generated UUID (`client_tx_id`)
  - `sync_status = 'PENDING_SYNC'`
  - *Constraint:* App never generates GST invoice numbers or deducts FEFO batches.
- **Payment Collection:** Salesman records Cash / UPI / Cheque / Bank collection against a Retailer (with optional bill reference) → saved in `local_payments` with `client_tx_id` and `sync_status = 'PENDING_SYNC'`.
- **Soft Credit Warnings:** Evaluated locally using cached Retailer `credit_limit`, `credit_days`, and cached outstanding balance.

### C. Push Sync (Android App: Local SQLite → Supabase)
1. When connectivity returns (or user taps Sync Now), `SyncEngine` reads all `PENDING_SYNC` records ordered chronologically.
2. App invokes idempotent PostgreSQL RPCs (`sync_sales_orders`, `sync_payments`) passing `client_tx_id`.
3. PostgreSQL enforces `UNIQUE (client_tx_id)`:
   - If new → inserts into `sales_orders` (status = `SUBMITTED`) or `payments` (status = `PENDING_VERIFICATION` / `RECORDED`) and returns `SYNCED`.
   - If duplicate retry → returns existing server ID without creating duplicates.
4. App marks local rows `SYNCED` with `server_id` and `synced_at`.

### D. Office Billing & FEFO GST Invoicing (Web Admin: Online Only)
1. **Stock Inward:** `owner` or `billing_clerk` records supplier purchase inward by `batch_no` and `expiry_date` → creates/updates `stock_batches` and appends an `INWARD` row to immutable `stock_ledger`.
2. **Order Conversion / Direct Billing:**
   - Billing clerk opens synced `sales_orders` (or creates a direct bill) and clicks **Generate GST Invoice**.
   - PostgreSQL RPC `create_gst_invoice(...)` runs inside a **serializable/locked transaction**:
     1. **Sequential FY Invoice Numbering:** Atomically increments per-financial-year counter (`invoice_sequences`), formatting max 16 chars (e.g., `INV/26-27/0001`).
     2. **FEFO Stock Deduction:** Queries `stock_batches` for each product ordered by `expiry_date ASC NULLS LAST, created_at ASC` (`FOR UPDATE`), deducts billed + free quantities across earliest-expiring batches, and appends `SALE` rows to `stock_ledger`.
     3. **GST Auto-Split:** Compares Distributor State Code (from `company_settings.gstin` first 2 digits) vs Retailer State Code (from `retailers.gstin` or `retailers.state_code`):
        - Same state → splits GST equally into `cgst_amount` + `sgst_amount`
        - Different state → assigns full tax to `igst_amount`
        - Handles B2B (with GSTIN) and B2C (unregistered) automatically.
     4. **Ledger Update:** Links `sales_order` → `CONVERTED_TO_INVOICE`, updates retailer balance view, and evaluates credit terms.

---

## 3. Role-Based Access Control (RBAC Matrix via Supabase RLS)

| Capability / Data | `owner` | `billing_clerk` | `salesman` |
| :--- | :---: | :---: | :---: |
| Masters CRUD (Brands, Products, Beats, Retailers) | Full | Read + Limited Edit (no purchase rate) | Read Assigned Beats & Catalog only |
| View `purchase_rate` & Profit Margins | Yes | **Blocked** (RLS/View) | **Blocked** (RLS/View) |
| Stock Inward & `stock_ledger` | Full | Inward + View | Available Qty summary only |
| Book Field Orders & Offline Collections | Yes | Yes | Assigned Beats only |
| Generate Sequential GST Invoices (FEFO) | Yes | Yes | **No** (Orders only) |
| Payment Entry & Bill Allocation | Yes | Yes | Collection entry only |
| GSTR-1 / HSN Summary Exports | Yes | Yes | **No** |
| Full JSON / CSV Backup Export | Yes | **No** | **No** |

---

## 4. Database Entity Map (Preview for Phase 2)

```mermaid
erDiagram
    PROFILES ||--o{ BEATS : "assigned_to (salesman)"
    BEATS ||--o{ RETAILERS : contains
    BRANDS ||--o{ PRODUCTS : owns
    PRODUCTS ||--o{ STOCK_BATCHES : tracked_in
    STOCK_BATCHES ||--o{ STOCK_LEDGER : audited_by
    RETAILERS ||--o{ SALES_ORDERS : places
    SALES_ORDERS ||--o{ SALES_ORDER_ITEMS : has
    SALES_ORDERS ||--o| INVOICES : converts_to
    RETAILERS ||--o{ INVOICES : billed_to
    INVOICES ||--o{ INVOICE_ITEMS : contains
    RETAILERS ||--o{ PAYMENTS : pays
    PAYMENTS ||--o{ PAYMENT_ALLOCATIONS : settles
    INVOICES ||--o{ PAYMENT_ALLOCATIONS : settled_by
```
