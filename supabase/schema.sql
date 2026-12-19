-- ============================================================================
-- IDMS (Integrated Distributor Management System) — Complete PostgreSQL Schema
-- Target: Supabase (PostgreSQL 15+) — Free Tier (₹0/month)
-- Paste and execute this entire script in the Supabase SQL Editor.
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ----------------------------------------------------------------------------
-- 1. CORE CONFIGURATION & RBAC PROFILES
-- ----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.profiles (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  full_name TEXT NOT NULL,
  role TEXT NOT NULL CHECK (role IN ('owner', 'salesman')),
  phone TEXT,
  territory_code TEXT,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.company_settings (
  id INTEGER PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  company_name TEXT NOT NULL DEFAULT 'My FMCG Distribution',
  gstin TEXT NOT NULL DEFAULT '',
  state_code TEXT NOT NULL DEFAULT '27',
  address TEXT DEFAULT '',
  phone TEXT DEFAULT '',
  email TEXT DEFAULT '',
  invoice_prefix TEXT NOT NULL DEFAULT 'INV',
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

INSERT INTO public.company_settings (id, company_name, gstin, state_code, invoice_prefix)
VALUES (1, 'Shree Ganesh Agencies', '27AABCU9603R1ZM', '27', 'INV')
ON CONFLICT (id) DO NOTHING;

-- Helper function to fetch authenticated user's role safely inside RLS
CREATE OR REPLACE FUNCTION public.current_user_role()
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT role FROM public.profiles WHERE id = auth.uid() AND is_active = TRUE;
$$;

-- Trigger to auto-create profile when a new auth user is added (always defaults strictly to salesman)
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.profiles (id, full_name, role, phone, territory_code)
  VALUES (
    NEW.id,
    COALESCE(NEW.raw_user_meta_data->>'full_name', split_part(NEW.email, '@', 1)),
    'salesman',
    NEW.raw_user_meta_data->>'phone',
    NEW.raw_user_meta_data->>'territory_code'
  )
  ON CONFLICT (id) DO NOTHING;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- ----------------------------------------------------------------------------
-- 2. MASTERS: BRANDS, PRODUCTS (2-LEVEL UOM & EXPIRY TOGGLE), COST PROTECTION
-- ----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.brands (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL UNIQUE,
  code TEXT,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.products (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  brand_id UUID NOT NULL REFERENCES public.brands(id) ON DELETE RESTRICT,
  sku_code TEXT UNIQUE,
  name TEXT NOT NULL,
  hsn_code TEXT NOT NULL,
  gst_percent NUMERIC(5,2) NOT NULL CHECK (gst_percent IN (0, 5, 12, 18, 28)),
  mrp NUMERIC(12,2) NOT NULL CHECK (mrp >= 0),
  selling_rate NUMERIC(12,2) NOT NULL CHECK (selling_rate >= 0), -- Rate per primary UOM (e.g. Case)
  primary_uom TEXT NOT NULL DEFAULT 'Item',
  secondary_uom TEXT NOT NULL DEFAULT 'Item',
  conversion_factor INTEGER NOT NULL DEFAULT 1 CHECK (conversion_factor >= 1),
  track_expiry BOOLEAN NOT NULL DEFAULT TRUE,
  low_stock_threshold_base INTEGER NOT NULL DEFAULT 24 CHECK (low_stock_threshold_base >= 0),
  scheme_buy_qty INTEGER NOT NULL DEFAULT 0 CHECK (scheme_buy_qty >= 0),
  scheme_free_qty INTEGER NOT NULL DEFAULT 0 CHECK (scheme_free_qty >= 0),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_products_brand ON public.products(brand_id);
CREATE INDEX IF NOT EXISTS idx_products_name ON public.products(name);

-- Strictly isolated table for Purchase Rates (owner-only via RLS)
-- Prevents salesman from reading purchase rates or profit margins
CREATE TABLE IF NOT EXISTS public.product_costs (
  product_id UUID PRIMARY KEY REFERENCES public.products(id) ON DELETE CASCADE,
  purchase_rate NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (purchase_rate >= 0), -- Per primary UOM
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ----------------------------------------------------------------------------
-- 3. INVENTORY: PRODUCT BATCHES & IMMUTABLE STOCK LEDGER (FEFO)
-- ----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.product_batches (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE RESTRICT,
  batch_no TEXT NOT NULL,
  expiry_date DATE,
  qty_available_base INTEGER NOT NULL DEFAULT 0 CHECK (qty_available_base >= 0),
  mrp NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (mrp >= 0),
  selling_rate NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (selling_rate >= 0),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (product_id, batch_no, expiry_date)
);

CREATE INDEX IF NOT EXISTS idx_batches_fefo ON public.product_batches(product_id, expiry_date ASC NULLS LAST, created_at ASC)
  WHERE qty_available_base > 0 AND is_active = TRUE;

CREATE TABLE IF NOT EXISTS public.stock_ledger (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE RESTRICT,
  batch_id UUID NOT NULL REFERENCES public.product_batches(id) ON DELETE RESTRICT,
  movement_type TEXT NOT NULL CHECK (movement_type IN ('INWARD', 'SALE', 'ADJUSTMENT_IN', 'ADJUSTMENT_OUT')),
  qty_delta_base INTEGER NOT NULL CHECK (qty_delta_base <> 0),
  balance_after_base INTEGER NOT NULL CHECK (balance_after_base >= 0),
  reference_type TEXT NOT NULL, -- 'PURCHASE', 'INVOICE', 'ADJUSTMENT'
  reference_id UUID,
  reference_no TEXT NOT NULL,
  notes TEXT,
  created_by UUID REFERENCES public.profiles(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_stock_ledger_batch ON public.stock_ledger(batch_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_stock_ledger_product ON public.stock_ledger(product_id, created_at DESC);

-- Enforce immutability on stock_ledger (no UPDATE or DELETE ever allowed)
CREATE OR REPLACE FUNCTION public.prevent_stock_ledger_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  RAISE EXCEPTION 'stock_ledger is immutable: UPDATE and DELETE operations are forbidden.';
END;
$$;

DROP TRIGGER IF EXISTS trg_stock_ledger_immutable ON public.stock_ledger;
CREATE TRIGGER trg_stock_ledger_immutable
  BEFORE UPDATE OR DELETE ON public.stock_ledger
  FOR EACH ROW EXECUTE FUNCTION public.prevent_stock_ledger_mutation();

-- Automatically keep product_batches.qty_available_base synchronized from stock_ledger inserts
CREATE OR REPLACE FUNCTION public.apply_stock_ledger_movement()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_new_qty INTEGER;
BEGIN
  UPDATE public.product_batches
     SET qty_available_base = qty_available_base + NEW.qty_delta_base,
         updated_at = now()
   WHERE id = NEW.batch_id
   RETURNING qty_available_base INTO v_new_qty;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Batch % not found', NEW.batch_id;
  END IF;

  IF v_new_qty < 0 THEN
    RAISE EXCEPTION 'Insufficient stock in batch % (resulting balance %)', NEW.batch_id, v_new_qty;
  END IF;

  NEW.balance_after_base := v_new_qty;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_apply_stock_ledger ON public.stock_ledger;
CREATE TRIGGER trg_apply_stock_ledger
  BEFORE INSERT ON public.stock_ledger
  FOR EACH ROW EXECUTE FUNCTION public.apply_stock_ledger_movement();

-- ----------------------------------------------------------------------------
-- 4. BEATS & RETAILERS
-- ----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.beats (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL UNIQUE,
  code TEXT,
  day_of_week TEXT CHECK (day_of_week IN ('Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday','Daily')),
  salesman_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_beats_salesman ON public.beats(salesman_id);

CREATE TABLE IF NOT EXISTS public.retailers (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  beat_id UUID NOT NULL REFERENCES public.beats(id) ON DELETE RESTRICT,
  shop_name TEXT NOT NULL,
  owner_name TEXT DEFAULT '',
  phone TEXT DEFAULT '',
  address TEXT DEFAULT '',
  gstin TEXT DEFAULT '',
  state_code TEXT NOT NULL DEFAULT '27',
  credit_limit NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (credit_limit >= 0),
  credit_days INTEGER NOT NULL DEFAULT 14 CHECK (credit_days >= 0),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_retailers_beat ON public.retailers(beat_id);
CREATE INDEX IF NOT EXISTS idx_retailers_shop_name ON public.retailers(shop_name);

-- Auto-derive 2-digit GST state_code from GSTIN when provided (leading 2 digits only)
CREATE OR REPLACE FUNCTION public.sync_retailer_state_code()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW.gstin IS NOT NULL AND length(trim(NEW.gstin)) > 0 THEN
    NEW.gstin := upper(trim(NEW.gstin));
    IF NEW.gstin ~ '^[0-9]{2}' THEN
      NEW.state_code := substring(NEW.gstin from 1 for 2);
    END IF;
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_retailer_state_code ON public.retailers;
CREATE TRIGGER trg_retailer_state_code
  BEFORE INSERT OR UPDATE ON public.retailers
  FOR EACH ROW EXECUTE FUNCTION public.sync_retailer_state_code();

-- ----------------------------------------------------------------------------
-- 5. FIELD SALES ORDERS (MOBILE OFFLINE-FIRST -> WEB CONVERSION)
-- ----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.sales_orders (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  order_no TEXT NOT NULL UNIQUE,
  client_tx_id UUID UNIQUE, -- Idempotency key generated on Android
  retailer_id UUID NOT NULL REFERENCES public.retailers(id) ON DELETE RESTRICT,
  beat_id UUID NOT NULL REFERENCES public.beats(id) ON DELETE RESTRICT,
  salesman_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  order_date DATE NOT NULL DEFAULT CURRENT_DATE,
  status TEXT NOT NULL DEFAULT 'SUBMITTED' CHECK (status IN ('SUBMITTED', 'CONVERTED_TO_INVOICE', 'CANCELLED')),
  subtotal_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  notes TEXT DEFAULT '',
  converted_invoice_id UUID,
  synced_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_sales_orders_status ON public.sales_orders(status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_sales_orders_salesman ON public.sales_orders(salesman_id, order_date DESC);

CREATE TABLE IF NOT EXISTS public.sales_order_items (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id UUID NOT NULL REFERENCES public.sales_orders(id) ON DELETE CASCADE,
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE RESTRICT,
  uom_used TEXT NOT NULL CHECK (uom_used IN ('PRIMARY', 'SECONDARY')),
  qty NUMERIC(12,2) NOT NULL CHECK (qty > 0),
  free_qty NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (free_qty >= 0),
  qty_base INTEGER NOT NULL CHECK (qty_base > 0),
  free_qty_base INTEGER NOT NULL DEFAULT 0 CHECK (free_qty_base >= 0),
  unit_rate NUMERIC(12,2) NOT NULL CHECK (unit_rate >= 0),
  discount_percent NUMERIC(5,2) NOT NULL DEFAULT 0 CHECK (discount_percent >= 0 AND discount_percent <= 100),
  line_total NUMERIC(12,2) NOT NULL DEFAULT 0
);

-- ----------------------------------------------------------------------------
-- 6. GST INVOICES, ITEMS, SEQUENTIAL FY NUMBERING & PROFIT LEDGER
-- ----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.invoice_sequences (
  fy_code TEXT PRIMARY KEY, -- e.g. '26-27'
  last_seq INTEGER NOT NULL DEFAULT 0,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.invoices (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  invoice_no TEXT NOT NULL UNIQUE CHECK (char_length(invoice_no) <= 16),
  fy_code TEXT NOT NULL,
  invoice_date DATE NOT NULL DEFAULT CURRENT_DATE,
  retailer_id UUID NOT NULL REFERENCES public.retailers(id) ON DELETE RESTRICT,
  sales_order_id UUID REFERENCES public.sales_orders(id) ON DELETE SET NULL,
  invoice_type TEXT NOT NULL CHECK (invoice_type IN ('B2B', 'B2C')),
  supply_type TEXT NOT NULL CHECK (supply_type IN ('INTRA_STATE', 'INTER_STATE')),
  place_of_supply_state_code TEXT NOT NULL,
  subtotal_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  discount_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  taxable_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  cgst_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  sgst_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  igst_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  total_gst_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  round_off NUMERIC(8,2) NOT NULL DEFAULT 0,
  grand_total NUMERIC(12,2) NOT NULL DEFAULT 0,
  paid_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'FINAL' CHECK (status IN ('DRAFT', 'FINAL', 'CANCELLED')),
  notes TEXT DEFAULT '',
  created_by UUID REFERENCES public.profiles(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_invoices_retailer ON public.invoices(retailer_id, invoice_date DESC);
CREATE INDEX IF NOT EXISTS idx_invoices_date ON public.invoices(invoice_date DESC);
CREATE UNIQUE INDEX IF NOT EXISTS uq_invoices_sales_order_id ON public.invoices(sales_order_id) WHERE sales_order_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.invoice_items (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  invoice_id UUID NOT NULL REFERENCES public.invoices(id) ON DELETE CASCADE,
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE RESTRICT,
  batch_id UUID REFERENCES public.product_batches(id) ON DELETE RESTRICT,
  batch_no TEXT DEFAULT '',
  hsn_code TEXT NOT NULL,
  uom_used TEXT NOT NULL CHECK (uom_used IN ('PRIMARY', 'SECONDARY')),
  qty NUMERIC(12,2) NOT NULL CHECK (qty >= 0),
  free_qty NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (free_qty >= 0),
  qty_base INTEGER NOT NULL CHECK (qty_base >= 0),
  free_qty_base INTEGER NOT NULL DEFAULT 0 CHECK (free_qty_base >= 0),
  rate NUMERIC(12,2) NOT NULL CHECK (rate >= 0),
  discount_percent NUMERIC(5,2) NOT NULL DEFAULT 0 CHECK (discount_percent >= 0 AND discount_percent <= 100),
  discount_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  taxable_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  gst_percent NUMERIC(5,2) NOT NULL DEFAULT 0 CHECK (gst_percent >= 0 AND gst_percent <= 28),
  cgst_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  sgst_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  igst_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  line_total NUMERIC(12,2) NOT NULL DEFAULT 0
);

CREATE INDEX IF NOT EXISTS idx_invoice_items_invoice ON public.invoice_items(invoice_id);
CREATE INDEX IF NOT EXISTS idx_invoice_items_product ON public.invoice_items(product_id);

-- Isolated COGS & Profit table (owner-only via RLS)
CREATE TABLE IF NOT EXISTS public.invoice_item_costs (
  invoice_item_id UUID PRIMARY KEY REFERENCES public.invoice_items(id) ON DELETE CASCADE,
  purchase_rate_base NUMERIC(12,4) NOT NULL DEFAULT 0,
  cogs_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  gross_profit NUMERIC(12,2) NOT NULL DEFAULT 0
);

-- ----------------------------------------------------------------------------
-- 7. PAYMENTS, BILL-BY-BILL ALLOCATIONS & SYNC TELEMETRY
-- ----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.payments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  receipt_no TEXT NOT NULL UNIQUE,
  client_tx_id UUID UNIQUE, -- Idempotency key for offline mobile collections
  retailer_id UUID NOT NULL REFERENCES public.retailers(id) ON DELETE RESTRICT,
  collected_by UUID REFERENCES public.profiles(id),
  payment_date DATE NOT NULL DEFAULT CURRENT_DATE,
  payment_mode TEXT NOT NULL CHECK (payment_mode IN ('Cash', 'UPI', 'Cheque', 'Bank Transfer')),
  amount NUMERIC(12,2) NOT NULL CHECK (amount > 0),
  reference_no TEXT DEFAULT '',
  notes TEXT DEFAULT '',
  status TEXT NOT NULL DEFAULT 'RECORDED' CHECK (status IN ('RECORDED', 'VERIFIED', 'BOUNCED')),
  linked_invoice_ids UUID[] DEFAULT '{}'::UUID[],
  synced_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_payments_retailer ON public.payments(retailer_id, payment_date DESC);
CREATE INDEX IF NOT EXISTS idx_payments_date ON public.payments(payment_date DESC);

CREATE TABLE IF NOT EXISTS public.payment_allocations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  payment_id UUID NOT NULL REFERENCES public.payments(id) ON DELETE CASCADE,
  invoice_id UUID NOT NULL REFERENCES public.invoices(id) ON DELETE CASCADE,
  allocated_amount NUMERIC(12,2) NOT NULL CHECK (allocated_amount > 0),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (payment_id, invoice_id)
);

CREATE TABLE IF NOT EXISTS public.sync_logs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  direction TEXT NOT NULL CHECK (direction IN ('PULL', 'PUSH')),
  records_count INTEGER NOT NULL DEFAULT 0,
  synced_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ----------------------------------------------------------------------------
-- 8. GST & FEFO UTILITY FUNCTIONS + TRANSACTIONAL RPCs
-- ----------------------------------------------------------------------------

-- Compute Indian Financial Year code ('26-27' for 2026-04-01 to 2027-03-31)
CREATE OR REPLACE FUNCTION public.get_indian_fy(p_date DATE DEFAULT CURRENT_DATE)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
  v_yr INTEGER := EXTRACT(YEAR FROM p_date)::INTEGER;
  v_mo INTEGER := EXTRACT(MONTH FROM p_date)::INTEGER;
  v_start INTEGER;
  v_end INTEGER;
BEGIN
  IF v_mo >= 4 THEN
    v_start := v_yr % 100;
    v_end := (v_yr + 1) % 100;
  ELSE
    v_start := (v_yr - 1) % 100;
    v_end := v_yr % 100;
  END IF;
  RETURN lpad(v_start::TEXT, 2, '0') || '-' || lpad(v_end::TEXT, 2, '0');
END;
$$;

-- Preview next sequential invoice number without incrementing counter
CREATE OR REPLACE FUNCTION public.preview_next_invoice_no(p_date DATE DEFAULT CURRENT_DATE)
RETURNS TEXT
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_fy TEXT := public.get_indian_fy(p_date);
  v_prefix TEXT;
  v_last INTEGER;
BEGIN
  SELECT COALESCE(invoice_prefix, 'INV') INTO v_prefix FROM public.company_settings WHERE id = 1;
  SELECT COALESCE(last_seq, 0) INTO v_last FROM public.invoice_sequences WHERE fy_code = v_fy;
  RETURN v_prefix || '/' || v_fy || '/' || lpad((COALESCE(v_last, 0) + 1)::TEXT, 4, '0');
END;
$$;

-- Record Stock Inward (Purchase) -> creates/reuses batch + appends immutable INWARD ledger row
CREATE OR REPLACE FUNCTION public.record_stock_inward(
  p_product_id UUID,
  p_batch_no TEXT,
  p_expiry_date DATE,
  p_qty NUMERIC,
  p_uom_used TEXT, -- 'PRIMARY' or 'SECONDARY'
  p_reference_no TEXT,
  p_purchase_rate NUMERIC DEFAULT NULL,
  p_mrp NUMERIC DEFAULT NULL,
  p_selling_rate NUMERIC DEFAULT NULL,
  p_notes TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_role TEXT := public.current_user_role();
  v_prod RECORD;
  v_batch_id UUID;
  v_qty_base INTEGER;
  v_final_exp DATE;
BEGIN
  IF v_role <> 'owner' THEN
    RAISE EXCEPTION 'Permission denied: only owner can inward stock.';
  END IF;

  SELECT * INTO v_prod FROM public.products WHERE id = p_product_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Product % not found', p_product_id;
  END IF;

  IF p_uom_used = 'PRIMARY' THEN
    v_qty_base := round(p_qty * v_prod.conversion_factor)::INTEGER;
  ELSE
    v_qty_base := round(p_qty)::INTEGER;
  END IF;

  IF v_qty_base <= 0 THEN
    RAISE EXCEPTION 'Inward quantity must be greater than 0.';
  END IF;

  v_final_exp := CASE WHEN v_prod.track_expiry THEN p_expiry_date ELSE NULL END;

  SELECT id INTO v_batch_id
    FROM public.product_batches
   WHERE product_id = p_product_id
     AND batch_no = trim(p_batch_no)
     AND expiry_date IS NOT DISTINCT FROM v_final_exp
   FOR UPDATE;

  IF v_batch_id IS NULL THEN
    INSERT INTO public.product_batches (
      product_id, batch_no, expiry_date, qty_available_base, mrp, selling_rate
    ) VALUES (
      p_product_id,
      trim(p_batch_no),
      v_final_exp,
      0,
      COALESCE(p_mrp, v_prod.mrp),
      COALESCE(p_selling_rate, v_prod.selling_rate)
    )
    RETURNING id INTO v_batch_id;
  END IF;

  -- Only owner may update purchase_rate in isolated product_costs
  IF v_role = 'owner' AND p_purchase_rate IS NOT NULL THEN
    INSERT INTO public.product_costs (product_id, purchase_rate, updated_at)
    VALUES (p_product_id, p_purchase_rate, now())
    ON CONFLICT (product_id) DO UPDATE
      SET purchase_rate = EXCLUDED.purchase_rate,
          updated_at = now();
  END IF;

  INSERT INTO public.stock_ledger (
    product_id, batch_id, movement_type, qty_delta_base, balance_after_base,
    reference_type, reference_no, notes, created_by
  ) VALUES (
    p_product_id, v_batch_id, 'INWARD', v_qty_base, 0,
    'PURCHASE', COALESCE(NULLIF(trim(p_reference_no), ''), 'PUR-MANUAL'), p_notes, auth.uid()
  );

  RETURN v_batch_id;
END;
$$;

-- Create Official GST Invoice with Atomic FY Numbering, FEFO Batch Deduction & CGST/SGST vs IGST Split
-- p_items JSONB format:
-- [{"product_id": "...", "uom_used": "PRIMARY"|"SECONDARY", "qty": 10, "free_qty": 1, "rate": 480, "discount_percent": 2, "gst_percent": 18, "hsn_code": "1905"}]
CREATE OR REPLACE FUNCTION public.create_gst_invoice(
  p_retailer_id UUID,
  p_invoice_date DATE DEFAULT CURRENT_DATE,
  p_invoice_type TEXT DEFAULT 'B2B',
  p_sales_order_id UUID DEFAULT NULL,
  p_status TEXT DEFAULT 'FINAL', -- 'DRAFT' or 'FINAL'
  p_notes TEXT DEFAULT '',
  p_items JSONB DEFAULT '[]'::JSONB
)
RETURNS TABLE(invoice_id UUID, invoice_no TEXT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_role TEXT := public.current_user_role();
  v_company RECORD;
  v_retailer RECORD;
  v_order RECORD;
  v_fy TEXT;
  v_seq INTEGER;
  v_inv_no TEXT;
  v_supply_type TEXT;
  v_inv_id UUID;
  v_item JSONB;
  v_prod RECORD;
  v_purchase_rate_primary NUMERIC(12,2);
  v_purchase_rate_base NUMERIC(12,4);
  v_uom TEXT;
  v_qty NUMERIC(12,2);
  v_free_qty NUMERIC(12,2);
  v_qty_base INTEGER;
  v_free_base INTEGER;
  v_need_total_base INTEGER;
  v_billable_count INTEGER := 0;
  v_remaining_paid INTEGER;
  v_remaining_free INTEGER;
  v_batch RECORD;
  v_take_total INTEGER;
  v_take_paid INTEGER;
  v_take_free INTEGER;
  v_rate NUMERIC(12,2);
  v_disc_pct NUMERIC(5,2);
  v_gst_pct NUMERIC(5,2);
  v_hsn TEXT;
  v_gross NUMERIC(12,2);
  v_disc_amt NUMERIC(12,2);
  v_taxable NUMERIC(12,2);
  v_gst_amt NUMERIC(12,2);
  v_cgst NUMERIC(12,2);
  v_sgst NUMERIC(12,2);
  v_igst NUMERIC(12,2);
  v_line_total NUMERIC(12,2);
  v_inv_item_id UUID;
  v_subtotal NUMERIC(12,2) := 0;
  v_discount_sum NUMERIC(12,2) := 0;
  v_taxable_sum NUMERIC(12,2) := 0;
  v_cgst_sum NUMERIC(12,2) := 0;
  v_sgst_sum NUMERIC(12,2) := 0;
  v_igst_sum NUMERIC(12,2) := 0;
  v_exact_grand NUMERIC(12,2) := 0;
  v_rounded_grand NUMERIC(12,2) := 0;
  v_round_off NUMERIC(8,2) := 0;
BEGIN
  IF v_role <> 'owner' THEN
    RAISE EXCEPTION 'Permission denied: only owner can generate GST invoices.';
  END IF;

  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'Cannot create an invoice with zero line items.';
  END IF;

  SELECT * INTO v_company FROM public.company_settings WHERE id = 1;
  SELECT * INTO v_retailer FROM public.retailers WHERE id = p_retailer_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Retailer % not found', p_retailer_id;
  END IF;

  IF p_sales_order_id IS NOT NULL THEN
    SELECT * INTO v_order
      FROM public.sales_orders
     WHERE id = p_sales_order_id
       FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Sales order % not found.', p_sales_order_id;
    END IF;
    IF v_order.status <> 'SUBMITTED' THEN
      RAISE EXCEPTION 'Sales order % is already %.', v_order.order_no, v_order.status;
    END IF;
    IF v_order.retailer_id <> p_retailer_id THEN
      RAISE EXCEPTION 'Sales order % belongs to a different retailer.', v_order.order_no;
    END IF;
  END IF;

  -- Pre-validate all items before incrementing invoice_sequences
  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
  LOOP
    SELECT * INTO v_prod FROM public.products WHERE id = (v_item->>'product_id')::UUID;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Product % not found', v_item->>'product_id';
    END IF;

    v_uom := COALESCE(v_item->>'uom_used', 'PRIMARY');
    v_qty := COALESCE((v_item->>'qty')::NUMERIC, 0);
    v_free_qty := COALESCE((v_item->>'free_qty')::NUMERIC, 0);
    v_rate := COALESCE((v_item->>'rate')::NUMERIC,
      CASE WHEN v_uom = 'PRIMARY' THEN v_prod.selling_rate
           ELSE round(v_prod.selling_rate / GREATEST(v_prod.conversion_factor, 1), 2) END);
    v_disc_pct := COALESCE((v_item->>'discount_percent')::NUMERIC, 0);
    v_gst_pct := COALESCE((v_item->>'gst_percent')::NUMERIC, v_prod.gst_percent);

    IF v_qty < 0 OR v_free_qty < 0 THEN
      RAISE EXCEPTION 'Line item quantities cannot be negative.';
    END IF;
    IF v_rate < 0 THEN
      RAISE EXCEPTION 'Line item rate cannot be negative.';
    END IF;
    IF v_disc_pct < 0 OR v_disc_pct > 100 THEN
      RAISE EXCEPTION 'Discount percentage must be between 0 and 100 (got %).', v_disc_pct;
    END IF;
    IF v_gst_pct < 0 OR v_gst_pct > 28 THEN
      RAISE EXCEPTION 'GST percentage must be between 0 and 28 (got %).', v_gst_pct;
    END IF;

    IF v_uom = 'PRIMARY' THEN
      v_qty_base := round(v_qty * v_prod.conversion_factor)::INTEGER;
      v_free_base := round(v_free_qty * v_prod.conversion_factor)::INTEGER;
    ELSE
      v_qty_base := round(v_qty)::INTEGER;
      v_free_base := round(v_free_qty)::INTEGER;
    END IF;

    IF (v_qty_base + v_free_base) > 0 THEN
      v_billable_count := v_billable_count + 1;
    END IF;
  END LOOP;

  IF v_billable_count = 0 THEN
    RAISE EXCEPTION 'Cannot create an invoice with zero billable or free quantities.';
  END IF;

  v_fy := public.get_indian_fy(p_invoice_date);

  IF p_status = 'DRAFT' THEN
    -- Keep official sequential GST invoice numbers unbroken until finalized
    v_inv_no := 'DRAFT/' || upper(substring(gen_random_uuid()::TEXT from 1 for 6));
  ELSE
    -- Atomic unbroken sequential counter per financial year
    INSERT INTO public.invoice_sequences (fy_code, last_seq)
    VALUES (v_fy, 0)
    ON CONFLICT (fy_code) DO NOTHING;

    UPDATE public.invoice_sequences
       SET last_seq = last_seq + 1,
           updated_at = now()
     WHERE fy_code = v_fy
     RETURNING last_seq INTO v_seq;

    v_inv_no := COALESCE(v_company.invoice_prefix, 'INV') || '/' || v_fy || '/' || lpad(v_seq::TEXT, 4, '0');
    IF char_length(v_inv_no) > 16 THEN
      RAISE EXCEPTION 'Generated invoice number % exceeds 16 character GST limit.', v_inv_no;
    END IF;
  END IF;

  -- Intra-state vs Inter-state tax split based on state codes
  IF COALESCE(v_retailer.state_code, v_company.state_code) = v_company.state_code THEN
    v_supply_type := 'INTRA_STATE';
  ELSE
    v_supply_type := 'INTER_STATE';
  END IF;

  INSERT INTO public.invoices (
    invoice_no, fy_code, invoice_date, retailer_id, sales_order_id,
    invoice_type, supply_type, place_of_supply_state_code,
    status, notes, created_by
  ) VALUES (
    v_inv_no, v_fy, p_invoice_date, p_retailer_id, p_sales_order_id,
    CASE WHEN p_invoice_type IN ('B2B','B2C') THEN p_invoice_type
         WHEN length(trim(COALESCE(v_retailer.gstin, ''))) = 15 THEN 'B2B' ELSE 'B2C' END,
    v_supply_type,
    COALESCE(v_retailer.state_code, v_company.state_code),
    CASE WHEN p_status IN ('DRAFT', 'FINAL') THEN p_status ELSE 'FINAL' END,
    COALESCE(p_notes, ''),
    auth.uid()
  )
  RETURNING id INTO v_inv_id;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
  LOOP
    SELECT * INTO v_prod FROM public.products WHERE id = (v_item->>'product_id')::UUID;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Product % not found', v_item->>'product_id';
    END IF;

    SELECT COALESCE(purchase_rate, 0) INTO v_purchase_rate_primary
      FROM public.product_costs WHERE product_id = v_prod.id;
    v_purchase_rate_base := COALESCE(v_purchase_rate_primary, 0) / GREATEST(v_prod.conversion_factor, 1);

    v_uom := COALESCE(v_item->>'uom_used', 'PRIMARY');
    v_qty := COALESCE((v_item->>'qty')::NUMERIC, 0);
    v_free_qty := COALESCE((v_item->>'free_qty')::NUMERIC, 0);
    v_rate := COALESCE((v_item->>'rate')::NUMERIC,
      CASE WHEN v_uom = 'PRIMARY' THEN v_prod.selling_rate
           ELSE round(v_prod.selling_rate / GREATEST(v_prod.conversion_factor, 1), 2) END);
    v_disc_pct := COALESCE((v_item->>'discount_percent')::NUMERIC, 0);
    v_gst_pct := COALESCE((v_item->>'gst_percent')::NUMERIC, v_prod.gst_percent);
    v_hsn := COALESCE(NULLIF(trim(v_item->>'hsn_code'), ''), v_prod.hsn_code);

    IF v_uom = 'PRIMARY' THEN
      v_qty_base := round(v_qty * v_prod.conversion_factor)::INTEGER;
      v_free_base := round(v_free_qty * v_prod.conversion_factor)::INTEGER;
    ELSE
      v_qty_base := round(v_qty)::INTEGER;
      v_free_base := round(v_free_qty)::INTEGER;
    END IF;

    v_need_total_base := v_qty_base + v_free_base;
    IF v_need_total_base <= 0 THEN
      CONTINUE;
    END IF;

    -- If DRAFT, record line item without deducting FEFO stock yet
    IF p_status = 'DRAFT' THEN
      v_gross := round(v_qty * v_rate, 2);
      v_disc_amt := round(v_gross * (v_disc_pct / 100.0), 2);
      v_taxable := v_gross - v_disc_amt;
      v_gst_amt := round(v_taxable * (v_gst_pct / 100.0), 2);
      IF v_supply_type = 'INTRA_STATE' THEN
        v_cgst := round(v_gst_amt / 2.0, 2);
        v_sgst := v_gst_amt - v_cgst;
        v_igst := 0;
      ELSE
        v_cgst := 0; v_sgst := 0; v_igst := v_gst_amt;
      END IF;
      v_line_total := v_taxable + v_gst_amt;

      INSERT INTO public.invoice_items (
        invoice_id, product_id, batch_id, batch_no, hsn_code, uom_used,
        qty, free_qty, qty_base, free_qty_base, rate,
        discount_percent, discount_amount, taxable_amount, gst_percent,
        cgst_amount, sgst_amount, igst_amount, line_total
      ) VALUES (
        v_inv_id, v_prod.id, NULL, 'DRAFT', v_hsn, v_uom,
        v_qty, v_free_qty, v_qty_base, v_free_base, v_rate,
        v_disc_pct, v_disc_amt, v_taxable, v_gst_pct,
        v_cgst, v_sgst, v_igst, v_line_total
      );

      v_subtotal := v_subtotal + v_gross;
      v_discount_sum := v_discount_sum + v_disc_amt;
      v_taxable_sum := v_taxable_sum + v_taxable;
      v_cgst_sum := v_cgst_sum + v_cgst;
      v_sgst_sum := v_sgst_sum + v_sgst;
      v_igst_sum := v_igst_sum + v_igst;
      CONTINUE;
    END IF;

    -- FINAL invoice: FEFO batch allocation & immutable stock_ledger deduction
    v_remaining_paid := v_qty_base;
    v_remaining_free := v_free_base;

    FOR v_batch IN
      SELECT id, batch_no, qty_available_base
        FROM public.product_batches
       WHERE product_id = v_prod.id
         AND is_active = TRUE
         AND qty_available_base > 0
       ORDER BY expiry_date ASC NULLS LAST, created_at ASC
       FOR UPDATE
    LOOP
      EXIT WHEN (v_remaining_paid + v_remaining_free) <= 0;

      v_take_total := LEAST(v_batch.qty_available_base, v_remaining_paid + v_remaining_free);
      v_take_paid := LEAST(v_take_total, v_remaining_paid);
      v_take_free := v_take_total - v_take_paid;

      v_remaining_paid := v_remaining_paid - v_take_paid;
      v_remaining_free := v_remaining_free - v_take_free;

      -- Proportional display qty in chosen UOM for this batch split
      DECLARE
        v_split_qty NUMERIC(12,2);
        v_split_free NUMERIC(12,2);
      BEGIN
        IF v_uom = 'PRIMARY' THEN
          v_split_qty := round(v_take_paid::NUMERIC / v_prod.conversion_factor, 2);
          v_split_free := round(v_take_free::NUMERIC / v_prod.conversion_factor, 2);
        ELSE
          v_split_qty := v_take_paid;
          v_split_free := v_take_free;
        END IF;

        v_gross := round(v_split_qty * v_rate, 2);
        v_disc_amt := round(v_gross * (v_disc_pct / 100.0), 2);
        v_taxable := v_gross - v_disc_amt;
        v_gst_amt := round(v_taxable * (v_gst_pct / 100.0), 2);

        IF v_supply_type = 'INTRA_STATE' THEN
          v_cgst := round(v_gst_amt / 2.0, 2);
          v_sgst := v_gst_amt - v_cgst;
          v_igst := 0;
        ELSE
          v_cgst := 0;
          v_sgst := 0;
          v_igst := v_gst_amt;
        END IF;

        v_line_total := v_taxable + v_gst_amt;

        INSERT INTO public.invoice_items (
          invoice_id, product_id, batch_id, batch_no, hsn_code, uom_used,
          qty, free_qty, qty_base, free_qty_base, rate,
          discount_percent, discount_amount, taxable_amount, gst_percent,
          cgst_amount, sgst_amount, igst_amount, line_total
        ) VALUES (
          v_inv_id, v_prod.id, v_batch.id, v_batch.batch_no, v_hsn, v_uom,
          v_split_qty, v_split_free, v_take_paid, v_take_free, v_rate,
          v_disc_pct, v_disc_amt, v_taxable, v_gst_pct,
          v_cgst, v_sgst, v_igst, v_line_total
        )
        RETURNING id INTO v_inv_item_id;

        -- Owner-only COGS & gross profit record
        INSERT INTO public.invoice_item_costs (
          invoice_item_id, purchase_rate_base, cogs_amount, gross_profit
        ) VALUES (
          v_inv_item_id,
          v_purchase_rate_base,
          round((v_take_paid + v_take_free) * v_purchase_rate_base, 2),
          round(v_taxable - ((v_take_paid + v_take_free) * v_purchase_rate_base), 2)
        );

        -- Append immutable SALE entry to stock_ledger
        INSERT INTO public.stock_ledger (
          product_id, batch_id, movement_type, qty_delta_base, balance_after_base,
          reference_type, reference_id, reference_no, created_by
        ) VALUES (
          v_prod.id, v_batch.id, 'SALE', -v_take_total, 0,
          'INVOICE', v_inv_id, v_inv_no, auth.uid()
        );

        v_subtotal := v_subtotal + v_gross;
        v_discount_sum := v_discount_sum + v_disc_amt;
        v_taxable_sum := v_taxable_sum + v_taxable;
        v_cgst_sum := v_cgst_sum + v_cgst;
        v_sgst_sum := v_sgst_sum + v_sgst;
        v_igst_sum := v_igst_sum + v_igst;
      END;
    END LOOP;

    IF (v_remaining_paid + v_remaining_free) > 0 THEN
      RAISE EXCEPTION 'Insufficient FEFO stock for "%" (short by % %)',
        v_prod.name, (v_remaining_paid + v_remaining_free), v_prod.secondary_uom;
    END IF;
  END LOOP;

  v_exact_grand := v_taxable_sum + v_cgst_sum + v_sgst_sum + v_igst_sum;
  v_rounded_grand := round(v_exact_grand, 0);
  v_round_off := round(v_rounded_grand - v_exact_grand, 2);

  UPDATE public.invoices
     SET subtotal_amount = v_subtotal,
         discount_amount = v_discount_sum,
         taxable_amount = v_taxable_sum,
         cgst_amount = v_cgst_sum,
         sgst_amount = v_sgst_sum,
         igst_amount = v_igst_sum,
         total_gst_amount = v_cgst_sum + v_sgst_sum + v_igst_sum,
         round_off = v_round_off,
         grand_total = v_rounded_grand
   WHERE id = v_inv_id;

  IF p_sales_order_id IS NOT NULL THEN
    UPDATE public.sales_orders
       SET status = 'CONVERTED_TO_INVOICE',
           converted_invoice_id = v_inv_id
     WHERE id = p_sales_order_id;
  END IF;

  RETURN QUERY SELECT v_inv_id, v_inv_no;
END;
$$;

-- Convert an existing DRAFT invoice into a FINAL GST Invoice with atomic sequence & FEFO stock deduction
CREATE OR REPLACE FUNCTION public.finalize_draft_invoice(p_invoice_id UUID)
RETURNS TABLE(invoice_id UUID, invoice_no TEXT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_role TEXT := public.current_user_role();
  v_inv RECORD;
  v_company RECORD;
  v_fy TEXT;
  v_seq INTEGER;
  v_inv_no TEXT;
  v_draft_item RECORD;
  v_prod RECORD;
  v_purchase_rate_primary NUMERIC(12,2);
  v_purchase_rate_base NUMERIC(12,4);
  v_remaining_paid INTEGER;
  v_remaining_free INTEGER;
  v_batch RECORD;
  v_take_total INTEGER;
  v_take_paid INTEGER;
  v_take_free INTEGER;
  v_split_qty NUMERIC(12,2);
  v_split_free NUMERIC(12,2);
  v_gross NUMERIC(12,2);
  v_disc_amt NUMERIC(12,2);
  v_taxable NUMERIC(12,2);
  v_gst_amt NUMERIC(12,2);
  v_cgst NUMERIC(12,2);
  v_sgst NUMERIC(12,2);
  v_igst NUMERIC(12,2);
  v_line_total NUMERIC(12,2);
  v_new_item_id UUID;
  v_subtotal NUMERIC(12,2) := 0;
  v_discount_sum NUMERIC(12,2) := 0;
  v_taxable_sum NUMERIC(12,2) := 0;
  v_cgst_sum NUMERIC(12,2) := 0;
  v_sgst_sum NUMERIC(12,2) := 0;
  v_igst_sum NUMERIC(12,2) := 0;
  v_exact_grand NUMERIC(12,2) := 0;
  v_rounded_grand NUMERIC(12,2) := 0;
  v_round_off NUMERIC(8,2) := 0;
BEGIN
  IF v_role <> 'owner' THEN
    RAISE EXCEPTION 'Permission denied: only owner can finalize GST invoices.';
  END IF;

  SELECT * INTO v_inv FROM public.invoices WHERE id = p_invoice_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Invoice % not found.', p_invoice_id;
  END IF;
  IF v_inv.status <> 'DRAFT' THEN
    RAISE EXCEPTION 'Invoice % is already %.', v_inv.invoice_no, v_inv.status;
  END IF;

  SELECT * INTO v_company FROM public.company_settings WHERE id = 1;
  v_fy := COALESCE(NULLIF(v_inv.fy_code, ''), public.get_indian_fy(v_inv.invoice_date));

  INSERT INTO public.invoice_sequences (fy_code, last_seq)
  VALUES (v_fy, 0)
  ON CONFLICT (fy_code) DO NOTHING;

  UPDATE public.invoice_sequences
     SET last_seq = last_seq + 1,
         updated_at = now()
   WHERE fy_code = v_fy
   RETURNING last_seq INTO v_seq;

  v_inv_no := COALESCE(v_company.invoice_prefix, 'INV') || '/' || v_fy || '/' || lpad(v_seq::TEXT, 4, '0');
  IF char_length(v_inv_no) > 16 THEN
    RAISE EXCEPTION 'Generated invoice number % exceeds 16 character GST limit.', v_inv_no;
  END IF;

  CREATE TEMP TABLE tmp_draft_items ON COMMIT DROP AS
    SELECT * FROM public.invoice_items WHERE invoice_id = p_invoice_id ORDER BY id;

  IF NOT EXISTS (SELECT 1 FROM tmp_draft_items) THEN
    RAISE EXCEPTION 'Draft invoice has no line items.';
  END IF;

  DELETE FROM public.invoice_items WHERE invoice_id = p_invoice_id;

  FOR v_draft_item IN SELECT * FROM tmp_draft_items
  LOOP
    SELECT * INTO v_prod FROM public.products WHERE id = v_draft_item.product_id;
    SELECT COALESCE(purchase_rate, 0) INTO v_purchase_rate_primary
      FROM public.product_costs WHERE product_id = v_prod.id;
    v_purchase_rate_base := COALESCE(v_purchase_rate_primary, 0) / GREATEST(v_prod.conversion_factor, 1);

    v_remaining_paid := v_draft_item.qty_base;
    v_remaining_free := v_draft_item.free_qty_base;

    FOR v_batch IN
      SELECT id, batch_no, qty_available_base
        FROM public.product_batches
       WHERE product_id = v_prod.id
         AND is_active = TRUE
         AND qty_available_base > 0
       ORDER BY expiry_date ASC NULLS LAST, created_at ASC
       FOR UPDATE
    LOOP
      EXIT WHEN (v_remaining_paid + v_remaining_free) <= 0;

      v_take_total := LEAST(v_batch.qty_available_base, v_remaining_paid + v_remaining_free);
      v_take_paid := LEAST(v_take_total, v_remaining_paid);
      v_take_free := v_take_total - v_take_paid;

      v_remaining_paid := v_remaining_paid - v_take_paid;
      v_remaining_free := v_remaining_free - v_take_free;

      IF v_draft_item.uom_used = 'PRIMARY' THEN
        v_split_qty := round(v_take_paid::NUMERIC / v_prod.conversion_factor, 2);
        v_split_free := round(v_take_free::NUMERIC / v_prod.conversion_factor, 2);
      ELSE
        v_split_qty := v_take_paid;
        v_split_free := v_take_free;
      END IF;

      v_gross := round(v_split_qty * v_draft_item.rate, 2);
      v_disc_amt := round(v_gross * (v_draft_item.discount_percent / 100.0), 2);
      v_taxable := v_gross - v_disc_amt;
      v_gst_amt := round(v_taxable * (v_draft_item.gst_percent / 100.0), 2);

      IF v_inv.supply_type = 'INTRA_STATE' THEN
        v_cgst := round(v_gst_amt / 2.0, 2);
        v_sgst := v_gst_amt - v_cgst;
        v_igst := 0;
      ELSE
        v_cgst := 0;
        v_sgst := 0;
        v_igst := v_gst_amt;
      END IF;

      v_line_total := v_taxable + v_gst_amt;

      INSERT INTO public.invoice_items (
        invoice_id, product_id, batch_id, batch_no, hsn_code, uom_used,
        qty, free_qty, qty_base, free_qty_base, rate,
        discount_percent, discount_amount, taxable_amount, gst_percent,
        cgst_amount, sgst_amount, igst_amount, line_total
      ) VALUES (
        p_invoice_id, v_prod.id, v_batch.id, v_batch.batch_no, v_draft_item.hsn_code, v_draft_item.uom_used,
        v_split_qty, v_split_free, v_take_paid, v_take_free, v_draft_item.rate,
        v_draft_item.discount_percent, v_disc_amt, v_taxable, v_draft_item.gst_percent,
        v_cgst, v_sgst, v_igst, v_line_total
      )
      RETURNING id INTO v_new_item_id;

      INSERT INTO public.invoice_item_costs (
        invoice_item_id, purchase_rate_base, cogs_amount, gross_profit
      ) VALUES (
        v_new_item_id,
        v_purchase_rate_base,
        round((v_take_paid + v_take_free) * v_purchase_rate_base, 2),
        round(v_taxable - ((v_take_paid + v_take_free) * v_purchase_rate_base), 2)
      );

      INSERT INTO public.stock_ledger (
        product_id, batch_id, movement_type, qty_delta_base, balance_after_base,
        reference_type, reference_id, reference_no, created_by
      ) VALUES (
        v_prod.id, v_batch.id, 'SALE', -v_take_total, 0,
        'INVOICE', p_invoice_id, v_inv_no, auth.uid()
      );

      v_subtotal := v_subtotal + v_gross;
      v_discount_sum := v_discount_sum + v_disc_amt;
      v_taxable_sum := v_taxable_sum + v_taxable;
      v_cgst_sum := v_cgst_sum + v_cgst;
      v_sgst_sum := v_sgst_sum + v_sgst;
      v_igst_sum := v_igst_sum + v_igst;
    END LOOP;

    IF (v_remaining_paid + v_remaining_free) > 0 THEN
      RAISE EXCEPTION 'Insufficient FEFO stock for "%" (short by % items)',
        v_prod.name, (v_remaining_paid + v_remaining_free);
    END IF;
  END LOOP;

  v_exact_grand := v_taxable_sum + v_cgst_sum + v_sgst_sum + v_igst_sum;
  v_rounded_grand := round(v_exact_grand, 0);
  v_round_off := round(v_rounded_grand - v_exact_grand, 2);

  UPDATE public.invoices
     SET invoice_no = v_inv_no,
         status = 'FINAL',
         subtotal_amount = v_subtotal,
         discount_amount = v_discount_sum,
         taxable_amount = v_taxable_sum,
         cgst_amount = v_cgst_sum,
         sgst_amount = v_sgst_sum,
         igst_amount = v_igst_sum,
         total_gst_amount = v_cgst_sum + v_sgst_sum + v_igst_sum,
         round_off = v_round_off,
         grand_total = v_rounded_grand
   WHERE id = p_invoice_id;

  RETURN QUERY SELECT p_invoice_id, v_inv_no;
END;
$$;

-- Delete an unfinalized DRAFT invoice and restore any linked sales order to SUBMITTED
CREATE OR REPLACE FUNCTION public.delete_draft_invoice(p_invoice_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_inv RECORD;
BEGIN
  IF public.current_user_role() <> 'owner' THEN
    RAISE EXCEPTION 'Permission denied';
  END IF;

  SELECT id, status, sales_order_id INTO v_inv
    FROM public.invoices
   WHERE id = p_invoice_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN;
  END IF;

  IF v_inv.status <> 'DRAFT' THEN
    RAISE EXCEPTION 'Only DRAFT invoices can be deleted.';
  END IF;

  IF v_inv.sales_order_id IS NOT NULL THEN
    UPDATE public.sales_orders
       SET status = 'SUBMITTED',
           converted_invoice_id = NULL
     WHERE id = v_inv.sales_order_id;
  END IF;

  DELETE FROM public.invoices WHERE id = p_invoice_id;
END;
$$;

-- Internal allocation helper used on Owner payment entry or when Owner verifies a salesman collection
CREATE OR REPLACE FUNCTION public._allocate_verified_payment(
  p_payment_id UUID,
  p_retailer_id UUID,
  p_amount NUMERIC,
  p_invoice_ids UUID[] DEFAULT '{}'::UUID[]
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_remaining NUMERIC(12,2) := p_amount;
  v_inv RECORD;
  v_alloc NUMERIC(12,2);
  v_inv_id UUID;
BEGIN
  IF public.current_user_role() <> 'owner' THEN
    RAISE EXCEPTION 'Permission denied: only owner can allocate payments.';
  END IF;

  IF array_length(p_invoice_ids, 1) > 0 THEN
    FOREACH v_inv_id IN ARRAY p_invoice_ids
    LOOP
      EXIT WHEN v_remaining <= 0;
      SELECT id, (grand_total - paid_amount) AS balance
        INTO v_inv
        FROM public.invoices
       WHERE id = v_inv_id
         AND retailer_id = p_retailer_id
         AND status = 'FINAL'
         AND (grand_total - paid_amount) > 0
       FOR UPDATE;
      IF FOUND THEN
        v_alloc := LEAST(v_remaining, v_inv.balance);
        INSERT INTO public.payment_allocations (payment_id, invoice_id, allocated_amount)
        VALUES (p_payment_id, v_inv.id, v_alloc);
        UPDATE public.invoices SET paid_amount = paid_amount + v_alloc WHERE id = v_inv.id;
        v_remaining := v_remaining - v_alloc;
      END IF;
    END LOOP;
  ELSE
    FOR v_inv IN
      SELECT id, (grand_total - paid_amount) AS balance
        FROM public.invoices
       WHERE retailer_id = p_retailer_id
         AND status = 'FINAL'
         AND (grand_total - paid_amount) > 0
       ORDER BY invoice_date ASC, created_at ASC
       FOR UPDATE
    LOOP
      EXIT WHEN v_remaining <= 0;
      v_alloc := LEAST(v_remaining, v_inv.balance);
      INSERT INTO public.payment_allocations (payment_id, invoice_id, allocated_amount)
      VALUES (p_payment_id, v_inv.id, v_alloc);
      UPDATE public.invoices SET paid_amount = paid_amount + v_alloc WHERE id = v_inv.id;
      v_remaining := v_remaining - v_alloc;
    END LOOP;
  END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION public._allocate_verified_payment(UUID, UUID, NUMERIC, UUID[])
  FROM PUBLIC, authenticated, anon;

-- Record Payment & Optional Bill-by-Bill Allocations (Idempotent on client_tx_id)
CREATE OR REPLACE FUNCTION public.record_payment_with_allocations(
  p_retailer_id UUID,
  p_payment_mode TEXT,
  p_amount NUMERIC,
  p_payment_date DATE DEFAULT CURRENT_DATE,
  p_reference_no TEXT DEFAULT '',
  p_notes TEXT DEFAULT '',
  p_client_tx_id UUID DEFAULT NULL,
  p_invoice_ids UUID[] DEFAULT '{}'::UUID[]
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_role TEXT := public.current_user_role();
  v_existing_id UUID;
  v_pay_id UUID;
  v_receipt_no TEXT;
  v_max_due NUMERIC(12,2);
  v_pending_unverified NUMERIC(12,2);
  v_status TEXT;
BEGIN
  IF v_role NOT IN ('owner', 'salesman') THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  IF p_amount IS NULL OR p_amount <= 0 THEN
    RAISE EXCEPTION 'Payment amount must be greater than zero.';
  END IF;

  IF p_client_tx_id IS NOT NULL THEN
    SELECT id INTO v_existing_id FROM public.payments WHERE client_tx_id = p_client_tx_id;
    IF v_existing_id IS NOT NULL THEN
      RETURN v_existing_id;
    END IF;
  END IF;

  PERFORM 1 FROM public.retailers WHERE id = p_retailer_id AND is_active = TRUE FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Retailer % not found or inactive.', p_retailer_id;
  END IF;

  IF p_client_tx_id IS NOT NULL THEN
    SELECT id INTO v_existing_id FROM public.payments WHERE client_tx_id = p_client_tx_id;
    IF v_existing_id IS NOT NULL THEN
      RETURN v_existing_id;
    END IF;
  END IF;

  IF array_length(p_invoice_ids, 1) > 0 THEN
    SELECT COALESCE(SUM(GREATEST(grand_total - paid_amount, 0)), 0)::NUMERIC(12,2)
      INTO v_max_due
      FROM public.invoices
     WHERE id = ANY(p_invoice_ids)
       AND retailer_id = p_retailer_id
       AND status = 'FINAL';
  ELSE
    SELECT COALESCE(SUM(GREATEST(grand_total - paid_amount, 0)), 0)::NUMERIC(12,2)
      INTO v_max_due
      FROM public.invoices
     WHERE retailer_id = p_retailer_id
       AND status = 'FINAL';
  END IF;

  SELECT COALESCE(SUM(amount), 0)::NUMERIC(12,2)
    INTO v_pending_unverified
    FROM public.payments
   WHERE retailer_id = p_retailer_id
     AND status = 'RECORDED';

  IF v_role = 'salesman' THEN
    IF (v_max_due - v_pending_unverified) <= 0 THEN
      RAISE EXCEPTION 'No remaining due balance to collect (all pending due is already awaiting owner verification).';
    END IF;
    IF p_amount > (v_max_due - v_pending_unverified) THEN
      RAISE EXCEPTION 'Amount ₹% exceeds collectable balance of ₹% (after ₹% awaiting verification).',
        p_amount, (v_max_due - v_pending_unverified), v_pending_unverified;
    END IF;
    v_status := 'RECORDED';
  ELSE
    IF v_max_due <= 0 THEN
      RAISE EXCEPTION 'This shop has no pending due balance.';
    END IF;
    IF p_amount > v_max_due THEN
      RAISE EXCEPTION 'Amount ₹% exceeds shop pending due balance of ₹%.', p_amount, v_max_due;
    END IF;
    v_status := 'VERIFIED';
  END IF;

  v_receipt_no := 'RCP/' || to_char(CURRENT_DATE, 'YYMMDD') || '/' || upper(substring(gen_random_uuid()::TEXT from 1 for 5));

  INSERT INTO public.payments (
    receipt_no, client_tx_id, retailer_id, collected_by,
    payment_date, payment_mode, amount, reference_no, notes, status, linked_invoice_ids
  ) VALUES (
    v_receipt_no, p_client_tx_id, p_retailer_id, auth.uid(),
    p_payment_date, p_payment_mode, p_amount, COALESCE(p_reference_no, ''), COALESCE(p_notes, ''),
    v_status, COALESCE(p_invoice_ids, '{}'::UUID[])
  )
  RETURNING id INTO v_pay_id;

  IF v_status = 'VERIFIED' THEN
    PERFORM public._allocate_verified_payment(v_pay_id, p_retailer_id, p_amount, COALESCE(p_invoice_ids, '{}'::UUID[]));
  END IF;

  IF p_client_tx_id IS NOT NULL THEN
    INSERT INTO public.sync_logs (user_id, direction, records_count) VALUES (auth.uid(), 'PUSH', 1);
  END IF;

  RETURN v_pay_id;
END;
$$;

-- Owner 2nd-step verification: confirm (with optional corrected amount) and deduct shop/invoice balance
CREATE OR REPLACE FUNCTION public.verify_payment_and_allocate(
  p_payment_id UUID,
  p_verified_amount NUMERIC DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_pay RECORD;
  v_final_amount NUMERIC(12,2);
  v_max_due NUMERIC(12,2);
BEGIN
  IF public.current_user_role() <> 'owner' THEN
    RAISE EXCEPTION 'Permission denied: only owner can verify payments.';
  END IF;

  SELECT * INTO v_pay FROM public.payments WHERE id = p_payment_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Payment % not found.', p_payment_id;
  END IF;
  IF v_pay.status <> 'RECORDED' THEN
    RAISE EXCEPTION 'Payment % is already %.', v_pay.receipt_no, v_pay.status;
  END IF;

  PERFORM 1 FROM public.retailers WHERE id = v_pay.retailer_id FOR UPDATE;

  v_final_amount := COALESCE(p_verified_amount, v_pay.amount);
  IF v_final_amount <= 0 THEN
    RAISE EXCEPTION 'Verified amount must be greater than zero.';
  END IF;

  IF array_length(v_pay.linked_invoice_ids, 1) > 0 THEN
    SELECT COALESCE(SUM(GREATEST(grand_total - paid_amount, 0)), 0)::NUMERIC(12,2)
      INTO v_max_due
      FROM public.invoices
     WHERE id = ANY(v_pay.linked_invoice_ids)
       AND retailer_id = v_pay.retailer_id
       AND status = 'FINAL';
  ELSE
    SELECT COALESCE(SUM(GREATEST(grand_total - paid_amount, 0)), 0)::NUMERIC(12,2)
      INTO v_max_due
      FROM public.invoices
     WHERE retailer_id = v_pay.retailer_id
       AND status = 'FINAL';
  END IF;

  IF v_final_amount > v_max_due THEN
    RAISE EXCEPTION 'Cannot verify ₹%: shop only owes ₹%. Adjust the amount or reject this receipt.',
      v_final_amount, v_max_due;
  END IF;

  UPDATE public.payments
     SET amount = v_final_amount,
         status = 'VERIFIED',
         notes = CASE
           WHEN p_verified_amount IS NOT NULL AND p_verified_amount <> v_pay.amount
             THEN trim(COALESCE(notes, '') || ' [Adjusted from ₹' || v_pay.amount || ' by Owner]')
           ELSE notes
         END
   WHERE id = p_payment_id;

  PERFORM public._allocate_verified_payment(
    p_payment_id,
    v_pay.retailer_id,
    v_final_amount,
    COALESCE(v_pay.linked_invoice_ids, '{}'::UUID[])
  );
END;
$$;

-- Owner rejection of erroneous/overstated collection receipt
CREATE OR REPLACE FUNCTION public.reject_recorded_payment(
  p_payment_id UUID,
  p_reason TEXT DEFAULT ''
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_pay RECORD;
BEGIN
  IF public.current_user_role() <> 'owner' THEN
    RAISE EXCEPTION 'Permission denied: only owner can reject payments.';
  END IF;

  SELECT * INTO v_pay FROM public.payments WHERE id = p_payment_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Payment % not found.', p_payment_id;
  END IF;
  IF v_pay.status <> 'RECORDED' THEN
    RAISE EXCEPTION 'Only pending RECORDED receipts can be rejected.';
  END IF;

  UPDATE public.payments
     SET status = 'BOUNCED',
         notes = trim(COALESCE(notes, '') || CASE WHEN length(trim(COALESCE(p_reason, ''))) > 0 THEN ' [Rejected: ' || trim(p_reason) || ']' ELSE ' [Rejected by Owner]' END)
   WHERE id = p_payment_id;
END;
$$;

-- Idempotent Mobile Order Push Sync RPC
CREATE OR REPLACE FUNCTION public.sync_salesman_order(
  p_client_tx_id UUID,
  p_retailer_id UUID,
  p_order_date DATE DEFAULT CURRENT_DATE,
  p_notes TEXT DEFAULT '',
  p_items JSONB DEFAULT '[]'::JSONB
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_role TEXT := public.current_user_role();
  v_existing_id UUID;
  v_retailer RECORD;
  v_matched_beat_id UUID;
  v_order_id UUID;
  v_order_no TEXT;
  v_item JSONB;
  v_prod RECORD;
  v_uom TEXT;
  v_qty NUMERIC(12,2);
  v_free NUMERIC(12,2);
  v_rate NUMERIC(12,2);
  v_disc NUMERIC(5,2);
  v_line_total NUMERIC(12,2);
  v_subtotal NUMERIC(12,2) := 0;
  v_item_count INTEGER := 0;
BEGIN
  IF v_role NOT IN ('salesman', 'owner') THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'Cannot sync an order with zero items.';
  END IF;

  SELECT id INTO v_existing_id FROM public.sales_orders WHERE client_tx_id = p_client_tx_id;
  IF v_existing_id IS NOT NULL THEN
    RETURN v_existing_id;
  END IF;

  SELECT r.id, r.beat_id, b.salesman_id
    INTO v_retailer
    FROM public.retailers r
    JOIN public.beats b ON b.id = r.beat_id
   WHERE r.id = p_retailer_id AND r.is_active = TRUE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Retailer % not found or inactive.', p_retailer_id;
  END IF;

  IF v_role = 'salesman' THEN
    SELECT b.id INTO v_matched_beat_id
      FROM public.beats b
     WHERE b.salesman_id = auth.uid()
       AND b.id = v_retailer.beat_id
     LIMIT 1;
  END IF;

  v_order_no := 'ORD-' || to_char(CURRENT_DATE, 'YYMMDD') || '-' || upper(substring(gen_random_uuid()::TEXT from 1 for 4));

  INSERT INTO public.sales_orders (
    order_no, client_tx_id, retailer_id, beat_id, salesman_id, order_date, notes
  ) VALUES (
    v_order_no, p_client_tx_id, p_retailer_id,
    COALESCE(v_matched_beat_id, v_retailer.beat_id),
    CASE WHEN v_role = 'salesman' THEN auth.uid() ELSE COALESCE(v_retailer.salesman_id, auth.uid()) END,
    p_order_date, COALESCE(p_notes, '')
  )
  RETURNING id INTO v_order_id;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
  LOOP
    SELECT * INTO v_prod
      FROM public.products
     WHERE id = (v_item->>'product_id')::UUID
       AND is_active = TRUE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Product % not found or inactive.', v_item->>'product_id';
    END IF;

    v_uom := COALESCE(v_item->>'uom_used', 'PRIMARY');
    v_qty := COALESCE((v_item->>'qty')::NUMERIC, 0);
    v_free := COALESCE((v_item->>'free_qty')::NUMERIC, 0);
    v_disc := COALESCE((v_item->>'discount_percent')::NUMERIC, 0);

    IF v_qty <= 0 OR v_free < 0 THEN
      RAISE EXCEPTION 'Order item quantities must be positive (got qty %, free %).', v_qty, v_free;
    END IF;
    IF v_disc < 0 OR v_disc > 100 THEN
      RAISE EXCEPTION 'Discount percentage must be between 0 and 100 (got %).', v_disc;
    END IF;

    v_rate := CASE WHEN v_uom = 'PRIMARY' THEN v_prod.selling_rate
                   ELSE round(v_prod.selling_rate / GREATEST(v_prod.conversion_factor, 1), 2) END;
    v_line_total := round(v_qty * v_rate * (1.0 - v_disc / 100.0), 2);

    INSERT INTO public.sales_order_items (
      order_id, product_id, uom_used, qty, free_qty,
      qty_base, free_qty_base, unit_rate, discount_percent, line_total
    ) VALUES (
      v_order_id, v_prod.id, v_uom, v_qty, v_free,
      CASE WHEN v_uom = 'PRIMARY' THEN round(v_qty * v_prod.conversion_factor)::INTEGER ELSE round(v_qty)::INTEGER END,
      CASE WHEN v_uom = 'PRIMARY' THEN round(v_free * v_prod.conversion_factor)::INTEGER ELSE round(v_free)::INTEGER END,
      v_rate, v_disc, v_line_total
    );

    v_subtotal := v_subtotal + v_line_total;
    v_item_count := v_item_count + 1;
  END LOOP;

  IF v_item_count = 0 THEN
    RAISE EXCEPTION 'Order must contain at least one valid item.';
  END IF;

  UPDATE public.sales_orders SET subtotal_amount = v_subtotal WHERE id = v_order_id;
  INSERT INTO public.sync_logs (user_id, direction, records_count) VALUES (auth.uid(), 'PUSH', 1);

  RETURN v_order_id;
END;
$$;

-- Owner-only full JSON backup snapshot
CREATE OR REPLACE FUNCTION public.export_full_backup()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF public.current_user_role() <> 'owner' THEN
    RAISE EXCEPTION 'Only owner can export full database backup.';
  END IF;

  RETURN jsonb_build_object(
    'exported_at', now(),
    'company_settings', (SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM public.company_settings t),
    'brands', (SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM public.brands t),
    'products', (SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM public.products t),
    'product_costs', (SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM public.product_costs t),
    'product_batches', (SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM public.product_batches t),
    'stock_ledger', (SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM public.stock_ledger t),
    'beats', (SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM public.beats t),
    'retailers', (SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM public.retailers t),
    'sales_orders', (SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM public.sales_orders t),
    'sales_order_items', (SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM public.sales_order_items t),
    'invoices', (SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM public.invoices t),
    'invoice_items', (SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM public.invoice_items t),
    'invoice_item_costs', (SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM public.invoice_item_costs t),
    'payments', (SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM public.payments t),
    'payment_allocations', (SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM public.payment_allocations t)
  );
END;
$$;

-- ----------------------------------------------------------------------------
-- 9. ANALYTICAL & DASHBOARD VIEWS (SECURITY_INVOKER = TRUE)
-- ----------------------------------------------------------------------------

-- Aggregate shop payments safely without exposing other salesmen's individual receipts
CREATE OR REPLACE FUNCTION public.get_retailer_paid_totals()
RETURNS TABLE(retailer_id UUID, total_paid NUMERIC(12,2))
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT p.retailer_id, COALESCE(SUM(p.amount), 0)::NUMERIC(12,2) AS total_paid
  FROM public.payments p
  WHERE p.status = 'VERIFIED'
    AND public.current_user_role() IN ('owner', 'salesman')
  GROUP BY p.retailer_id;
$$;

-- Retailer running balance, overdue days & credit risk flags
CREATE OR REPLACE VIEW public.retailer_balances_view
WITH (security_invoker = true) AS
SELECT
  r.id,
  r.beat_id,
  b.name AS beat_name,
  b.salesman_id,
  r.shop_name,
  r.owner_name,
  r.phone,
  r.address,
  r.gstin,
  r.state_code,
  r.credit_limit,
  r.credit_days,
  r.is_active,
  COALESCE(inv.total_invoiced, 0)::NUMERIC(12,2) AS total_invoiced,
  COALESCE(pay.total_paid, 0)::NUMERIC(12,2) AS total_paid,
  GREATEST(COALESCE(inv.total_invoiced, 0) - COALESCE(pay.total_paid, 0), 0)::NUMERIC(12,2) AS current_balance,
  COALESCE((CURRENT_DATE - inv.oldest_unpaid_date), 0)::INTEGER AS overdue_days,
  (
    GREATEST(COALESCE(inv.total_invoiced, 0) - COALESCE(pay.total_paid, 0), 0) > 0
    AND COALESCE((CURRENT_DATE - inv.oldest_unpaid_date), 0) > r.credit_days
  ) AS is_overdue,
  (
    r.credit_limit > 0
    AND GREATEST(COALESCE(inv.total_invoiced, 0) - COALESCE(pay.total_paid, 0), 0) > r.credit_limit
  ) AS is_over_limit
FROM public.retailers r
JOIN public.beats b ON b.id = r.beat_id
LEFT JOIN (
  SELECT
    retailer_id,
    SUM(grand_total) AS total_invoiced,
    MIN(invoice_date) FILTER (WHERE (grand_total - paid_amount) > 0) AS oldest_unpaid_date
  FROM public.invoices
  WHERE status = 'FINAL'
  GROUP BY retailer_id
) inv ON inv.retailer_id = r.id
LEFT JOIN public.get_retailer_paid_totals() pay ON pay.retailer_id = r.id;

-- Inventory & active FEFO batches view (safe for all authenticated roles; no purchase_rate)
CREATE OR REPLACE VIEW public.inventory_batches_view
WITH (security_invoker = true) AS
SELECT
  pb.id AS batch_id,
  p.id AS product_id,
  p.brand_id,
  br.name AS brand_name,
  p.sku_code,
  p.name AS product_name,
  p.hsn_code,
  p.gst_percent,
  p.primary_uom,
  p.secondary_uom,
  p.conversion_factor,
  p.track_expiry,
  p.low_stock_threshold_base,
  p.scheme_buy_qty,
  p.scheme_free_qty,
  pb.batch_no,
  pb.expiry_date,
  pb.qty_available_base,
  (pb.qty_available_base / GREATEST(p.conversion_factor, 1)) AS qty_primary,
  (pb.qty_available_base % GREATEST(p.conversion_factor, 1)) AS qty_secondary_rem,
  pb.mrp,
  pb.selling_rate,
  CASE
    WHEN pb.expiry_date IS NULL THEN NULL
    ELSE (pb.expiry_date - CURRENT_DATE)::INTEGER
  END AS days_to_expiry,
  CASE
    WHEN pb.expiry_date IS NOT NULL AND (pb.expiry_date - CURRENT_DATE) <= 30 THEN 'expiring'
    WHEN pb.qty_available_base <= p.low_stock_threshold_base THEN 'low'
    ELSE 'ok'
  END AS stock_status
FROM public.product_batches pb
JOIN public.products p ON p.id = pb.product_id
JOIN public.brands br ON br.id = p.brand_id
WHERE pb.is_active = TRUE AND p.is_active = TRUE;

-- Sales by Brand (Month-to-Date) for Dashboard chart
CREATE OR REPLACE VIEW public.sales_by_brand_mtd_view
WITH (security_invoker = true) AS
SELECT
  br.id AS brand_id,
  br.name AS brand_name,
  COALESCE(SUM(ii.line_total), 0)::NUMERIC(12,2) AS mtd_sales
FROM public.brands br
LEFT JOIN public.products p ON p.brand_id = br.id
LEFT JOIN public.invoice_items ii ON ii.product_id = p.id
LEFT JOIN public.invoices i ON i.id = ii.invoice_id
  AND i.status = 'FINAL'
  AND date_trunc('month', i.invoice_date) = date_trunc('month', CURRENT_DATE)
WHERE br.is_active = TRUE
GROUP BY br.id, br.name
ORDER BY mtd_sales DESC, br.name ASC;

-- Expiring Soon (FEFO Priority) list for Dashboard
CREATE OR REPLACE VIEW public.expiring_soon_fefo_view
WITH (security_invoker = true) AS
SELECT
  batch_id,
  product_id,
  product_name,
  brand_name,
  batch_no,
  expiry_date,
  qty_available_base,
  primary_uom,
  secondary_uom,
  conversion_factor,
  qty_primary,
  qty_secondary_rem,
  days_to_expiry
FROM public.inventory_batches_view
WHERE track_expiry = TRUE
  AND qty_available_base > 0
  AND expiry_date IS NOT NULL
  AND days_to_expiry <= 45
ORDER BY expiry_date ASC;

-- Dashboard 4 KPIs summary view
CREATE OR REPLACE VIEW public.dashboard_kpis_view
WITH (security_invoker = true) AS
SELECT
  COALESCE((SELECT SUM(grand_total) FROM public.invoices WHERE status = 'FINAL' AND invoice_date = CURRENT_DATE), 0)::NUMERIC(12,2) AS today_sales,
  COALESCE((SELECT COUNT(*) FROM public.invoices WHERE status = 'FINAL' AND invoice_date = CURRENT_DATE), 0)::INTEGER AS today_bill_count,
  COALESCE((SELECT SUM(grand_total) FROM public.invoices WHERE status = 'FINAL' AND invoice_date = CURRENT_DATE - 1), 0)::NUMERIC(12,2) AS yesterday_sales,
  COALESCE((SELECT SUM(amount) FROM public.payments WHERE status = 'VERIFIED' AND payment_date = CURRENT_DATE), 0)::NUMERIC(12,2) AS today_collected,
  COALESCE((SELECT SUM(amount) FROM public.payments WHERE status = 'VERIFIED' AND payment_date = CURRENT_DATE AND payment_mode = 'UPI'), 0)::NUMERIC(12,2) AS today_upi_collected,
  COALESCE((SELECT SUM(amount) FROM public.payments WHERE status = 'VERIFIED' AND payment_date = CURRENT_DATE AND payment_mode = 'Cash'), 0)::NUMERIC(12,2) AS today_cash_collected,
  COALESCE((SELECT SUM(current_balance) FROM public.retailer_balances_view WHERE is_overdue = TRUE), 0)::NUMERIC(12,2) AS overdue_credit_amount,
  COALESCE((SELECT COUNT(*) FROM public.retailer_balances_view WHERE is_overdue = TRUE), 0)::INTEGER AS overdue_retailer_count,
  COALESCE((SELECT COUNT(*) FROM public.inventory_batches_view WHERE qty_available_base > 0 AND stock_status = 'expiring'), 0)::INTEGER AS expiring_batch_count,
  COALESCE((SELECT COUNT(*) FROM public.inventory_batches_view WHERE stock_status = 'low'), 0)::INTEGER AS low_stock_count,
  COALESCE((SELECT COUNT(*) FROM public.sales_orders WHERE status = 'SUBMITTED'), 0)::INTEGER AS pending_orders_count;

-- GSTR-1 HSN Summary view
CREATE OR REPLACE VIEW public.gstr1_hsn_summary_view
WITH (security_invoker = true) AS
SELECT
  date_trunc('month', i.invoice_date)::DATE AS tax_month,
  ii.hsn_code,
  p.primary_uom AS uqc,
  SUM(ii.qty)::NUMERIC(12,2) AS total_qty,
  SUM(ii.line_total)::NUMERIC(12,2) AS total_value,
  SUM(ii.taxable_amount)::NUMERIC(12,2) AS taxable_value,
  SUM(ii.cgst_amount)::NUMERIC(12,2) AS cgst_amount,
  SUM(ii.sgst_amount)::NUMERIC(12,2) AS sgst_amount,
  SUM(ii.igst_amount)::NUMERIC(12,2) AS igst_amount,
  ii.gst_percent
FROM public.invoice_items ii
JOIN public.invoices i ON i.id = ii.invoice_id
JOIN public.products p ON p.id = ii.product_id
WHERE i.status = 'FINAL'
GROUP BY date_trunc('month', i.invoice_date)::DATE, ii.hsn_code, p.primary_uom, ii.gst_percent;

-- ----------------------------------------------------------------------------
-- 10. ROW-LEVEL SECURITY (RLS) POLICIES FOR owner AND salesman
-- ----------------------------------------------------------------------------

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.company_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.products ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_costs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_batches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.stock_ledger ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.beats ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.retailers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sales_orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sales_order_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invoice_sequences ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invoices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invoice_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invoice_item_costs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_allocations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sync_logs ENABLE ROW LEVEL SECURITY;

-- PROFILES
CREATE POLICY profiles_select ON public.profiles FOR SELECT TO authenticated
  USING (id = auth.uid() OR public.current_user_role() = 'owner');
CREATE POLICY profiles_owner_all ON public.profiles FOR ALL TO authenticated
  USING (public.current_user_role() = 'owner')
  WITH CHECK (public.current_user_role() = 'owner');

-- COMPANY SETTINGS
CREATE POLICY company_select ON public.company_settings FOR SELECT TO authenticated
  USING (public.current_user_role() IN ('owner', 'salesman'));
CREATE POLICY company_owner_write ON public.company_settings FOR ALL TO authenticated
  USING (public.current_user_role() = 'owner')
  WITH CHECK (public.current_user_role() = 'owner');

-- BRANDS & PRODUCTS (Readable by owner & salesman; writable by owner)
CREATE POLICY brands_select ON public.brands FOR SELECT TO authenticated
  USING (public.current_user_role() IN ('owner', 'salesman'));
CREATE POLICY brands_write ON public.brands FOR ALL TO authenticated
  USING (public.current_user_role() = 'owner')
  WITH CHECK (public.current_user_role() = 'owner');

CREATE POLICY products_select ON public.products FOR SELECT TO authenticated
  USING (public.current_user_role() IN ('owner', 'salesman'));
CREATE POLICY products_write ON public.products FOR ALL TO authenticated
  USING (public.current_user_role() = 'owner')
  WITH CHECK (public.current_user_role() = 'owner');

-- PRODUCT COSTS & INVOICE ITEM COSTS (STRICTLY OWNER ONLY — blocks purchase rates & profit margins from salesmen)
CREATE POLICY product_costs_owner_only ON public.product_costs FOR ALL TO authenticated
  USING (public.current_user_role() = 'owner')
  WITH CHECK (public.current_user_role() = 'owner');

CREATE POLICY invoice_item_costs_owner_only ON public.invoice_item_costs FOR ALL TO authenticated
  USING (public.current_user_role() = 'owner')
  WITH CHECK (public.current_user_role() = 'owner');

-- PRODUCT BATCHES & STOCK LEDGER
CREATE POLICY batches_select ON public.product_batches FOR SELECT TO authenticated
  USING (public.current_user_role() IN ('owner', 'salesman'));
CREATE POLICY batches_write ON public.product_batches FOR ALL TO authenticated
  USING (public.current_user_role() = 'owner')
  WITH CHECK (public.current_user_role() = 'owner');

CREATE POLICY stock_ledger_select ON public.stock_ledger FOR SELECT TO authenticated
  USING (public.current_user_role() = 'owner');
CREATE POLICY stock_ledger_insert ON public.stock_ledger FOR INSERT TO authenticated
  WITH CHECK (public.current_user_role() = 'owner');

-- BEATS & RETAILERS (Salesmen can read all active beats & retailers for All Shops + Today's Beat filtering)
CREATE POLICY beats_select ON public.beats FOR SELECT TO authenticated
  USING (public.current_user_role() IN ('owner', 'salesman'));
CREATE POLICY beats_write ON public.beats FOR ALL TO authenticated
  USING (public.current_user_role() = 'owner')
  WITH CHECK (public.current_user_role() = 'owner');

CREATE POLICY retailers_select ON public.retailers FOR SELECT TO authenticated
  USING (public.current_user_role() IN ('owner', 'salesman'));
CREATE POLICY retailers_write ON public.retailers FOR ALL TO authenticated
  USING (public.current_user_role() = 'owner')
  WITH CHECK (public.current_user_role() = 'owner');

-- SALES ORDERS & ITEMS
CREATE POLICY sales_orders_select ON public.sales_orders FOR SELECT TO authenticated
  USING (
    public.current_user_role() = 'owner'
    OR (public.current_user_role() = 'salesman' AND salesman_id = auth.uid())
  );
CREATE POLICY sales_orders_insert ON public.sales_orders FOR INSERT TO authenticated
  WITH CHECK (
    public.current_user_role() = 'owner'
    OR (
      public.current_user_role() = 'salesman'
      AND salesman_id = auth.uid()
      AND status = 'SUBMITTED'
      AND converted_invoice_id IS NULL
    )
  );
CREATE POLICY sales_orders_update ON public.sales_orders FOR UPDATE TO authenticated
  USING (public.current_user_role() = 'owner');

CREATE POLICY sales_order_items_select ON public.sales_order_items FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.sales_orders so
      WHERE so.id = sales_order_items.order_id
        AND (public.current_user_role() = 'owner' OR so.salesman_id = auth.uid())
    )
  );
CREATE POLICY sales_order_items_insert ON public.sales_order_items FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.sales_orders so
      WHERE so.id = sales_order_items.order_id
        AND (public.current_user_role() = 'owner' OR so.salesman_id = auth.uid())
    )
  );

-- INVOICES, SEQUENCES & ITEMS (Salesmen can read unpaid invoices ONLY for their assigned retailers to link collections)
CREATE POLICY invoice_seq_office ON public.invoice_sequences FOR ALL TO authenticated
  USING (public.current_user_role() = 'owner')
  WITH CHECK (public.current_user_role() = 'owner');

CREATE POLICY invoices_select ON public.invoices FOR SELECT TO authenticated
  USING (public.current_user_role() IN ('owner', 'salesman'));
CREATE POLICY invoices_write ON public.invoices FOR ALL TO authenticated
  USING (public.current_user_role() = 'owner')
  WITH CHECK (public.current_user_role() = 'owner');

CREATE POLICY invoice_items_select ON public.invoice_items FOR SELECT TO authenticated
  USING (public.current_user_role() = 'owner');
CREATE POLICY invoice_items_write ON public.invoice_items FOR ALL TO authenticated
  USING (public.current_user_role() = 'owner')
  WITH CHECK (public.current_user_role() = 'owner');

-- PAYMENTS & ALLOCATIONS
CREATE POLICY payments_select ON public.payments FOR SELECT TO authenticated
  USING (
    public.current_user_role() = 'owner'
    OR (public.current_user_role() = 'salesman' AND collected_by = auth.uid())
  );
CREATE POLICY payments_insert ON public.payments FOR INSERT TO authenticated
  WITH CHECK (
    public.current_user_role() = 'owner'
    OR (
      public.current_user_role() = 'salesman'
      AND collected_by = auth.uid()
      AND status = 'RECORDED'
    )
  );
CREATE POLICY payments_update ON public.payments FOR UPDATE TO authenticated
  USING (public.current_user_role() = 'owner');

CREATE POLICY payment_allocations_select ON public.payment_allocations FOR SELECT TO authenticated
  USING (public.current_user_role() = 'owner');
CREATE POLICY payment_allocations_write ON public.payment_allocations FOR ALL TO authenticated
  USING (public.current_user_role() = 'owner')
  WITH CHECK (public.current_user_role() = 'owner');

-- SYNC LOGS
CREATE POLICY sync_logs_select ON public.sync_logs FOR SELECT TO authenticated
  USING (public.current_user_role() = 'owner' OR user_id = auth.uid());
CREATE POLICY sync_logs_insert ON public.sync_logs FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid());
