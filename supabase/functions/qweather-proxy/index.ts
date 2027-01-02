// Supabase Edge Function: qweather-proxy
// Uses Ed25519 JWT authentication for QWeather API (keeps private key strictly server-side).
// Required Secrets in Supabase Dashboard -> Edge Functions -> Secrets:
//   QWEATHER_PRIVATE_KEY  (full PKCS#8 PEM, including BEGIN/END PRIVATE KEY lines)
// Optional Secrets (defaults pre-configured for this project):
//   QWEATHER_HOST         (default: me5ua2cbcq.re.qweatherapi.com)
//   QWEATHER_ISS          (default: Q011E58E79)
//   QWEATHER_SUB          (default: 27KW7WGJFQ)
//   QWEATHER_KID          (default: C5PU4T965G)

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, GET, OPTIONS",
};

const DEFAULT_HOST = "me5ua2cbcq.re.qweatherapi.com";
const DEFAULT_ISS = "Q011E58E79";
const DEFAULT_SUB = "27KW7WGJFQ";
const DEFAULT_KID = "C5PU4T965G";

// 按「位置 + 日期」内存缓存日出日落时间，每天每区域只调一次 /v7/astronomy/sun，直接省一半额度
const sunCache = new Map<string, { sunrise: string | null; sunset: string | null }>();

// 按搜索关键词内存缓存和风 GeoAPI 城市搜索结果（TTL 24 小时），避免重复搜索消耗额度
const CITY_CACHE_TTL_MS = 24 * 3600 * 1000;
const cityCache = new Map<string, { ts: number; locations: unknown[] }>();

function base64UrlEncode(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.length; i++) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function base64UrlEncodeJson(obj: unknown): string {
  return base64UrlEncode(new TextEncoder().encode(JSON.stringify(obj)));
}

