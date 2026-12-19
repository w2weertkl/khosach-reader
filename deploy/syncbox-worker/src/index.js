/**
 * Syncbox Worker v2 — "Hộp thư theo UUID" + "Trang tổng" cho dữ liệu ghi chú.
 *
 * Nguyên tắc:
 * - Không tài khoản: mỗi máy KOReader có 1 device_id (UUID, cài đặt lúc chạy đầu).
 *   · GỬI RIÊNG: package đặt vào hộp thư của UUID người nhận — đọc được phải có
 *     device_token (bí mật, máy nhận đăng ký 1 lần qua POST /v1/register).
 *   · TRANG TỔNG: package công khai 48h, ai mở app cũng thấy (GET /v1/shelf),
 *     người gửi tự tick "chia sẻ mọi người" khi đăng (title bắt buộc).
 * - Chỉ đọc được sau commit; dữ liệu tự xoá sau 48h (R2 lifecycle) + xoá ngay khi ack.
 * - Không log nội dung / tên sách.
 */

import {
  isUuidV4,
  isSha256Hex,
  isTokenHex,
  normHex,
  limitsFromEnv,
  validateRegister,
  validateSend,
  validatePublish,
  validateOwnerCreate,
  validateOwnerRegister,
} from "./validate.js";
import { publicManifest, listItem, summarize, verifyUploads } from "./manifest.js";
import { parseSplitMeta, resolveBookPlan, concatStreams, downloadHeaders } from "./files.js";
import { handleWeb } from "./web.js";
import { hashIp, sha256Hex } from "./crypto.js";
import {
  bumpRate,
  cleanupExpired,
  createInbox,
  createOwner,
  deleteObjects,
  finishInbox,
  getInbox,
  getObject,
  getDevice,
  getRate,
  putPart,
  listParts,
  deleteParts,
  getOwner,
  listObjects,
  listMailbox,
  listShelf,
  listOwnerDevices,
  listOwnerMailbox,
  markPending,
  ownerAck,
  putObject,
  registerDevice,
  touchDevice,
  touchLastUsed,
  upsertOwnerDevice,
  utcDay,
} from "./store.js";

const VERSION = "2.5.0";
const MAX_BODY_BYTES = 1024 * 1024; // manifest tối đa 1 MB
const SHELF_PAGE = 20;

function json(data, status = 200, extraHeaders = null) {
  const headers = {
    "content-type": "application/json; charset=utf-8",
    "cache-control": "no-store",
  };
  if (extraHeaders) Object.assign(headers, extraHeaders);
  return new Response(JSON.stringify(data), { status, headers });
}

function fail(code, message, status = 400, extra = {}) {
  return json({ error: code, message, ...extra }, status);
}

async function readJson(request) {
  const len = Number(request.headers.get("content-length") || 0);
  if (len > MAX_BODY_BYTES) return { error: "too_large" };
  let text;
  try {
    text = await request.text();
  } catch {
    return { error: "invalid_json" };
  }
  if (text.length > MAX_BODY_BYTES) return { error: "too_large" };
  try {
    return { value: JSON.parse(text) };
  } catch {
    return { error: "invalid_json" };
  }
}

function clientIp(request) {
  return (
    request.headers.get("cf-connecting-ip") ||
    (request.headers.get("x-forwarded-for") || "").split(",")[0].trim() ||
    "127.0.0.1"
  );
}

function isExpired(row, now) {
  return Number(row.expires_at) <= now;
}

function goneReason(row, now) {
  if (!row) return "unknown";
  if (isExpired(row, now)) return "expired";
  if (row.status === "accepted") return "accepted";
  if (row.status === "rejected") return "rejected";
  if (row.status !== "pending") return "not_ready";
  return null;
}

/** Máy này có quyền đọc/điều khiển gói không? (so hash token + tư cách — chuẩn lowercase) */
async function checkToken(env, deviceId, token) {
  deviceId = normHex(deviceId);
  token = normHex(token);
  if (!isUuidV4(deviceId) || !isTokenHex(token)) return false;
  const row = await getDevice(env, deviceId);
  if (!row || !row.token_hash) return false;
  return row.token_hash === (await sha256Hex(token));
}

