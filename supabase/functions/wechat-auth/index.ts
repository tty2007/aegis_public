// Supabase Edge Function: wechat-auth
// Supports:
//   - default (login): exchanges WeChat `code` for a standard Supabase session
//                      (prefers bound email account from public.wechat_bindings if present)
//   - action: "bind":  links WeChat `openid` to the currently signed-in user (verifies Bearer JWT)
//   - action: "unbind": unlinks WeChat `openid` for the currently signed-in user (verifies Bearer JWT)
//
// Required Secrets:
//   WECHAT_APP_ID
//   WECHAT_APP_SECRET
// Auto-provided by Supabase Edge Runtime:
//   SUPABASE_URL
//   SUPABASE_SERVICE_ROLE_KEY

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function jsonResp(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: CORS_HEADERS });
  }
  if (req.method !== "POST") {
    return jsonResp({ ok: false, error: "method_not_allowed" }, 405);
  }

  try {
    const appId = Deno.env.get("WECHAT_APP_ID")?.trim() ?? "";
    const appSecret = Deno.env.get("WECHAT_APP_SECRET")?.trim() ?? "";
    const supabaseUrl = (Deno.env.get("SUPABASE_URL")?.trim() ?? "").replace(/\/+$/, "");
    const secretKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")?.trim() ?? "";

    if (!appId || !appSecret) {
      return jsonResp({ ok: false, error: "missing_wechat_secrets" }, 500);
    }
    if (!supabaseUrl || !secretKey) {
      return jsonResp({ ok: false, error: "missing_supabase_env" }, 500);
    }

    const adminHeaders: Record<string, string> = {
      apikey: secretKey,
      ...(secretKey.startsWith("sb_") ? {} : { Authorization: `Bearer ${secretKey}` }),
      "Content-Type": "application/json",
    };

    const body = await req.json().catch(() => ({}));
    const action = String(body?.action ?? "login").trim();

    // Helper: verify caller's user JWT for bind / unbind actions
    const getCallerUser = async (): Promise<{ id: string; email: string } | null> => {
      const authHeader = req.headers.get("authorization") ?? "";
      const jwt = authHeader.replace(/^Bearer\s+/i, "").trim();
      if (!jwt) return null;
      const r = await fetch(`${supabaseUrl}/auth/v1/user`, {
        headers: {
          apikey: secretKey,
          Authorization: `Bearer ${jwt}`,
        },
      });
      if (!r.ok) return null;
      const u = await r.json().catch(() => null);
      if (!u?.id || !u?.email) return null;
      return { id: String(u.id), email: String(u.email) };
    };

    // Action: unbind WeChat from current account
    if (action === "unbind") {
      const caller = await getCallerUser();
      if (!caller) return jsonResp({ ok: false, error: "unauthorized" }, 401);

      await fetch(
        `${supabaseUrl}/rest/v1/wechat_bindings?user_id=eq.${encodeURIComponent(caller.id)}`,
        { method: "DELETE", headers: adminHeaders },
      ).catch(() => {});

      await fetch(`${supabaseUrl}/auth/v1/admin/users/${caller.id}`, {
        method: "PUT",
        headers: adminHeaders,
        body: JSON.stringify({
          user_metadata: {
            wechat_bound: false,
            wechat_openid: null,
            wechat_nickname: null,
          },
        }),
      }).catch(() => {});

      return jsonResp({ ok: true, bound: false });
    }

    const code = String(body?.code ?? "").trim();
    if (!code) {
      return jsonResp({ ok: false, error: "missing_code" }, 400);
    }

    // 1. Exchange code with WeChat OAuth server
    const tokenUrl =
      `https://api.weixin.qq.com/sns/oauth2/access_token?appid=${encodeURIComponent(appId)}` +
      `&secret=${encodeURIComponent(appSecret)}&code=${encodeURIComponent(code)}&grant_type=authorization_code`;
    const wxTokenRes = await fetch(tokenUrl, { signal: AbortSignal.timeout(15000) });
    const wxToken = await wxTokenRes.json().catch(() => null);

    if (!wxToken || wxToken.errcode || !wxToken.openid || !wxToken.access_token) {
      console.error("WeChat token error:", JSON.stringify(wxToken));
      return jsonResp(
        {
          ok: false,
          error: "wechat_token_failed",
          errcode: wxToken?.errcode,
          errmsg: wxToken?.errmsg ?? "failed_to_exchange_code",
        },
        401,
      );
    }

    const openid = String(wxToken.openid).trim();
    const wxAccessToken = String(wxToken.access_token).trim();

    // Action: bind WeChat openid to current signed-in email account
    if (action === "bind") {
      const caller = await getCallerUser();
      if (!caller) return jsonResp({ ok: false, error: "unauthorized" }, 401);

      let wxNickname = "微信用户";
      try {
        const infoUrl =
          `https://api.weixin.qq.com/sns/userinfo?access_token=${encodeURIComponent(wxAccessToken)}` +
          `&openid=${encodeURIComponent(openid)}&lang=zh_CN`;
        const infoRes = await fetch(infoUrl, { signal: AbortSignal.timeout(4000) });
        const info = await infoRes.json().catch(() => null);
        if (info && !info.errcode && typeof info.nickname === "string" && info.nickname.trim()) {
          wxNickname = info.nickname.trim().slice(0, 20);
        }
      } catch (_) {}

      const upsertRes = await fetch(`${supabaseUrl}/rest/v1/wechat_bindings`, {
        method: "POST",
        headers: {
          ...adminHeaders,
          Prefer: "resolution=merge-duplicates,return=minimal",
        },
        body: JSON.stringify({
          openid,
          user_id: caller.id,
          email: caller.email,
          updated_at: new Date().toISOString(),
        }),
      });
      if (!upsertRes.ok) {
        const errText = await upsertRes.text().catch(() => "");
        return jsonResp(
          { ok: false, error: "bind_table_failed", detail: errText },
          500,
        );
      }

      await fetch(`${supabaseUrl}/auth/v1/admin/users/${caller.id}`, {
        method: "PUT",
        headers: adminHeaders,
        body: JSON.stringify({
          user_metadata: {
            wechat_bound: true,
            wechat_openid: openid,
            wechat_nickname: wxNickname,
          },
        }),
      }).catch(() => {});

      return jsonResp({
        ok: true,
        bound: true,
        email: caller.email,
        nickname: wxNickname,
      });
    }

    // 2. Check if this openid is already bound to an existing email account
    let targetEmail = "";
    let usedBoundAccount = false;
    try {
      const bindRes = await fetch(
        `${supabaseUrl}/rest/v1/wechat_bindings?openid=eq.${encodeURIComponent(openid)}&select=email&limit=1`,
        { headers: adminHeaders },
      );
      if (bindRes.ok) {
        const rows = await bindRes.json().catch(() => []);
        if (Array.isArray(rows) && rows.length > 0 && typeof rows[0]?.email === "string" && rows[0].email.trim()) {
          targetEmail = rows[0].email.trim();
          usedBoundAccount = true;
        }
      }
    } catch (_) {
      // Fallback to synthetic email if table not yet created
    }

    if (!targetEmail) {
      const safeId = openid.toLowerCase().replace(/[^a-z0-9_-]/g, "");
      targetEmail = `wx_${safeId}@wechat.aegis.local`;
    }

    // 3. Generate magiclink for existing user directly (skip userinfo for fast login)
    const generateLink = () =>
      fetch(`${supabaseUrl}/auth/v1/admin/generate_link`, {
        method: "POST",
        headers: adminHeaders,
        body: JSON.stringify({ type: "magiclink", email: targetEmail }),
      });

    let isNewUser = false;
    let nickname = "微信用户";
    let linkRes = await generateLink();

    // 4. Only create user + fetch WeChat nickname if not yet existing
    if (!linkRes.ok && !usedBoundAccount) {
      try {
        const infoUrl =
          `https://api.weixin.qq.com/sns/userinfo?access_token=${encodeURIComponent(wxAccessToken)}` +
          `&openid=${encodeURIComponent(openid)}&lang=zh_CN`;
        const infoRes = await fetch(infoUrl, { signal: AbortSignal.timeout(4000) });
        const info = await infoRes.json().catch(() => null);
        if (info && !info.errcode && typeof info.nickname === "string" && info.nickname.trim()) {
          nickname = info.nickname.trim().slice(0, 20);
        }
      } catch (_) {}

      const createRes = await fetch(`${supabaseUrl}/auth/v1/admin/users`, {
        method: "POST",
        headers: adminHeaders,
        body: JSON.stringify({
          email: targetEmail,
          email_confirm: true,
          user_metadata: {
            nickname,
            provider: "wechat",
            wechat_openid: openid,
          },
        }),
      });
      if (!createRes.ok) {
        const errText = await createRes.text().catch(() => "");
        if (createRes.status !== 422 && !errText.toLowerCase().includes("already")) {
          console.error("Admin create user failed:", createRes.status, errText);
          return jsonResp({ ok: false, error: "create_user_failed", detail: errText }, 500);
        }
      } else {
        isNewUser = true;
      }
      linkRes = await generateLink();
    }

    if (!linkRes.ok) {
      const errText = await linkRes.text().catch(() => "");
      console.error("generate_link failed:", linkRes.status, errText);
      return jsonResp({ ok: false, error: "generate_link_failed", detail: errText }, 500);
    }

    const linkData = await linkRes.json().catch(() => null);
    const tokenHash =
      linkData?.hashed_token ?? linkData?.properties?.hashed_token ?? "";
    if (!tokenHash) {
      return jsonResp({ ok: false, error: "missing_token_hash" }, 500);
    }

    const verifyRes = await fetch(`${supabaseUrl}/auth/v1/verify`, {
      method: "POST",
      headers: {
        apikey: secretKey,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        type: "magiclink",
        token_hash: tokenHash,
      }),
    });

    if (!verifyRes.ok) {
      const errText = await verifyRes.text().catch(() => "");
      console.error("verify magiclink failed:", verifyRes.status, errText);
      return jsonResp({ ok: false, error: "verify_failed", detail: errText }, 500);
    }

    const session = await verifyRes.json();
    return jsonResp({
      ok: true,
      is_new_user: isNewUser,
      nickname,
      session: {
        access_token: session.access_token,
        refresh_token: session.refresh_token,
        user: session.user,
      },
    });
  } catch (err) {
    console.error("wechat-auth error:", err);
    return jsonResp({ ok: false, error: String(err) }, 500);
  }
});
