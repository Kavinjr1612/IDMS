import { describe, expect, it } from "vitest";
import {
  calculateGstInvoice,
  validateInvoiceLine,
  type BillingLineInput,
} from "../src/lib/billing-math";

describe("GST & Billing Math", () => {
  it("splits GST equally into CGST + SGST for same-state supply", () => {
    const lines: BillingLineInput[] = [
      {
        uid: "1",
        productId: "prod-1",
        hsnCode: "1905",
        qty: 10,
        freeQty: 0,
        rate: 100,
        discountPercent: 0,
        gstPercent: 18,
      },
    ];

    const res = calculateGstInvoice(lines, false);
    expect(res.subtotal).toBe(1000);
    expect(res.totalDiscount).toBe(0);
    expect(res.totalTaxable).toBe(1000);
    expect(res.totalCgst).toBe(90);
    expect(res.totalSgst).toBe(90);
    expect(res.totalIgst).toBe(0);
    expect(res.totalGst).toBe(180);
    expect(res.grandTotal).toBe(1180);
    expect(res.roundOff).toBe(0);
  });

  it("handles odd-paisa GST split cleanly without losing 1 paisa (CGST + SGST == total GST)", () => {
    const lines: BillingLineInput[] = [
      {
        uid: "1",
        productId: "prod-1",
        hsnCode: "1905",
        qty: 1,
        freeQty: 0,
        rate: 15.1,
        discountPercent: 0,
        gstPercent: 5, // 5% of 15.10 = 0.755 -> 0.76 -> CGST 0.38, SGST 0.38
      },
      {
        uid: "2",
        productId: "prod-2",
        hsnCode: "2501",
        qty: 1,
        freeQty: 0,
        rate: 10.2,
        discountPercent: 0,
        gstPercent: 5, // 5% of 10.20 = 0.51 -> CGST 0.26, SGST 0.25
      },
    ];

    const res = calculateGstInvoice(lines, false);
    expect(res.totalCgst + res.totalSgst).toBeCloseTo(res.totalGst, 2);
    expect(res.hsnBreakdown).toHaveLength(2);
  });

  it("routes 100% of tax into IGST for inter-state supply", () => {
    const lines: BillingLineInput[] = [
      {
        uid: "1",
        productId: "prod-1",
        hsnCode: "3401",
        qty: 5,
        freeQty: 0,
        rate: 200,
        discountPercent: 10, // gross 1000, disc 100, taxable 900
        gstPercent: 12, // GST 108
      },
    ];

    const res = calculateGstInvoice(lines, true);
    expect(res.subtotal).toBe(1000);
    expect(res.totalDiscount).toBe(100);
    expect(res.totalTaxable).toBe(900);
    expect(res.totalCgst).toBe(0);
    expect(res.totalSgst).toBe(0);
    expect(res.totalIgst).toBe(108);
    expect(res.grandTotal).toBe(1008);
  });

  it("counts Qty + Free Qty for stock deduction while billing only paid Qty", () => {
    const lines: BillingLineInput[] = [
      {
        uid: "1",
        productId: "prod-1",
        hsnCode: "2007",
        qty: 10,
        freeQty: 2,
        rate: 120,
        discountPercent: 0,
        gstPercent: 12,
      },
    ];

    const res = calculateGstInvoice(lines, false);
    expect(res.freeUnits).toBe(2);
    expect(res.stockDeductionUnits).toBe(12); // Qty + Free Qty
    expect(res.subtotal).toBe(1200); // Only 10 paid items billed
    expect(res.totalGst).toBe(144);
    expect(res.grandTotal).toBe(1344);
  });

  it("computes accurate round-off to nearest rupee (.49 down, .50 up)", () => {
    const downRes = calculateGstInvoice(
      [
        {
          uid: "1",
          productId: "p1",
          hsnCode: "1101",
          qty: 1,
          freeQty: 0,
          rate: 99.49,
          discountPercent: 0,
          gstPercent: 0,
        },
      ],
      false
    );
    expect(downRes.exactGrand).toBe(99.49);
    expect(downRes.grandTotal).toBe(99);
    expect(downRes.roundOff).toBe(-0.49);

    const upRes = calculateGstInvoice(
      [
        {
          uid: "1",
          productId: "p1",
          hsnCode: "1101",
          qty: 1,
          freeQty: 0,
          rate: 99.5,
          discountPercent: 0,
          gstPercent: 0,
        },
      ],
      false
    );
    expect(upRes.exactGrand).toBe(99.5);
    expect(upRes.grandTotal).toBe(100);
    expect(upRes.roundOff).toBe(0.5);
  });

  it("rejects negative, zero-total, and invalid discount/GST inputs", () => {
    expect(
      validateInvoiceLine({
        productId: "p1",
        qty: -1,
        freeQty: 0,
        rate: 100,
        discountPercent: 0,
        gstPercent: 18,
      })
    ).toMatch(/negative/i);

    expect(
      validateInvoiceLine({
        productId: "p1",
        qty: 1,
        freeQty: -2,
        rate: 100,
        discountPercent: 0,
        gstPercent: 18,
      })
    ).toMatch(/negative/i);

    expect(
      validateInvoiceLine({
        productId: "p1",
        qty: 0,
        freeQty: 0,
        rate: 100,
        discountPercent: 0,
        gstPercent: 18,
      })
    ).toMatch(/zero/i);

    expect(
      validateInvoiceLine({
        productId: "p1",
        qty: 5,
        freeQty: 0,
        rate: -50,
        discountPercent: 0,
        gstPercent: 18,
      })
    ).toMatch(/negative/i);

    expect(
      validateInvoiceLine({
        productId: "p1",
        qty: 5,
        freeQty: 0,
        rate: 100,
        discountPercent: 120,
        gstPercent: 18,
      })
    ).toMatch(/discount/i);

    expect(
      validateInvoiceLine({
        productId: "p1",
        qty: 5,
        freeQty: 0,
        rate: 100,
        discountPercent: 5,
        gstPercent: 18,
      })
    ).toBeNull();
  });
});
