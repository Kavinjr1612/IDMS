import { randomUUID } from "node:crypto";
import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { getTestSupabaseClients } from "./helpers/supabase-env";

describe("Security, Locking & Bounds Hardening (0008)", () => {
  const { admin, createAnonClient } = getTestSupabaseClients();
  const stamp = Date.now();
  const ownerEmail = `vitest.owner.${stamp}@idms-test.local`;
  const salesmanEmail = `vitest.salesman.sec.${stamp}@idms-test.local`;
  const password = "TestPassword#123";

  let ownerId: string | null = null;
  let salesmanId: string | null = null;
  let brandId: string | null = null;
  let productId: string | null = null;
  let beatId: string | null = null;
  let retailerId: string | null = null;
  let orderId: string | null = null;
  let draftInvoiceId: string | null = null;

  beforeAll(async () => {
    const [oRes, sRes] = await Promise.all([
      admin.auth.admin.createUser({
        email: ownerEmail,
        password,
        email_confirm: true,
        user_metadata: { full_name: "Vitest Owner", role: "owner", territory_code: "HQ" },
      }),
      admin.auth.admin.createUser({
        email: salesmanEmail,
        password,
        email_confirm: true,
        user_metadata: { full_name: "Vitest Salesman", role: "salesman", territory_code: "TEST" },
      }),
    ]);
    if (oRes.error || !oRes.data.user) throw new Error(oRes.error?.message);
    if (sRes.error || !sRes.data.user) throw new Error(sRes.error?.message);
    ownerId = oRes.data.user.id;
    salesmanId = sRes.data.user.id;

    await admin.from("profiles").upsert({
      id: ownerId,
      full_name: "Vitest Owner",
      role: "owner",
      territory_code: "HQ",
      is_active: true,
    });

    const { data: brand, error: bErr } = await admin
      .from("brands")
      .insert({ name: `SecBrand-${stamp}` })
      .select("id")
      .single();
    if (bErr) throw new Error(bErr.message);
    brandId = brand.id;

    const { data: prod, error: pErr } = await admin
      .from("products")
      .insert({
        brand_id: brandId,
        name: `SecProduct-${stamp}`,
        hsn_code: "1905",
        gst_percent: 18,
        mrp: 100,
        selling_rate: 80,
      })
      .select("id")
      .single();
    if (pErr) throw new Error(pErr.message);
    productId = prod.id;

    const { data: beat, error: btErr } = await admin
      .from("beats")
      .insert({ name: `SecBeat-${stamp}`, salesman_id: salesmanId })
      .select("id")
      .single();
    if (btErr) throw new Error(btErr.message);
    beatId = beat.id;

    const { data: ret, error: rErr } = await admin
      .from("retailers")
      .insert({
        beat_id: beatId,
        shop_name: `SecShop-${stamp}`,
        state_code: "27",
      })
      .select("id")
      .single();
    if (rErr) throw new Error(rErr.message);
    retailerId = ret.id;
  });

  afterAll(async () => {
    if (draftInvoiceId) {
      await admin.from("invoices").delete().eq("id", draftInvoiceId);
    }
    if (orderId) {
      await admin.from("sales_orders").delete().eq("id", orderId);
    }
    if (retailerId) {
      await admin.from("payments").delete().eq("retailer_id", retailerId);
      await admin.from("invoices").delete().eq("retailer_id", retailerId);
      await admin.from("retailers").delete().eq("id", retailerId);
    }
    if (beatId) {
      await admin.from("beats").delete().eq("id", beatId);
    }
    if (productId) {
      await admin.from("products").delete().eq("id", productId);
    }
    if (brandId) {
      await admin.from("brands").delete().eq("id", brandId);
    }
    if (ownerId) await admin.auth.admin.deleteUser(ownerId);
    if (salesmanId) await admin.auth.admin.deleteUser(salesmanId);
  });

  it("rejects discount_percent > 100 and zero-quantity invoices in create_gst_invoice", async () => {
    const ownerClient = createAnonClient();
    const { error: signErr } = await ownerClient.auth.signInWithPassword({
      email: ownerEmail,
      password,
    });
    expect(signErr).toBeNull();

    const overDiscRes = await ownerClient.rpc("create_gst_invoice", {
      p_retailer_id: retailerId,
      p_status: "DRAFT",
      p_items: [
        {
          product_id: productId,
          uom_used: "PRIMARY",
          qty: 2,
          free_qty: 0,
          rate: 80,
          discount_percent: 150,
          gst_percent: 18,
          hsn_code: "1905",
        },
      ],
    });
    expect(overDiscRes.error).not.toBeNull();
    expect(overDiscRes.error?.message).toMatch(/discount/i);

    const zeroQtyRes = await ownerClient.rpc("create_gst_invoice", {
      p_retailer_id: retailerId,
      p_status: "DRAFT",
      p_items: [
        {
          product_id: productId,
          uom_used: "PRIMARY",
          qty: 0,
          free_qty: 0,
          rate: 80,
          discount_percent: 0,
          gst_percent: 18,
          hsn_code: "1905",
        },
      ],
    });
    expect(zeroQtyRes.error).not.toBeNull();
    expect(zeroQtyRes.error?.message).toMatch(/zero/i);
  });

  it("blocks double-conversion of the same sales_order_id", async () => {
    const ownerClient = createAnonClient();
    const { error: signErr } = await ownerClient.auth.signInWithPassword({
      email: ownerEmail,
      password,
    });
    expect(signErr).toBeNull();

    const { data: ord, error: ordErr } = await admin
      .from("sales_orders")
      .insert({
        order_no: `ORD-SEC-${String(stamp).slice(-4)}`,
        client_tx_id: randomUUID(),
        retailer_id: retailerId,
        beat_id: beatId,
        salesman_id: salesmanId,
        status: "SUBMITTED",
        subtotal_amount: 160,
      })
      .select("id")
      .single();
    expect(ordErr).toBeNull();
    orderId = ord!.id;

    // First conversion (as DRAFT to avoid mutating official FY sequence) succeeds
    const first = await ownerClient.rpc("create_gst_invoice", {
      p_retailer_id: retailerId,
      p_sales_order_id: orderId,
      p_status: "DRAFT",
      p_items: [
        {
          product_id: productId,
          uom_used: "PRIMARY",
          qty: 2,
          free_qty: 0,
          rate: 80,
          discount_percent: 0,
          gst_percent: 18,
          hsn_code: "1905",
        },
      ],
    });
    expect(first.error).toBeNull();
    const created = Array.isArray(first.data) ? first.data[0] : first.data;
    draftInvoiceId = created?.invoice_id ?? null;

    // Second conversion of the exact same sales_order_id must be rejected
    const second = await ownerClient.rpc("create_gst_invoice", {
      p_retailer_id: retailerId,
      p_sales_order_id: orderId,
      p_status: "DRAFT",
      p_items: [
        {
          product_id: productId,
          uom_used: "PRIMARY",
          qty: 2,
          free_qty: 0,
          rate: 80,
          discount_percent: 0,
          gst_percent: 18,
          hsn_code: "1905",
        },
      ],
    });
    expect(second.error).not.toBeNull();
    expect(second.error?.message).toMatch(/already|duplicate|uq_invoices_sales_order_id/i);
  });

  it("blocks salesman from directly inserting a VERIFIED payment or calling _allocate_verified_payment", async () => {
    const salesmanClient = createAnonClient();
    const { error: signErr } = await salesmanClient.auth.signInWithPassword({
      email: salesmanEmail,
      password,
    });
    expect(signErr).toBeNull();

    const directVerifiedInsert = await salesmanClient.from("payments").insert({
      receipt_no: `RCP-HACK-${String(stamp).slice(-5)}`,
      retailer_id: retailerId,
      collected_by: salesmanId,
      payment_mode: "Cash",
      amount: 5000,
      status: "VERIFIED",
    });
    expect(directVerifiedInsert.error).not.toBeNull();

    const directAllocRpc = await salesmanClient.rpc("_allocate_verified_payment", {
      p_payment_id: randomUUID(),
      p_retailer_id: retailerId,
      p_amount: 5000,
      p_invoice_ids: [],
    });
    expect(directAllocRpc.error).not.toBeNull();
  });
});
