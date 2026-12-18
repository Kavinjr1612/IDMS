# Integrated Distributor Management System (IDMS)

A production-grade, 100% dynamic, multi-brand FMCG Distributor Management System built to operate on a **₹0 (free-tier) cloud stack** (Supabase Free Tier + Vercel Hobby + Android Offline-First App).

## Monorepo Structure

```text
IDMS/
├── supabase/          # PostgreSQL schema, FEFO & GST functions, RLS policies, seeds
├── web-admin/         # Office Billing Desk & Owner Dashboard (Next.js + TS + Tailwind)
├── android-app/       # Field Salesman Offline-First Mobile App (Flutter + Drift/SQLite)
└── docs/              # Architecture map, sync protocols, and domain specifications
```

## Free-Tier Cloud Stack (₹0/month)

| Layer | Service | Role |
| :--- | :--- | :--- |
| **Database & Auth** | Supabase Free Tier | PostgreSQL, Row-Level Security (RBAC), Auth JWT, RPC functions |
| **Web Admin Hosting** | Vercel Hobby | Next.js App Router Office Billing Desk & Owner Dashboard |
| **Field Mobile App** | Flutter Android APK | Offline-first SQLite (Drift) storage, Morning Pull & Push Sync |

## User Roles (RBAC)

- **`owner`**: Full access across all brands, masters, purchase rates, profit margins, billing, reports, and full JSON/CSV backup export.
- **`billing_clerk`**: Stock inward, GST invoice generation, order-to-invoice conversion, and payment collection entry (blocked from purchase rates and profit margins).
- **`salesman`**: Mobile app access scoped strictly to assigned Beats (blocked from purchase rates, profits, and other salesmen's data).

## Delivery Phases

1. **Phase 1 — Structure & Planning** *(Current)*: Monorepo scaffold, config initialization, and system architecture map.
2. **Phase 2 — Database & Security**: Complete `schema.sql`, immutable `stock_ledger`, FEFO batch deduction RPC, GST tax/invoice helpers, and RLS policies.
3. **Phase 3 — Backend & Sync Engine**: Web Admin Supabase service layer and Android Drift SQLite + Pull/Push sync engine.
4. **Phase 4 — Skeleton Routes**: Minimal unstyled route/screen shells wired to the data layer, ready for Stitch UI components.

See [docs/architecture.md](docs/architecture.md) for the complete system and sync architecture map.
