"use client";

import React, { useEffect, useMemo, useState } from "react";
import { useRouter } from "next/navigation";
import { AppLayout } from "@/components/AppLayout";
import { createClient } from "@/lib/supabase/client";
import { formatDateIN, formatINRWhole } from "@/lib/format";
import type { SyncedOrderRow } from "@/types/database";

export default function IncomingOrdersPage() {
  const router = useRouter();
  const supabase = useMemo(() => createClient(), []);
  const [orders, setOrders] = useState<SyncedOrderRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [statusFilter, setStatusFilter] = useState<"SUBMITTED" | "ALL">("SUBMITTED");
  const [searchQuery, setSearchQuery] = useState("");

  useEffect(() => {
    let active = true;
    async function load() {
      setLoading(true);
      let query = supabase
        .from("sales_orders")
        .select(
          `
          id, order_no, order_date, status, subtotal_amount, notes, retailer_id,
          retailer:retailers(shop_name, beat:beats(name)),
          salesman:profiles(full_name),
          items:sales_order_items(id, product_id, uom_used, qty, free_qty, unit_rate, discount_percent)
        `
        )
        .order("created_at", { ascending: false })
        .limit(100);

      if (statusFilter === "SUBMITTED") {
        query = query.eq("status", "SUBMITTED");
      }

      const { data } = await query;
      if (!active) return;
      setOrders((data as unknown as SyncedOrderRow[] | null) ?? []);
      setLoading(false);
    }
    load();
    return () => {
      active = false;
    };
  }, [supabase, statusFilter]);

  async function handleCancelOrder(order: SyncedOrderRow) {
    if (!window.confirm(`Cancel order ${order.order_no} for ${order.retailer?.shop_name ?? "this shop"}?`)) {
      return;
    }
    const { data, error } = await supabase
      .from("sales_orders")
      .update({ status: "CANCELLED" })
      .eq("id", order.id)
      .eq("status", "SUBMITTED")
      .select("id")
      .maybeSingle();
    if (error) {
      alert(error.message);
      return;
    }
    if (!data) {
      alert("This order was already converted to a GST invoice or cancelled.");
      return;
    }
    setOrders((prev) =>
      statusFilter === "SUBMITTED"
        ? prev.filter((o) => o.id !== order.id)
        : prev.map((o) => (o.id === order.id ? { ...o, status: "CANCELLED" } : o))
    );
  }

  const filtered = useMemo(() => {
    const q = searchQuery.trim().toLowerCase();
    if (!q) return orders;
    return orders.filter(
      (o) =>
        o.order_no.toLowerCase().includes(q) ||
        (o.retailer?.shop_name ?? "").toLowerCase().includes(q) ||
        (o.salesman?.full_name ?? "").toLowerCase().includes(q)
    );
  }, [orders, searchQuery]);

  return (
    <AppLayout
      searchQuery={searchQuery}
      onSearchChange={setSearchQuery}
      searchPlaceholder="Search Order #, Shop, or Salesman..."
    >
      <main className="flex-1 p-gutter-xl max-w-[1440px] w-full mx-auto flex flex-col gap-gutter-lg">
        <div className="flex flex-wrap items-center justify-between gap-gutter-md">
          <div>
            <h1 className="font-headline text-headline-lg text-on-surface">
              Incoming Field Orders
            </h1>
            <p className="font-body text-body-md text-on-surface-muted">
              Orders synced offline from salesman devices ready for GST invoice conversion
            </p>
          </div>
          <div className="inline-flex items-center bg-surface-subtle p-gutter-xs rounded border border-outline-subtle">
            <button
              type="button"
              onClick={() => setStatusFilter("SUBMITTED")}
              className={`px-gutter-md py-gutter-xs rounded-sm font-label text-label-sm ${
                statusFilter === "SUBMITTED"
                  ? "bg-primary text-on-primary"
                  : "text-on-surface-muted"
              }`}
            >
              Pending Conversion
            </button>
            <button
              type="button"
              onClick={() => setStatusFilter("ALL")}
              className={`px-gutter-md py-gutter-xs rounded-sm font-label text-label-sm ${
                statusFilter === "ALL" ? "bg-primary text-on-primary" : "text-on-surface-muted"
              }`}
            >
              All Orders
            </button>
          </div>
        </div>

        <section className="bg-surface border border-outline-subtle rounded-md shadow-sm overflow-hidden">
          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse">
              <thead className="bg-surface-subtle border-b border-outline-subtle">
                <tr>
                  <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Order ID
                  </th>
                  <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Date
                  </th>
                  <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Shop &amp; Beat
                  </th>
                  <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Salesman
                  </th>
                  <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted text-right">
                    SKUs
                  </th>
                  <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted text-right">
                    Order Total
                  </th>
                  <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Status
                  </th>
                  <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted text-right">
                    Action
                  </th>
                </tr>
              </thead>
              <tbody className="divide-y divide-outline-subtle">
                {filtered.length === 0 ? (
                  <tr>
                    <td
                      colSpan={8}
                      className="px-gutter-lg py-gutter-xl text-center font-body text-body-md text-on-surface-subtle"
                    >
                      {loading ? "Loading synced orders..." : "No field orders found."}
                    </td>
                  </tr>
                ) : (
                  filtered.map((o) => (
                    <tr key={o.id} className="hover:bg-surface-canvas">
                      <td className="px-gutter-lg py-gutter-md font-mono text-mono-md">
                        {o.order_no}
                      </td>
                      <td className="px-gutter-lg py-gutter-md text-body-sm tabular-nums">
                        {formatDateIN(o.order_date)}
                      </td>
                      <td className="px-gutter-lg py-gutter-md">
                        <div className="font-title text-title-sm text-on-surface">
                          {o.retailer?.shop_name ?? "—"}
                        </div>
                        <div className="font-body text-body-sm text-on-surface-subtle">
                          {o.retailer?.beat?.name ?? "—"}
                        </div>
                      </td>
                      <td className="px-gutter-lg py-gutter-md text-body-md text-on-surface-muted">
                        {o.salesman?.full_name ?? "—"}
                      </td>
                      <td className="px-gutter-lg py-gutter-md text-right tabular-nums">
                        {o.items?.length ?? 0}
                      </td>
                      <td className="px-gutter-lg py-gutter-md text-right font-label text-label-lg tabular-nums">
                        {formatINRWhole(o.subtotal_amount)}
                      </td>
                      <td className="px-gutter-lg py-gutter-md">
                        <span
                          className={`inline-flex px-gutter-sm py-0.5 rounded-full font-label text-label-sm ${
                            o.status === "SUBMITTED"
                              ? "bg-warning-container text-on-warning-container"
                              : o.status === "CANCELLED"
                                ? "bg-danger-container text-on-danger-container"
                                : "bg-success-container text-on-success-container"
                          }`}
                        >
                          {o.status === "SUBMITTED"
                            ? "Pending Bill"
                            : o.status === "CANCELLED"
                              ? "Cancelled"
                              : "Billed"}
                        </span>
                      </td>
                      <td className="px-gutter-lg py-gutter-md text-right">
                        {o.status === "SUBMITTED" ? (
                          <div className="inline-flex items-center gap-gutter-sm">
                            <button
                              type="button"
                              onClick={() => handleCancelOrder(o)}
                              className="px-gutter-sm py-gutter-xs rounded border border-danger/30 text-danger hover:bg-danger-container font-label text-label-sm"
                            >
                              Cancel
                            </button>
                            <button
                              type="button"
                              onClick={() => router.push(`/billing?orderId=${o.id}`)}
                              className="bg-primary hover:bg-primary-hover text-on-primary px-gutter-md py-gutter-xs rounded font-label text-label-md"
                            >
                              Convert to GST Bill
                            </button>
                          </div>
                        ) : o.status === "CANCELLED" ? (
                          <span className="font-label text-label-sm text-danger">Cancelled</span>
                        ) : (
                          <span className="font-label text-label-sm text-on-success-container">
                            GST Bill Ready
                          </span>
                        )}
                      </td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        </section>
      </main>
    </AppLayout>
  );
}
