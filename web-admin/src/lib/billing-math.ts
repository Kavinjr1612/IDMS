export interface BillingLineInput {
  uid: string;
  productId: string;
  hsnCode: string;
  qty: number;
  freeQty: number;
  rate: number;
  discountPercent: number;
  gstPercent: number;
}

export interface HsnSummaryItem {
  hsn: string;
  taxable: number;
  cgst: number;
  sgst: number;
  igst: number;
  totalTax: number;
}

export interface InvoiceComputationResult {
  rowTotals: Map<string, number>;
  hsnBreakdown: HsnSummaryItem[];
  subtotal: number;
  totalDiscount: number;
  totalTaxable: number;
  totalCgst: number;
  totalSgst: number;
  totalIgst: number;
  totalGst: number;
  exactGrand: number;
  roundOff: number;
  grandTotal: number;
  freeUnits: number;
  stockDeductionUnits: number;
  activeItemCount: number;
}

export function round2(value: number): number {
  return Math.round((value + Number.EPSILON) * 100) / 100;
}

/**
 * Validates a billing line before submission; returns a descriptive error or null when valid.
 */
export function validateInvoiceLine(line: Pick<BillingLineInput, "productId" | "qty" | "freeQty" | "rate" | "discountPercent" | "gstPercent">): string | null {
  if (!line.productId) return "Product is required.";
  if (!Number.isFinite(line.qty) || line.qty < 0) return "Quantity cannot be negative.";
  if (!Number.isFinite(line.freeQty) || line.freeQty < 0) return "Free quantity cannot be negative.";
  if (line.qty <= 0 && line.freeQty <= 0) return "Quantity and free quantity cannot both be zero.";
  if (!Number.isFinite(line.rate) || line.rate < 0) return "Rate cannot be negative.";
  if (!Number.isFinite(line.discountPercent) || line.discountPercent < 0 || line.discountPercent > 100) {
    return "Discount percentage must be between 0 and 100.";
  }
  if (!Number.isFinite(line.gstPercent) || line.gstPercent < 0 || line.gstPercent > 28) {
    return "GST percentage must be between 0 and 28.";
  }
  return null;
}

/**
 * Computes GST line totals, CGST+SGST vs IGST split, HSN breakdown, and ₹1 round-off
 * matching PostgreSQL's `create_gst_invoice` logic.
 */
export function calculateGstInvoice(
  rows: BillingLineInput[],
  isInterState: boolean
): InvoiceComputationResult {
  let subtotal = 0;
  let totalDiscount = 0;
  let totalTaxable = 0;
  let totalCgst = 0;
  let totalSgst = 0;
  let totalIgst = 0;
  let freeUnits = 0;
  let stockDeductionUnits = 0;

  const rowTotals = new Map<string, number>();
  const hsnMap = new Map<string, HsnSummaryItem>();

  for (const r of rows) {
    const safeQty = Number.isFinite(r.qty) && r.qty > 0 ? r.qty : 0;
    const safeFree = Number.isFinite(r.freeQty) && r.freeQty > 0 ? r.freeQty : 0;
    const safeRate = Number.isFinite(r.rate) && r.rate >= 0 ? r.rate : 0;
    const safeDisc =
      Number.isFinite(r.discountPercent) && r.discountPercent >= 0
        ? Math.min(r.discountPercent, 100)
        : 0;
    const safeGst = Number.isFinite(r.gstPercent) && r.gstPercent >= 0 ? r.gstPercent : 0;

    const gross = round2(safeQty * safeRate);
    const discAmt = round2(gross * (safeDisc / 100));
    const taxable = round2(gross - discAmt);
    const gstAmt = round2(taxable * (safeGst / 100));
    const cgst = isInterState ? 0 : round2(gstAmt / 2);
    const sgst = isInterState ? 0 : round2(gstAmt - cgst);
    const igst = isInterState ? gstAmt : 0;
    const lineTotal = round2(taxable + gstAmt);

    rowTotals.set(r.uid, lineTotal);

    if (r.productId) {
      subtotal = round2(subtotal + gross);
      totalDiscount = round2(totalDiscount + discAmt);
      totalTaxable = round2(totalTaxable + taxable);
      totalCgst = round2(totalCgst + cgst);
      totalSgst = round2(totalSgst + sgst);
      totalIgst = round2(totalIgst + igst);
      freeUnits += safeFree;
      stockDeductionUnits += safeQty + safeFree;

      const hsn = (r.hsnCode || "0000").trim();
      const existing = hsnMap.get(hsn) ?? {
        hsn,
        taxable: 0,
        cgst: 0,
        sgst: 0,
        igst: 0,
        totalTax: 0,
      };
      existing.taxable = round2(existing.taxable + taxable);
      existing.cgst = round2(existing.cgst + cgst);
      existing.sgst = round2(existing.sgst + sgst);
      existing.igst = round2(existing.igst + igst);
      existing.totalTax = round2(existing.totalTax + gstAmt);
      hsnMap.set(hsn, existing);
    }
  }

  const totalGst = round2(totalCgst + totalSgst + totalIgst);
  const exactGrand = round2(totalTaxable + totalGst);
  const grandTotal = Math.round(exactGrand);
  const roundOff = round2(grandTotal - exactGrand);

  return {
    rowTotals,
    hsnBreakdown: Array.from(hsnMap.values()),
    subtotal,
    totalDiscount,
    totalTaxable,
    totalCgst,
    totalSgst,
    totalIgst,
    totalGst,
    exactGrand,
    roundOff,
    grandTotal,
    freeUnits,
    stockDeductionUnits,
    activeItemCount: rows.filter((r) => Boolean(r.productId && (r.qty > 0 || r.freeQty > 0))).length,
  };
}

