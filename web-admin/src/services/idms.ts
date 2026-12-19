import { createClient } from "@/lib/supabase/client";
import type {
  Beat,
  Brand,
  CompanySettings,
  DashboardKPIs,
  ExpiringSoonFefo,
  InventoryBatchView,
  PaymentHistoryRow,
  Product,
  RetailerBalanceView,
  SalesByBrandMTD,
  StockLedgerEntry,
  SyncedOrderRow,
} from "@/types/database";

export async function fetchDashboardData() {
  const supabase = createClient();

  const [kpiRes, brandRes, fefoRes, ordersRes, pendingPayRes, balancesRes] = await Promise.all([
    supabase.from("dashboard_kpis_view").select("*").maybeSingle(),
    supabase.from("sales_by_brand_mtd_view").select("*").limit(8),
    supabase.from("expiring_soon_fefo_view").select("*").limit(6),
    supabase
      .from("sales_orders")
      .select(
        `
        id, order_no, order_date, status, subtotal_amount, notes, retailer_id,
        retailer:retailers(shop_name, beat:beats(name)),
        salesman:profiles(full_name),
        items:sales_order_items(id, product_id, uom_used, qty, free_qty, unit_rate, discount_percent)
      `
      )
      .eq("status", "SUBMITTED")
      .order("created_at", { ascending: false })
      .limit(20),
    supabase
      .from("payments")
      .select(
        `
        id, receipt_no, client_tx_id, retailer_id, collected_by, payment_date,
        payment_mode, amount, reference_no, notes, status, created_at,
        retailer:retailers(shop_name, beat:beats(name)),
        collector:profiles(full_name, role)
      `
      )
      .eq("status", "RECORDED")
      .order("created_at", { ascending: false })
      .limit(30),
    supabase.from("retailer_balances_view").select("id, current_balance").eq("is_active", true),
  ]);

  const balanceByRetailerId: Record<string, number> = {};
  for (const r of (balancesRes.data ?? []) as Array<{ id: string; current_balance: number }>) {
    balanceByRetailerId[r.id] = Number(r.current_balance || 0);
  }

  return {
    kpis: (kpiRes.data as DashboardKPIs | null) ?? null,
    salesByBrand: (brandRes.data as SalesByBrandMTD[] | null) ?? [],
    expiringSoon: (fefoRes.data as ExpiringSoonFefo[] | null) ?? [],
    pendingOrders: (ordersRes.data as unknown as SyncedOrderRow[] | null) ?? [],
    pendingPayments: (pendingPayRes.data as unknown as PaymentHistoryRow[] | null) ?? [],
    balanceByRetailerId,
    error: kpiRes.error || brandRes.error || fefoRes.error || ordersRes.error || pendingPayRes.error,
  };
}

export async function verifyPaymentOnServer(paymentId: string, verifiedAmount?: number) {
  const supabase = createClient();
  const { error } = await supabase.rpc("verify_payment_and_allocate", {
    p_payment_id: paymentId,
    p_verified_amount: verifiedAmount ?? null,
  });
  if (error) throw error;
}

export async function rejectPaymentOnServer(paymentId: string, reason = "") {
  const supabase = createClient();
  const { error } = await supabase.rpc("reject_recorded_payment", {
    p_payment_id: paymentId,
    p_reason: reason,
  });
  if (error) throw error;
}

