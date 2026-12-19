/**
 * D1 + R2 access. Chỉ dùng câu SQL đơn giản (mock được trong test).
 * R2 key = `inbox/<uuid>/f/<index>` — index số, KHÔNG dùng tên file làm key
 * (tránh Unicode/ký tự đặc biệt và không lộ tên sách trong URL).
 */

export function objectKey(id, index) {
  return "inbox/" + id + "/f/" + index;
}

export function prefixKey(id) {
  return "inbox/" + id + "/f/";
}

/** Phần của file lớn (upload theo khối) — ngoài /f/ để commit không thấy. */
export function partsPrefix(id, index) {
  return "inbox/" + id + "/p/" + (index == null ? "" : index + "/");
}

export async function putPart(env, id, index, n, bytes) {
  await env.INBOX.put(partsPrefix(id, index) + String(n).padStart(5, "0"), bytes, {
    httpMetadata: { contentType: "application/octet-stream" },
  });
}

export async function listParts(env, id, index) {
  const out = [];
  let cursor;
  const prefix = partsPrefix(id, index);
  for (;;) {
    const res = await env.INBOX.list({ prefix, cursor });
    out.push(...(res.objects || []));
    if (!res.truncated) break;
    cursor = res.cursor;
  }
  out.sort((a, b) => String(a.key).localeCompare(String(b.key)));
  return out;
}

export async function deleteParts(env, id, index) {
  const parts = await listParts(env, id, index);
  for (const p of parts) await env.INBOX.delete(p.key);
  return parts.length;
}

/**
 * Tạo gói hàng.
 * target = { to_device: string|null, is_public: 0|1, title: string|null, note: string|null }
 *   · to_device (UUID) + is_public=0 → hộp thư của máy nhận
 *   · is_public=1                    → Trang tổng (công khai 48h)
 */
export async function createInbox(env, manifest, now, ttlSeconds, target = {}) {
  const id = crypto.randomUUID();
  const expiresAt = now + ttlSeconds;
  await env.DB.prepare(
    "INSERT INTO inbox (id, from_device, from_label, scope, manifest, file_count, total_bytes, created_at, expires_at, status, to_device, is_public, title, note, to_owner) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 'open', ?, ?, ?, ?, ?)"
  )
    .bind(
      id,
      manifest.from.device_id,
      manifest.from.label || "",
      JSON.stringify(manifest.scope),
      JSON.stringify(manifest),
      manifest.files.length,
      manifest.total_bytes,
      now,
      expiresAt,
      target.to_device || null,
      target.is_public ? 1 : 0,
      target.title || null,
      target.note || null,
      target.to_owner || null
    )
    .run();
  return { id, expires_at: expiresAt };
}

export async function getInbox(env, id) {
  return env.DB.prepare("SELECT * FROM inbox WHERE id = ?").bind(id).first();
}

export async function putObject(env, id, index, bytes, sha256) {
  await env.INBOX.put(objectKey(id, index), bytes, {
    httpMetadata: { contentType: "application/octet-stream" },
    customMetadata: { sha256, index: String(index) },
  });
}

export async function listObjects(env, id) {
  const out = [];
  let cursor;
  for (;;) {
    const res = await env.INBOX.list({ prefix: prefixKey(id), cursor });
    out.push(...(res.objects || []));
    if (!res.truncated) break;
    cursor = res.cursor;
  }
  return out;
}

export async function getObject(env, id, index) {
  return env.INBOX.get(objectKey(id, index));
}

export async function deleteObjects(env, id) {
  const objects = await listObjects(env, id);
  for (const o of objects) await env.INBOX.delete(o.key);
  // dọn luôn các "phần" của file lớn (nếu có)
  let cursor;
  let removed = objects.length;
  const prefix = "inbox/" + id + "/p/";
  for (;;) {
    const res = await env.INBOX.list({ prefix, cursor });
    for (const o of res.objects || []) { await env.INBOX.delete(o.key); removed++; }
    if (!res.truncated) break;
    cursor = res.cursor;
  }
  return removed;
}