const worker = {
  async fetch(request, env, ctx) {
    const now = Math.floor(Date.now() / 1000);
    let url;
    try {
      url = new URL(request.url);
    } catch {
      return fail("invalid", "bad url", 400);
    }
    const path = url.pathname.replace(/\/+$/, "") || "/";
    const parts = path.split("/").filter(Boolean);

    try {
      // Web (trang tổng /chiase…) — ngoài /v1; web.js tự kiểm WEB_ENABLED.
      if (parts[0] !== "v1") return await handleWeb(request, env, now, url);

      // GET /v1/health
      if (parts.length === 2 && parts[1] === "health") {
        if (request.method !== "GET") return fail("method", "GET only", 405);
        return json({ ok: true, version: VERSION, now });
      }

      // GET /v1/pub/{id}/book — tải CÔNG KHAI (Trang tổng/web), không cần token,
      // rate-limit theo IP; chỉ gói is_public + pending + còn hạn.
      if (parts[1] === "pub" && parts.length === 4 && parts[3] === "book") {
        if (request.method !== "GET") return fail("method", "GET only", 405);
        return await handleGetBook(request, env, now, { id: parts[2], publicOnly: true });
      }

      // POST /v1/register — máy nhận khai báo token
      if (parts.length === 2 && parts[1] === "register") {
        if (request.method !== "POST") return fail("method", "POST only", 405);
        return await handleRegister(request, env, now);
      }

      // POST /v1/send — gửi riêng cho 1 UUID
      if (parts.length === 2 && parts[1] === "send") {
        if (request.method !== "POST") return fail("method", "POST only", 405);
        return await handleSend(request, env, ctx, now, false);
      }

      // POST /v1/publish — đăng lên Trang tổng (công khai 48h)
      if (parts.length === 2 && parts[1] === "publish") {
        if (request.method !== "POST") return fail("method", "POST only", 405);
        return await handleSend(request, env, ctx, now, true);
      }

      // GET /v1/mailbox?device=&token= — hộp thư của máy này (cần token)
      if (parts.length === 2 && parts[1] === "mailbox") {
        if (request.method !== "GET") return fail("method", "GET only", 405);
        return await handleMailbox(url, env, now);
      }

      // GET /v1/shelf?offset= — kệ công khai (không cần token)
      if (parts.length === 2 && parts[1] === "shelf") {
        if (request.method !== "GET") return fail("method", "GET only", 405);
        return await handleShelf(url, env, now);
      }

      // ---- /v1/owner/… (nhóm nhiều máy cùng chủ) ----
      if (parts.length === 3 && parts[1] === "owner") {
        if (parts[2] === "create") {
          if (request.method !== "POST") return fail("method", "POST only", 405);
          return await handleOwnerCreate(request, env, now);
        }
        if (parts[2] === "register") {
          if (request.method !== "POST") return fail("method", "POST only", 405);
          return await handleOwnerRegister(request, env, now);
        }
        if (parts[2] === "push") {
          if (request.method !== "POST") return fail("method", "POST only", 405);
          return await handleOwnerPush(request, env, ctx, now);
        }
        if (parts[2] === "mailbox") {
          if (request.method !== "GET") return fail("method", "GET only", 405);
          return await handleOwnerMailbox(url, env, now);
        }
        if (parts[2] === "devices") {
          if (request.method !== "GET") return fail("method", "GET only", 405);
          return await handleOwnerDevices(url, env, now);
        }
      }

      // ---- /v1/pkg/{id}… ----
      if (parts[1] !== "pkg" || parts.length < 3) {
        return fail("not_found", "unknown endpoint", 404);
      }

      const id = parts[2];
      if (!isUuidV4(id)) return fail("gone", "unknown package", 404);

      // GET /v1/pkg/{id}/book — tải sách dạng STREAM (1 file HOẶC ghép phần).
      if (parts.length === 4 && parts[3] === "book") {
        if (request.method !== "GET") return fail("method", "GET only", 405);
        return await handleGetBook(request, env, now, { id, publicOnly: false });
      }

      // GET /v1/pkg/{id}
      if (parts.length === 3) {
        if (request.method !== "GET") return fail("method", "GET only", 405);
        return await handleGetManifest(env, id, now);
      }

      // /v1/pkg/{id}/f/{index}/part/{n} — upload theo khối (file lớn)
      if (parts.length === 7 && parts[3] === "f" && parts[5] === "part") {
        if (request.method !== "PUT") return fail("method", "PUT only", 405);
        const index = Number(parts[4]);
        const n = Number(parts[6]);
        if (!Number.isInteger(index) || index < 1 || !Number.isInteger(n) || n < 1 || n > 2000) {
          return fail("invalid", "bad part", 400);
        }
        return await handlePutPart(request, env, id, index, n, now);
      }

      // /v1/pkg/{id}/f/{index}/finish — ghép các khối thành file cuối
      if (parts.length === 6 && parts[3] === "f" && parts[5] === "finish") {
        if (request.method !== "POST") return fail("method", "POST only", 405);
        const index = Number(parts[4]);
        if (!Number.isInteger(index) || index < 1) return fail("invalid", "bad index", 400);
        return await handleFinishParts(request, env, id, index, now);
      }

      // /v1/pkg/{id}/f/{index}
      if (parts.length === 5 && parts[3] === "f") {
        const index = Number(parts[4]);
        if (!Number.isInteger(index) || index < 1) return fail("invalid", "bad index", 400);
        if (request.method === "PUT") return await handlePutFile(request, env, id, index, now);
        if (request.method === "GET") return await handleGetFile(env, id, index, now);
        return fail("method", "PUT or GET only", 405);
      }

      // POST /v1/pkg/{id}/commit
      if (parts.length === 4 && parts[3] === "commit") {
        if (request.method !== "POST") return fail("method", "POST only", 405);
        return await handleCommit(env, id, now);
      }

      // POST /v1/pkg/{id}/ack — người nhận (hộp thư) chấp nhận/từ chối → xoá
      if (parts.length === 4 && parts[3] === "ack") {
        if (request.method !== "POST") return fail("method", "POST only", 405);
        return await handleAck(request, env, id, now);
      }

      // POST /v1/pkg/{id}/owner-ack — máy trong nhóm đánh dấu "đã nhận" gói owner
      if (parts.length === 4 && parts[3] === "owner-ack") {
        if (request.method !== "POST") return fail("method", "POST only", 405);
        return await handleOwnerAck(request, env, id, now);
      }

      return fail("not_found", "unknown endpoint", 404);
    } catch (e) {
      // Không lộ chi tiết nội bộ ra ngoài
      console.error("syncbox: unhandled", String((e && e.message) || e).slice(0, 200));
      return fail("server", "internal error", 500);
    }
  },
};

