import { describe, expect, it } from "vitest";
import { allocateFefoBatches, type FefoBatchRecord } from "../src/lib/billing-math";
import { getTestSupabaseClients } from "./helpers/supabase-env";

describe("FEFO Inventory Logic & Ledger Consistency", () => {
  const sampleBatches = (): FefoBatchRecord[] => [
    {
      id: "batch-later",
      product_id: "prod-1",
      batch_no: "BCH-2027-06",
      expiry_date: "2027-06-01",
      created_at: "2026-12-01T10:00:00Z",
      qty_available_base: 20,
      is_active: true,
    },
    {
      id: "batch-earliest",
      product_id: "prod-1",
      batch_no: "BCH-2026-12",
      expiry_date: "2026-12-25",
      created_at: "2026-12-05T10:00:00Z",
      qty_available_base: 8,
      is_active: true,
    },
    {
      id: "batch-no-exp",
      product_id: "prod-1",
      batch_no: "BCH-NOEXP",
      expiry_date: null,
      created_at: "2026-12-02T10:00:00Z",
      qty_available_base: 10,
      is_active: true,
    },
  ];

  it("splits demand cleanly across Batch 1 then Batch 2 in earliest-expiry order without negative stock", () => {
    const initial = sampleBatches();
    // Sell 12 paid + 3 free = 15 items total (exceeds Batch 1's 8 items)
    const { updatedBatches, allocations, ledgerEntries } = allocateFefoBatches(
      initial,
      "prod-1",
      12,
      3
    );

    expect(allocations).toHaveLength(2);
    expect(allocations[0]).toEqual({
      batch_id: "batch-earliest",
      batch_no: "BCH-2026-12",
      paid_qty_base: 8,
      free_qty_base: 0,
      total_deducted_base: 8,
    });
    expect(allocations[1]).toEqual({
      batch_id: "batch-later",
      batch_no: "BCH-2027-06",
      paid_qty_base: 4,
      free_qty_base: 3,
      total_deducted_base: 7,
    });

    const b1 = updatedBatches.find((b) => b.id === "batch-earliest")!;
    const b2 = updatedBatches.find((b) => b.id === "batch-later")!;
    const b3 = updatedBatches.find((b) => b.id === "batch-no-exp")!;
    expect(b1.qty_available_base).toBe(0);
    expect(b2.qty_available_base).toBe(13);
    expect(b3.qty_available_base).toBe(10); // untouched non-expiring batch comes last

    // Every batch stays non-negative and ledger deltas match total deducted stock
    for (const b of updatedBatches) {
      expect(b.qty_available_base).toBeGreaterThanOrEqual(0);
    }
    const ledgerDeltaSum = ledgerEntries.reduce((s, l) => s + l.qty_delta_base, 0);
    expect(ledgerDeltaSum).toBe(-15);

    const initialTotal = initial.reduce((s, b) => s + b.qty_available_base, 0);
    const updatedTotal = updatedBatches.reduce((s, b) => s + b.qty_available_base, 0);
    expect(updatedTotal - initialTotal).toBe(ledgerDeltaSum);
  });

  it("rejects insufficient stock across all batches cleanly", () => {
    const initial = sampleBatches(); // Total = 38 items
    expect(() => allocateFefoBatches(initial, "prod-1", 40, 0)).toThrow(/Insufficient FEFO stock/i);
  });

  it("live Supabase stock_ledger sums equal product_batches.qty_available_base for every batch", async () => {
    const { admin } = getTestSupabaseClients();
    const [batchesRes, ledgerRes] = await Promise.all([
      admin.from("product_batches").select("id, batch_no, qty_available_base"),
      admin.from("stock_ledger").select("batch_id, qty_delta_base"),
    ]);

    expect(batchesRes.error).toBeNull();
    expect(ledgerRes.error).toBeNull();

    const ledgerSumByBatch = new Map<string, number>();
    for (const entry of ledgerRes.data ?? []) {
      const prev = ledgerSumByBatch.get(entry.batch_id) ?? 0;
      ledgerSumByBatch.set(entry.batch_id, prev + Number(entry.qty_delta_base || 0));
    }

    for (const batch of batchesRes.data ?? []) {
      const expected = ledgerSumByBatch.get(batch.id) ?? 0;
      expect(Number(batch.qty_available_base)).toBe(expected);
      expect(Number(batch.qty_available_base)).toBeGreaterThanOrEqual(0);
    }
  });
});
