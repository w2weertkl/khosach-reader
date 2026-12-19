/**
 * Mock D1 + R2 dùng chung cho unit test và dev-server local.
 * Chỉ hỗ trợ đúng các câu SQL trong src/store.js — cố ý đơn giản.
 */

export class MockStmt {
  constructor(db, sql) {
    this.db = db;
    this.sql = sql.replace(/\s+/g, " ").trim();
    this.args = [];
  }

  bind(...args) {
    this.args = args;
    return this;
  }

  _exec() {
    const { db, sql } = this;
    const a = this.args;

    if (sql.startsWith("INSERT INTO inbox")) {
      db.inbox.set(a[0], {
        id: a[0], from_device: a[1], from_label: a[2], scope: a[3], manifest: a[4],
        file_count: a[5], total_bytes: a[6], created_at: a[7], expires_at: a[8],
        status: "open", accepted_by: null, accepted_at: null,
        to_device: a[9] ?? null, is_public: a[10] ?? 0,
        title: a[11] ?? null, note: a[12] ?? null, to_owner: a[13] ?? null,
      });
      return { rows: [], changes: 1 };
    }
    if (sql.startsWith("SELECT * FROM inbox WHERE id = ?")) {
      const row = db.inbox.get(a[0]);
      return { rows: row ? [{ ...row }] : [], changes: 0 };
    }
    if (sql.startsWith("SELECT * FROM inbox WHERE to_device = ?")) {
      const [device, now, limit] = a;
      const rows = [...db.inbox.values()]
        .filter((r) => r.to_device === device && r.status === "pending" && r.expires_at > now)
        .sort((x, y) => y.created_at - x.created_at)
        .slice(0, limit)
        .map((r) => ({ ...r }));
      return { rows, changes: 0 };
    }
    if (sql.startsWith("SELECT * FROM inbox WHERE is_public = 1")) {
      const [now, limit, offset] = a;
      const rows = [...db.inbox.values()]
        .filter((r) => Number(r.is_public) === 1 && r.status === "pending" && r.expires_at > now)
        .sort((x, y) => y.created_at - x.created_at)
        .slice(offset, offset + limit)
        .map((r) => ({ ...r }));
      return { rows, changes: 0 };
    }
    if (sql.startsWith("SELECT * FROM inbox WHERE to_owner = ?")) {
      const [owner, now, device, limit] = a;
      const acked = new Set();
      for (const [k, v] of db.ownerAcks.entries()) {
        if (v.device === device) acked.add(v.pkg);
      }
      const rows = [...db.inbox.values()]
        .filter((r) => r.to_owner === owner && r.status === "pending" && r.expires_at > now && !acked.has(r.id))
        .sort((x, y) => x.created_at - y.created_at)
        .slice(0, limit)
        .map((r) => ({ ...r }));
      return { rows, changes: 0 };
    }
    if (sql.startsWith("INSERT INTO owners")) {
      const [owner_id, secret_hash, created_at, created_by] = a;
      db.owners.set(owner_id, { owner_id, secret_hash, created_at, created_by });
      return { rows: [], changes: 1 };
    }
    if (sql.startsWith("SELECT * FROM owners WHERE owner_id = ?")) {
      const row = db.owners.get(a[0]);
      return { rows: row ? [{ ...row }] : [], changes: 0 };
    }
    if (sql.startsWith("UPDATE devices SET owner_id = ?")) {
      const [owner_id, token_hash, label, last_seen, last_used, device_id] = a;
      const row = db.devices.get(device_id);
      if (!row) return { rows: [], changes: 0 };
      row.owner_id = owner_id;
      row.token_hash = token_hash;
      if (label) row.label = label;
      row.last_seen = last_seen;
      row.last_used = last_used;
      return { rows: [], changes: 1 };
    }
    if (sql.startsWith("UPDATE devices SET last_used = ?")) {
      const [last_used, last_seen, device_id] = a;
      const row = db.devices.get(device_id);
      if (!row) return { rows: [], changes: 0 };
      row.last_used = last_used;
      row.last_seen = last_seen;
      return { rows: [], changes: 1 };
    }
    if (sql.startsWith("SELECT device_id, label, first_seen, last_used, sent, received FROM devices WHERE owner_id = ?")) {
      const rows = [...db.devices.values()]
        .filter((r) => r.owner_id === a[0])
        .map((r) => ({ ...r }));
      return { rows, changes: 0 };
    }
    if (sql.startsWith("INSERT INTO owner_acks")) {
      const [pkg, device, at] = a;
      const key = pkg + "|" + device;
      if (!db.ownerAcks.has(key)) db.ownerAcks.set(key, { pkg, device, at });
      return { rows: [], changes: 1 };
    }
    if (sql.startsWith("DELETE FROM owner_acks")) {
      let n = 0;
      for (const [k, v] of [...db.ownerAcks.entries()]) {
        if (!db.inbox.has(v.pkg)) { db.ownerAcks.delete(k); n += 1; }
      }
      return { rows: [], changes: n };
    }
    if (sql.startsWith("SELECT * FROM devices WHERE device_id = ?")) {
      const row = db.devices.get(a[0]);
      return { rows: row ? [{ ...row }] : [], changes: 0 };
    }
    if (sql.startsWith("UPDATE devices SET token_hash = ?")) {
      const [token_hash, label, last_seen, device_id] = a;
      const row = db.devices.get(device_id);
      if (!row) return { rows: [], changes: 0 };
      row.token_hash = token_hash;
      if (label) row.label = label;
      row.last_seen = last_seen;
      return { rows: [], changes: 1 };
    }
    if (sql.startsWith("INSERT INTO devices (device_id, label, first_seen, last_seen, sent, received, token_hash, owner_id, last_used)")) {
      const [device_id, label, first_seen, last_seen, token_hash, owner_id, last_used] = a;
      db.devices.set(device_id, {
        device_id, label, first_seen, last_seen, sent: 0, received: 0,
        token_hash, owner_id, last_used,
      });
      return { rows: [], changes: 1 };
    }
    if (sql.startsWith("INSERT INTO devices (device_id, label, first_seen, last_seen, sent, received, token_hash)")) {
      const [device_id, label, first_seen, last_seen, token_hash] = a;
      db.devices.set(device_id, {
        device_id, label, first_seen, last_seen, sent: 0, received: 0, token_hash,
      });
      return { rows: [], changes: 1 };
    }
    if (sql.startsWith("UPDATE inbox SET status = 'pending'")) {
      const row = db.inbox.get(a[0]);
      if (!row || row.status !== "open") return { rows: [], changes: 0 };
      row.status = "pending";
      return { rows: [], changes: 1 };
    }
    if (sql.startsWith("UPDATE inbox SET status = ?")) {
      const row = db.inbox.get(a[3]);
      if (!row) return { rows: [], changes: 0 };
      row.status = a[0];
      row.accepted_by = a[1];
      row.accepted_at = a[2];
      return { rows: [], changes: 1 };
    }
    if (sql.startsWith("DELETE FROM inbox")) {
      let n = 0;
      for (const [k, row] of [...db.inbox.entries()]) {
        if (row.expires_at < a[0] && n < 20) { db.inbox.delete(k); n += 1; }
      }
      return { rows: [], changes: n };
    }
    if (sql.startsWith("INSERT INTO devices")) {
      const [id, label, first, last, sent, received] = a;
      const cur = db.devices.get(id) || {
        device_id: id, label: "", first_seen: first, last_seen: last, sent: 0, received: 0,
      };
      if (label) cur.label = label;
      cur.last_seen = last;
      cur.sent += sent;
      cur.received += received;
      db.devices.set(id, cur);
      return { rows: [], changes: 1 };
    }
    if (sql.startsWith("SELECT n FROM rate")) {
      const [day, ip] = a;
      const n = db.rate.get(day + "|" + ip);
      return { rows: n === undefined ? [] : [{ n }], changes: 0 };
    }
    if (sql.startsWith("INSERT INTO rate")) {
      const [day, ip, n] = a;
      const key = day + "|" + ip;
      const next = (db.rate.get(key) || 0) + n;
      db.rate.set(key, next);
      return { rows: [{ n: next }], changes: 1 };
    }
    throw new Error("mock: unsupported SQL: " + sql);
  }