export interface FefoBatchRecord {
  id: string;
  product_id: string;
  batch_no: string;
  expiry_date: string | null;
  created_at: string;
  qty_available_base: number;
  is_active: boolean;
}

export interface FefoAllocationSplit {
  batch_id: string;
  batch_no: string;
  paid_qty_base: number;
  free_qty_base: number;
  total_deducted_base: number;
}

export interface FefoLedgerEntry {
  product_id: string;
  batch_id: string;
  movement_type: "SALE";
  qty_delta_base: number;
}

/**
 * Simulates PostgreSQL FEFO batch deduction across active batches ordered by earliest expiry first.
 * Guarantees zero negative batch stock and returns immutable SALE stock_ledger entries matching batch deltas.
 */
export function allocateFefoBatches(
  batches: FefoBatchRecord[],
  productId: string,
  paidQtyBase: number,
  freeQtyBase: number
): {
  updatedBatches: FefoBatchRecord[];
  allocations: FefoAllocationSplit[];
  ledgerEntries: FefoLedgerEntry[];
} {
  if (paidQtyBase < 0 || freeQtyBase < 0) {
    throw new Error("Paid and free quantities must be non-negative.");
  }
  const needTotal = Math.round(paidQtyBase) + Math.round(freeQtyBase);
  if (needTotal <= 0) {
    throw new Error("Total requested quantity must be greater than zero.");
  }

  let remPaid = Math.round(paidQtyBase);
  let remFree = Math.round(freeQtyBase);

  const sortedCandidates = batches
    .filter((b) => b.product_id === productId && b.is_active && b.qty_available_base > 0)
    .slice()
    .sort((a, b) => {
      if (a.expiry_date && b.expiry_date) {
        const cmp = a.expiry_date.localeCompare(b.expiry_date);
        if (cmp !== 0) return cmp;
      } else if (a.expiry_date && !b.expiry_date) {
        return -1;
      } else if (!a.expiry_date && b.expiry_date) {
        return 1;
      }
      return a.created_at.localeCompare(b.created_at);
    });

  const allocations: FefoAllocationSplit[] = [];
  const ledgerEntries: FefoLedgerEntry[] = [];
  const deductedByBatchId = new Map<string, number>();

  for (const batch of sortedCandidates) {
    if (remPaid + remFree <= 0) break;
    const takeTotal = Math.min(batch.qty_available_base, remPaid + remFree);
    const takePaid = Math.min(takeTotal, remPaid);
    const takeFree = takeTotal - takePaid;

    remPaid -= takePaid;
    remFree -= takeFree;

    allocations.push({
      batch_id: batch.id,
      batch_no: batch.batch_no,
      paid_qty_base: takePaid,
      free_qty_base: takeFree,
      total_deducted_base: takeTotal,
    });
    ledgerEntries.push({
      product_id: productId,
      batch_id: batch.id,
      movement_type: "SALE",
      qty_delta_base: -takeTotal,
    });
    deductedByBatchId.set(batch.id, takeTotal);
  }

  if (remPaid + remFree > 0) {
    throw new Error(`Insufficient FEFO stock (short by ${remPaid + remFree} items)`);
  }

  const updatedBatches = batches.map((b) => {
    const ded = deductedByBatchId.get(b.id) ?? 0;
    const nextQty = b.qty_available_base - ded;
    if (nextQty < 0) {
      throw new Error(`Negative batch stock guard triggered on ${b.batch_no}`);
    }
    return { ...b, qty_available_base: nextQty };
  });

  return { updatedBatches, allocations, ledgerEntries };
}
