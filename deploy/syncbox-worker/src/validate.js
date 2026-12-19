/**
 * Syncbox — pure validation helpers (no Cloudflare APIs, unit-testable).
 *
 * Manifest gửi lên từ app KOReader:
 * {
 *   v: 1,
 *   from: { device_id, label, app },
 *   scope: { ai_notes, notes, pagestrokes, annotations },   // boolean
 *   files: [{ name, kind, size, sha256, book_md5?, book_key_kind?, book_title? }],
 *   total_bytes: <tổng size>
 * }
 *
 * Quy ước:
 * - `pagestrokes` (nét vẽ trên trang) là tuỳ chọn, app mặc định TẮT.
 * - `book_md5` = partial_md5_checksum của sách (hex32) — BẮT BUỘC với mọi kind trừ ai_notes.
 */

export const KINDS = ["ai_notes", "notes", "pagestrokes", "annotations", "book", "position", "cover"];
export const KIND_SET = new Set(KINDS);

export const DEFAULT_LIMITS = {
  maxFiles: 400,
  maxFileBytes: 20 * 1024 * 1024,
  // Sách (file .epub/.pdf/…) riêng cap — request body Workers ≤ 100MB nên 80MB an toàn
  maxBookBytes: 80 * 1024 * 1024,
  maxTotalBytes: 250 * 1024 * 1024,
  maxNameBytes: 200,
  // Ảnh bìa cho Trang tổng/web: nhỏ (client gửi kèm khi publish)
  maxCoverBytes: 200 * 1024,
  maxCreatesPerDay: 30,
  maxPutsPerDay: 500,
  // Tải công khai (web /v1/pub) — rate-limit theo IP
  maxDlPerDay: 300,
  // Owner Sync: TÍNH THEO TỪNG MÁY (nhiều máy cùng nhà dùng chung IP công cộng —
  // nếu tính theo IP thì 2 máy cộng dồn và bị 429 oan). 120 gói/máy/ngày là rất rộng.
  maxOwnerCreatesPerDay: 120,
  maxOwnerPutsPerDay: 800,
  ttlSeconds: 172800, // 48h
};

// UUID từ KOReader là UPPERCASE (random.uuid dùng %02X) → UUID nhận cả2 hoa/thường
// (nhưng luôn chuẩn hoá về lowercase tại ranh giới). SHA/MD5 GIỮ strict lowercase:
// client băm bằng ffi ra hex thường — nới ra sẽ che lỗi lệch chữ hoa/thường khi so.
const UUID_V4_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const SHA256_RE = /^[0-9a-f]{64}$/;
const MD5_RE = /^[0-9a-f]{32}$/;
const CONTROL_RE = /[\u0000-\u001f\u007f]/;

const encoder = new TextEncoder();

/** Số byte UTF-8 (khác `String.length` với tiếng Việt). */
export function utf8Bytes(s) {
  return encoder.encode(s).length;
}

export function isUuidV4(value) {
  return typeof value === "string" && UUID_V4_RE.test(value);
}

export function isSha256Hex(value) {
  return typeof value === "string" && SHA256_RE.test(value);
}

export function isMd5Hex(value) {
  return typeof value === "string" && MD5_RE.test(value);
}

/** device_token — 32 byte ngẫu nhiên dạng hex64 (bí mật, chỉ máy chủ giữ hash). */
export function isTokenHex(value) {
  return typeof value === "string" && SHA256_RE.test(value);
}

/** UUID/token bất kỳ hoa/thường → lowercase (chuẩn duy nhất server so sánh). */
export function normHex(value) {
  return typeof value === "string" ? value.toLowerCase() : value;
}

function num(value, fallback) {
  const n = Number(value);
  return Number.isFinite(n) && n > 0 ? n : fallback;
}

