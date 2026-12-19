"use client";

import React, { useCallback, useEffect, useMemo, useState } from "react";
import { useRouter } from "next/navigation";
import { AppLayout } from "@/components/AppLayout";
import { PaymentVerifyModal } from "@/components/PaymentVerifyModal";
import { fetchDashboardData } from "@/services/idms";
import {
  formatDateIN,
  formatINR,
  formatINRCompact,
  formatINRWhole,
  formatItemsQty,
} from "@/lib/format";
import type {
  DashboardKPIs,
  ExpiringSoonFefo,
  PaymentHistoryRow,
  SalesByBrandMTD,
  SyncedOrderRow,
} from "@/types/database";

export default function DashboardPage() {
  const router = useRouter();
  const [searchQuery, setSearchQuery] = useState("");
  const [loading, setLoading] = useState(true);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [kpis, setKpis] = useState<DashboardKPIs | null>(null);
  const [salesByBrand, setSalesByBrand] = useState<SalesByBrandMTD[]>([]);
  const [expiringSoon, setExpiringSoon] = useState<ExpiringSoonFefo[]>([]);
  const [pendingOrders, setPendingOrders] = useState<SyncedOrderRow[]>([]);
  const [pendingPayments, setPendingPayments] = useState<PaymentHistoryRow[]>([]);
  const [balanceByRetailerId, setBalanceByRetailerId] = useState<Record<string, number>>({});
  const [verifyTarget, setVerifyTarget] = useState<PaymentHistoryRow | null>(null);

  const loadDashboard = useCallback(async () => {
    setLoading(true);
    const res = await fetchDashboardData();
    if (res.error) setErrorMsg(res.error.message);
    setKpis(res.kpis);
    setSalesByBrand(res.salesByBrand);
    setExpiringSoon(res.expiringSoon);
    setPendingOrders(res.pendingOrders);
    setPendingPayments(res.pendingPayments);
    setBalanceByRetailerId(res.balanceByRetailerId);
    setLoading(false);
  }, []);

  useEffect(() => {
    loadDashboard();
  }, [loadDashboard]);

  const filteredOrders = useMemo(() => {
    const q = searchQuery.trim().toLowerCase();
    if (!q) return pendingOrders;
    return pendingOrders.filter(
      (o) =>
        o.order_no.toLowerCase().includes(q) ||
        (o.retailer?.shop_name ?? "").toLowerCase().includes(q) ||
        (o.retailer?.beat?.name ?? "").toLowerCase().includes(q) ||
        (o.salesman?.full_name ?? "").toLowerCase().includes(q)
    );
  }, [pendingOrders, searchQuery]);

  const totalMtdSales = useMemo(
    () => salesByBrand.reduce((sum, b) => sum + Number(b.mtd_sales || 0), 0),
    [salesByBrand]
  );

  const maxBrandSales = useMemo(() => {
    const maxVal = Math.max(...salesByBrand.map((b) => Number(b.mtd_sales || 0)), 0);
    return maxVal > 0 ? maxVal * 1.15 : 100000;
  }, [salesByBrand]);

  const salesDeltaPct = useMemo(() => {
    if (!kpis || !kpis.yesterday_sales || kpis.yesterday_sales <= 0) return null;
    return ((kpis.today_sales - kpis.yesterday_sales) / kpis.yesterday_sales) * 100;
  }, [kpis]);

  const todayDisplay = formatDateIN(new Date());

  return (
    <AppLayout searchQuery={searchQuery} onSearchChange={setSearchQuery}>
      <main className="flex-1 p-gutter-xl max-w-[1440px] w-full mx-auto flex flex-col gap-section">
        {/* Page Title Row */}
        <div className="flex flex-wrap items-center justify-between gap-gutter-md">
          <div>
            <h1 className="font-headline text-headline-lg text-on-surface">
              Distributor Overview
            </h1>
            <p className="font-body text-body-md text-on-surface-muted">
              Daily sales, cash &amp; UPI collections, credit risk, and FEFO dispatch readiness
            </p>
          </div>
          <div className="flex items-center gap-gutter-sm bg-surface border border-outline-subtle rounded px-gutter-md py-gutter-sm">
            <span
              className="material-symbols-outlined text-[18px] text-on-surface-subtle"
              aria-hidden="true"
            >
              calendar_today
            </span>
            <span className="font-label text-label-md text-on-surface">{todayDisplay}</span>
          </div>
        </div>

        {errorMsg && (
          <div
            role="alert"
            className="bg-danger-container text-on-danger-container px-gutter-lg py-gutter-md rounded-md font-body text-body-sm"
          >
            Failed to load live metrics: {errorMsg}
          </div>
        )}

        {/* 1. Top Row: 4 KPI Cards */}
        <section
          aria-label="Key Performance Indicators"
          className="grid grid-cols-1 sm:grid-cols-2 xl:grid-cols-4 gap-gutter-lg items-stretch"
        >
          {/* KPI 1: Today's Sales */}
          <article className="h-full bg-surface border border-outline-subtle rounded-md p-gutter-xl shadow-sm flex flex-col justify-between gap-gutter-md">
            <header className="flex items-start justify-between gap-gutter-sm">
              <div>
                <h2 className="font-label text-label-md text-on-surface-muted">
                  Today&apos;s Sales
                </h2>
                <p className="font-headline text-headline-lg text-on-surface tabular-nums mt-gutter-xs">
                  {loading ? "—" : formatINRWhole(kpis?.today_sales ?? 0)}
                </p>
              </div>
              <div className="w-10 h-10 rounded bg-primary-container text-on-primary-container flex items-center justify-center shrink-0">
                <span className="material-symbols-outlined text-[20px]" aria-hidden="true">
                  trending_up
                </span>
              </div>
            </header>
            <div className="flex items-center gap-gutter-sm">
              <span
                role="status"
                className={`inline-flex items-center gap-gutter-xs px-gutter-sm py-gutter-xs rounded-full ${
                  salesDeltaPct !== null && salesDeltaPct < 0
                    ? "bg-danger-container text-on-danger-container"
                    : "bg-success-container text-on-success-container"
                }`}
              >
                <span className="font-label text-label-sm">
                  {salesDeltaPct === null
                    ? "Live"
                    : `${salesDeltaPct >= 0 ? "+" : ""}${salesDeltaPct.toFixed(1)}%`}
                </span>
              </span>
              <span className="font-body text-body-sm text-on-surface-subtle">
                {kpis?.today_bill_count ?? 0} GST bills today
              </span>
            </div>
          </article>

          {/* KPI 2: Cash/UPI Collected */}
          <article className="h-full bg-surface border border-outline-subtle rounded-md p-gutter-xl shadow-sm flex flex-col justify-between gap-gutter-md">
            <header className="flex items-start justify-between gap-gutter-sm">
              <div>
                <h2 className="font-label text-label-md text-on-surface-muted">
                  Cash/UPI Collected
                </h2>
                <p className="font-headline text-headline-lg text-on-surface tabular-nums mt-gutter-xs">
                  {loading ? "—" : formatINRWhole(kpis?.today_collected ?? 0)}
                </p>
              </div>
              <div className="w-10 h-10 rounded bg-success-container text-on-success-container flex items-center justify-center shrink-0">
                <span className="material-symbols-outlined text-[20px]" aria-hidden="true">
                  payments
                </span>
              </div>
            </header>
            <div className="flex items-center gap-gutter-sm">
              <span
                role="status"
                className="inline-flex items-center gap-gutter-xs px-gutter-sm py-gutter-xs rounded-full bg-success-container text-on-success-container"
              >
                <span className="font-label text-label-sm">Settled</span>
              </span>
              <span className="font-body text-body-sm text-on-surface-subtle tabular-nums">
                {formatINRWhole(kpis?.today_upi_collected ?? 0)} UPI ·{" "}
                {formatINRWhole(kpis?.today_cash_collected ?? 0)} Cash
              </span>
            </div>
          </article>

          {/* KPI 3: Pending Credit Overdue */}
          <article className="h-full bg-surface border border-outline-subtle rounded-md p-gutter-xl shadow-sm flex flex-col justify-between gap-gutter-md">
            <header className="flex items-start justify-between gap-gutter-sm">
              <div>
                <h2 className="font-label text-label-md text-on-surface-muted">
                  Pending Credit Overdue
                </h2>
                <p className="font-headline text-headline-lg text-danger tabular-nums mt-gutter-xs">
                  {loading ? "—" : formatINRWhole(kpis?.overdue_credit_amount ?? 0)}
                </p>
              </div>
              <div className="w-10 h-10 rounded bg-danger-container text-on-danger-container flex items-center justify-center shrink-0">
                <span className="material-symbols-outlined text-[20px]" aria-hidden="true">
                  account_balance_wallet
                </span>
              </div>
            </header>
            <div className="flex items-center gap-gutter-sm">
              <span
                role="status"
                className="inline-flex items-center gap-gutter-xs px-gutter-sm py-gutter-xs rounded-full bg-danger-container text-on-danger-container"
              >
                <span className="font-label text-label-sm">Overdue</span>
              </span>
              <span className="font-body text-body-sm text-on-surface-subtle">
                {kpis?.overdue_retailer_count ?? 0} retailers past credit days
              </span>
            </div>
          </article>

          {/* KPI 4: Low / Expiring Stock Alerts */}
          <article className="h-full bg-surface border border-outline-subtle rounded-md p-gutter-xl shadow-sm flex flex-col justify-between gap-gutter-md">
            <header className="flex items-start justify-between gap-gutter-sm">
              <div>
                <h2 className="font-label text-label-md text-on-surface-muted">
                  Low / Expiring Stock Alerts
                </h2>
                <p className="font-headline text-headline-lg text-on-surface tabular-nums mt-gutter-xs">
                  {loading
                    ? "—"
                    : `${(kpis?.expiring_batch_count ?? 0) + (kpis?.low_stock_count ?? 0)} items`}
                </p>
              </div>
              <div className="w-10 h-10 rounded bg-warning-container text-on-warning-container flex items-center justify-center shrink-0">
                <span className="material-symbols-outlined text-[20px]" aria-hidden="true">
                  warning
                </span>
              </div>
            </header>
            <div className="flex items-center gap-gutter-sm">
              <span
                role="status"
                className="inline-flex items-center gap-gutter-xs px-gutter-sm py-gutter-xs rounded-full bg-warning-container text-on-warning-container"
              >
                <span className="font-label text-label-sm">FEFO Priority</span>
              </span>
              <span className="font-body text-body-sm text-on-surface-subtle">
                {kpis?.expiring_batch_count ?? 0} expiring · {kpis?.low_stock_count ?? 0} low stock
              </span>
            </div>
          </article>
        </section>

        {/* 2. Middle Row: 2-Column Split */}
        <section
          aria-label="Brand Sales and FEFO Expiry Alerts"
          className="grid grid-cols-1 lg:grid-cols-12 gap-gutter-xl items-stretch"
        >
          {/* Left Column: Sales by Brand (This Month) */}
          <article className="lg:col-span-7 h-full bg-surface border border-outline-subtle rounded-md p-gutter-xl shadow-sm flex flex-col justify-between gap-gutter-lg">
            <header className="flex flex-wrap items-center justify-between gap-gutter-md">
              <div>
                <h2 className="font-title text-title-md text-on-surface">
                  Sales by Brand (This Month)
                </h2>
                <p className="font-body text-body-sm text-on-surface-subtle">
                  Net invoiced value across {salesByBrand.length} active FMCG principals
                </p>
              </div>
              <div className="text-right">
                <span className="font-label text-label-sm text-on-surface-subtle block">
                  Total MTD
                </span>
                <span className="font-title text-title-md text-primary tabular-nums">
                  {formatINRWhole(totalMtdSales)}
                </span>
              </div>
            </header>

            {salesByBrand.length === 0 ? (
              <div className="h-64 flex items-center justify-center border border-dashed border-outline-subtle rounded text-body-md text-on-surface-subtle">
                {loading
                  ? "Loading brand sales..."
                  : "No brands or month-to-date invoices recorded yet."}
              </div>
            ) : (
              <div className="flex flex-col gap-gutter-sm">
                <div className="relative h-64 flex items-end justify-between gap-gutter-lg pt-gutter-xl pb-gutter-sm pl-14 pr-gutter-sm border-b border-outline-subtle">
                  {/* Y-Axis Gridlines */}
                  <div className="absolute inset-0 left-14 flex flex-col justify-between pointer-events-none pb-gutter-sm pt-gutter-xl">
                    {[1, 0.66, 0.33, 0].map((ratio, idx) => (
                      <div
                        key={idx}
                        className={`${
                          ratio > 0 ? "border-t border-outline-subtle" : ""
                        } w-full relative`}
                      >
                        <span className="font-label text-label-sm text-on-surface-subtle tabular-nums absolute -left-14 -top-2">
                          {ratio === 0 ? "₹0" : formatINRCompact(maxBrandSales * ratio)}
                        </span>
                      </div>
                    ))}
                  </div>

                  {salesByBrand.map((b) => {
                    const val = Number(b.mtd_sales || 0);
                    const pct = Math.max(val > 0 ? 6 : 2, Math.min(100, (val / maxBrandSales) * 100));
                    return (
                      <div
                        key={b.brand_id}
                        className="relative z-10 flex-1 flex flex-col items-center justify-end h-full gap-gutter-xs"
                      >
                        <span className="font-label text-label-sm text-on-surface tabular-nums">
                          {formatINRCompact(val)}
                        </span>
                        <div
                          className="w-full max-w-[44px] bg-primary hover:bg-primary-hover rounded-t transition-colors duration-state-change"
                          style={{ height: `${pct}%` }}
                          title={`${b.brand_name}: ${formatINRWhole(val)}`}
                        />
                      </div>
                    );
                  })}
                </div>

                {/* X-Axis Brand Labels */}
                <div
                  className="grid gap-gutter-lg pl-14 pr-gutter-sm text-center"
                  style={{
                    gridTemplateColumns: `repeat(${salesByBrand.length}, minmax(0, 1fr))`,
                  }}
                >
                  {salesByBrand.map((b) => (
                    <span
                      key={b.brand_id}
                      className="font-label text-label-sm text-on-surface-muted truncate"
                      title={b.brand_name}
                    >
                      {b.brand_name}
                    </span>
                  ))}
                </div>
              </div>
            )}
          </article>

          {/* Right Column: Expiring Soon (FEFO Alert) */}
          <article className="lg:col-span-5 h-full bg-surface border border-outline-subtle rounded-md p-gutter-xl shadow-sm flex flex-col justify-between gap-gutter-md">
            <header className="flex items-center justify-between gap-gutter-md">
              <div>
                <h2 className="font-title text-title-md text-on-surface">
                  Expiring Soon (FEFO Alert)
                </h2>
                <p className="font-body text-body-sm text-on-surface-subtle">
                  First-Expired-First-Out batches needing priority dispatch
                </p>
              </div>
              <span
                role="status"
                className="inline-flex items-center gap-gutter-xs px-gutter-sm py-gutter-xs rounded-full bg-danger-container text-on-danger-container shrink-0"
              >
                <span className="font-label text-label-sm">
                  {expiringSoon.length} Batches
                </span>
              </span>
            </header>

            {expiringSoon.length === 0 ? (
              <div className="flex-1 flex items-center justify-center border border-dashed border-outline-subtle rounded p-gutter-lg text-body-sm text-on-surface-subtle">
                {loading
                  ? "Checking FEFO batch expiries..."
                  : "No active batches expiring within the next 45 days."}
              </div>
            ) : (
              <ul className="divide-y divide-outline-subtle flex-1">
                {expiringSoon.map((item) => {
                  const isCritical = item.days_to_expiry <= 7;
                  return (
                    <li
                      key={item.batch_id}
                      className="py-gutter-md first:pt-0 last:pb-0 flex items-center justify-between gap-gutter-md"
                    >
                      <div className="min-w-0">
                        <p className="font-title text-title-sm text-on-surface truncate">
                          {item.product_name}
                        </p>
                        <div className="flex items-center gap-gutter-sm mt-gutter-xs">
                          <span className="font-mono text-mono-sm text-on-surface-muted">
                            {item.batch_no}
                          </span>
                          <span className="font-body text-body-sm text-on-surface-subtle tabular-nums">
                            · {formatItemsQty(item.qty_available_base)} left
                          </span>
                        </div>
                      </div>
                      <span
                        role="status"
                        className={`inline-flex items-center px-gutter-sm py-gutter-xs rounded-full shrink-0 tabular-nums ${
                          isCritical
                            ? "bg-danger-container text-on-danger-container"
                            : "bg-warning-container text-on-warning-container"
                        }`}
                      >
                        <span className="font-label text-label-sm">
                          {item.days_to_expiry <= 0
                            ? "Expired"
                            : `${item.days_to_expiry} days left`}
                        </span>
                      </span>
                    </li>
                  );
                })}
              </ul>
            )}
          </article>
        </section>

        {/* 2.5 Pending Owner Payment Verifications (2-step safeguard) */}
        <section
          aria-label="Pending Payment Verifications"
          className="bg-surface border border-outline-subtle rounded-md shadow-sm overflow-hidden"
        >
          <div className="px-gutter-xl py-gutter-lg border-b border-outline-subtle flex flex-wrap items-center justify-between gap-gutter-md bg-warning-container/25">
            <div>
              <h2 className="font-title text-title-md text-on-surface">
                Pending Payment Verifications
              </h2>
              <p className="font-body text-body-sm text-on-surface-subtle">
                Salesman field collections stay pending here without changing shop Due until you confirm
              </p>
            </div>
            <span className="inline-flex items-center px-gutter-md py-gutter-xs rounded-full bg-warning-container text-on-warning-container font-label text-label-md tabular-nums">
              {pendingPayments.length} awaiting confirmation
            </span>
          </div>

          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse">
              <thead className="bg-surface-subtle border-b border-outline-subtle">
                <tr>
                  <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Receipt #
                  </th>
                  <th className="px-gutter-md py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Shop &amp; Salesman
                  </th>
                  <th className="px-gutter-md py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Mode &amp; Date
                  </th>
                  <th className="px-gutter-md py-gutter-md text-right font-label text-label-sm text-on-surface-muted">
                    Shop Due
                  </th>
                  <th className="px-gutter-md py-gutter-md text-right font-label text-label-sm text-on-surface-muted">
                    Entered Amount
                  </th>
                  <th className="px-gutter-lg py-gutter-md text-right font-label text-label-sm text-on-surface-muted">
                    Owner Confirmation
                  </th>
                </tr>
              </thead>
              <tbody className="divide-y divide-outline-subtle">
                {pendingPayments.length === 0 ? (
                  <tr>
                    <td
                      colSpan={6}
                      className="px-gutter-lg py-gutter-lg text-center font-body text-body-sm text-on-surface-subtle"
                    >
                      All salesman collections are verified.
                    </td>
                  </tr>
                ) : (
                  pendingPayments.map((pay) => {
                    const due = balanceByRetailerId[pay.retailer_id] ?? 0;
                    const over = Number(pay.amount) > due;
                    return (
                      <tr key={pay.id} className="hover:bg-surface-canvas">
                        <td className="px-gutter-lg py-gutter-md font-mono text-mono-sm text-primary">
                          {pay.receipt_no}
                        </td>
                        <td className="px-gutter-md py-gutter-md">
                          <div className="font-title text-title-sm text-on-surface">
                            {pay.retailer?.shop_name ?? "—"}
                          </div>
                          <div className="text-body-sm text-on-surface-subtle">
                            By {pay.collector?.full_name ?? "Salesman"}
                          </div>
                        </td>
                        <td className="px-gutter-md py-gutter-md text-body-sm">
                          <div className="font-label text-label-sm">{pay.payment_mode}</div>
                          <div className="text-on-surface-subtle">{formatDateIN(pay.payment_date)}</div>
                        </td>
                        <td className="px-gutter-md py-gutter-md text-right tabular-nums text-body-sm">
                          {formatINRWhole(due)}
                        </td>
                        <td className="px-gutter-md py-gutter-md text-right tabular-nums">
                          <span
                            className={`font-title text-title-sm ${
                              over ? "text-danger" : "text-on-surface"
                            }`}
                          >
                            {formatINR(pay.amount)}
                          </span>
                          {over && (
                            <span className="block text-body-sm text-danger">Exceeds Due!</span>
                          )}
                        </td>
                        <td className="px-gutter-lg py-gutter-md text-right">
                          <button
                            type="button"
                            onClick={() => setVerifyTarget(pay)}
                            className="bg-success hover:bg-success/90 text-on-primary px-gutter-md py-gutter-xs rounded font-label text-label-sm"
                          >
                            Verify / Review
                          </button>
                        </td>
                      </tr>
                    );
                  })
                )}
              </tbody>
            </table>
          </div>
        </section>

        {/* 3. Bottom Table: Recent Synced Field Orders */}
        <section
          aria-label="Recent Synced Field Orders"
          className="bg-surface border border-outline-subtle rounded-md shadow-sm overflow-hidden"
        >
          <div className="px-gutter-xl py-gutter-lg border-b border-outline-subtle flex flex-wrap items-center justify-between gap-gutter-md">
            <div>
              <h2 className="font-title text-title-md text-on-surface">
                Recent Synced Field Orders
              </h2>
              <p className="font-body text-body-sm text-on-surface-subtle">
                Orders synced from salesman mobile app ready for GST invoicing
              </p>
            </div>
            <span className="font-label text-label-md text-primary tabular-nums">
              {pendingOrders.length} orders pending conversion
            </span>
          </div>

          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse">
              <thead className="bg-surface-subtle border-b border-outline-subtle">
                <tr>
                  <th scope="col" className="px-gutter-lg py-gutter-md">
                    <span className="font-label text-label-md text-on-surface-muted">
                      Order ID
                    </span>
                  </th>
                  <th scope="col" className="px-gutter-lg py-gutter-md">
                    <span className="font-label text-label-md text-on-surface-muted">
                      Shop Name
                    </span>
                  </th>
                  <th scope="col" className="px-gutter-lg py-gutter-md">
                    <span className="font-label text-label-md text-on-surface-muted">
                      Beat
                    </span>
                  </th>
                  <th scope="col" className="px-gutter-lg py-gutter-md">
                    <span className="font-label text-label-md text-on-surface-muted">
                      Salesman
                    </span>
                  </th>
                  <th scope="col" className="px-gutter-lg py-gutter-md text-right">
                    <span className="font-label text-label-md text-on-surface-muted">
                      Items
                    </span>
                  </th>
                  <th scope="col" className="px-gutter-lg py-gutter-md text-right">
                    <span className="font-label text-label-md text-on-surface-muted">
                      Total (₹)
                    </span>
                  </th>
                  <th scope="col" className="px-gutter-lg py-gutter-md text-right">
                    <span className="font-label text-label-md text-on-surface-muted">
                      Action
                    </span>
                  </th>
                </tr>
              </thead>
              <tbody className="divide-y divide-outline-subtle">
                {filteredOrders.length === 0 ? (
                  <tr>
                    <td
                      colSpan={7}
                      className="px-gutter-lg py-gutter-xl text-center font-body text-body-md text-on-surface-subtle"
                    >
                      {loading
                        ? "Loading synced field orders..."
                        : "No pending field orders waiting for GST conversion."}
                    </td>
                  </tr>
                ) : (
                  filteredOrders.map((order) => (
                    <tr
                      key={order.id}
                      className="hover:bg-surface-canvas transition-colors duration-state-change"
                    >
                      <td className="px-gutter-lg py-gutter-md">
                        <span className="font-mono text-mono-md text-on-surface">
                          {order.order_no}
                        </span>
                      </td>
                      <td className="px-gutter-lg py-gutter-md">
                        <span className="font-title text-title-sm text-on-surface">
                          {order.retailer?.shop_name ?? "—"}
                        </span>
                      </td>
                      <td className="px-gutter-lg py-gutter-md">
                        <span className="font-body text-body-md text-on-surface-muted">
                          {order.retailer?.beat?.name ?? "—"}
                        </span>
                      </td>
                      <td className="px-gutter-lg py-gutter-md">
                        <span className="font-body text-body-md text-on-surface-muted">
                          {order.salesman?.full_name ?? "—"}
                        </span>
                      </td>
                      <td className="px-gutter-lg py-gutter-md text-right">
                        <span className="font-body text-body-md text-on-surface tabular-nums">
                          {order.items?.length ?? 0} SKUs
                        </span>
                      </td>
                      <td className="px-gutter-lg py-gutter-md text-right">
                        <span className="font-label text-label-lg text-on-surface tabular-nums">
                          {formatINRWhole(order.subtotal_amount)}
                        </span>
                      </td>
                      <td className="px-gutter-lg py-gutter-md text-right">
                        <button
                          type="button"
                          onClick={() => router.push(`/billing?orderId=${order.id}`)}
                          className="inline-flex items-center justify-center gap-gutter-sm bg-primary hover:bg-primary-hover text-on-primary px-gutter-md py-gutter-sm rounded transition-colors duration-state-change ease-state-change focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary"
                        >
                          <span className="font-label text-label-md">Convert to GST Bill</span>
                        </button>
                      </td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        </section>
      </main>

      <PaymentVerifyModal
        payment={verifyTarget}
        shopCurrentDue={verifyTarget ? (balanceByRetailerId[verifyTarget.retailer_id] ?? 0) : 0}
        onClose={() => setVerifyTarget(null)}
        onCompleted={loadDashboard}
      />
    </AppLayout>
  );
}
