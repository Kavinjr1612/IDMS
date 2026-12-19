-- Migration: Security, row-level locking, bounds validation & sync hardening
-- Safe to run in Supabase SQL Editor on an existing database.

-- ----------------------------------------------------------------------------
-- 1. HARDEN SELF-SIGNUP TRIGGER (never trust client metadata for role)
-- ----------------------------------------------------------------------------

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

-- ----------------------------------------------------------------------------
-- 2. HARDEN RETAILER STATE CODE DERIVATION (2 leading digits only)
-- ----------------------------------------------------------------------------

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

-- ----------------------------------------------------------------------------
-- 3. CONSTRAINTS & PARTIAL UNIQUE INDEXES
-- ----------------------------------------------------------------------------

ALTER TABLE public.sales_order_items
  DROP CONSTRAINT IF EXISTS sales_order_items_discount_check;
ALTER TABLE public.sales_order_items
  ADD CONSTRAINT sales_order_items_discount_check
  CHECK (discount_percent >= 0 AND discount_percent <= 100);

ALTER TABLE public.invoice_items
  DROP CONSTRAINT IF EXISTS invoice_items_discount_check;
ALTER TABLE public.invoice_items
  ADD CONSTRAINT invoice_items_discount_check
  CHECK (discount_percent >= 0 AND discount_percent <= 100);

ALTER TABLE public.invoice_items
  DROP CONSTRAINT IF EXISTS invoice_items_gst_check;
ALTER TABLE public.invoice_items
  ADD CONSTRAINT invoice_items_gst_check
  CHECK (gst_percent >= 0 AND gst_percent <= 28);

CREATE UNIQUE INDEX IF NOT EXISTS uq_invoices_sales_order_id
  ON public.invoices(sales_order_id)
  WHERE sales_order_id IS NOT NULL;

-- ----------------------------------------------------------------------------
-- 4. LOCK DOWN RLS FOR SALESMAN INSERTS
-- ----------------------------------------------------------------------------

DROP POLICY IF EXISTS sales_orders_insert ON public.sales_orders;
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

DROP POLICY IF EXISTS payments_insert ON public.payments;
CREATE POLICY payments_insert ON public.payments FOR INSERT TO authenticated
  WITH CHECK (
    public.current_user_role() = 'owner'
    OR (
      public.current_user_role() = 'salesman'
      AND collected_by = auth.uid()
      AND status = 'RECORDED'
    )
  );

-- ----------------------------------------------------------------------------
-- 5. LOCK DOWN INTERNAL ALLOCATION HELPER RPC
-- ----------------------------------------------------------------------------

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

-- ----------------------------------------------------------------------------
-- 6. ROW-LEVEL LOCKING ON PAYMENT RECORDING & VERIFICATION
-- ----------------------------------------------------------------------------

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

  -- Serialize concurrent payments/verifications per retailer to prevent over-collection races
  PERFORM 1 FROM public.retailers WHERE id = p_retailer_id AND is_active = TRUE FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Retailer % not found or inactive.', p_retailer_id;
  END IF;

  -- Re-check idempotency after acquiring retailer row lock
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

  -- Lock retailer row before checking v_max_due to prevent concurrent over-verification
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

-- ----------------------------------------------------------------------------
-- 7. HARDEN create_gst_invoice (ORDER LOCK + ITEM BOUNDS BEFORE SEQUENCE)
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.create_gst_invoice(
  p_retailer_id UUID,
  p_invoice_date DATE DEFAULT CURRENT_DATE,
  p_invoice_type TEXT DEFAULT 'B2B',
  p_sales_order_id UUID DEFAULT NULL,
  p_status TEXT DEFAULT 'FINAL',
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

  -- Lock and validate sales order before consuming an invoice sequence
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

  -- Pre-validate all line items BEFORE incrementing invoice_sequences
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
    v_inv_no := 'DRAFT/' || upper(substring(gen_random_uuid()::TEXT from 1 for 6));
  ELSE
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

        INSERT INTO public.invoice_item_costs (
          invoice_item_id, purchase_rate_base, cogs_amount, gross_profit
        ) VALUES (
          v_inv_item_id,
          v_purchase_rate_base,
          round((v_take_paid + v_take_free) * v_purchase_rate_base, 2),
          round(v_taxable - ((v_take_paid + v_take_free) * v_purchase_rate_base), 2)
        );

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

-- ----------------------------------------------------------------------------
-- 8. HARDEN sync_salesman_order (NON-EMPTY, ACTIVE SHOP, SERVER-DERIVED RATE)
-- ----------------------------------------------------------------------------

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

    -- Always derive authoritative selling rate from products master (ignore tampered client unit_rate)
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
