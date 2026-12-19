-- Migration: Keep DRAFT invoices off sequential GST invoice numbering and allow finalizing/deleting drafts
-- Safe to run in Supabase SQL Editor on an existing database.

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

  IF jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'Cannot create an invoice with zero line items.';
  END IF;

  SELECT * INTO v_company FROM public.company_settings WHERE id = 1;
  SELECT * INTO v_retailer FROM public.retailers WHERE id = p_retailer_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Retailer % not found', p_retailer_id;
  END IF;

  v_fy := public.get_indian_fy(p_invoice_date);

  IF p_status = 'DRAFT' THEN
    -- Keep official sequential GST invoice numbers unbroken until finalized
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

  -- Snapshot draft items into temp array via query before deleting placeholder rows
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