// ---------------------------------------------------------------------------
// Rate limit chung cho các bước tạo (register/send/publish)
// ---------------------------------------------------------------------------
async function rateCreate(request, env, maxN, add, bucket = "") {
  const day = utcDay(Math.floor(Date.now() / 1000));
  const ipHash = (await hashIp(clientIp(request), env.RATE_SALT || "syncbox-v1")) + bucket;
  const n = await bumpRate(env, day, ipHash, add);
  if (n > maxN) return fail("rate_limited", "too many requests today", 429);
  return null;
}

async function handleRegister(request, env, now) {
  const lim = limitsFromEnv(env);
  const parsed = await readJson(request);
  if (parsed.error === "too_large") return fail("too_large", "body too large", 413);
  if (parsed.error) return fail("invalid", "bad json", 400);

  const check = validateRegister(parsed.value);
  if (!check.ok) return fail("invalid", "register invalid", 400, { details: check.errors });

  // Bucket riêng (prefix "reg|") — đăng ký không đụng hạn tạo gói.
  const limited = await rateCreate(request, env, lim.maxCreatesPerDay, 1, "|reg");
  if (limited) return limited;

  const tokenHash = await sha256Hex(check.register.token);
  const res = await registerDevice(
    env,
    check.register.device_id,
    check.register.label,
    tokenHash,
    now
  );
  if (res.error === "token_mismatch") {
    return fail("forbidden", "device already registered with another token", 403, {
      reason: "token_mismatch",
    });
  }
  return json({ ok: true, device_id: check.register.device_id });
}

/** POST /v1/send (direct) và /v1/publish (public) — dùng chung 1 handler. */
async function handleSend(request, env, ctx, now, isPublic) {
  const lim = limitsFromEnv(env);
  const parsed = await readJson(request);
  if (parsed.error === "too_large") return fail("too_large", "manifest too large", 413);
  if (parsed.error) return fail("invalid", "bad json", 400);

  const check = isPublic
    ? validatePublish(parsed.value, lim)
    : validateSend(parsed.value, lim);
  if (!check.ok) return fail("invalid", "payload invalid", 400, { details: check.errors });
  const manifest = check.manifest;

  const limited = await rateCreate(request, env, lim.maxCreatesPerDay, 1);
  if (limited) return limited;
  // Bucket "|put" riêng: đặt chỗ file lúc send + mỗi lần PUT thật.
  const limitedPuts = await rateCreate(request, env, lim.maxPutsPerDay, manifest.files.length, "|put");
  if (limitedPuts) return limitedPuts;

  const created = await createInbox(env, manifest, now, lim.ttlSeconds, {
    to_device: isPublic ? null : check.to_device,
    is_public: isPublic ? 1 : 0,
    title: isPublic ? check.title : null,
    note: isPublic ? check.note : null,
  });
  await touchDevice(env, manifest.from.device_id, manifest.from.label, "sent", now);

  if (ctx && typeof ctx.waitUntil === "function") {
    ctx.waitUntil(cleanupExpired(env, now).catch(() => {}));
  }

  return json(
    {
      id: created.id,
      put: "/v1/pkg/" + created.id + "/f/",
      expires_at: created.expires_at,
      counts: summarize(manifest.files),
    },
    201
  );
}

