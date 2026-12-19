import { beforeEach, describe, expect, it, vi } from "vitest";
import { NextRequest } from "next/server";

const mockGetUser = vi.fn();
const mockSignOut = vi.fn();
const mockMaybeSingle = vi.fn();

vi.mock("@supabase/ssr", () => ({
  createServerClient: vi.fn(() => ({
    auth: {
      getUser: mockGetUser,
      signOut: mockSignOut,
    },
    from: vi.fn(() => ({
      select: vi.fn(() => ({
        eq: vi.fn(() => ({
          maybeSingle: mockMaybeSingle,
        })),
      })),
    })),
  })),
}));

import { updateSession } from "../src/lib/supabase/middleware";

describe("Web Admin Middleware Role Protection", () => {
  beforeEach(() => {
    process.env.NEXT_PUBLIC_SUPABASE_URL = "https://example.supabase.co";
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY = "anon-key";
    mockGetUser.mockReset();
    mockSignOut.mockReset().mockResolvedValue({ error: null });
    mockMaybeSingle.mockReset();
  });

  it("redirects unauthenticated visitors on /billing to /login", async () => {
    mockGetUser.mockResolvedValue({ data: { user: null } });

    const req = new NextRequest("http://localhost:3000/billing");
    const res = await updateSession(req);

    expect(res.status).toBe(307);
    expect(new URL(res.headers.get("location")!).pathname).toBe("/login");
  });

  it("signs out and redirects a salesman visiting /billing to /login?error=owner_only", async () => {
    mockGetUser.mockResolvedValue({ data: { user: { id: "salesman-1" } } });
    mockMaybeSingle.mockResolvedValue({ data: { role: "salesman", is_active: true } });

    const req = new NextRequest("http://localhost:3000/billing");
    const res = await updateSession(req);

    expect(mockSignOut).toHaveBeenCalledTimes(1);
    expect(res.status).toBe(307);
    const location = new URL(res.headers.get("location")!);
    expect(location.pathname).toBe("/login");
    expect(location.searchParams.get("error")).toBe("owner_only");
  });

  it("signs out and returns 403 JSON when a salesman calls /api/admin/users", async () => {
    mockGetUser.mockResolvedValue({ data: { user: { id: "salesman-1" } } });
    mockMaybeSingle.mockResolvedValue({ data: { role: "salesman", is_active: true } });

    const req = new NextRequest("http://localhost:3000/api/admin/users");
    const res = await updateSession(req);

    expect(mockSignOut).toHaveBeenCalledTimes(1);
    expect(res.status).toBe(403);
    const body = (await res.json()) as { error: string };
    expect(body.error).toMatch(/Owners only/i);
  });

  it("allows an active owner to access /billing", async () => {
    mockGetUser.mockResolvedValue({ data: { user: { id: "owner-1" } } });
    mockMaybeSingle.mockResolvedValue({ data: { role: "owner", is_active: true } });

    const req = new NextRequest("http://localhost:3000/billing");
    const res = await updateSession(req);

    expect(mockSignOut).not.toHaveBeenCalled();
    expect(res.status).toBe(200);
  });
});