function pemToDerBytes(pem: string): Uint8Array {
  const cleaned = pem
    .replace(/\\n/g, "\n")
    .replace(/-----BEGIN PRIVATE KEY-----/g, "")
    .replace(/-----END PRIVATE KEY-----/g, "")
    .replace(/\s+/g, "");
  const binary = atob(cleaned);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

async function signQWeatherJwt(
  privateKeyPem: string,
  iss: string,
  sub: string,
  kid: string,
): Promise<string> {
  const der = pemToDerBytes(privateKeyPem);
  const key = await crypto.subtle.importKey(
    "pkcs8",
    der,
    { name: "Ed25519" },
    false,
    ["sign"],
  );

  const nowSec = Math.floor(Date.now() / 1000);
  const header = { alg: "EdDSA", kid };
  const payload = { iss, sub, iat: nowSec - 30, exp: nowSec + 600 };

  const signingInput = `${base64UrlEncodeJson(header)}.${base64UrlEncodeJson(payload)}`;
  const sigBuf = await crypto.subtle.sign(
    { name: "Ed25519" },
    key,
    new TextEncoder().encode(signingInput),
  );
  return `${signingInput}.${base64UrlEncode(new Uint8Array(sigBuf))}`;
}

function formatChinaDateYmd(date: Date): string {
  const cst = new Date(date.getTime() + 8 * 3600 * 1000);
  const y = cst.getUTCFullYear();
  const m = String(cst.getUTCMonth() + 1).padStart(2, "0");
  const d = String(cst.getUTCDate()).padStart(2, "0");
  return `${y}${m}${d}`;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: CORS_HEADERS });
  }

  try {
    const privateKeyPem = Deno.env.get("QWEATHER_PRIVATE_KEY")?.trim() ?? "";
    if (!privateKeyPem) {
      return new Response(
        JSON.stringify({ ok: false, error: "missing_private_key" }),
        { status: 500, headers: { ...CORS_HEADERS, "Content-Type": "application/json" } },
      );
    }

    const host = (Deno.env.get("QWEATHER_HOST")?.trim() || DEFAULT_HOST)
      .replace(/^https?:\/\//, "")
      .replace(/\/+$/, "");
    const iss = Deno.env.get("QWEATHER_ISS")?.trim() || DEFAULT_ISS;
    const sub = Deno.env.get("QWEATHER_SUB")?.trim() || DEFAULT_SUB;
    const kid = Deno.env.get("QWEATHER_KID")?.trim() || DEFAULT_KID;

    let lat: number | null = null;
    let lon: number | null = null;
    let action = "";
    let queryText = "";

    if (req.method === "GET") {
      const url = new URL(req.url);
      action = (url.searchParams.get("action") ?? "").trim();
      queryText = (url.searchParams.get("q") ?? "").trim();
      lat = Number(url.searchParams.get("lat"));
      lon = Number(url.searchParams.get("lon"));
    } else {
      const body = await req.json().catch(() => ({}));
      action = String(body?.action ?? "").trim();
      queryText = String(body?.q ?? "").trim();
      lat = Number(body?.lat);
      lon = Number(body?.lon);
    }

    // 城市搜索分支：调用和风 GeoAPI /geo/v2/city/lookup（含 24h 内存缓存）
    if (action === "city_lookup") {
      if (!queryText || queryText.length > 40) {
        return new Response(
          JSON.stringify({ ok: false, error: "invalid_query" }),
          { status: 400, headers: { ...CORS_HEADERS, "Content-Type": "application/json" } },
        );
      }

      const cacheKey = queryText.toLowerCase();
      const cached = cityCache.get(cacheKey);
      if (cached && Date.now() - cached.ts < CITY_CACHE_TTL_MS) {
        return new Response(
          JSON.stringify({
            ok: true,
            source: "qweather_geo",
            cached: true,
            locations: cached.locations,
          }),
          { status: 200, headers: { ...CORS_HEADERS, "Content-Type": "application/json" } },
        );
      }

      const jwt = await signQWeatherJwt(privateKeyPem, iss, sub, kid);
      const geoUrl = `https://${host}/geo/v2/city/lookup?location=${encodeURIComponent(queryText)}&lang=zh&number=10`;
      const geoRes = await fetch(geoUrl, {
        headers: { Authorization: `Bearer ${jwt}` },
      });

      if (!geoRes.ok) {
        const bodyText = await geoRes.text().catch(() => "");
        return new Response(
          JSON.stringify({ ok: false, error: "qweather_geo_http_error", status: geoRes.status, detail: bodyText }),
          { status: 502, headers: { ...CORS_HEADERS, "Content-Type": "application/json" } },
        );
      }

      const geoJson = await geoRes.json().catch(() => null);
      const rawList = (geoJson && String(geoJson.code) === "200" && Array.isArray(geoJson.location))
        ? geoJson.location
        : [];
      const locations = rawList.map((item: Record<string, unknown>) => ({
        name: String(item.name ?? "").trim(),
        adm2: String(item.adm2 ?? "").trim(),
        adm1: String(item.adm1 ?? "").trim(),
        country: String(item.country ?? "").trim(),
        lat: Number(item.lat),
        lon: Number(item.lon),
        rank: Number(item.rank ?? 0),
        type: String(item.type ?? "").trim(),
      })).filter((it: { name: string; lat: number; lon: number }) =>
        it.name.length > 0 && Number.isFinite(it.lat) && Number.isFinite(it.lon)
      );

      if (cityCache.size > 300) cityCache.clear();
      cityCache.set(cacheKey, { ts: Date.now(), locations });

      return new Response(
        JSON.stringify({
          ok: true,
          source: "qweather_geo",
          cached: false,
          locations,
        }),
        { status: 200, headers: { ...CORS_HEADERS, "Content-Type": "application/json" } },
      );
    }

    if (!Number.isFinite(lat) || !Number.isFinite(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180) {
      return new Response(
        JSON.stringify({ ok: false, error: "invalid_coordinates" }),
        { status: 400, headers: { ...CORS_HEADERS, "Content-Type": "application/json" } },
      );
    }

    const loc = `${lon.toFixed(2)},${lat.toFixed(2)}`;
    const ymd = formatChinaDateYmd(new Date());
    const jwt = await signQWeatherJwt(privateKeyPem, iss, sub, kid);
    const authHeaders = { Authorization: `Bearer ${jwt}` };

    const nowUrl = `https://${host}/v7/weather/now?location=${loc}&lang=zh`;
    const sunUrl = `https://${host}/v7/astronomy/sun?location=${loc}&date=${ymd}`;
    const sunCacheKey = `${loc}_${ymd}`;
    const cachedSun = sunCache.get(sunCacheKey);

    const fetchNowWithRetry = async (): Promise<Response> => {
      const res = await fetch(nowUrl, { headers: authHeaders });
      if (res.status === 403) {
        const cloneText = await res.clone().text().catch(() => "");
        if (cloneText.includes("deprecated")) {
          // 和风个别边缘节点偶发 403 deprecated，短延迟轻量重试一次
          await new Promise((r) => setTimeout(r, 250));
          return await fetch(nowUrl, { headers: authHeaders });
        }
      }
      return res;
    };

    const [nowRes, sunRes] = await Promise.allSettled([
      fetchNowWithRetry(),
      cachedSun ? Promise.resolve(null) : fetch(sunUrl, { headers: authHeaders }),
    ]);

    if (nowRes.status !== "fulfilled" || !nowRes.value.ok) {
      const status = nowRes.status === "fulfilled" ? nowRes.value.status : 502;
      const bodyText = nowRes.status === "fulfilled"
        ? await nowRes.value.text().catch(() => "")
        : String(nowRes.reason);
      console.error("QWeather HTTP error:", status, bodyText, { host, sub, kid, loc });
      return new Response(
        JSON.stringify({
          ok: false,
          error: "qweather_http_error",
          status,
          debug: { host, sub, kid, loc },
          detail: bodyText,
        }),
        { status: 502, headers: { ...CORS_HEADERS, "Content-Type": "application/json" } },
      );
    }

    const nowJson = await nowRes.value.json();
    if (String(nowJson?.code) !== "200" || !nowJson?.now) {
      console.error("QWeather API error:", JSON.stringify(nowJson));
      return new Response(
        JSON.stringify({ ok: false, error: "qweather_api_error", code: nowJson?.code, detail: nowJson }),
        { status: 502, headers: { ...CORS_HEADERS, "Content-Type": "application/json" } },
      );
    }

    let sunrise: string | null = cachedSun?.sunrise ?? null;
    let sunset: string | null = cachedSun?.sunset ?? null;
    if (!cachedSun && sunRes.status === "fulfilled" && sunRes.value && sunRes.value.ok) {
      const sunJson = await sunRes.value.json().catch(() => null);
      if (sunJson && String(sunJson.code) === "200") {
        sunrise = typeof sunJson.sunrise === "string" ? sunJson.sunrise : null;
        sunset = typeof sunJson.sunset === "string" ? sunJson.sunset : null;
        if (sunCache.size > 500) sunCache.clear();
        sunCache.set(sunCacheKey, { sunrise, sunset });
      }
    }

    const n = nowJson.now;
    const tempC = Number(n.temp);
    const windKmh = Number(n.windSpeed);
    const icon = String(n.icon ?? "");
    const text = String(n.text ?? "");

    // Compute accurate is_day using sunrise/sunset when available
    let isDay = true;
    const obsTimeStr = String(n.obsTime ?? "");
    const obsMs = Date.parse(obsTimeStr);
    const sunriseMs = sunrise ? Date.parse(sunrise) : NaN;
    const sunsetMs = sunset ? Date.parse(sunset) : NaN;
    if (!Number.isNaN(obsMs) && !Number.isNaN(sunriseMs) && !Number.isNaN(sunsetMs)) {
      isDay = obsMs >= sunriseMs && obsMs < sunsetMs;
    } else if (icon === "150" || icon === "151" || icon === "152" || icon === "153") {
      isDay = false;
    } else {
      const cstHour = new Date(Date.now() + 8 * 3600 * 1000).getUTCHours();
      isDay = cstHour >= 6 && cstHour < 18;
    }

    return new Response(
      JSON.stringify({
        ok: true,
        source: "qweather",
        icon,
        text,
        temp_c: Number.isFinite(tempC) ? tempC : null,
        wind_kmh: Number.isFinite(windKmh) ? windKmh : 0,
        is_day: isDay,
        sunrise,
        sunset,
        obs_time: obsTimeStr,
      }),
      { status: 200, headers: { ...CORS_HEADERS, "Content-Type": "application/json" } },
    );
  } catch (err) {
    return new Response(
      JSON.stringify({ ok: false, error: String(err) }),
      { status: 500, headers: { ...CORS_HEADERS, "Content-Type": "application/json" } },
    );
  }
});