export async function markPending(env, id) {
  const res = await env.DB.prepare(
    "UPDATE inbox SET status = 'pending' WHERE id = ? AND status = 'open'"
  )
    .bind(id)
    .run();
  return Number(res?.meta?.changes || 0) > 0;
}

export async function finishInbox(env, id, status, deviceId, now) {
  await env.DB.prepare(
    "UPDATE inbox SET status = ?, accepted_by = ?, accepted_at = ? WHERE id = ?"
  )
    .bind(status, deviceId || null, now, id)
    .run();
}

/** UPSERT đếm theo ngày + last_seen (không lưu nội dung). */
export async function touchDevice(env, deviceId, label, field, now) {
  const sent = field === "sent" ? 1 : 0;
  const received = field === "received" ? 1 : 0;
  await env.DB.prepare(
    "INSERT INTO devices (device_id, label, first_seen, last_seen, sent, received) VALUES (?, ?, ?, ?, ?, ?) " +
      "ON CONFLICT(device_id) DO UPDATE SET label = COALESCE(NULLIF(excluded.label, ''), devices.label), " +
      "last_seen = excluded.last_seen, " +
      "sent = devices.sent + excluded.sent, received = devices.received + excluded.received"
  )
    .bind(deviceId, label || "", now, now, sent, received)
    .run();
}

/** Đọc 1 máy (dùng cho đăng ký token). */
export async function getDevice(env, deviceId) {
  return env.DB.prepare("SELECT * FROM devices WHERE device_id = ?").bind(deviceId).first();
}

// ---------------------------------------------------------------------------
// v2.2 — Owner Sync (nhiều máy cùng 1 chủ)
// ---------------------------------------------------------------------------

export async function createOwner(env, ownerId, secretHash, createdBy, now) {
  await env.DB.prepare(
    "INSERT INTO owners (owner_id, secret_hash, created_at, created_by) VALUES (?, ?, ?, ?)"
  ).bind(ownerId, secretHash, now, createdBy || null).run();
}

export async function getOwner(env, ownerId) {
  return env.DB.prepare("SELECT * FROM owners WHERE owner_id = ?").bind(ownerId).first();
}

/** Máy thuộc nhóm: first-wins token như registerDevice nhưng gắn owner_id. */
export async function upsertOwnerDevice(env, ownerId, deviceId, label, tokenHash, now) {
  const row = await getDevice(env, deviceId);
  if (row && row.token_hash && row.token_hash !== tokenHash) {
    return { error: "token_mismatch" };
  }
  if (row && row.owner_id && row.owner_id !== ownerId) {
    return { error: "device_other_owner" };
  }
  if (row) {
    await env.DB.prepare(
      "UPDATE devices SET owner_id = ?, token_hash = ?, label = COALESCE(NULLIF(?, ''), label), last_seen = ?, last_used = ? WHERE device_id = ?"
    ).bind(ownerId, tokenHash, label || "", now, now, deviceId).run();
  } else {
    await env.DB.prepare(
      "INSERT INTO devices (device_id, label, first_seen, last_seen, sent, received, token_hash, owner_id, last_used) VALUES (?, ?, ?, ?, 0, 0, ?, ?, ?)"
    ).bind(deviceId, label || "", now, now, tokenHash, ownerId, now).run();
  }
  return { ok: true };
}

export async function touchLastUsed(env, deviceId, now) {
  await env.DB.prepare("UPDATE devices SET last_used = ?, last_seen = ? WHERE device_id = ?")
    .bind(now, now, deviceId).run();
}

/** Danh sách máy trong nhóm (cho UI "máy nào dùng sau cùng"). */
export async function listOwnerDevices(env, ownerId) {
  const res = await env.DB.prepare(
    "SELECT device_id, label, first_seen, last_used, sent, received FROM devices WHERE owner_id = ? ORDER BY last_used DESC"
  ).bind(ownerId).all();
  return res.results || [];
}

