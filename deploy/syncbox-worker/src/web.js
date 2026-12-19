/**
 * web.js — Trang tổng dạng WEB (bật bằng env WEB_ENABLED=1).
 *
 * Domain thật: https://koreader.mdsboox.shop/chiase
 * Cloudflare Workers Route CHỈ cần trỏ: `koreader.mdsboox.shop/chiase*`
 * → các đường khác của domain (quảng bá/APK) KHÔNG bị đụng.
 *
 * P0 (bây giờ): trang danh sách + chi tiết + tải + bìa (SSR thuần, không framework).
 * P1 (sau): tìm kiếm, báo cáo, cache đầy đủ, SEO nâng cao — dữ liệu API đã sẵn.
 */

import { listShelf, getInbox } from "./store.js";
import { listItem, bookSummary, coverOf } from "./manifest.js";
import { resolveBookPlan } from "./files.js";
import { getObject } from "./store.js";

const SHELF_PAGE = 20;

function esc(s) {
  return String(s == null ? "" : s)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

function humanSize(n) {
  const b = Number(n) || 0;
  if (b >= 1024 * 1024) return (b / 1024 / 1024).toFixed(1) + " MB";
  if (b >= 1024) return Math.round(b / 1024) + " KB";
  return b + " B";
}

function fmtDate(unix) {
  try {
    return new Date((Number(unix) || 0) * 1000).toISOString().slice(0, 16).replace("T", " ");
  } catch {
    return "";
  }
}

function hoursLeft(now, expires) {
  const h = Math.max(0, Math.round(((Number(expires) || 0) - now) / 3600));
  return h + " giờ";
}

const CSS = `
:root{--fg:#111;--bg:#faf9f5;--mut:#666;--line:#ddd}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--fg);font:16px/1.5 -apple-system,system-ui,"Segoe UI",Roboto,sans-serif}
header{border-bottom:1px solid var(--line);padding:14px 16px;display:flex;gap:10px;align-items:center;justify-content:space-between}
header a{color:var(--fg);text-decoration:none;font-weight:700;font-size:18px}
main{max-width:980px;margin:0 auto;padding:16px}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(180px,1fr));gap:14px}
.card{background:#fff;border:1px solid var(--line);border-radius:10px;overflow:hidden;display:flex;flex-direction:column}
.card .cov{aspect-ratio:3/4;background:#eee url("/chiase/placeholder.svg") center/contain no-repeat}
.card .cov img{width:100%;height:100%;object-fit:cover;display:block}
.card .in{padding:10px}
.card b{display:block;font-size:15px;line-height:1.3;margin-bottom:4px}
.mut{color:var(--mut);font-size:13px}
.btn{display:inline-block;margin-top:8px;padding:8px 14px;border:1px solid var(--fg);border-radius:8px;text-decoration:none;color:var(--fg);font-weight:600}
.btn:hover{background:var(--fg);color:var(--bg)}
.meta{display:flex;gap:14px;flex-wrap:wrap;margin:8px 0 16px}
.detail{display:flex;gap:18px;flex-wrap:wrap}
.detail .cov{width:220px;aspect-ratio:3/4;background:#eee;border:1px solid var(--line);border-radius:10px;overflow:hidden}
.detail .cov img{width:100%;height:100%;object-fit:cover;display:block}
ul.books{margin:6px 0 0;padding-left:18px}
footer{max-width:980px;margin:24px auto;padding:0 16px 32px;color:var(--mut);font-size:13px}
a.plain{color:inherit}
`.trim();

function page(title, body) {
  return `<!doctype html><html lang="vi"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>${esc(title)}</title><meta name="robots" content="noindex">
<style>${CSS}</style></head><body>
<header><a href="/chiase">Kho Sách · Trang tổng</a>
<span class="mut">Chia sẻ 48 giờ</span></header>
<main>${body}</main>
<footer>Trang tổng cộng đồng — dữ liệu tự động hết hạn sau 48 giờ. Tải sách về máy đọc,
hoặc dùng menu <b>Đồng bộ</b> trong ứng dụng Kho Sách.</footer>
</body></html>`;
}

function notFound(msg = "Không tìm thấy trang.") {
  return new Response(page("Không tìm thấy", `<h1>404</h1><p>${esc(msg)}</p>
<p><a class="btn" href="/chiase">Về Trang tổng</a></p>`), {
    status: 404,
    headers: { "content-type": "text/html; charset=utf-8", "cache-control": "no-store" },
  });
}

function html(body, status = 200, cacheSeconds = 30) {
  if (body instanceof Response) return body; // renderDetail có thể trả notFound()
  return new Response(body, {
    status,
    headers: {
      "content-type": "text/html; charset=utf-8",
      "cache-control": `public, max-age=${cacheSeconds}`,
    },
  });
}

async function renderList(env, now, offset) {
  const rows = await listShelf(env, now, offset, SHELF_PAGE + 1);
  const hasNext = rows.length > SHELF_PAGE;
  const pageRows = rows.slice(0, SHELF_PAGE);
  const cards = pageRows.map((row) => {
    const it = listItem(row);
    const book = (it.books && it.books[0]) || { name: it.title || "Gói dữ liệu", size: it.total_bytes };
    const title = it.title || book.name;
    const cover = it.cover ? `<img src="/chiase/c/${esc(it.id)}" alt="${esc(book.name)}" loading="lazy">` : "";
    return `<div class="card"><a class="cov" href="/chiase/b/${esc(it.id)}">${cover}</a>
<div class="in"><b><a class="plain" href="/chiase/b/${esc(it.id)}">${esc(title)}</a></b>
<div class="mut">${esc(book.name)} · ${esc(humanSize(book.size))}${book.parts > 1 ? ` · ${book.parts} phần` : ""}</div>
<div class="mut">${esc(it.from.label || "Ẩn danh")} · còn ${esc(it.id ? hoursLeft(now, it.expires_at) : "")}</div>
<a class="btn" href="/chiase/d/${esc(it.id)}">Tải về</a></div></div>`;
  }).join("");
  const empty = `<p class="mut">Trang tổng đang trống — hãy chia sẻ từ ứng dụng Kho Sách.</p>`;
  const pager = [];
  if (offset > 0) pager.push(`<a class="btn" href="/chiase?offset=${Math.max(0, offset - SHELF_PAGE)}">← Trước</a>`);
  if (hasNext) pager.push(`<a class="btn" href="/chiase?offset=${offset + SHELF_PAGE}">Sau →</a>`);
  return page("Trang tổng · Kho Sách",
    `<h1>Sách đang chia sẻ</h1><p class="mut">${pageRows.length} gói · hết hạn sau 48 giờ</p>
<div class="grid">${cards || empty}</div>
<p>${pager.join(" ")}</p>`) ;
}

async function renderDetail(env, id, now) {
  const row = await getInbox(env, id);
  if (!row || Number(row.is_public || 0) !== 1 || row.status !== "pending" || Number(row.expires_at) <= now) {
    return notFound("Gói không tồn tại hoặc đã hết hạn.");
  }
  const it = listItem(row);
  const manifest = typeof row.manifest === "string" ? JSON.parse(row.manifest) : row.manifest;
  const plan = resolveBookPlan(manifest.files);
  const cover = it.cover ? `<img src="/chiase/c/${esc(id)}" alt="Bìa">` : "";
  const books = (it.books || []).map((b) =>
    `<li>${esc(b.name)} · ${esc(humanSize(b.size))}${b.parts > 1 ? ` · ${b.parts} phần` : ""}</li>`).join("");
  return page(it.title || "Chi tiết sách", `<p><a href="/chiase">← Trang tổng</a></p>
<div class="detail"><div class="cov">${cover}</div><div style="flex:1;min-width:260px">
<h1 style="margin-top:0">${esc(it.title || (plan.plan && plan.plan.name) || "Gói dữ liệu")}</h1>
${it.note ? `<p>${esc(it.note)}</p>` : ""}
<div class="meta"><span class="mut">Người chia sẻ: ${esc(it.from.label || "Ẩn danh")}</span>
<span class="mut">Hết hạn: ${esc(fmtDate(it.expires_at))} (còn ${esc(hoursLeft(now, it.expires_at))})</span></div>
${books ? `<ul class="books">${books}</ul>` : ""}
<p>${plan.plan ? `<a class="btn" href="/chiase/d/${esc(id)}">Tải sách (${esc(humanSize(plan.plan.size))})</a>` : `<span class="mut">Không có sách trong gói này.</span>`}</p>
<p class="mut">Gói còn: ${esc(String(it.counts.notes || 0))} ghi chú · ${esc(String(it.counts.pagestrokes || 0))} bản vẽ · ${esc(String(it.counts.position || 0))} vị trí đọc</p>
</div></div>`, 200, 30);
}

async function serveCover(env, id, now) {
  const row = await getInbox(env, id);
  if (!row || Number(row.is_public || 0) !== 1 || row.status !== "pending" || Number(row.expires_at) <= now) {
    return notFound("Bìa không tồn tại.");
  }
  const manifest = typeof row.manifest === "string" ? JSON.parse(row.manifest) : row.manifest;
  const c = coverOf(manifest.files);
  if (!c) return notFound("Gói không có bìa.");
  const obj = await getObject(env, id, c.index);
  if (!obj) return notFound("Bìa không tồn tại.");
  const ext = (/\.([a-z0-9]+)$/i.exec(c.name) || [])[1] || "jpg";
  const types = { jpg: "image/jpeg", jpeg: "image/jpeg", png: "image/png", webp: "image/webp" };
  return new Response(obj.body, {
    status: 200,
    headers: {
      "content-type": types[ext.toLowerCase()] || "application/octet-stream",
      "content-length": String(obj.size || c.size || 0),
      "cache-control": "public, max-age=3600",
    },
  });
}

/** Router web — chỉ nhận path bắt đầu /chiase. */
export async function handleWeb(request, env, now, url) {
  if (String(env.WEB_ENABLED || "0") !== "1") return notFound("Trang web chưa bật.");
  if (request.method !== "GET") {
    return new Response("Method Not Allowed", { status: 405, headers: { allow: "GET" } });
  }
  const parts = url.pathname.split("/").filter(Boolean); // ["chiase", ...]
  if (parts[0] !== "chiase") return notFound();

  if (parts.length === 1) {
    const offset = Math.max(0, Number(url.searchParams.get("offset") || 0) || 0);
    return html(await renderList(env, now, offset));
  }
  if (parts.length === 2 && parts[1] === "placeholder.svg") {
    // Ảnh bìa mặc định (đơn giản, không cần asset ngoài)
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="300" height="400" viewBox="0 0 300 400">
<rect width="300" height="400" fill="#efeee9"/><rect x="60" y="120" width="180" height="160" fill="none" stroke="#bbb" stroke-width="6"/>
<line x1="60" y1="160" x2="240" y2="160" stroke="#bbb" stroke-width="6"/></svg>`;
    return new Response(svg, { headers: { "content-type": "image/svg+xml", "cache-control": "public, max-age=86400" } });
  }
  if (parts.length === 3 && parts[1] === "b") return html(await renderDetail(env, parts[2], now));
  if (parts.length === 3 && parts[1] === "d") {
    const row = await getInbox(env, parts[2]);
    if (!row || Number(row.is_public || 0) !== 1 || row.status !== "pending" || Number(row.expires_at) <= now) {
      return notFound("Gói không tồn tại hoặc đã hết hạn.");
    }
    return Response.redirect(`${url.origin}/v1/pub/${parts[2]}/book`, 302);
  }
  if (parts.length === 3 && parts[1] === "c") return await serveCover(env, parts[2], now);

  return notFound();
}
