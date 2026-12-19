import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { getSupabaseAdmin } from "@/lib/supabase/admin";
import type { Profile, UserRole } from "@/types/database";

async function requireOwner() {
  const supabase = await createClient();
  const {
    data: { user },
    error: authError,
  } = await supabase.auth.getUser();

  if (authError || !user) {
    return { error: NextResponse.json({ error: "Please sign in first." }, { status: 401 }) };
  }

  const { data: profile } = await supabase
    .from("profiles")
    .select("id, role, is_active")
    .eq("id", user.id)
    .maybeSingle();

  if (!profile || profile.role !== "owner" || !profile.is_active) {
    return {
      error: NextResponse.json(
        { error: "Only active Owners can manage user accounts." },
        { status: 403 }
      ),
    };
  }

  return { callerId: user.id };
}

export async function GET() {
  const check = await requireOwner();
  if ("error" in check && check.error) return check.error;

  try {
    const admin = getSupabaseAdmin();
    const [usersRes, profilesRes] = await Promise.all([
      admin.auth.admin.listUsers({ page: 1, perPage: 200 }),
      admin.from("profiles").select("*").order("role").order("full_name"),
    ]);

    if (usersRes.error) throw usersRes.error;
    if (profilesRes.error) throw profilesRes.error;

    const authById = new Map(
      (usersRes.data?.users ?? []).map((u) => [
        u.id,
        {
          email: u.email ?? "",
          last_sign_in_at: u.last_sign_in_at ?? null,
          created_at: u.created_at ?? null,
        },
      ])
    );

    const profiles = (profilesRes.data ?? []) as Profile[];
    const merged = profiles.map((p) => {
      const authInfo = authById.get(p.id);
      return {
        ...p,
        email: authInfo?.email ?? "",
        last_sign_in_at: authInfo?.last_sign_in_at ?? null,
        created_at: authInfo?.created_at ?? null,
      };
    });

    return NextResponse.json({ users: merged, callerId: check.callerId });
  } catch (err) {
    return NextResponse.json(
      { error: err instanceof Error ? err.message : "Failed to load users." },
      { status: 500 }
    );
  }
}

export async function POST(req: Request) {
  const check = await requireOwner();
  if ("error" in check && check.error) return check.error;

  try {
    const body = (await req.json()) as {
      email?: string;
      password?: string;
      full_name?: string;
      role?: UserRole;
      phone?: string;
      territory_code?: string;
    };

    const email = (body.email ?? "").trim().toLowerCase();
    const password = body.password ?? "";
    const fullName = (body.full_name ?? "").trim();
    const role: UserRole = body.role === "owner" ? "owner" : "salesman";
    const phone = (body.phone ?? "").trim();
    const territory = (body.territory_code ?? "").trim().toUpperCase();

    if (!email || !fullName) {
      return NextResponse.json(
        { error: "Full name and Email ID are required." },
        { status: 400 }
      );
    }
    if (password.length < 6) {
      return NextResponse.json(
        { error: "Password must be at least 6 characters." },
        { status: 400 }
      );
    }

    const admin = getSupabaseAdmin();
    const { data, error } = await admin.auth.admin.createUser({
      email,
      password,
      email_confirm: true,
      user_metadata: {
        full_name: fullName,
        role,
        phone,
        territory_code: territory || (role === "owner" ? "HQ" : "FIELD"),
      },
    });
    if (error) throw error;
    if (!data.user) throw new Error("User account creation returned no user.");

    const { error: profErr } = await admin.from("profiles").upsert({
      id: data.user.id,
      full_name: fullName,
      role,
      phone,
      territory_code: territory || (role === "owner" ? "HQ" : "FIELD"),
      is_active: true,
    });
    if (profErr) throw profErr;

    return NextResponse.json({ id: data.user.id, ok: true });
  } catch (err) {
    return NextResponse.json(
      { error: err instanceof Error ? err.message : "Failed to create user." },
      { status: 400 }
    );
  }
}

