-- Migration: Standardize all inventory and billing quantities to single unit ('Item')
-- Safe to run in Supabase SQL Editor on an existing database.

ALTER TABLE public.products
  ALTER COLUMN primary_uom SET DEFAULT 'Item',
  ALTER COLUMN secondary_uom SET DEFAULT 'Item',
  ALTER COLUMN conversion_factor SET DEFAULT 1;

-- Convert per-case rates to per-item rates using existing conversion_factor, then set factor = 1
UPDATE public.product_costs pc
   SET purchase_rate = round(pc.purchase_rate / GREATEST(p.conversion_factor, 1), 2),
       updated_at = now()
  FROM public.products p
 WHERE p.id = pc.product_id
   AND p.conversion_factor > 1;

UPDATE public.product_batches pb
   SET mrp = round(pb.mrp / GREATEST(p.conversion_factor, 1), 2),
       selling_rate = round(pb.selling_rate / GREATEST(p.conversion_factor, 1), 2),
       updated_at = now()
  FROM public.products p
 WHERE p.id = pb.product_id
   AND p.conversion_factor > 1;

-- Convert any pending (unbilled) sales_order_items to item quantities & item rates
UPDATE public.sales_order_items soi
   SET qty = soi.qty_base,
       free_qty = soi.free_qty_base,
       uom_used = 'PRIMARY',
       unit_rate = round(p.selling_rate / GREATEST(p.conversion_factor, 1), 2)
  FROM public.products p, public.sales_orders so
 WHERE soi.product_id = p.id
   AND so.id = soi.order_id
   AND so.status = 'SUBMITTED'
   AND p.conversion_factor > 1;

UPDATE public.products
   SET mrp = round(mrp / GREATEST(conversion_factor, 1), 2),
       selling_rate = round(selling_rate / GREATEST(conversion_factor, 1), 2),
       primary_uom = 'Item',
       secondary_uom = 'Item',
       conversion_factor = 1,
       updated_at = now()
 WHERE conversion_factor > 1
    OR primary_uom <> 'Item'
    OR secondary_uom <> 'Item';