async function handleMailbox(url, env, now) {
  const deviceId = normHex(String(url.searchParams.get("device") || ""));
  const token = normHex(String(url.searchParams.get("token") || ""));
  if (!isUuidV4(deviceId)) return fail("invalid", "bad device", 400, { details: ["device"] });
  if (!isTokenHex(token)) return fail("invalid", "bad token", 400, { details: ["token"] });

  if (!(await checkToken(env, deviceId, token))) {
    return fail("forbidden", "token mismatch", 403, { reason: "forbidden" });
  }

  const rows = await listMailbox(env, deviceId, now);
  return json({ items: rows.map(listItem), count: rows.length });
}

async function handleShelf(url, env, now) {
  const offset = Math.max(0, Number(url.searchParams.get("offset") || 0) || 0);
  const rows = await listShelf(env, now, offset, SHELF_PAGE);
  const items = rows.map(listItem);
  return json({
    items,
    count: items.length,
    next_offset: items.length === SHELF_PAGE ? offset + SHELF_PAGE : null,
  });
}

async function handlePutFile(request, env, id, index, now) {
  const lim = limitsFromEnv(env);
  const row = await getInbox(env, id);
  if (!row) return fail("gone", "unknown package", 404);
  if (isExpired(row, now)) return fail("gone", "expired", 404, { reason: "expired" });
  if (row.status !== "open") return fail("already", "package is locked", 409);

  const manifest = JSON.parse(row.manifest);
  const file = (manifest.files || [])[index - 1];
  if (!file) return fail("invalid", "index out of range", 400);
  const isBook = file.kind === "book";
  const sizeCap = isBook ? lim.maxBookBytes : lim.maxFileBytes;

  const declaredLen = Number(request.headers.get("content-length") || 0);
  if (declaredLen > sizeCap) return fail("too_large", "file too large", 413);

  let bytes;
  try {
    bytes = await request.arrayBuffer();
  } catch {
    return fail("invalid", "cannot read body", 400);
  }
  if (bytes.byteLength > sizeCap) return fail("too_large", "file too large", 413);
  if (bytes.byteLength !== Number(file.size)) {
    return fail("size_or_hash_mismatch", "size mismatch", 409, { expected: file.size });
  }

  let actual = "";
  if (isBook && !file.sha256) {
    // Sách: integrity = book_md5 (partial_md5) — client tự kiểm khi nhận; server chỉ size
    actual = "";
  } else {
    const headerSha = String(request.headers.get("x-sha256") || "").toLowerCase();
    if (!isSha256Hex(headerSha)) return fail("invalid", "missing x-sha256", 400);
    if (headerSha !== file.sha256) return fail("size_or_hash_mismatch", "sha mismatch", 409);

    actual = await sha256Hex(bytes);
    if (actual !== file.sha256) return fail("size_or_hash_mismatch", "sha mismatch", 409);
  }

  const day = utcDay(now);
  const ipHash = (await hashIp(clientIp(request), env.RATE_SALT || "syncbox-v1")) + "|put";
  const puts = await bumpRate(env, day, ipHash, 1);
  if (puts > lim.maxPutsPerDay) return fail("rate_limited", "too many uploads today", 429);

  await putObject(env, id, index, bytes, actual);
  return new Response(null, { status: 204, headers: { "cache-control": "no-store" } });
}

const PART_MAX_BYTES = 2 * 1024 * 1024;
const ASSEMBLE_MAX_BYTES = 64 * 1024 * 1024;

