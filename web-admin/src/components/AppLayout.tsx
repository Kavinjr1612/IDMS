"use client";

import React, { useEffect, useMemo, useState } from "react";
import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";
import { generateFullBackupZip } from "@/lib/backup-zip";
import { friendlyErrorMessage } from "@/lib/errors";
import { formatRelativeSync, getInitials } from "@/lib/format";
import type { CompanySettings, Profile } from "@/types/database";

interface NavItem {
  label: string;
  href: string;
  icon: string;
  showBadge?: boolean;
  ownerOnly?: boolean;
}

const NAV_ITEMS: NavItem[] = [
  { label: "Dashboard", href: "/", icon: "dashboard" },
  { label: "Incoming Orders", href: "/orders", icon: "move_to_inbox", showBadge: true },
  { label: "GST Billing", href: "/billing", icon: "receipt_long" },
  { label: "Inventory & Stock", href: "/inventory", icon: "warehouse" },
  { label: "Purchases", href: "/purchases", icon: "local_shipping" },
  { label: "Retailers & Credit", href: "/retailers", icon: "storefront" },
  { label: "Beats & Salesmen", href: "/beats", icon: "route" },
  { label: "Reports (GSTR-1)", href: "/reports", icon: "bar_chart" },
  { label: "Settings", href: "/settings", icon: "settings" },
];

export interface AppLayoutProps {
  children: React.ReactNode;
  searchQuery?: string;
  onSearchChange?: (query: string) => void;
  searchPlaceholder?: string;
  hideSearch?: boolean;
}

