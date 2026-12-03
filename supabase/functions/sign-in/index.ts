import { createClient } from "npm:@supabase/supabase-js@2.49.4";

const sessionOptions = { auth: { persistSession: false, autoRefreshToken: false } };
const headers = {
  "Access-Control-Allow-Origin": "https://maddoxfreeman159-art.github.io",
  "Access-Control-Allow-Headers": "apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
  "Content-Type": "application/json",
};
const reply = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers });
const failure = () => reply(401, {
  error: "Couldn't sign in by name. Check your name and password, or use your player sign-in ID.",
});

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers });
  if (request.method !== "POST") return reply(405, { error: "Use POST." });
  try {
    const { name, password } = await request.json();
    if (typeof name !== "string" || name.trim().length < 1 || name.trim().length > 40 ||
        typeof password !== "string" || password.length < 1 || password.length > 72) return failure();

    const url = Deno.env.get("SUPABASE_URL")!;
    const service = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, sessionOptions);
    const { data: email, error: lookupError } = await service.rpc("fc_lookup_guest_login", { player_name: name });
    if (lookupError) {
      console.error("Player sign-in lookup failed", lookupError.code);
      return reply(503, { error: "Name sign-in is temporarily unavailable. Use your player sign-in ID." });
    }
    if (typeof email !== "string") return failure();

    const auth = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, sessionOptions);
    const { data, error } = await auth.auth.signInWithPassword({ email, password });
    if (error || !data.session) return failure();
    return reply(200, {
      access_token: data.session.access_token,
      refresh_token: data.session.refresh_token,
    });
  } catch {
    return failure();
  }
});