/** Nhận 1 khối của file lớn. */
async function handlePutPart(request, env, id, index, n, now) {
  const lim = limitsFromEnv(env);
  const row = await getInbox(env, id);
  if (!row) return fail("gone", "unknown package", 404);
  if (isExpired(row, now)) return fail("gone", "expired", 404, { reason: "expired" });
  if (row.status !== "open") return fail("already", "package is locked", 409);

  const manifest = JSON.parse(row.manifest);
  const file = (manifest.files || [])[index - 1];
  if (!file) return fail("invalid", "index out of range", 400);

  const len = Number(request.headers.get("content-length") || 0);
  if (!Number.isFinite(len) || len <= 0 || len > PART_MAX_BYTES) {
    return fail("invalid", "bad part size", 400);
  }
  let bytes;
  try {
    bytes = new Uint8Array(await request.arrayBuffer());
  } catch {
    return fail("invalid", "cannot read body", 400);
  }
  if (bytes.byteLength !== len) return fail("invalid", "short body", 400);

  const day = utcDay(now);
  const ipHash = (await hashIp(clientIp(request), env.RATE_SALT || "syncbox-v1")) + "|put";
  const puts = await bumpRate(env, day, ipHash, 1);
  if (puts > lim.maxPutsPerDay) return fail("rate_limited", "too many uploads today", 429);

  await putPart(env, id, index, n, bytes);
  return new Response(null, { status: 204, headers: { "cache-control": "no-store" } });
}

/** Ghép các khối → file cuối (kiểm size/sha như PUT 1 lần). */
async function handleFinishParts(request, env, id, index, now) {
  const row = await getInbox(env, id);
  if (!row) return fail("gone", "unknown package", 404);
  if (isExpired(row, now)) return fail("gone", "expired", 404, { reason: "expired" });
  if (row.status !== "open") return fail("already", "package is locked", 409);

  const manifest = JSON.parse(row.manifest);
  const file = (manifest.files || [])[index - 1];
  if (!file) return fail("invalid", "index out of range", 400);

  const parts = await listParts(env, id, index);
  if (parts.length === 0) return fail("invalid", "no parts", 400);
  let total = 0;
  for (const p of parts) total += Number(p.size || 0);
  if (total !== Number(file.size)) {
    return fail("size_or_hash_mismatch", "size mismatch", 409, { expected: file.size, got: total });
  }
  if (total > ASSEMBLE_MAX_BYTES) return fail("too_large", "too large to assemble", 413);

  const chunks = [];
  for (const p of parts) {
    const obj = await env.INBOX.get(p.key);
    if (!obj) return fail("gone", "part missing", 404);
    chunks.push(new Uint8Array(await obj.arrayBuffer()));
  }
  const buf = new Uint8Array(total);
  let off = 0;
  for (const c of chunks) { buf.set(c, off); off += c.length; }

  let actual = "";
  const isBookNoSha = file.kind === "book" && !file.sha256;
  if (!isBookNoSha) {
    const headerSha = String(request.headers.get("x-sha256") || "").toLowerCase();
    if (isSha256Hex(headerSha) && headerSha !== file.sha256) {
      return fail("size_or_hash_mismatch", "sha mismatch", 409);
    }
    actual = await sha256Hex(buf);
    if (actual !== file.sha256) return fail("size_or_hash_mismatch", "sha mismatch", 409);
  }

  await putObject(env, id, index, buf, actual);
  await deleteParts(env, id, index);
  return new Response(null, { status: 204, headers: { "cache-control": "no-store" } });
}

async function handleCommit(env, id, now) {
  const row = await getInbox(env, id);
  if (!row) return fail("gone", "unknown package", 404);
  if (isExpired(row, now)) return fail("gone", "expired", 404, { reason: "expired" });
  if (row.status !== "open") return fail("already", "package is locked", 409);

  const manifest = JSON.parse(row.manifest);
  const objects = await listObjects(env, id);
  const errors = verifyUploads(manifest.files, objects);
  if (errors.length > 0) return fail("incomplete", "upload incomplete", 409, { details: errors });

  const ok = await markPending(env, id);
  if (!ok) return fail("already", "package is locked", 409);

  return json({
    id,
    expires_at: row.expires_at,
    counts: summarize(manifest.files),
    bytes: manifest.total_bytes,
  });
}

async function handleGetManifest(env, id, now) {
  const row = await getInbox(env, id);
  const reason = goneReason(row, now);
  if (reason) return fail("gone", "package unavailable", 404, { reason });
  return json(publicManifest(row));
}

