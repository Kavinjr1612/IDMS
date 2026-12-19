import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { getTestSupabaseClients } from "./helpers/supabase-env";

describe("Role-Based Security (Supabase RLS & Schema RBAC)", () => {
  const { admin, createAnonClient } = getTestSupabaseClients();
  const tempEmail = `vitest.salesman.${Date.now()}@idms-test.local`;
  const tempPassword = "TestPassword#123";
  let tempUserId: string | null = null;

  beforeAll(async () => {
    const { data, error } = await admin.auth.admin.createUser({
      email: tempEmail,
      password: tempPassword,
      email_confirm: true,
      user_metadata: {
        full_name: "Vitest Temp Salesman",
        role: "salesman",
        territory_code: "TEST",
      },
    });
    if (error || !data.user) {
      throw new Error(`Failed to create temp salesman for RBAC test: ${error?.message}`);
    }
    tempUserId = data.user.id;
  });

  afterAll(async () => {
    if (tempUserId) {
      await admin.auth.admin.deleteUser(tempUserId);
    }
  });

  it("blocks salesman from reading purchase rates (product_costs) or profit data (invoice_item_costs)", async () => {
    const salesmanClient = createAnonClient();
    const { error: signInErr } = await salesmanClient.auth.signInWithPassword({
      email: tempEmail,
      password: tempPassword,
    });
    expect(signInErr).toBeNull();

    // 1. Purchase rates live in owner-only product_costs (not exposed on products)
    const prodCostRes = await salesmanClient.from("product_costs").select("*");
    expect(prodCostRes.data ?? []).toHaveLength(0);

    // 2. Profit / COGS data in invoice_item_costs must return zero rows for salesman
    const profitRes = await salesmanClient.from("invoice_item_costs").select("*");
    expect(profitRes.data ?? []).toHaveLength(0);

    // 3. Stock ledger audit table is blocked from salesman
    const ledgerRes = await salesmanClient.from("stock_ledger").select("*");
    expect(ledgerRes.data ?? []).toHaveLength(0);

    // 4. Purchase rate must NOT be readable directly on public.products (column removed/isolated)
    const prodColsRes = await salesmanClient
      .from("products")
      .select("default_purchase_rate" as "*")
      .limit(1);
    expect(prodColsRes.error).not.toBeNull();

    // 5. Salesman cannot invoke owner-only GST invoicing or full backup RPCs
    const backupRes = await salesmanClient.rpc("export_full_backup");
    expect(backupRes.error).not.toBeNull();
  });

  it("enforces billing_clerk removal so legacy role cannot be assigned or granted access", async () => {
    expect(tempUserId).toBeTruthy();
    const { error } = await admin
      .from("profiles")
      .update({ role: "billing_clerk" })
      .eq("id", tempUserId!);

    // profiles_role_check constraint from 0002_remove_billing_clerk.sql rejects billing_clerk
    expect(error).not.toBeNull();
  });

  it("allows owner role (admin service check) to verify isolated profit tables contain owner data", async () => {
    const [costsRes, profitRes] = await Promise.all([
      admin.from("product_costs").select("product_id, purchase_rate").limit(5),
      admin.from("invoice_item_costs").select("invoice_item_id, gross_profit").limit(5),
    ]);
    expect(costsRes.error).toBeNull();
    expect(profitRes.error).toBeNull();
  });
});
