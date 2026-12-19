import { test, expect } from "@playwright/test";
import { randomUUID } from "node:crypto";
import { getTestSupabaseClients } from "../tests/helpers/supabase-env";

test.describe.serial("IDMS Web Admin End-to-End Flows", () => {
  const { admin } = getTestSupabaseClients();
  const stamp = Date.now();
  const ownerEmail = `e2e.owner.${stamp}@idms-test.local`;
  const ownerPassword = "E2EOwner#2026";
  const brandName = `E2E Brand ${stamp}`;
  const productName = `E2E Biscuits ${stamp}`;
  const shopName = `E2E Kirana ${stamp}`;

  let tempOwnerId: string | null = null;
  let createdBrandId: string | null = null;
  let createdProductId: string | null = null;
  let createdRetailerId: string | null = null;
  let createdOrderId: string | null = null;
  let createdInvoiceId: string | null = null;
  let seqBeforeTest: { fy_code: string; last_seq: number } | null = null;

  test.beforeAll(async () => {
    const { data, error } = await admin.auth.admin.createUser({
      email: ownerEmail,
      password: ownerPassword,
      email_confirm: true,
      user_metadata: {
        full_name: "E2E Test Owner",
        role: "owner",
        territory_code: "HQ",
      },
    });
    if (error || !data.user) {
      throw new Error(`Failed to create E2E owner: ${error?.message}`);
    }
    tempOwnerId = data.user.id;

    // Ensure profile role is owner explicitly (handle_new_user defaults self-signups to salesman)
    const { error: profErr } = await admin.from("profiles").upsert({
      id: tempOwnerId,
      full_name: "E2E Test Owner",
      role: "owner",
      territory_code: "HQ",
      is_active: true,
    });
    if (profErr) {
      throw new Error(`Failed to promote E2E owner profile: ${profErr.message}`);
    }

    // Record current FY sequence so draft test invoice leaves sequences tidy in cleanup
    const { data: seqRows } = await admin
      .from("invoice_sequences")
      .select("fy_code, last_seq")
      .order("updated_at", { ascending: false })
      .limit(1);
    if (seqRows && seqRows[0]) {
      seqBeforeTest = seqRows[0];
    }
  });

  test.afterAll(async () => {
    if (createdInvoiceId) {
      await admin.from("invoices").delete().eq("id", createdInvoiceId);
    }
    if (seqBeforeTest) {
      await admin
        .from("invoice_sequences")
        .update({ last_seq: seqBeforeTest.last_seq })
        .eq("fy_code", seqBeforeTest.fy_code);
    }
    if (createdOrderId) {
      await admin.from("sales_orders").delete().eq("id", createdOrderId);
    }
    if (createdRetailerId) {
      await admin.from("payments").delete().eq("retailer_id", createdRetailerId);
      await admin.from("invoices").delete().eq("retailer_id", createdRetailerId);
      await admin.from("retailers").delete().eq("id", createdRetailerId);
    }
    if (createdProductId) {
      await admin.from("product_costs").delete().eq("product_id", createdProductId);
      await admin.from("products").delete().eq("id", createdProductId);
    }
    if (createdBrandId) {
      await admin.from("brands").delete().eq("id", createdBrandId);
    }
    if (tempOwnerId) {
      await admin.from("sync_logs").delete().eq("user_id", tempOwnerId);
      await admin.auth.admin.deleteUser(tempOwnerId);
    }
  });

  test("logs in, navigates all sidebar routes without console errors, creates masters, converts order to GST draft bill, and records payment", async ({
    page,
  }) => {
    const consoleErrors: string[] = [];
    const pageErrors: string[] = [];

    page.on("console", (msg) => {
      if (msg.type() === "error") {
        consoleErrors.push(`[console.error] ${msg.text()}`);
      }
    });
    page.on("pageerror", (err) => {
      pageErrors.push(`[pageerror] ${err.message}`);
    });

    // 1. Login
    await page.goto("/login");
    await page.fill("#email", ownerEmail);
    await page.fill("#password", ownerPassword);
    await page.click('button[type="submit"]');
    await page.waitForURL("**/");
    await expect(page.getByRole("heading", { name: "Distributor Overview" })).toBeVisible();

    // 2. Navigate every sidebar screen without console/page errors
    const routes: Array<{ path: string; heading: string }> = [
      { path: "/", heading: "Distributor Overview" },
      { path: "/orders", heading: "Incoming Field Orders" },
      { path: "/billing", heading: "New GST Invoice" },
      { path: "/inventory", heading: "Inventory & Batches" },
      { path: "/purchases", heading: "Purchases & Stock Inward Log" },
      { path: "/retailers", heading: "Retailers & Credit" },
      { path: "/beats", heading: "Beats, Shops & User Accounts" },
      { path: "/reports", heading: "GSTR-1" },
      { path: "/settings", heading: "Distributor & GSTIN Settings" },
    ];

    for (const r of routes) {
      await page.locator(`aside nav a[href="${r.path}"]`).click();
      await expect(page).toHaveURL(new RegExp(`${r.path === "/" ? "/$" : r.path}$`));
      await expect(page.getByRole("heading", { name: new RegExp(r.heading, "i") })).toBeVisible();
    }

    // 3. Create Brand + Product on /inventory
    await page.locator('aside nav a[href="/inventory"]').click();
    await expect(page).toHaveURL(/\/inventory$/);
    await page.getByRole("button", { name: "+ Add Product" }).click();

    const productModal = page.locator("div.fixed", { hasText: "Add Product SKU" });
    await productModal.getByPlaceholder("e.g. Britannia", { exact: true }).fill(brandName);
    await productModal.getByPlaceholder("e.g. Britannia Good Day Butter 200g").fill(productName);
    await productModal.getByPlaceholder("GD-BUT-200").fill(`E2E-${stamp}`);
    await productModal.getByPlaceholder("1905").fill("1905");
    // MRP, Selling Rate, Purchase Rate inputs
    const numInputs = productModal.locator('input[type="number"]');
    await numInputs.nth(0).fill("20");
    await numInputs.nth(1).fill("18");
    await numInputs.nth(2).fill("14");
    await productModal.getByRole("button", { name: "Save Product" }).click();
    await expect(productModal).toBeHidden();

    // Lookup IDs created via UI for cleanup & order seeding
    const { data: prodRow } = await admin
      .from("products")
      .select("id, brand_id")
      .eq("name", productName)
      .single();
    expect(prodRow).toBeTruthy();
    createdProductId = prodRow!.id;
    createdBrandId = prodRow!.brand_id;

    // 4. Create Retailer Shop on /retailers
    await page.locator('aside nav a[href="/retailers"]').click();
    await expect(page).toHaveURL(/\/retailers$/);
    await page.getByRole("button", { name: "+ Add Shop" }).click();

    const shopModal = page.locator("div.fixed", { hasText: "Add Retailer Shop" });
    await shopModal.locator("input").nth(0).fill(shopName); // Shop Name
    await shopModal.locator("input").nth(1).fill("Ramesh E2E"); // Owner
    await shopModal.locator("input").nth(2).fill("9876543210"); // Phone
    await shopModal.locator("input").nth(6).fill("E2E Market Road, Mumbai"); // Address
    await shopModal.getByRole("button", { name: "Save Shop" }).click();
    await expect(shopModal).toBeHidden();
    await expect(page.getByText(shopName).first()).toBeVisible();

    const { data: shopRow } = await admin
      .from("retailers")
      .select("id, beat_id")
      .eq("shop_name", shopName)
      .single();
    expect(shopRow).toBeTruthy();
    createdRetailerId = shopRow!.id;

    // Seed an incoming SUBMITTED field order for our new E2E shop + product
    const { data: anySalesman } = await admin
      .from("profiles")
      .select("id")
      .eq("role", "salesman")
      .limit(1)
      .maybeSingle();

    const orderNo = `ORD-E2E-${String(stamp).slice(-4)}`;
    const { data: ordRow, error: ordErr } = await admin
      .from("sales_orders")
      .insert({
        order_no: orderNo,
        client_tx_id: randomUUID(),
        retailer_id: createdRetailerId,
        beat_id: shopRow!.beat_id,
        salesman_id: anySalesman?.id ?? tempOwnerId,
        order_date: new Date().toISOString().slice(0, 10),
        status: "SUBMITTED",
        subtotal_amount: 180,
        notes: "E2E field order",
      })
      .select("id")
      .single();
    if (ordErr) throw new Error(ordErr.message);
    createdOrderId = ordRow.id;

    await admin.from("sales_order_items").insert({
      order_id: createdOrderId,
      product_id: createdProductId,
      uom_used: "PRIMARY",
      qty: 10,
      free_qty: 0,
      qty_base: 10,
      free_qty_base: 0,
      unit_rate: 18,
      discount_percent: 0,
      line_total: 180,
    });

    // 5. Convert Incoming Order to GST Bill on /orders -> /billing
    await page.locator('aside nav a[href="/orders"]').click();
    await expect(page).toHaveURL(/\/orders$/);
    const orderRow = page.locator("tr", { hasText: orderNo });
    await expect(orderRow).toBeVisible();
    await orderRow.getByRole("button", { name: "Convert to GST Bill" }).click();

    await expect(page).toHaveURL(new RegExp(`/billing\\?orderId=${createdOrderId}$`));
    await expect(page.locator(`input[value="${productName}"]`).first()).toBeVisible();
    await page.getByRole("button", { name: "Save Draft" }).click();
    await expect(page.getByText(/Saved Draft Invoice/i)).toBeVisible();

    const { data: invRow } = await admin
      .from("invoices")
      .select("id, status")
      .eq("sales_order_id", createdOrderId)
      .single();
    expect(invRow?.status).toBe("DRAFT");
    createdInvoiceId = invRow!.id;

    // Seed an unpaid FINAL receivable on our E2E shop so due-cap allows recording a payment cleanly
    const { error: finInvErr } = await admin.from("invoices").insert({
      invoice_no: `E2E/${String(stamp).slice(-6)}`,
      fy_code: "26-27",
      invoice_date: new Date().toISOString().slice(0, 10),
      retailer_id: createdRetailerId!,
      invoice_type: "B2C",
      supply_type: "INTRA_STATE",
      place_of_supply_state_code: "27",
      subtotal_amount: 500,
      taxable_amount: 500,
      grand_total: 500,
      paid_amount: 0,
      status: "FINAL",
      created_by: tempOwnerId,
    });
    if (finInvErr) throw new Error(`Failed to seed E2E due invoice: ${finInvErr.message}`);

    // 6. Record a Payment on /retailers for our E2E shop
    await page.locator('aside nav a[href="/retailers"]').click();
    await expect(page).toHaveURL(/\/retailers$/);
    const retailerRow = page.locator("tr", { hasText: shopName }).first();
    await retailerRow.getByRole("button", { name: "Record Payment" }).click();

    const payModal = page.locator("div.fixed", { hasText: "Record Payment" });
    await payModal.locator('input[type="number"]').fill("150");
    await payModal.locator('input[type="text"]').fill(`E2E-UTR-${stamp}`);
    await payModal.getByRole("button", { name: "Save & Auto-Allocate Bills" }).click();
    await expect(payModal).toBeHidden();
    await expect(page.getByText(`E2E-UTR-${stamp}`)).toBeVisible();

    expect(consoleErrors, `Unexpected browser console errors:\n${consoleErrors.join("\n")}`).toEqual([]);
    expect(pageErrors, `Unexpected uncaught page errors:\n${pageErrors.join("\n")}`).toEqual([]);
  });

  test("blocks salesman login on Web Admin and displays owner-only restriction message", async ({
    browser,
  }) => {
    const salesmanEmail = `e2e.salesman.${stamp}@idms-test.local`;
    const salesmanPassword = "E2ESalesman#2026";
    const { data: sData, error: sErr } = await admin.auth.admin.createUser({
      email: salesmanEmail,
      password: salesmanPassword,
      email_confirm: true,
      user_metadata: {
        full_name: "E2E Blocked Salesman",
        role: "salesman",
        territory_code: "FIELD",
      },
    });
    if (sErr || !sData.user) {
      throw new Error(`Failed to create temp salesman: ${sErr?.message}`);
    }

    const context = await browser.newContext();
    const page = await context.newPage();
    try {
      await page.goto("/login");
      await page.fill("#email", salesmanEmail);
      await page.fill("#password", salesmanPassword);
      await page.click('button[type="submit"]');

      await expect(page.locator('[role="alert"]:not(#__next-route-announcer__)')).toContainText(
        "Access restricted to Owners only"
      );
      await expect(page).toHaveURL(/\/login/);

      // Direct visit with owner_only query also renders restriction banner
      await page.goto("/login?error=owner_only");
      await expect(page.locator('[role="alert"]:not(#__next-route-announcer__)')).toContainText(
        "Access restricted to Owners only"
      );
    } finally {
      await context.close();
      await admin.auth.admin.deleteUser(sData.user.id);
    }
  });
});
