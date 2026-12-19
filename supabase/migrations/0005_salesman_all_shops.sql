-- Migration: Allow salesmen to view all active shops & take orders/collections from All Shops tab
-- Purchase rates (product_costs, invoice_item_costs) and other salesmen's orders/payments remain restricted.
-- Safe to run in Supabase SQL Editor on an existing database.

DROP POLICY IF EXISTS beats_select ON public.beats;
CREATE POLICY beats_select ON public.beats FOR SELECT TO authenticated
  USING (public.current_user_role() IN ('owner', 'salesman'));

DROP POLICY IF EXISTS retailers_select ON public.retailers;
CREATE POLICY retailers_select ON public.retailers FOR SELECT TO authenticated
  USING (public.current_user_role() IN ('owner', 'salesman'));

DROP POLICY IF EXISTS invoices_select ON public.invoices;
CREATE POLICY invoices_select ON public.invoices FOR SELECT TO authenticated
  USING (public.current_user_role() IN ('owner', 'salesman'));

-- Helper so retailer_balances_view reflects true shop balance (including office/other payments)
-- without exposing other salesmen's individual payment rows via payments RLS
CREATE OR REPLACE FUNCTION public.get_retailer_paid_totals()
RETURNS TABLE(retailer_id UUID, total_paid NUMERIC(12,2))
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT p.retailer_id, COALESCE(SUM(p.amount), 0)::NUMERIC(12,2) AS total_paid
  FROM public.payments p
  WHERE p.status <> 'BOUNCED'
    AND public.current_user_role() IN ('owner', 'salesman')
  GROUP BY p.retailer_id;
$$;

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
  v_remaining NUMERIC(12,2) := p_amount;
  v_inv RECORD;
  v_alloc NUMERIC(12,2);
  v_inv_id UUID;
BEGIN
  IF v_role NOT IN ('owner', 'salesman') THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.retailers WHERE id = p_retailer_id AND is_active = TRUE) THEN
    RAISE EXCEPTION 'Retailer % not found or inactive.', p_retailer_id;
  END IF;

  IF p_client_tx_id IS NOT NULL THEN
    SELECT id INTO v_existing_id FROM public.payments WHERE client_tx_id = p_client_tx_id;
    IF v_existing_id IS NOT NULL THEN
      RETURN v_existing_id;
    END IF;
  END IF;

  v_receipt_no := 'RCP/' || to_char(CURRENT_DATE, 'YYMMDD') || '/' || upper(substring(gen_random_uuid()::TEXT from 1 for 5));

  INSERT INTO public.payments (
    receipt_no, client_tx_id, retailer_id, collected_by,
    payment_date, payment_mode, amount, reference_no, notes
  ) VALUES (
    v_receipt_no, p_client_tx_id, p_retailer_id, auth.uid(),
    p_payment_date, p_payment_mode, p_amount, COALESCE(p_reference_no, ''), COALESCE(p_notes, '')
  )
  RETURNING id INTO v_pay_id;

  IF array_length(p_invoice_ids, 1) > 0 THEN
    FOREACH v_inv_id IN ARRAY p_invoice_ids
    LOOP
      EXIT WHEN v_remaining <= 0;
      SELECT id, (grand_total - paid_amount) AS balance
        INTO v_inv
        FROM public.invoices
       WHERE id = v_inv_id AND retailer_id = p_retailer_id AND status = 'FINAL' AND (grand_total - paid_amount) > 0
       FOR UPDATE;
      IF FOUND THEN
        v_alloc := LEAST(v_remaining, v_inv.balance);
        INSERT INTO public.payment_allocations (payment_id, invoice_id, allocated_amount)
        VALUES (v_pay_id, v_inv.id, v_alloc);
        UPDATE public.invoices SET paid_amount = paid_amount + v_alloc WHERE id = v_inv.id;
        v_remaining := v_remaining - v_alloc;
      END IF;
    END LOOP;
  ELSE
    FOR v_inv IN
      SELECT id, (grand_total - paid_amount) AS balance
        FROM public.invoices
       WHERE retailer_id = p_retailer_id AND status = 'FINAL' AND (grand_total - paid_amount) > 0
       ORDER BY invoice_date ASC, created_at ASC
       FOR UPDATE
    LOOP
      EXIT WHEN v_remaining <= 0;
      v_alloc := LEAST(v_remaining, v_inv.balance);
      INSERT INTO public.payment_allocations (payment_id, invoice_id, allocated_amount)
      VALUES (v_pay_id, v_inv.id, v_alloc);
      UPDATE public.invoices SET paid_amount = paid_amount + v_alloc WHERE id = v_inv.id;
      v_remaining := v_remaining - v_alloc;
    END LOOP;
  END IF;

  IF p_client_tx_id IS NOT NULL THEN
    INSERT INTO public.sync_logs (user_id, direction, records_count) VALUES (auth.uid(), 'PUSH', 1);
  END IF;

  RETURN v_pay_id;
END;
$$;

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
BEGIN
  IF v_role NOT IN ('salesman', 'owner') THEN
    RAISE EXCEPTION 'Unauthorized';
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
    SELECT * INTO v_prod FROM public.products WHERE id = (v_item->>'product_id')::UUID;
    CONTINUE WHEN NOT FOUND;

    v_uom := COALESCE(v_item->>'uom_used', 'PRIMARY');
    v_qty := COALESCE((v_item->>'qty')::NUMERIC, 0);
    v_free := COALESCE((v_item->>'free_qty')::NUMERIC, 0);
    v_rate := COALESCE((v_item->>'unit_rate')::NUMERIC,
      CASE WHEN v_uom = 'PRIMARY' THEN v_prod.selling_rate
           ELSE round(v_prod.selling_rate / GREATEST(v_prod.conversion_factor, 1), 2) END);
    v_disc := COALESCE((v_item->>'discount_percent')::NUMERIC, 0);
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
  END LOOP;

  UPDATE public.sales_orders SET subtotal_amount = v_subtotal WHERE id = v_order_id;
  INSERT INTO public.sync_logs (user_id, direction, records_count) VALUES (auth.uid(), 'PUSH', 1);

  RETURN v_order_id;
END;
$$;
