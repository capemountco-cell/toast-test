// toast-test-toast-menu: read-only Toast menu fetch for Toast Test.
// - Requires a signed-in Supabase user (JWT verified by the gateway, and re-checked here).
// - Checks the caller is a member of the requested Toast Test business via the user's own RPC call (no service-role key).
// - Toast credentials live only in function secrets: TOAST_TEST_TOAST_CLIENT_ID, TOAST_TEST_TOAST_CLIENT_SECRET, TOAST_TEST_TOAST_API_HOST.
// - Only calls Toast's authentication login and GET /menus/v2/menus. Never writes to Toast; no orders or payments.

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(status: number, body: unknown) {
  return new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// Cache the Toast machine token per isolate until shortly before it expires.
let cachedToken: { token: string; expiresAt: number } | null = null;

async function toastToken(host: string, clientId: string, clientSecret: string): Promise<string> {
  if (cachedToken && cachedToken.expiresAt > Date.now() + 60_000) return cachedToken.token;
  const res = await fetch(`${host}/authentication/v1/authentication/login`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ clientId, clientSecret, userAccessType: "TOAST_MACHINE_CLIENT" }),
  });
  if (!res.ok) throw new Error(`Toast login failed (${res.status})`);
  const body = await res.json();
  const token = body?.token?.accessToken;
  if (!token) throw new Error("Toast login returned no token");
  const expiresIn = Number(body?.token?.expiresIn ?? 3600);
  cachedToken = { token, expiresAt: Date.now() + expiresIn * 1000 };
  return token;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json(405, { error: "Use POST" });

  const auth = req.headers.get("Authorization") ?? "";
  if (!auth.startsWith("Bearer ")) return json(401, { error: "Sign in required" });

  let input: { business_id?: string; restaurant_guid?: string };
  try { input = await req.json(); } catch { return json(400, { error: "Body must be JSON" }); }
  const businessId = String(input.business_id ?? "");
  const guid = String(input.restaurant_guid ?? "").trim();
  if (!UUID.test(businessId)) return json(400, { error: "business_id must be a UUID" });
  if (!UUID.test(guid)) return json(400, { error: "restaurant_guid must be a Toast restaurant GUID" });

  // Membership check using the caller's own token (RLS-safe RPC).
  const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
  const rpc = await fetch(`${supabaseUrl}/rest/v1/rpc/toast_test_my_businesses`, {
    method: "POST",
    headers: { apikey: anonKey, Authorization: auth, "Content-Type": "application/json" },
    body: "{}",
  });
  if (rpc.status === 401 || rpc.status === 403) return json(401, { error: "Sign in required" });
  if (!rpc.ok) return json(502, { error: "Could not verify business membership" });
  const businesses = await rpc.json() as Array<{ id: string; role: string }>;
  const membership = businesses.find((b) => b.id === businessId);
  if (!membership) return json(403, { error: "Not a member of this business" });
  if (!["owner", "manager"].includes(membership.role)) return json(403, { error: "Only owners and managers can import menus" });

  const clientId = Deno.env.get("TOAST_TEST_TOAST_CLIENT_ID");
  const clientSecret = Deno.env.get("TOAST_TEST_TOAST_CLIENT_SECRET");
  const host = (Deno.env.get("TOAST_TEST_TOAST_API_HOST") ?? "").replace(/\/+$/, "");
  if (!clientId || !clientSecret || !host) {
    return json(503, { error: "Toast API credentials are not configured on the server. Use a Toast Menus JSON file import instead." });
  }
  if (!/^https:\/\/[a-z0-9.-]+$/i.test(host)) return json(500, { error: "TOAST_TEST_TOAST_API_HOST must be an https origin" });

  try {
    const token = await toastToken(host, clientId, clientSecret);
    const res = await fetch(`${host}/menus/v2/menus`, {
      headers: { Authorization: `Bearer ${token}`, "Toast-Restaurant-External-ID": guid },
    });
    if (res.status === 401) cachedToken = null;
    if (!res.ok) {
      const msg = res.status === 403 ? "This Toast API client has no access to that restaurant." : `Toast menus request failed (${res.status})`;
      return json(502, { error: msg });
    }
    // Pass Toast's Menus v2 JSON through unchanged; the app converts it (POSCore ToastMenuImport).
    return new Response(await res.text(), { status: 200, headers: { ...cors, "Content-Type": "application/json" } });
  } catch (e) {
    return json(502, { error: e instanceof Error ? e.message : "Toast request failed" });
  }
});