export function limitsFromEnv(env = {}) {
  return {
    maxFiles: num(env.MAX_FILES, DEFAULT_LIMITS.maxFiles),
    maxFileBytes: num(env.MAX_FILE_MB, DEFAULT_LIMITS.maxFileBytes / 1024 / 1024) * 1024 * 1024,
    maxBookBytes: num(env.MAX_BOOK_MB, DEFAULT_LIMITS.maxBookBytes / 1024 / 1024) * 1024 * 1024,
    maxTotalBytes: num(env.MAX_TOTAL_MB, DEFAULT_LIMITS.maxTotalBytes / 1024 / 1024) * 1024 * 1024,
    maxNameBytes: DEFAULT_LIMITS.maxNameBytes,
    maxCoverBytes: num(env.MAX_COVER_KB, DEFAULT_LIMITS.maxCoverBytes / 1024) * 1024,
    maxDlPerDay: num(env.MAX_DL_PER_DAY, DEFAULT_LIMITS.maxDlPerDay),
    maxCreatesPerDay: num(env.MAX_CREATES_PER_DAY, DEFAULT_LIMITS.maxCreatesPerDay),
    maxPutsPerDay: num(env.MAX_PUTS_PER_DAY, DEFAULT_LIMITS.maxPutsPerDay),
    maxOwnerCreatesPerDay: num(
      env.MAX_OWNER_CREATES_PER_DAY, DEFAULT_LIMITS.maxOwnerCreatesPerDay),
    maxOwnerPutsPerDay: num(
      env.MAX_OWNER_PUTS_PER_DAY, DEFAULT_LIMITS.maxOwnerPutsPerDay),
    ttlSeconds: Number.isFinite(Number(env.INBOX_TTL_SECONDS))
      ? Math.max(0, Number(env.INBOX_TTL_SECONDS))
      : DEFAULT_LIMITS.ttlSeconds,
  };
}

/** Chuỗi hiển thị an toàn: bỏ ký tự điều khiển, trim; trả "" nếu không hợp lệ. */
export function cleanText(value, maxBytes = 200) {
  if (typeof value !== "string") return "";
  const s = value.replace(CONTROL_RE, "").trim();
  if (s.length === 0) return "";
  return utf8Bytes(s) > maxBytes ? "" : s;
}

/**
 * Tên file trong manifest — không bao giờ dùng làm key R2,
 * nhưng phải an toàn để hiển thị và để ghi ra đĩa trên máy nhận.
 */
export function safeName(name, maxBytes = DEFAULT_LIMITS.maxNameBytes) {
  if (typeof name !== "string") return { ok: false, reason: "name_type" };
  const n = name.trim();
  if (n.length === 0) return { ok: false, reason: "name_empty" };
  if (n === "." || n === "..") return { ok: false, reason: "name_dots" };
  if (n.includes("/") || n.includes("\\")) return { ok: false, reason: "name_slash" };
  if (CONTROL_RE.test(n)) return { ok: false, reason: "name_control" };
  if (utf8Bytes(n) > maxBytes) return { ok: false, reason: "name_too_long" };
  return { ok: true, name: n };
}

/**
 * @returns {{ok: boolean, errors: string[], manifest: object|null}}
 */