  async first() { return this._exec().rows[0] ?? null; }
  async all() { return { results: this._exec().rows }; }
  async run() { return { success: true, meta: { changes: this._exec().changes } }; }
}

export class MockD1 {
  constructor() {
    this.inbox = new Map();
    this.devices = new Map();
    this.rate = new Map();
    this.owners = new Map();
    this.ownerAcks = new Map();
  }
  prepare(sql) { return new MockStmt(this, sql); }
}

function toU8(value) {
  if (value instanceof Uint8Array) return value;
  if (value instanceof ArrayBuffer) return new Uint8Array(value);
  if (ArrayBuffer.isView(value)) return new Uint8Array(value.buffer, value.byteOffset, value.byteLength);
  return new TextEncoder().encode(String(value));
}

export class MockR2 {
  constructor() { this.map = new Map(); }
  async put(key, value, opts = {}) {
    const bytes = toU8(value);
    this.map.set(key, { key, bytes, size: bytes.byteLength, customMetadata: opts.customMetadata || {} });
  }
  async get(key) {
    const o = this.map.get(key);
    if (!o) return null;
    return {
      // body = ReadableStream như R2 thật (để test stream/ghép phần)
      body: new Response(o.bytes).body,
      size: o.size, customMetadata: o.customMetadata,
      httpEtag: '"' + o.size + '"',
      arrayBuffer: async () => o.bytes.buffer.slice(
        o.bytes.byteOffset, o.bytes.byteOffset + o.bytes.byteLength),
    };
  }
  async delete(key) { this.map.delete(key); }
  async list({ prefix = "" } = {}) {
    return {
      objects: [...this.map.values()]
        .filter((o) => o.key.startsWith(prefix))
        .map((o) => ({ key: o.key, size: o.size, customMetadata: o.customMetadata })),
      truncated: false,
    };
  }
}

export function makeEnv(over = {}) {
  return { DB: new MockD1(), INBOX: new MockR2(), RATE_SALT: "test-salt", ...over };
}