export function AppLayout({
  children,
  searchQuery,
  onSearchChange,
  searchPlaceholder = "Search SKU, Invoice, or Shop...",
  hideSearch = false,
}: AppLayoutProps) {
  const pathname = usePathname();
  const router = useRouter();
  const supabase = useMemo(() => createClient(), []);

  const [collapsed, setCollapsed] = useState(false);
  const [internalSearch, setInternalSearch] = useState("");
  const [profile, setProfile] = useState<Profile | null>(null);
  const [company, setCompany] = useState<CompanySettings | null>(null);
  const [pendingOrdersCount, setPendingOrdersCount] = useState<number>(0);
  const [lastSyncAt, setLastSyncAt] = useState<string | null>(null);
  const [downloadingBackup, setDownloadingBackup] = useState(false);
  const [backupError, setBackupError] = useState<string | null>(null);

  useEffect(() => {
    let active = true;

    async function loadShellMeta() {
      const {
        data: { user },
      } = await supabase.auth.getUser();
      if (!user || !active) return;

      const [profRes, compRes, ordersRes, syncRes] = await Promise.all([
        supabase.from("profiles").select("*").eq("id", user.id).maybeSingle(),
        supabase.from("company_settings").select("*").eq("id", 1).maybeSingle(),
        supabase
          .from("sales_orders")
          .select("id", { count: "exact", head: true })
          .eq("status", "SUBMITTED"),
        supabase
          .from("sync_logs")
          .select("synced_at")
          .order("synced_at", { ascending: false })
          .limit(1)
          .maybeSingle(),
      ]);

      if (!active) return;
      if (profRes.data) setProfile(profRes.data as Profile);
      if (compRes.data) setCompany(compRes.data as CompanySettings);
      if (typeof ordersRes.count === "number") setPendingOrdersCount(ordersRes.count);
      if (syncRes.data?.synced_at) setLastSyncAt(syncRes.data.synced_at);
    }

    loadShellMeta();
    return () => {
      active = false;
    };
  }, [supabase]);

  async function handleDownloadBackup() {
    if (downloadingBackup) return;
    setDownloadingBackup(true);
    setBackupError(null);
    try {
      const { blob, filename } = await generateFullBackupZip(supabase);
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = filename;
      document.body.appendChild(a);
      a.click();
      a.remove();
      URL.revokeObjectURL(url);
    } catch (err) {
      setBackupError(friendlyErrorMessage(err));
    } finally {
      setDownloadingBackup(false);
    }
  }

  async function handleSignOut() {
    await supabase.auth.signOut();
    router.push("/login");
    router.refresh();
  }

  const effectiveSearch = searchQuery !== undefined ? searchQuery : internalSearch;
  const handleSearchInput = (val: string) => {
    if (onSearchChange) onSearchChange(val);
    else setInternalSearch(val);
  };

  const roleLabel = profile?.role === "owner" ? "Owner" : "Salesman";

  return (
    <div className="min-h-screen flex bg-surface-canvas">
      {/* Left Collapsible Sidebar */}
      <aside
        id="idms-sidebar"
        aria-label="Primary navigation"
        className={`sticky top-0 h-screen overflow-y-auto print:hidden ${
          collapsed ? "w-20" : "w-64"
        } bg-sidebar text-on-sidebar flex flex-col justify-between shrink-0 transition-all duration-surface-enter ease-surface-enter`}
      >
        <div>
          {/* Brand Header + Collapse Toggle */}
          <div className="h-16 px-gutter-lg flex items-center justify-between border-b border-sidebar-hover">
            <Link href="/" className="flex items-center gap-gutter-md min-w-0">
              <div className="w-9 h-9 rounded bg-primary text-on-primary flex items-center justify-center shrink-0">
                <span className="material-symbols-outlined text-[20px]" aria-hidden="true">
                  inventory_2
                </span>
              </div>
              {!collapsed && (
                <div className="flex flex-col min-w-0">
                  <span className="font-title text-title-md text-on-sidebar tracking-tight">
                    IDMS
                  </span>
                  <span className="font-label text-label-sm text-sidebar-muted">
                    FMCG Distributor
                  </span>
                </div>
              )}
            </Link>
            <button
              type="button"
              onClick={() => setCollapsed((c) => !c)}
              aria-label={collapsed ? "Expand sidebar" : "Collapse sidebar"}
              aria-expanded={!collapsed}
              className="w-8 h-8 rounded flex items-center justify-center text-sidebar-muted hover:text-on-sidebar hover:bg-sidebar-hover transition-colors duration-state-change"
            >
              <span className="material-symbols-outlined text-[20px]" aria-hidden="true">
                {collapsed ? "menu" : "menu_open"}
              </span>
            </button>
          </div>

          {/* Navigation Links */}
          <nav className="p-gutter-md flex flex-col gap-gutter-xs" aria-label="Main modules">
            {NAV_ITEMS.map((item) => {
              const isActive =
                item.href === "/"
                  ? pathname === "/"
                  : pathname === item.href || pathname.startsWith(`${item.href}/`);

              return (
                <Link
                  key={item.href}
                  href={item.href}
                  aria-current={isActive ? "page" : undefined}
                  title={collapsed ? item.label : undefined}
                  className={`flex items-center justify-between gap-gutter-sm px-gutter-md py-gutter-sm rounded transition-colors duration-state-change ${
                    isActive
                      ? "bg-sidebar-active text-on-sidebar"
                      : "text-sidebar-muted hover:bg-sidebar-hover hover:text-on-sidebar"
                  }`}
                >
                  <span className="flex items-center gap-gutter-md min-w-0">
                    <span
                      className={`material-symbols-outlined text-[20px] shrink-0 ${
                        isActive ? "text-primary" : ""
                      }`}
                      style={isActive ? { fontVariationSettings: "'FILL' 1" } : undefined}
                      aria-hidden="true"
                    >
                      {item.icon}
                    </span>
                    {!collapsed && (
                      <span className="font-label text-label-lg truncate">{item.label}</span>
                    )}
                  </span>

                  {!collapsed && item.showBadge && pendingOrdersCount > 0 && (
                    <span
                      role="status"
                      className="inline-flex items-center justify-center min-w-[24px] h-5 px-gutter-sm rounded-full bg-primary text-on-primary tabular-nums shrink-0"
                    >
                      <span className="font-label text-label-sm">{pendingOrdersCount}</span>
                    </span>
                  )}
                </Link>
              );
            })}
          </nav>
        </div>

        {/* Sidebar Footer: GSTIN & Sync Status */}
        {!collapsed && (
          <div className="p-gutter-lg border-t border-sidebar-hover">
            <div className="bg-sidebar-hover rounded p-gutter-md flex flex-col gap-gutter-xs">
              <span className="font-label text-label-sm text-sidebar-muted">GSTIN Active</span>
              <span className="font-mono text-mono-sm text-on-sidebar">
                {company?.gstin || "Not Configured"}
              </span>
              <span className="font-body text-body-sm text-sidebar-muted">
                {formatRelativeSync(lastSyncAt)}
              </span>
            </div>
          </div>
        )}
      </aside>

      {/* Main Workspace Column */}
      <div className="flex-1 min-w-0 flex flex-col">
        {/* Top Header Bar */}
        <header className="sticky top-0 z-20 h-16 bg-surface border-b border-outline-subtle px-gutter-xl flex items-center justify-between gap-gutter-lg print:hidden">
          {/* Global Search */}
          {!hideSearch ? (
            <form
              role="search"
              className="relative flex items-center w-full max-w-md"
              onSubmit={(e) => e.preventDefault()}
            >
              <span
                className="material-symbols-outlined text-[18px] text-on-surface-subtle absolute left-3 pointer-events-none"
                aria-hidden="true"
              >
                search
              </span>
              <input
                id="global-search"
                type="search"
                value={effectiveSearch}
                onChange={(e) => handleSearchInput(e.target.value)}
                aria-label={searchPlaceholder}
                placeholder={searchPlaceholder}
                className="w-full pl-9 pr-gutter-lg py-gutter-sm bg-surface-canvas border border-outline-subtle rounded text-body-md text-on-surface placeholder:text-on-surface-subtle focus:bg-surface focus:border-primary focus:ring-1 focus:ring-primary focus:outline-none transition-colors duration-state-change"
              />
            </form>
          ) : (
            <div />
          )}

          {/* Right Header Actions: Download Backup & Profile */}
          <div className="flex items-center gap-gutter-md shrink-0">
            {(!profile || profile.role === "owner") && (
              <button
                id="backup-btn"
                type="button"
                onClick={handleDownloadBackup}
                disabled={downloadingBackup}
                aria-label="Download Backup"
                className="inline-flex items-center justify-center gap-gutter-sm bg-surface hover:bg-surface-subtle text-on-surface border border-outline-subtle px-gutter-md py-gutter-sm rounded transition-colors duration-state-change ease-state-change focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary disabled:opacity-60"
              >
                <span
                  className="material-symbols-outlined text-[18px] text-on-surface-muted"
                  aria-hidden="true"
                >
                  cloud_download
                </span>
                <span className="font-label text-label-md hidden sm:inline">
                  {downloadingBackup ? "Preparing Backup..." : "Download Backup"}
                </span>
              </button>
            )}

            <div className="h-6 w-px bg-outline-subtle" aria-hidden="true" />

            {/* User Profile */}
            <div className="flex items-center gap-gutter-sm">
              <div className="w-9 h-9 rounded-full bg-primary-container text-on-primary-container flex items-center justify-center shrink-0">
                <span className="font-label text-label-md">
                  {getInitials(profile?.full_name)}
                </span>
              </div>
              <div className="flex flex-col leading-tight">
                <span className="font-title text-title-sm text-on-surface">{roleLabel}</span>
                <span className="font-body text-body-sm text-on-surface-subtle">
                  {company?.company_name || "IDMS Distributor"}
                </span>
              </div>
              <button
                type="button"
                onClick={handleSignOut}
                title="Sign out"
                aria-label="Sign out"
                className="ml-gutter-xs w-8 h-8 rounded inline-flex items-center justify-center text-on-surface-subtle hover:text-danger hover:bg-danger-container transition-colors duration-state-change"
              >
                <span className="material-symbols-outlined text-[18px]" aria-hidden="true">
                  logout
                </span>
              </button>
            </div>
          </div>
        </header>

        {/* Page Content */}
        <div className="flex-1 min-w-0 flex flex-col">
          {backupError && (
            <div
              role="alert"
              className="mx-gutter-xl mt-gutter-md bg-danger-container text-on-danger-container px-gutter-lg py-gutter-sm rounded-md flex items-center justify-between gap-gutter-md print:hidden"
            >
              <span className="font-body text-body-sm">
                Backup export failed: {backupError}
              </span>
              <button
                type="button"
                onClick={() => setBackupError(null)}
                aria-label="Dismiss backup error"
                className="text-current opacity-80 hover:opacity-100"
              >
                <span className="material-symbols-outlined text-[18px]">close</span>
              </button>
            </div>
          )}
          {profile && profile.role !== "owner" ? (
            <main className="flex-1 flex items-center justify-center p-gutter-xl">
              <div className="max-w-md bg-surface border border-outline-subtle rounded-md p-gutter-xl shadow-sm text-center flex flex-col gap-gutter-md">
                <h1 className="font-headline text-headline-md text-on-surface">
                  Owner Access Required
                </h1>
                <p className="font-body text-body-md text-on-surface-muted">
                  This account ({profile.full_name}) is a Field Salesman account. Please use the
                  IDMS Android App for field orders and collections, or sign in with an Owner
                  account.
                </p>
                <button
                  type="button"
                  onClick={handleSignOut}
                  className="bg-primary hover:bg-primary-hover text-on-primary px-gutter-lg py-gutter-sm rounded font-label text-label-md"
                >
                  Sign Out
                </button>
              </div>
            </main>
          ) : (
            children
          )}
        </div>
      </div>
    </div>
  );
}
