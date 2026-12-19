/** Manifest helpers — thuần, không phụ thuộc Cloudflare. */

import { parseSplitMeta } from "./files.js";

export function summarize(files) {
  const counts = { ai_notes: 0, notes: 0, pagestrokes: 0, annotations: 0, book: 0, position: 0, cover: 0 };
  const books = new Set();
  let bytes = 0;
  for (const f of files || []) {
    if (counts[f.kind] !== undefined) counts[f.kind] += 1;
    bytes += Number(f.size) || 0;
    if (f.book_md5) books.add(f.book_md5);
  }
  return { ...counts, books: books.size, bytes };
}

/** Bản manifest trả cho máy nhận — không lộ device_id đầy đủ. */
export function publicManifest(row) {
  const m = typeof row.manifest === "string" ? JSON.parse(row.manifest) : row.manifest;
  return {
    v: 1,
    id: row.id,
    from: {
      label: m.from.label || "",
      device_id8: String(m.from.device_id || "").slice(0, 8),
      app: m.from.app || "",
    },
    scope: m.scope,
    files: (m.files || []).map((f) => ({
      index: f.index,
      name: f.name,
      kind: f.kind,
      size: f.size,
      sha256: f.sha256,
      book_md5: f.book_md5,
      book_key_kind: f.book_key_kind,
      book_title: f.book_title,
    })),
    counts: summarize(m.files),
    total_bytes: m.total_bytes,
    created_at: row.created_at,
    expires_at: row.expires_at,
    status: row.status,
    title: row.title || null,
    note: row.note || null,
    is_public: Number(row.is_public || 0) === 1,
    to_device8: row.to_device ? String(row.to_device).slice(0, 8) : null,
  };
}

/**
 * Item gọn cho danh sách hộp thư / trang tổng (KHÔNG gửi manifest đầy đủ).
 * Dùng chung cho GET /v1/mailbox và GET /v1/shelf.
 */
/** Tóm tắt sách cho Trang tổng/web: GỘP các phần cắt (50MB) thành 1 "sách". */
export function bookSummary(files) {
  const out = [];
  const splits = new Map();
  for (const f of files || []) {
    if (!f || f.kind !== "book") continue;
    const meta = parseSplitMeta(f.book_title);
    if (meta) {
      let g = splits.get(meta.sha);
      if (!g) {
        g = { name: meta.name, size: meta.size, count: meta.count, have: new Set() };
        splits.set(meta.sha, g);
      }
      g.have.add(meta.index);
      continue;
    }
    out.push({ name: f.name, size: Number(f.size) || 0, parts: 1, split: false });
  }
  for (const g of splits.values()) {
    out.push({ name: g.name, size: g.size, parts: g.count, have: g.have.size, split: true });
  }
  return out;
}

/** Ảnh bìa (kind=cover) của gói, nếu có. */
export function coverOf(files) {
  const c = (files || []).find((f) => f && f.kind === "cover");
  return c ? { index: c.index, name: c.name, size: Number(c.size) || 0 } : null;
}

export function listItem(row) {
  const m = typeof row.manifest === "string" ? JSON.parse(row.manifest) : row.manifest;
  return {
    id: row.id,
    title: row.title || null,
    note: row.note || null,
    from: {
      label: (m.from && m.from.label) || "",
      device_id8: String((m.from && m.from.device_id) || "").slice(0, 8),
      app: (m.from && m.from.app) || "",
    },
    counts: summarize(m.files),
    books: bookSummary(m.files),
    cover: coverOf(m.files),
    file_count: Number(row.file_count || 0),
    total_bytes: Number(row.total_bytes || 0),
    created_at: row.created_at,
    expires_at: row.expires_at,
    is_public: Number(row.is_public || 0) === 1,
  };
}

/**
 * Kiểm commit: đủ file, đúng size, đúng sha (lấy từ customMetadata đã verify lúc PUT).
 * @param {Array} files manifest.files
 * @param {Array} objects R2 list objects {key,size,customMetadata}
 */
export function verifyUploads(files, objects) {
  const errors = [];
  const byIndex = new Map();
  for (const o of objects || []) {
    const m = /\/f\/(\d+)$/.exec(o.key);
    if (!m) { errors.push("unexpected_object"); continue; }
    byIndex.set(Number(m[1]), o);
  }
  if (byIndex.size !== (files || []).length) errors.push("count_mismatch");

  for (const f of files || []) {
    const o = byIndex.get(f.index);
    if (!o) { errors.push("missing:" + f.index); continue; }
    if (Number(o.size) !== Number(f.size)) { errors.push("size:" + f.index); continue; }
    // Sách: integrity ở book_md5 (partial_md5) — không có sha256 để so
    if (f.kind === "book" && !f.sha256) continue;
    const sha = o.customMetadata && o.customMetadata.sha256;
    if (sha && sha !== f.sha256) errors.push("sha:" + f.index);
  }
  return errors;
}