async function handleGetFile(env, id, index, now) {
  const row = await getInbox(env, id);
  const reason = goneReason(row, now);
  if (reason) return fail("gone", "package unavailable", 404, { reason });

  const manifest = JSON.parse(row.manifest);
  if (!(manifest.files || [])[index - 1]) return fail("invalid", "index out of range", 400);

  const object = await getObject(env, id, index);
  if (!object) return fail("gone", "file missing", 404, { reason: "missing" });

  const headers = {
    "content-type": "application/octet-stream",
    "content-length": String(object.size),
    "cache-control": "no-store",
  };
  if (object.httpEtag) headers.etag = object.httpEtag;
  const sha = object.customMetadata && object.customMetadata.sha256;
  if (sha) headers["x-sha256"] = sha;
  return new Response(object.body, { status: 200, headers });
}

/**
 * GET /v1/pkg/{id}/book   (id = capability token, như /f)
 * GET /v1/pub/{id}/book   (công khai — Trang tổng/web; rate-limit theo IP)
 * Tải sách dạng STREAM: 1 file HOẶC ghép các phần (sách >64MB cắt 50MB) theo
 * đúng thứ tự → 1 file hoàn chỉnh, KHÔNG nạp cả sách vào RAM worker.
 * Từng phần đã được verify sha256 riêng lúc finish → nối = byte-identical.
 */
async function handleGetBook(request, env, now, opts) {
  const id = String((opts && opts.id) || "");
  if (!isUuidV4(id)) return fail("invalid", "bad id", 400);
  const row = await getInbox(env, id);
  const reason = goneReason(row, now);
  if (reason) return fail("gone", "package unavailable", 404, { reason });
  if (opts.publicOnly) {
    if (Number(row.is_public || 0) !== 1 || row.status !== "pending") {
      return fail("forbidden", "not public", 403, { reason: "not_public" });
    }
    const lim = limitsFromEnv(env);
    const day = utcDay(now);
    const ipHash = (await hashIp(clientIp(request), env.RATE_SALT || "syncbox-v1")) + "|dl";
    const dl = await bumpRate(env, day, ipHash, 1);
    if (dl > lim.maxDlPerDay) return fail("rate_limited", "too many downloads today", 429);
  }

  const manifest = JSON.parse(row.manifest);
  const indexParam = new URL(request.url).searchParams.get("index");
  const resolved = resolveBookPlan(manifest.files, indexParam);
  if (resolved.error) {
    const status = resolved.error === "no_book" || resolved.error === "bad_index" ? 404 : 409;
    return fail(resolved.error, "book not available", status);
  }
  const plan = resolved.plan;

  const bodies = [];
  let total = 0;
  for (const f of plan.files) {
    const obj = await getObject(env, id, f.index);
    if (!obj) return fail("gone", "file missing", 404, { reason: "missing" });
    bodies.push(obj.body);
    total += Number(obj.size || 0);
  }
  const size = plan.files.length > 1 ? total : Number(plan.files[0].size) || total;
  const stream = bodies.length === 1 ? bodies[0] : concatStreams(bodies);
  return new Response(stream, { status: 200, headers: downloadHeaders(plan.name, size, plan.sha) });
}

/**
 * POST /v1/pkg/{id}/ack — CHỈ gói hộp thư (direct): người nhận đưa
 * device_id + token; server xác minh đúng chủ hộp thư rồi xoá.
 * Gói Trang tổng không ack — tự hết hạn sau 48h.
 */
async function handleAck(request, env, id, now) {
  const row = await getInbox(env, id);
  if (!row) return fail("gone", "unknown package", 404);
  if (isExpired(row, now)) return fail("gone", "expired", 404, { reason: "expired" });
  if (row.status !== "pending") return fail("already", "already handled", 409, { status: row.status });
  if (!row.to_device || Number(row.is_public || 0) === 1) {
    return fail("forbidden", "not a mailbox package", 403, { reason: "not_mailbox" });
  }

  const parsed = await readJson(request);
  if (parsed.error) return fail("invalid", "bad json", 400);
  const action = parsed.value && parsed.value.action;
  if (action !== "accept" && action !== "reject") {
    return fail("invalid", "action must be accept|reject", 400);
  }
  const deviceId = normHex(String((parsed.value && parsed.value.device_id) || "").slice(0, 128));
  const token = normHex(String((parsed.value && parsed.value.token) || ""));

  if (deviceId !== row.to_device || !(await checkToken(env, deviceId, token))) {
    return fail("forbidden", "token mismatch", 403, { reason: "forbidden" });
  }

  await finishInbox(env, id, action === "accept" ? "accepted" : "rejected", deviceId, now);
  await deleteObjects(env, id);
  if (action === "accept") {
    await touchDevice(env, deviceId, "", "received", now);
  }

  return json({ ok: true, action });
}

