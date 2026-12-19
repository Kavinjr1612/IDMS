-- Migration: Payment collection due caps & 2-step Owner verification before changing shop due balances
-- Safe to run in Supabase SQL Editor on an existing database.

ALTER TABLE public.payments
  ADD COLUMN IF NOT EXISTS linked_invoice_ids UUID[] DEFAULT '{}'::UUID[];

-- Reconcile existing payments:
-- Fully allocated prior payments become VERIFIED; unallocated/overpaid RECORDED entries stay RECORDED for Owner review.
UPDATE public.payments p
   SET status = 'VERIFIED'
 WHERE p.status = 'RECORDED'
   AND EXISTS (
     SELECT 1
       FROM public.payment_allocations pa
      WHERE pa.payment_id = p.id
      GROUP BY pa.payment_id
     HAVING SUM(pa.allocated_amount) = p.amount
   );

DELETE FROM public.payment_allocations pa
USING public.payments p
WHERE pa.payment_id = p.id
  AND p.status <> 'VERIFIED';

UPDATE public.invoices i
   SET paid_amount = COALESCE((
     SELECT SUM(pa.allocated_amount)
       FROM public.payment_allocations pa
      WHERE pa.invoice_id = i.id
   ), 0);

-- Only VERIFIED payments reduce shop due balances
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

-- Only VERIFIED collections count toward official Today's Collected KPI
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

-- Record payment with strict due-cap guard & 2-step verification for salesmen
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

  IF NOT EXISTS (SELECT 1 FROM public.retailers WHERE id = p_retailer_id AND is_active = TRUE) THEN
    RAISE EXCEPTION 'Retailer % not found or inactive.', p_retailer_id;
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

  -- Compute max collectable due (never allow overpayments beyond shop unpaid bills)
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