export function validateManifest(raw, lim = DEFAULT_LIMITS) {
  const errors = [];
  const push = (e) => errors.push(e);
  const done = () => ({ ok: errors.length === 0, errors, manifest: errors.length === 0 ? manifest : null });

  let manifest = null;

  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    push("body");
    return done();
  }
  if (raw.v !== 1) push("v");

  // ---- from ----
  const from = raw.from && typeof raw.from === "object" ? raw.from : null;
  const deviceId = from ? cleanText(from.device_id, 128) : "";
  if (!from || deviceId.length === 0) push("from.device_id");
  const label = from ? cleanText(from.label, 100) : "";
  const app = from ? cleanText(from.app, 64) : "";

  // ---- scope ----
  const scope = {};
  if (!raw.scope || typeof raw.scope !== "object" || Array.isArray(raw.scope)) {
    push("scope");
  } else {
    for (const k of KINDS) {
      const v = raw.scope[k];
      if (v !== undefined && typeof v !== "boolean") push("scope." + k);
      scope[k] = v === true;
    }
    if (!KINDS.some((k) => scope[k])) push("scope_empty");
  }

  // ---- files ----
  const files = [];
  if (!Array.isArray(raw.files) || raw.files.length === 0) {
    push("files");
  } else if (raw.files.length > lim.maxFiles) {
    push("files_too_many");
  } else {
    const seen = new Set();
    let total = 0;
    for (let i = 0; i < raw.files.length; i++) {
      const f = raw.files[i];
      const at = "files[" + i + "]";
      if (!f || typeof f !== "object" || Array.isArray(f)) { push(at); continue; }

      const kind = f.kind;
      if (!KIND_SET.has(kind)) { push(at + ".kind"); continue; }
      if (scope[kind] !== true) { push(at + ".kind_not_in_scope"); continue; }

      const nm = safeName(f.name, lim.maxNameBytes);
      if (!nm.ok) { push(at + "." + nm.reason); continue; }

      // Sách: cap riêng (80MB) + integrity dùng book_md5/partial_md5 (không bắt sha256)
      // Bìa (Trang tổng/web): cap riêng 200KB, ảnh jpg/png/webp, KHÔNG cần book_md5
      const isBook = kind === "book";
      const isCover = kind === "cover";
      const sizeCap = isBook ? lim.maxBookBytes : (isCover ? lim.maxCoverBytes : lim.maxFileBytes);
      const size = f.size;
      if (!Number.isInteger(size) || size < 1 || size > sizeCap) {
        push(at + ".size");
        continue;
      }
      if (isCover && !/\.(jpe?g|png|webp)$/i.test(nm.name)) {
        push(at + ".name_ext");
        continue;
      }

      let sha = null;
      if (isBook) {
        if (f.sha256 !== undefined && f.sha256 !== null && f.sha256 !== "") {
          if (!isSha256Hex(f.sha256)) { push(at + ".sha256"); continue; }
          sha = f.sha256;
        }
      } else {
        if (!isSha256Hex(f.sha256)) { push(at + ".sha256"); continue; }
        sha = f.sha256;
      }

      let bookMd5 = null;
      let bookKeyKind = null;
      let bookTitle = "";
      if (kind === "ai_notes" || isCover) {
        if (f.book_md5 !== undefined && f.book_md5 !== null) push(at + ".book_md5_unexpected");
      } else {
        if (!isMd5Hex(f.book_md5)) { push(at + ".book_md5"); continue; }
        bookMd5 = f.book_md5;
        const kk = f.book_key_kind === undefined ? "content" : f.book_key_kind;
        if (kk !== "content" && kk !== "filename") { push(at + ".book_key_kind"); continue; }
        bookKeyKind = kk;
        bookTitle = cleanText(f.book_title, 200);
      }

      const key = (kind === "ai_notes" || isCover)
        ? kind + "\u0000" + nm.name
        : kind + "\u0000" + bookMd5;
      if (seen.has(key)) { push(at + ".duplicate"); continue; }
      seen.add(key);

      total += size;
      files.push({
        index: files.length + 1,
        name: nm.name,
        kind,
        size,
        sha256: sha,
        book_md5: bookMd5,
        book_key_kind: bookKeyKind,
        book_title: bookTitle,
      });
    }

    if (files.length === 0) push("files_empty");
    if (total > lim.maxTotalBytes) push("total_too_large");
    if (raw.total_bytes !== undefined && raw.total_bytes !== total) push("total_mismatch");

    manifest = {
      v: 1,
      from: { device_id: deviceId, label, app },
      scope,
      files,
      total_bytes: total,
    };
  }

  if (errors.length === 0 && manifest === null) push("body");
  return done();
}

// ===========================================================================
// Syncbox v2 — register / send / publish
// ===========================================================================

/**
 * POST /v1/register — máy nhận khai báo token để được quyền ĐỌC hộp thư.
 * @returns {{ok: boolean, errors: string[], register: object|null}}
 */
export function validateRegister(raw) {
  const errors = [];
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    return { ok: false, errors: ["body"], register: null };
  }
  const deviceId = normHex(cleanText(raw.device_id, 128));
  if (!isUuidV4(deviceId)) errors.push("device_id");
  const label = raw.label === undefined || raw.label === null ? "" : cleanText(raw.label, 100);
  if (raw.label && !label) errors.push("label");
  const token = normHex(raw.token);
  if (!isTokenHex(token)) errors.push("token");
  return {
    ok: errors.length === 0,
    errors,
    register: errors.length === 0 ? { device_id: deviceId, label, token } : null,
  };
}