// ---------------------------------------------------------------------------
// Owner Sync (v2.2) — nhiều máy cùng 1 chủ
// ---------------------------------------------------------------------------

function randomHex32() {
  const b = new Uint8Array(32);
  crypto.getRandomValues(b);
  return [...b].map((x) => x.toString(16).padStart(2, "0")).join("");
}

/** Máy + token phải thuộc đúng nhóm. */
async function checkOwnerDevice(env, ownerId, deviceId, token) {
  if (!isUuidV4(ownerId) || !isUuidV4(deviceId) || !isTokenHex(token)) return null;
  const dev = await getDevice(env, deviceId);
  if (!dev || !dev.token_hash || dev.owner_id !== ownerId) return null;
  if (dev.token_hash !== (await sha256Hex(token))) return null;
  return dev;
}

async function handleOwnerCreate(request, env, now) {
  const lim = limitsFromEnv(env);
  const parsed = await readJson(request);
  if (parsed.error === "too_large") return fail("too_large", "body too large", 413);
  if (parsed.error) return fail("invalid", "bad json", 400);
  const check = validateOwnerCreate(parsed.value);
  if (!check.ok) return fail("invalid", "payload invalid", 400, { details: check.errors });

  const limited = await rateCreate(request, env, lim.maxCreatesPerDay, 1, "|own");
  if (limited) return limited;

  const existed = await getDevice(env, check.create.device_id);
  if (existed && existed.owner_id) {
    return fail("conflict", "device already in a group", 409, { reason: "device_other_owner" });
  }

  const ownerId = crypto.randomUUID();
  const secret = randomHex32();
  await createOwner(env, ownerId, await sha256Hex(secret), check.create.device_id, now);
  const res = await upsertOwnerDevice(
    env, ownerId, check.create.device_id, check.create.label,
    await sha256Hex(check.create.token), now
  );
  if (res.error) return fail("forbidden", res.error, 403, { reason: res.error });
  return json({ ok: true, owner_id: ownerId, owner_secret: secret }, 201);
}

async function handleOwnerRegister(request, env, now) {
  const lim = limitsFromEnv(env);
  const parsed = await readJson(request);
  if (parsed.error === "too_large") return fail("too_large", "body too large", 413);
  if (parsed.error) return fail("invalid", "bad json", 400);
  const check = validateOwnerRegister(parsed.value);
  if (!check.ok) return fail("invalid", "payload invalid", 400, { details: check.errors });

  const limited = await rateCreate(request, env, lim.maxCreatesPerDay, 1, "|own");
  if (limited) return limited;

  const owner = await getOwner(env, check.register.owner_id);
  if (!owner) return fail("gone", "owner unknown", 404, { reason: "unknown" });
  if (owner.secret_hash !== (await sha256Hex(check.register.owner_secret))) {
    return fail("forbidden", "owner secret mismatch", 403, { reason: "secret_mismatch" });
  }
  const res = await upsertOwnerDevice(
    env, check.register.owner_id, check.register.device_id, check.register.label,
    await sha256Hex(check.register.token), now
  );
  if (res.error) return fail("forbidden", res.error, 403, { reason: res.error });
  return json({ ok: true, owner_id: check.register.owner_id });
}

