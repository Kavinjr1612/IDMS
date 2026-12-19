export type UserRole = "owner" | "salesman";

export interface Profile {
  id: string;
  full_name: string;
  role: UserRole;
  phone: string | null;
  territory_code: string | null;
  is_active: boolean;
}

export interface CompanySettings {
  id: number;
  company_name: string;
  gstin: string;
  state_code: string;
  address: string;
  phone: string;
  email: string;
  invoice_prefix: string;
}

export interface Brand {
  id: string;
  name: string;
  code: string | null;
  is_active: boolean;
}

export interface Product {
  id: string;
  brand_id: string;
  sku_code: string | null;
  name: string;
  hsn_code: string;
  gst_percent: number;
  mrp: number;
  selling_rate: number;
  primary_uom: string;
  secondary_uom: string;
  conversion_factor: number;
  track_expiry: boolean;
  low_stock_threshold_base: number;
  scheme_buy_qty: number;
  scheme_free_qty: number;
  is_active: boolean;
  brand?: Brand;
}

export interface InventoryBatchView {
  batch_id: string;
  product_id: string;
  brand_id: string;
  brand_name: string;
  sku_code: string | null;
  product_name: string;
  hsn_code: string;
  gst_percent: number;
  primary_uom: string;
  secondary_uom: string;
  conversion_factor: number;
  track_expiry: boolean;
  low_stock_threshold_base: number;
  scheme_buy_qty: number;
  scheme_free_qty: number;
  batch_no: string;
  expiry_date: string | null;
  qty_available_base: number;
  qty_primary: number;
  qty_secondary_rem: number;
  mrp: number;
  selling_rate: number;
  days_to_expiry: number | null;
  stock_status: "ok" | "low" | "expiring";
}

export interface StockLedgerEntry {
  id: string;
  product_id: string;
  batch_id: string;
  movement_type: "INWARD" | "SALE" | "ADJUSTMENT_IN" | "ADJUSTMENT_OUT";
  qty_delta_base: number;
  balance_after_base: number;
  reference_type: string;
  reference_id: string | null;
  reference_no: string;
  notes: string | null;
  created_at: string;
}

export interface Beat {
  id: string;
  name: string;
  code: string | null;
  day_of_week: string | null;
  salesman_id: string | null;
  is_active: boolean;
}

export interface RetailerBalanceView {
  id: string;
  beat_id: string;
  beat_name: string;
  salesman_id: string | null;
  shop_name: string;
  owner_name: string;
  phone: string;
  address: string;
  gstin: string;
  state_code: string;
  credit_limit: number;
  credit_days: number;
  is_active: boolean;
  total_invoiced: number;
  total_paid: number;
  current_balance: number;
  overdue_days: number;
  is_overdue: boolean;
  is_over_limit: boolean;
}

export interface DashboardKPIs {
  today_sales: number;
  today_bill_count: number;
  yesterday_sales: number;
  today_collected: number;
  today_upi_collected: number;
  today_cash_collected: number;
  overdue_credit_amount: number;
  overdue_retailer_count: number;
  expiring_batch_count: number;
  low_stock_count: number;
  pending_orders_count: number;
}

export interface SalesByBrandMTD {
  brand_id: string;
  brand_name: string;
  mtd_sales: number;
}

export interface ExpiringSoonFefo {
  batch_id: string;
  product_id: string;
  product_name: string;
  brand_name: string;
  batch_no: string;
  expiry_date: string;
  qty_available_base: number;
  primary_uom: string;
  secondary_uom: string;
  conversion_factor: number;
  qty_primary: number;
  qty_secondary_rem: number;
  days_to_expiry: number;
}

export interface SyncedOrderRow {
  id: string;
  order_no: string;
  order_date: string;
  status: "SUBMITTED" | "CONVERTED_TO_INVOICE" | "CANCELLED";
  subtotal_amount: number;
  notes: string;
  retailer_id: string;
  retailer?: { shop_name: string; beat?: { name: string } | null } | null;
  salesman?: { full_name: string } | null;
  items?: Array<{
    id: string;
    product_id: string;
    uom_used: "PRIMARY" | "SECONDARY";
    qty: number;
    free_qty: number;
    unit_rate: number;
    discount_percent: number;
  }>;
}

export interface PaymentHistoryRow {
  id: string;
  receipt_no: string;
  client_tx_id: string | null;
  retailer_id: string;
  collected_by: string | null;
  payment_date: string;
  payment_mode: "Cash" | "UPI" | "Cheque" | "Bank Transfer";
  amount: number;
  reference_no: string;
  notes: string;
  status: "RECORDED" | "VERIFIED" | "BOUNCED";
  created_at: string;
  retailer?: { shop_name: string; beat?: { name: string } | null } | null;
  collector?: { full_name: string; role: UserRole } | null;
}
