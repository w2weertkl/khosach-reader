-- Syncbox — D1 schema (Cloudflare Worker + D1 + R2)
-- Chạy: npx wrangler d1 execute syncbox --remote --file schema.sql

CREATE TABLE IF NOT EXISTS inbox (
  id           TEXT PRIMARY KEY,           -- UUID v4 do server sinh (capability token)
  from_device  TEXT NOT NULL,              -- device_id máy gửi (UUID KOReader)
  from_label   TEXT,                       -- tên hiển thị máy gửi (user đặt)
  scope        TEXT NOT NULL,              -- JSON {ai_notes,drawings,annotations}
  manifest     TEXT,                       -- JSON manifest (files + from + scope)
  file_count   INTEGER NOT NULL DEFAULT 0,
  total_bytes  INTEGER NOT NULL DEFAULT 0,
  created_at   INTEGER NOT NULL,           -- unix giây
  expires_at   INTEGER NOT NULL,           -- created_at + TTL (mặc định 172800s = 48h)
  status       TEXT NOT NULL DEFAULT 'open', -- open|pending|accepted|rejected|expired
  accepted_by  TEXT,
  accepted_at  INTEGER
);

CREATE INDEX IF NOT EXISTS idx_inbox_exp ON inbox (status, expires_at);

-- "Hệ thống quản lý ID": máy nào gửi/nhận lúc nào (không chứa nội dung)
CREATE TABLE IF NOT EXISTS devices (
  device_id  TEXT PRIMARY KEY,
  label      TEXT,
  first_seen INTEGER NOT NULL,
  last_seen  INTEGER NOT NULL,
  sent       INTEGER NOT NULL DEFAULT 0,
  received   INTEGER NOT NULL DEFAULT 0
);

-- Rate limit theo ngày/IP-hash (không lưu IP thô)
CREATE TABLE IF NOT EXISTS rate (
  day TEXT NOT NULL,                       -- YYYY-MM-DD (UTC)
  ip  TEXT NOT NULL,                       -- sha256(IP + salt)
  n   INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (day, ip)
);

-- ===========================================================================
-- Syncbox v2 (2026-11-20) — Hộp thư theo UUID + Trang tổng công khai.
-- Chạy riêng phần này trên D1 console của database `syncbox` (bảng cũ đã tạo).
-- Lưu ý: ALTER chạy 1 lần — nếu báo "duplicate column" = đã chạy rồi, bỏ qua.
-- ===========================================================================

ALTER TABLE inbox ADD COLUMN to_device TEXT;              -- UUID người nhận (NULL = công khai)
ALTER TABLE inbox ADD COLUMN is_public INTEGER NOT NULL DEFAULT 0;  -- 1 = Trang tổng (48h)
ALTER TABLE inbox ADD COLUMN title TEXT;                  -- tên sách (BẮT BUỘC khi public)
ALTER TABLE inbox ADD COLUMN note TEXT;                   -- ghi chú tuỳ ý khi public
ALTER TABLE devices ADD COLUMN token_hash TEXT;           -- sha256(device_token) — quyền ĐỌC hộp thư

CREATE INDEX IF NOT EXISTS idx_inbox_to   ON inbox (to_device, status, expires_at);
CREATE INDEX IF NOT EXISTS idx_inbox_pub  ON inbox (is_public, status, expires_at);

-- ===========================================================================
-- Syncbox v2.2 (2026-11-21) — "Owner Sync": nhiều máy cùng 1 chủ.
-- Chạy riêng phần này trên D1 console (ALTER 1 lần; "duplicate column" = đã chạy).
-- ===========================================================================

-- Nhóm chủ sở hữu: server chỉ giữ sha256(owner_secret); secret chỉ nằm trên máy người dùng
CREATE TABLE IF NOT EXISTS owners (
  owner_id     TEXT PRIMARY KEY,          -- UUID sinh ở server khi "Tạo nhóm mới"
  secret_hash  TEXT NOT NULL,             -- sha256(owner_secret 64 hex)
  created_at   INTEGER NOT NULL,
  created_by   TEXT
);

-- Máy thuộc nhóm + "log máy dùng sau cùng"
ALTER TABLE devices ADD COLUMN owner_id TEXT;
ALTER TABLE devices ADD COLUMN last_used INTEGER;

-- Gói sync tự động của nhóm (NULL = gói chia sẻ thủ công như v1/v2)
ALTER TABLE inbox ADD COLUMN to_owner TEXT;

-- Mỗi máy ack riêng (nhiều máy cùng nhận 1 gói) — gói tự hết hạn 48h
CREATE TABLE IF NOT EXISTS owner_acks (
  pkg_id     TEXT NOT NULL,
  device_id  TEXT NOT NULL,
  at         INTEGER NOT NULL,
  PRIMARY KEY (pkg_id, device_id)
);

CREATE INDEX IF NOT EXISTS idx_inbox_owner   ON inbox (to_owner, status, expires_at);
CREATE INDEX IF NOT EXISTS idx_devices_owner ON devices (owner_id);