/**
 * POST /v1/owner/create — tạo nhóm mới: server sinh owner_id (uuid) + owner_secret (64 hex).
 * Chỉ trả secret 1 lần (client tự lưu; server giữ sha256).
 * @returns {{ok: boolean, errors: string[], create: object|null}}
 */
export function validateOwnerCreate(raw) {
  const errors = [];
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    return { ok: false, errors: ["body"], create: null };
  }
  const deviceId = normHex(cleanText(raw.device_id, 128));
  if (!isUuidV4(deviceId)) errors.push("device_id");
  const token = normHex(raw.token);
  if (!isTokenHex(token)) errors.push("token");
  const label = raw.label === undefined || raw.label === null ? "" : cleanText(raw.label, 100);
  if (raw.label && !label) errors.push("label");
  return {
    ok: errors.length === 0,
    errors,
    create: errors.length === 0 ? { device_id: deviceId, token, label } : null,
  };
}

/** POST /v1/owner/register — máy khác join nhóm bằng owner_secret. */
export function validateOwnerRegister(raw) {
  const errors = [];
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    return { ok: false, errors: ["body"], register: null };
  }
  const ownerId = normHex(cleanText(raw.owner_id, 128));
  if (!isUuidV4(ownerId)) errors.push("owner_id");
  const secret = normHex(raw.owner_secret);
  if (!isTokenHex(secret)) errors.push("owner_secret");
  const deviceId = normHex(cleanText(raw.device_id, 128));
  if (!isUuidV4(deviceId)) errors.push("device_id");
  const token = normHex(raw.token);
  if (!isTokenHex(token)) errors.push("token");
  const label = raw.label === undefined || raw.label === null ? "" : cleanText(raw.label, 100);
  if (raw.label && !label) errors.push("label");
  return {
    ok: errors.length === 0,
    errors,
    register: errors.length === 0
      ? { owner_id: ownerId, owner_secret: secret, device_id: deviceId, token, label }
      : null,
  };
}
function manifestPart(raw, lim, errors) {
  const check = validateManifest(raw && raw.manifest, lim);
  if (!check.ok) {
    for (const e of check.errors) errors.push("manifest." + e);
    return null;
  }
  return check.manifest;
}

/**
 * POST /v1/send — gửi riêng cho 1 UUID (vào hộp thư của máy đó).
 * @returns {{ok: boolean, errors: string[], to_device: string, manifest: object|null}}
 */
export function validateSend(raw, lim = DEFAULT_LIMITS) {
  const errors = [];
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    return { ok: false, errors: ["body"], to_device: "", manifest: null };
  }
  const toDevice = normHex(cleanText(raw.to_device, 128));
  if (!isUuidV4(toDevice)) errors.push("to_device");
  const manifest = manifestPart(raw, lim, errors);
  return {
    ok: errors.length === 0,
    errors,
    to_device: errors.length === 0 ? toDevice : "",
    manifest,
  };
}

/**
 * POST /v1/publish — đăng lên Trang tổng (công khai 48h): title BẮT BUỘC, note tuỳ ý.
 * @returns {{ok: boolean, errors: string[], title: string, note: string, manifest: object|null}}
 */
export function validatePublish(raw, lim = DEFAULT_LIMITS) {
  const errors = [];
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    return { ok: false, errors: ["body"], title: "", note: "", manifest: null };
  }
  const title = typeof raw.title === "string" ? cleanText(raw.title, 200) : "";
  if (title.length === 0) errors.push("title");
  let note = "";
  if (raw.note !== undefined && raw.note !== null && raw.note !== "") {
    note = cleanText(raw.note, 1000);
    if (note.length === 0) errors.push("note");
  }
  const manifest = manifestPart(raw, lim, errors);
  return {
    ok: errors.length === 0,
    errors,
    title: errors.length === 0 ? title : "",
    note: errors.length === 0 ? note : "",
    manifest,
  };
}
