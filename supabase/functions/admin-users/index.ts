// admin-users: lets a Chronos administrator create, edit and delete user accounts.
//
// Creating a login needs the service-role key, which must never ship inside the app, so the
// app calls this function instead. It checks that the caller is an active administrator,
// makes the change, and writes it to the activity history under the admin's name.
//
// Usernames are turned into login emails as <username>@CHRONOS_EMAIL_DOMAIN (no email is
// ever sent); the app does the same when someone logs in with a username.
//
// POST body: { action: "create" | "update" | "delete", username, password?, role?,
//              full_name?, is_admin?, can_approve?, active? }
// can_approve = superintendent: approves alarms that other users add or edit.
import { createClient } from "npm:@supabase/supabase-js@2";

const EMAIL_DOMAIN = Deno.env.get("CHRONOS_EMAIL_DOMAIN") ?? "chronos.local";
const USERNAME_RE = /^[A-Za-z0-9._-]{3,16}$/;
const RESERVED = new Set(["panel", "system"]);
const BANNED_FOREVER = "876000h"; // ~100 years

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

function reply(status: number, body: unknown) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}

function cleanText(v: unknown, max: number): string | undefined {
  if (typeof v !== "string") return undefined;
  return v.replace(/[^\x20-\x7E]/g, "").trim().slice(0, max);
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply(405, { error: "POST only" });

  const url = Deno.env.get("SUPABASE_URL")!;
  const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false },
  });

  // --- Who is calling? ---
  const jwt = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  const { data: caller, error: callerErr } = await admin.auth.getUser(jwt);
  if (callerErr || !caller?.user) return reply(401, { error: "Not logged in" });
  const { data: me } = await admin.from("profiles").select("*").eq("id", caller.user.id).single();
  if (!me || !me.active || !me.is_admin) return reply(403, { error: "Administrators only" });

  const log = (action: string) =>
    admin.from("history").insert({
      user_id: me.id,
      username: me.username,
      role: me.role,
      source: "app",
      action: action.slice(0, 200),
    });

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return reply(400, { error: "Expected a JSON body" });
  }
  const action = body.action;
  const username = cleanText(body.username, 16) ?? "";
  const role = cleanText(body.role, 24);
  const fullName = cleanText(body.full_name, 60);
  const password = typeof body.password === "string" ? body.password : undefined;
  if (password !== undefined && password !== "" && (password.length < 6 || password.length > 72)) {
    return reply(400, { error: "Password must be 6-72 characters" });
  }

  // Active administrators other than `exceptId`.
  const otherActiveAdmins = async (exceptId: string) => {
    const { count } = await admin.from("profiles").select("id", { count: "exact", head: true })
      .eq("is_admin", true).eq("active", true).neq("id", exceptId);
    return count ?? 0;
  };

  if (!USERNAME_RE.test(username)) {
    return reply(400, { error: "Username must be 3-16 characters: letters, digits, '.', '_' or '-'" });
  }
  // Case-insensitive exact match ("_" is a wildcard in ILIKE, so it must be escaped).
  const findTarget = async () => {
    const { data, error } = await admin.from("profiles").select("*")
      .ilike("username", username.replace(/_/g, "\\_")).maybeSingle();
    if (error) throw error;
    return data;
  };

  // ---------------------------------------------------------------------------------------
  if (action === "create") {
    if (RESERVED.has(username.toLowerCase())) return reply(400, { error: "That name is reserved" });
    if (!password) return reply(400, { error: "Password is required" });
    if (!role) return reply(400, { error: "Role is required (e.g. Faculty)" });
    if (await findTarget()) return reply(409, { error: "That username is already taken" });

    const { data: created, error } = await admin.auth.admin.createUser({
      email: `${username.toLowerCase()}@${EMAIL_DOMAIN}`,
      password,
      email_confirm: true,
      user_metadata: { username, full_name: fullName ?? "" },
    });
    if (error || !created.user) return reply(400, { error: error?.message ?? "Could not create user" });

    const isAdmin = body.is_admin === true;
    const canApprove = body.can_approve === true;
    // New profiles start inactive (see the migrations); this is what gives the account access.
    const { error: profileErr } = await admin.from("profiles")
      .update({ role, is_admin: isAdmin, can_approve: canApprove, full_name: fullName ?? "", active: true })
      .eq("id", created.user.id);
    if (profileErr) {
      await admin.auth.admin.deleteUser(created.user.id); // don't leave a half-made account
      return reply(500, { error: "Could not create user, please try again" });
    }
    const extras = [isAdmin ? "admin" : "", canApprove ? "approves alarms" : ""].filter(Boolean);
    await log(`Created user ${username} (role: ${role}${extras.map((e) => ", " + e).join("")})`);
    return reply(200, { ok: true });
  }

  const target = await findTarget();
  if (!target) return reply(404, { error: "User not found" });

  // ---------------------------------------------------------------------------------------
  if (action === "update") {
    const changes: string[] = [];
    const patch: Record<string, unknown> = {};
    if (role !== undefined && role !== target.role) {
      if (!role) return reply(400, { error: "Role can't be empty" });
      patch.role = role;
      changes.push(`role: ${role}`);
    }
    if (fullName !== undefined && fullName !== target.full_name) {
      patch.full_name = fullName;
      changes.push(`name: ${fullName || "(none)"}`);
    }
    if (typeof body.is_admin === "boolean" && body.is_admin !== target.is_admin) {
      patch.is_admin = body.is_admin;
      changes.push(body.is_admin ? "made admin" : "removed admin");
    }
    if (typeof body.can_approve === "boolean" && body.can_approve !== target.can_approve) {
      patch.can_approve = body.can_approve;
      changes.push(body.can_approve ? "can approve alarms" : "can no longer approve alarms");
    }
    if (typeof body.active === "boolean" && body.active !== target.active) {
      patch.active = body.active;
      changes.push(body.active ? "activated" : "deactivated");
    }
    const losesAdmin = target.is_admin && target.active &&
      (patch.is_admin === false || patch.active === false);
    if (losesAdmin && (await otherActiveAdmins(target.id)) === 0) {
      return reply(400, { error: "At least one active administrator is required" });
    }

    const authPatch: Record<string, unknown> = {};
    if (password) { authPatch.password = password; changes.push("reset password"); }
    if (patch.active === false) authPatch.ban_duration = BANNED_FOREVER;
    if (patch.active === true) authPatch.ban_duration = "none";
    if (Object.keys(authPatch).length) {
      const { error } = await admin.auth.admin.updateUserById(target.id, authPatch);
      if (error) return reply(400, { error: error.message });
    }
    if (Object.keys(patch).length) {
      const { error } = await admin.from("profiles").update(patch).eq("id", target.id);
      if (error) return reply(400, { error: error.message });
    }
    await log(`Updated user ${target.username}: ${changes.length ? changes.join("; ") : "no changes"}`);
    return reply(200, { ok: true });
  }

  // ---------------------------------------------------------------------------------------
  if (action === "delete") {
    if (target.id === me.id) return reply(400, { error: "You can't delete yourself" });
    if (target.is_admin && target.active && (await otherActiveAdmins(target.id)) === 0) {
      return reply(400, { error: "At least one active administrator is required" });
    }
    const { error } = await admin.auth.admin.deleteUser(target.id);
    if (error) return reply(400, { error: error.message });
    await log(`Deleted user ${target.username} (role: ${target.role})`);
    return reply(200, { ok: true });
  }

  return reply(400, { error: "Unknown action" });
});