export async function PATCH(req: Request) {
  const check = await requireOwner();
  if ("error" in check && check.error) return check.error;

  try {
    const body = (await req.json()) as {
      id?: string;
      email?: string;
      password?: string;
      full_name?: string;
      role?: UserRole;
      phone?: string;
      territory_code?: string;
      is_active?: boolean;
    };

    const id = (body.id ?? "").trim();
    const email = (body.email ?? "").trim().toLowerCase();
    const password = body.password ?? "";
    const fullName = (body.full_name ?? "").trim();
    const role: UserRole = body.role === "owner" ? "owner" : "salesman";
    const phone = (body.phone ?? "").trim();
    const territory = (body.territory_code ?? "").trim().toUpperCase();
    const isActive = body.is_active !== false;

    if (!id || !fullName || !email) {
      return NextResponse.json(
        { error: "User ID, Full Name, and Email ID are required." },
        { status: 400 }
      );
    }

    if (id === check.callerId && (!isActive || role !== "owner")) {
      return NextResponse.json(
        { error: "You cannot deactivate or remove Owner role from your own signed-in account." },
        { status: 400 }
      );
    }

    if (password && password.length < 6) {
      return NextResponse.json(
        { error: "New password must be at least 6 characters (or leave blank to keep current)." },
        { status: 400 }
      );
    }

    const admin = getSupabaseAdmin();
    const authPayload: {
      email: string;
      email_confirm: boolean;
      ban_duration: string;
      user_metadata: Record<string, string>;
      password?: string;
    } = {
      email,
      email_confirm: true,
      ban_duration: isActive ? "none" : "876000h",
      user_metadata: {
        full_name: fullName,
        role,
        phone,
        territory_code: territory || (role === "owner" ? "HQ" : "FIELD"),
      },
    };
    if (password) {
      authPayload.password = password;
    }

    const { error: authErr } = await admin.auth.admin.updateUserById(id, authPayload);
    if (authErr) throw authErr;

    const { error: profErr } = await admin
      .from("profiles")
      .update({
        full_name: fullName,
        role,
        phone,
        territory_code: territory || (role === "owner" ? "HQ" : "FIELD"),
        is_active: isActive,
        updated_at: new Date().toISOString(),
      })
      .eq("id", id);
    if (profErr) throw profErr;

    if (!isActive) {
      await admin.from("beats").update({ salesman_id: null }).eq("salesman_id", id);
    }

    return NextResponse.json({ ok: true });
  } catch (err) {
    return NextResponse.json(
      { error: err instanceof Error ? err.message : "Failed to update user." },
      { status: 400 }
    );
  }
}

export async function DELETE(req: Request) {
  const check = await requireOwner();
  if ("error" in check && check.error) return check.error;

  try {
    const body = (await req.json()) as { id?: string };
    const id = (body.id ?? "").trim();
    if (!id) {
      return NextResponse.json({ error: "User ID is required." }, { status: 400 });
    }
    if (id === check.callerId) {
      return NextResponse.json(
        { error: "You cannot delete your own signed-in account." },
        { status: 400 }
      );
    }

    const admin = getSupabaseAdmin();
    const [ordersCount, invCount, payCount, ledgerCount] = await Promise.all([
      admin.from("sales_orders").select("id", { count: "exact", head: true }).eq("salesman_id", id),
      admin.from("invoices").select("id", { count: "exact", head: true }).eq("created_by", id),
      admin.from("payments").select("id", { count: "exact", head: true }).eq("collected_by", id),
      admin.from("stock_ledger").select("id", { count: "exact", head: true }).eq("created_by", id),
    ]);

    const linkedRecords =
      (ordersCount.count ?? 0) +
      (invCount.count ?? 0) +
      (payCount.count ?? 0) +
      (ledgerCount.count ?? 0);

    if (linkedRecords > 0) {
      return NextResponse.json(
        {
          error:
            "This user already has orders, invoices, or payment records. Use Edit -> Set Inactive instead so financial history is preserved.",
        },
        { status: 409 }
      );
    }

    await admin.from("beats").update({ salesman_id: null }).eq("salesman_id", id);
    const { error } = await admin.auth.admin.deleteUser(id);
    if (error) throw error;

    return NextResponse.json({ ok: true });
  } catch (err) {
    return NextResponse.json(
      { error: err instanceof Error ? err.message : "Failed to delete user." },
      { status: 400 }
    );
  }
}
