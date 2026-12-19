-- Migration: Allow linking extra cross-location shops to additional Beats without moving their home Beat
-- Safe to run in Supabase SQL Editor on an existing database.

CREATE TABLE IF NOT EXISTS public.beat_retailers (
  beat_id UUID NOT NULL REFERENCES public.beats(id) ON DELETE CASCADE,
  retailer_id UUID NOT NULL REFERENCES public.retailers(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (beat_id, retailer_id)
);

CREATE INDEX IF NOT EXISTS idx_beat_retailers_retailer ON public.beat_retailers(retailer_id);

ALTER TABLE public.beat_retailers ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS beat_retailers_select ON public.beat_retailers;
CREATE POLICY beat_retailers_select ON public.beat_retailers FOR SELECT TO authenticated
  USING (
    public.current_user_role() = 'owner'
    OR (
      public.current_user_role() = 'salesman'
      AND EXISTS (SELECT 1 FROM public.beats b WHERE b.id = beat_retailers.beat_id AND b.salesman_id = auth.uid())
    )
  );

DROP POLICY IF EXISTS beat_retailers_write ON public.beat_retailers;
CREATE POLICY beat_retailers_write ON public.beat_retailers FOR ALL TO authenticated
  USING (public.current_user_role() = 'owner')
  WITH CHECK (public.current_user_role() = 'owner');

-- Update retailers_select so salesmen see both their home-beat shops and any extra linked shops
DROP POLICY IF EXISTS retailers_select ON public.retailers;
CREATE POLICY retailers_select ON public.retailers FOR SELECT TO authenticated
  USING (
    public.current_user_role() = 'owner'
    OR (
      public.current_user_role() = 'salesman'
      AND (
        EXISTS (SELECT 1 FROM public.beats b WHERE b.id = retailers.beat_id AND b.salesman_id = auth.uid())
        OR EXISTS (
          SELECT 1 FROM public.beat_retailers br
          JOIN public.beats b ON b.id = br.beat_id
          WHERE br.retailer_id = retailers.id AND b.salesman_id = auth.uid()
        )
      )
    )
  );

-- Update invoices_select so salesmen can view open bills for linked cross-location shops when collecting
DROP POLICY IF EXISTS invoices_select ON public.invoices;
CREATE POLICY invoices_select ON public.invoices FOR SELECT TO authenticated
  USING (
    public.current_user_role() = 'owner'
    OR (
      public.current_user_role() = 'salesman'
      AND (
        EXISTS (
          SELECT 1 FROM public.retailers r
          JOIN public.beats b ON b.id = r.beat_id
          WHERE r.id = invoices.retailer_id AND b.salesman_id = auth.uid()
        )
        OR EXISTS (
          SELECT 1 FROM public.beat_retailers br
          JOIN public.beats b ON b.id = br.beat_id
          WHERE br.retailer_id = invoices.retailer_id AND b.salesman_id = auth.uid()
        )
      )
    )
  );

-- Allow salesman collections on retailers linked via home beat OR beat_retailers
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

  IF v_role = 'salesman' THEN
    IF NOT (
      EXISTS (
        SELECT 1 FROM public.retailers r
        JOIN public.beats b ON b.id = r.beat_id
        WHERE r.id = p_retailer_id AND b.salesman_id = auth.uid()
      )
      OR EXISTS (
        SELECT 1 FROM public.beat_retailers br
        JOIN public.beats b ON b.id = br.beat_id
        WHERE br.retailer_id = p_retailer_id AND b.salesman_id = auth.uid()
      )
    ) THEN
      RAISE EXCEPTION 'Salesman can only record collections for assigned beat retailers.';
    END IF;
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

-- Allow salesman order sync for retailers linked via home beat OR beat_retailers
CREATE OR REPLACE FUNCTION public.sync_salesman_order(
  p_client_tx_id UUID,
  p_retailer_id UUID,
  p_order_date DATE,
  p_notes TEXT,
  p_items JSONB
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
   WHERE r.id = p_retailer_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Retailer % not found', p_retailer_id;
  END IF;

  IF v_role = 'salesman' THEN
    SELECT b.id INTO v_matched_beat_id
      FROM public.beats b
     WHERE b.salesman_id = auth.uid()
       AND (
         b.id = v_retailer.beat_id
         OR EXISTS (
           SELECT 1 FROM public.beat_retailers br
           WHERE br.beat_id = b.id AND br.retailer_id = p_retailer_id
         )
       )
     ORDER BY (b.id = v_retailer.beat_id) DESC
     LIMIT 1;

    IF v_matched_beat_id IS NULL THEN
      RAISE EXCEPTION 'Cannot book order for retailer outside assigned beat.';
    END IF;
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