/** Hộp thư owner: gói pending máy NÀY chưa ack. */
export async function listOwnerMailbox(env, ownerId, deviceId, now, limit = 50) {
  const res = await env.DB.prepare(
    "SELECT * FROM inbox WHERE to_owner = ? AND status = 'pending' AND expires_at > ? " +
      "AND id NOT IN (SELECT pkg_id FROM owner_acks WHERE device_id = ?) " +
      "ORDER BY created_at ASC LIMIT ?"
  ).bind(ownerId, now, deviceId, limit).all();
  return res.results || [];
}

export async function ownerAck(env, pkgId, deviceId, now) {
  await env.DB.prepare(
    "INSERT INTO owner_acks (pkg_id, device_id, at) VALUES (?, ?, ?) ON CONFLICT(pkg_id, device_id) DO NOTHING"
  ).bind(pkgId, deviceId, now).run();
}

/**
 * Đăng ký token cho máy nhận (first-wins): máy đã có token thì phải đưa
 * đúng token mới được đổi. Trả về {ok} | {error:"token_mismatch"}.
 */
export async function registerDevice(env, deviceId, label, tokenHash, now) {
  const row = await getDevice(env, deviceId);
  if (row && row.token_hash && row.token_hash !== tokenHash) {
    return { error: "token_mismatch" };
  }
  if (row) {
    await env.DB.prepare(
      "UPDATE devices SET token_hash = ?, label = COALESCE(NULLIF(?, ''), label), last_seen = ? WHERE device_id = ?"
    )
      .bind(tokenHash, label || "", now, deviceId)
      .run();
  } else {
    await env.DB.prepare(
      "INSERT INTO devices (device_id, label, first_seen, last_seen, sent, received, token_hash) VALUES (?, ?, ?, ?, 0, 0, ?)"
    )
      .bind(deviceId, label || "", now, now, tokenHash)
      .run();
  }
  return { ok: true };
}

/** Hộp thư của 1 máy: các gói pending gửi riêng tới `deviceId`. */
export async function listMailbox(env, deviceId, now, limit = 50) {
  const res = await env.DB.prepare(
    "SELECT * FROM inbox WHERE to_device = ? AND status = 'pending' AND expires_at > ? ORDER BY created_at DESC LIMIT ?"
  )
    .bind(deviceId, now, limit)
    .all();
  return res.results || [];
}

/** Trang tổng: các gói công khai còn hiệu lực (mới nhất trước). */
export async function listShelf(env, now, offset = 0, limit = 20) {
  const res = await env.DB.prepare(
    "SELECT * FROM inbox WHERE is_public = 1 AND status = 'pending' AND expires_at > ? ORDER BY created_at DESC LIMIT ? OFFSET ?"
  )
    .bind(now, limit, offset)
    .all();
  return res.results || [];
}

/** Trả về tổng đếm trong ngày sau khi cộng thêm `add`. */
/** Đọc mức đã dùng trong ngày (KHÔNG tăng) — dùng cho owner push check-then-bump. */
export async function getRate(env, day, ipHash) {
  const row = await env.DB.prepare("SELECT n FROM rate WHERE day = ? AND ip = ?")
    .bind(day, ipHash)
    .first();
  return Number(row?.n ?? 0);
}

export async function bumpRate(env, day, ipHash, add) {
  const row = await env.DB.prepare(
    "INSERT INTO rate (day, ip, n) VALUES (?, ?, ?) ON CONFLICT(day, ip) DO UPDATE SET n = n + excluded.n RETURNING n"
  )
    .bind(day, ipHash, add)
    .first();
  return Number(row?.n ?? add);
}

/** Dọn tối đa 20 row hết hạn mỗi lượt (lifecycle R2 lo phần object). */
export async function cleanupExpired(env, now) {
  await env.DB.prepare(
    "DELETE FROM inbox WHERE id IN (SELECT id FROM inbox WHERE expires_at < ? LIMIT 20)"
  )
    .bind(now)
    .run();
  // owner_acks của gói đã xoá (không còn inbox tương ứng)
  await env.DB.prepare(
    "DELETE FROM owner_acks WHERE pkg_id NOT IN (SELECT id FROM inbox)"
  ).run();
}

export function utcDay(now) {
  return new Date(now * 1000).toISOString().slice(0, 10);
}