async function handleOwnerPush(request, env, ctx, now) {
  const lim = limitsFromEnv(env);
  const parsed = await readJson(request);
  if (parsed.error === "too_large") return fail("too_large", "manifest too large", 413);
  if (parsed.error) return fail("invalid", "bad json", 400);

  const v = parsed.value || {};
  const ownerId = normHex(String(v.owner_id || ""));
  const deviceId = normHex(String(v.device_id || ""));
  const token = normHex(String(v.token || ""));
  const dev = await checkOwnerDevice(env, ownerId, deviceId, token);
  if (!dev) return fail("forbidden", "not in group", 403, { reason: "forbidden" });

  const check = validatePublish(v, lim);
  if (!check.ok) return fail("invalid", "payload invalid", 400, { details: check.errors });

  // Rate limit theo TỪNG MÁY (không theo IP): nhiều máy trong cùng nhà dùng chung
  // IP công cộng → nếu tính theo IP, 2 máy cộng dồn hạn mức và bị 429 oan.
  // Check TRƯỚC, chỉ TÍNH sau khi tạo gói thành công (request lỗi không ăn hạn mức).
  const day = utcDay(now);
  const ipHash = await hashIp(clientIp(request), env.RATE_SALT || "syncbox-v1");
  const devKey = ipHash + "|dev:" + deviceId;
  const putsKey = devKey + "|put";
  if ((await getRate(env, day, devKey)) + 1 > lim.maxOwnerCreatesPerDay) {
    return fail("rate_limited", "too many owner pushes today", 429);
  }
  if ((await getRate(env, day, putsKey)) + check.manifest.files.length > lim.maxOwnerPutsPerDay) {
    return fail("rate_limited", "too many owner uploads today", 429);
  }

  const created = await createInbox(env, check.manifest, now, lim.ttlSeconds, {
    to_owner: ownerId,
    is_public: 0,
    title: check.title,
    note: check.note,
  });
  await bumpRate(env, day, devKey, 1);
  await bumpRate(env, day, putsKey, check.manifest.files.length);
  await touchDevice(env, deviceId, dev.label || "", "sent", now);
  await touchLastUsed(env, deviceId, now);

  if (ctx && typeof ctx.waitUntil === "function") {
    ctx.waitUntil(cleanupExpired(env, now).catch(() => {}));
  }
  return json(
    {
      id: created.id,
      put: "/v1/pkg/" + created.id + "/f/",
      expires_at: created.expires_at,
      counts: summarize(check.manifest.files),
    },
    201
  );
}

async function handleOwnerMailbox(url, env, now) {
  const ownerId = normHex(String(url.searchParams.get("owner_id") || ""));
  const deviceId = normHex(String(url.searchParams.get("device_id") || ""));
  const token = normHex(String(url.searchParams.get("token") || ""));
  if (!isUuidV4(ownerId)) return fail("invalid", "bad owner_id", 400, { details: ["owner_id"] });

  const dev = await checkOwnerDevice(env, ownerId, deviceId, token);
  if (!dev) return fail("forbidden", "not in group", 403, { reason: "forbidden" });

  await touchLastUsed(env, deviceId, now);
  const rows = await listOwnerMailbox(env, ownerId, deviceId, now);
  return json({ items: rows.map(listItem), count: rows.length, now });
}

async function handleOwnerDevices(url, env, now) {
  const ownerId = normHex(String(url.searchParams.get("owner_id") || ""));
  const deviceId = normHex(String(url.searchParams.get("device_id") || ""));
  const token = normHex(String(url.searchParams.get("token") || ""));
  if (!isUuidV4(ownerId)) return fail("invalid", "bad owner_id", 400, { details: ["owner_id"] });

  const dev = await checkOwnerDevice(env, ownerId, deviceId, token);
  if (!dev) return fail("forbidden", "not in group", 403, { reason: "forbidden" });

  await touchLastUsed(env, deviceId, now);
  const rows = await listOwnerDevices(env, ownerId);
  const items = rows.map((r) => ({
    device_id8: String(r.device_id || "").slice(0, 8),
    label: r.label || "",
    first_seen: Number(r.first_seen || 0),
    last_used: Number(r.last_used || 0),
    sent: Number(r.sent || 0),
    received: Number(r.received || 0),
  }));
  return json({ items, count: items.length, now });
}

async function handleOwnerAck(request, env, id, now) {
  const row = await getInbox(env, id);
  if (!row) return fail("gone", "unknown package", 404);
  if (!row.to_owner) return fail("forbidden", "not an owner package", 403, { reason: "not_owner" });
  if (isExpired(row, now)) return fail("gone", "expired", 404, { reason: "expired" });

  const parsed = await readJson(request);
  if (parsed.error) return fail("invalid", "bad json", 400);
  const ownerId = normHex(String((parsed.value && parsed.value.owner_id) || ""));
  const deviceId = normHex(String((parsed.value && parsed.value.device_id) || ""));
  const token = normHex(String((parsed.value && parsed.value.token) || ""));
  if (ownerId !== row.to_owner) return fail("forbidden", "owner mismatch", 403, { reason: "forbidden" });

  const dev = await checkOwnerDevice(env, ownerId, deviceId, token);
  if (!dev) return fail("forbidden", "not in group", 403, { reason: "forbidden" });

  await ownerAck(env, id, deviceId, now);
  await touchDevice(env, deviceId, dev.label || "", "received", now);
  await touchLastUsed(env, deviceId, now);
  return json({ ok: true });
}

export default worker;
export { worker };