export async function fetchBillingBootstrap(orderId?: string | null) {
  const supabase = createClient();

  const [companyRes, retailersRes, productsRes, batchesRes, nextNoRes, orderRes] =
    await Promise.all([
      supabase.from("company_settings").select("*").eq("id", 1).maybeSingle(),
      supabase
        .from("retailer_balances_view")
        .select("*")
        .eq("is_active", true)
        .order("shop_name"),
      supabase
        .from("products")
        .select("*, brand:brands(*)")
        .eq("is_active", true)
        .order("name"),
      supabase
        .from("inventory_batches_view")
        .select("*")
        .gt("qty_available_base", 0)
        .order("expiry_date", { ascending: true, nullsFirst: false }),
      supabase.rpc("preview_next_invoice_no"),
      orderId
        ? supabase
            .from("sales_orders")
            .select(
              `
              id, order_no, order_date, status, subtotal_amount, notes, retailer_id,
              items:sales_order_items(id, product_id, uom_used, qty, free_qty, unit_rate, discount_percent)
            `
            )
            .eq("id", orderId)
            .maybeSingle()
        : Promise.resolve({ data: null, error: null }),
    ]);

  return {
    company: (companyRes.data as CompanySettings | null) ?? null,
    retailers: (retailersRes.data as RetailerBalanceView[] | null) ?? [],
    products: (productsRes.data as unknown as Product[] | null) ?? [],
    batches: (batchesRes.data as InventoryBatchView[] | null) ?? [],
    nextInvoiceNo: (nextNoRes.data as string | null) ?? "INV/26-27/0001",
    prefillOrder: (orderRes.data as unknown as SyncedOrderRow | null) ?? null,
  };
}

export async function fetchInventoryData() {
  const supabase = createClient();
  const [brandsRes, productsRes, batchesRes] = await Promise.all([
    supabase.from("brands").select("*").eq("is_active", true).order("name"),
    supabase.from("products").select("*, brand:brands(*)").eq("is_active", true).order("name"),
    supabase
      .from("inventory_batches_view")
      .select("*")
      .order("expiry_date", { ascending: true, nullsFirst: false }),
  ]);

  return {
    brands: (brandsRes.data as Brand[] | null) ?? [],
    products: (productsRes.data as unknown as Product[] | null) ?? [],
    batches: (batchesRes.data as InventoryBatchView[] | null) ?? [],
  };
}

export async function fetchBatchLedger(batchId: string): Promise<StockLedgerEntry[]> {
  const supabase = createClient();
  const { data } = await supabase
    .from("stock_ledger")
    .select("*")
    .eq("batch_id", batchId)
    .order("created_at", { ascending: false })
    .limit(50);

  return (data as StockLedgerEntry[] | null) ?? [];
}

export async function fetchRetailersData() {
  const supabase = createClient();
  const today = new Date().toISOString().slice(0, 10);

  const [retailersRes, beatsRes, todayPayRes, recentPayRes] = await Promise.all([
    supabase.from("retailer_balances_view").select("*").eq("is_active", true).order("shop_name"),
    supabase.from("beats").select("*").eq("is_active", true).order("name"),
    supabase
      .from("payments")
      .select("amount, payment_mode, status")
      .eq("payment_date", today)
      .eq("status", "VERIFIED"),
    supabase
      .from("payments")
      .select(
        `
        id, receipt_no, client_tx_id, retailer_id, collected_by, payment_date,
        payment_mode, amount, reference_no, notes, status, created_at,
        retailer:retailers(shop_name, beat:beats(name)),
        collector:profiles(full_name, role)
      `
      )
      .order("payment_date", { ascending: false })
      .order("created_at", { ascending: false })
      .limit(50),
  ]);

  const todayPayments = (todayPayRes.data ?? []) as Array<{
    amount: number;
    payment_mode: string;
  }>;

  const collectedToday = todayPayments.reduce((s, p) => s + Number(p.amount || 0), 0);
  const upiToday = todayPayments
    .filter((p) => p.payment_mode === "UPI")
    .reduce((s, p) => s + Number(p.amount || 0), 0);
  const cashToday = todayPayments
    .filter((p) => p.payment_mode === "Cash")
    .reduce((s, p) => s + Number(p.amount || 0), 0);

  return {
    retailers: (retailersRes.data as RetailerBalanceView[] | null) ?? [],
    beats: (beatsRes.data as Beat[] | null) ?? [],
    collectedToday,
    upiToday,
    cashToday,
    recentPayments: (recentPayRes.data as unknown as PaymentHistoryRow[] | null) ?? [],
  };
}
