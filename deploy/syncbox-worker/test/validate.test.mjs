import test from "node:test";
import assert from "node:assert/strict";

import {
  DEFAULT_LIMITS,
  isMd5Hex,
  isSha256Hex,
  isTokenHex,
  isUuidV4,
  limitsFromEnv,
  safeName,
  validateManifest,
  validateRegister,
  validateSend,
  validatePublish,
} from "../src/validate.js";

const SHA_A = "a".repeat(64);
const MD5_A = "b".repeat(32);
const MD5_B = "c".repeat(32);

function file(over = {}) {
  return { name: "Ghi chú.md", kind: "ai_notes", size: 10, sha256: SHA_A, ...over };
}

function body(over = {}) {
  return {
    v: 1,
    from: { device_id: "11111111-2222-4333-8444-555555555555", label: "BOOX Leaf 3", app: "KhoSach" },
    scope: { ai_notes: true, notes: false, pagestrokes: false, annotations: false },
    files: [file()],
    ...over,
  };
}

test("uuid v4 hợp lệ / không hợp lệ", () => {
  assert.equal(isUuidV4("11111111-2222-4333-8444-555555555555"), true);
  assert.equal(isUuidV4("11111111-2222-1333-8444-555555555555"), false, "version phải là 4");
  assert.equal(isUuidV4("11111111-2222-4333-c444-555555555555"), false, "variant sai");
  assert.equal(isUuidV4("11111111222243338444555555555555"), false);
  assert.equal(isUuidV4(null), false);
});

test("sha256 / md5", () => {
  assert.equal(isSha256Hex("a".repeat(64)), true);
  assert.equal(isSha256Hex("A".repeat(64)), false, "phải lowercase");
  assert.equal(isSha256Hex("a".repeat(63)), false);
  assert.equal(isMd5Hex("b".repeat(32)), true);
  assert.equal(isMd5Hex("b".repeat(31)), false);
});

test("safeName: chấp nhận tiếng Việt + khoảng trắng", () => {
  const r = safeName("Sách hay – Tập 1.md");
  assert.equal(r.ok, true);
  assert.equal(r.name, "Sách hay – Tập 1.md");
});

test("safeName: chặn đường dẫn / điều khiển / quá dài", () => {
  assert.equal(safeName("../etc/passwd").ok, false);
  assert.equal(safeName("a/b.md").ok, false);
  assert.equal(safeName("a\\b.md").ok, false);
  assert.equal(safeName("..").ok, false);
  assert.equal(safeName(".").ok, false);
  assert.equal(safeName("").ok, false);
  assert.equal(safeName("a\u0000b").ok, false);
  assert.equal(safeName("x".repeat(201)).ok, false);
});

test("limitsFromEnv đọc biến môi trường, fallback mặc định", () => {
  const l = limitsFromEnv({ MAX_FILES: "10", MAX_FILE_MB: "1", MAX_TOTAL_MB: "2", INBOX_TTL_SECONDS: "60" });
  assert.equal(l.maxFiles, 10);
  assert.equal(l.maxFileBytes, 1024 * 1024);
  assert.equal(l.maxTotalBytes, 2 * 1024 * 1024);
  assert.equal(l.ttlSeconds, 60);
  assert.equal(limitsFromEnv({}).maxFiles, DEFAULT_LIMITS.maxFiles);
  assert.equal(limitsFromEnv({ MAX_FILES: "abc" }).maxFiles, DEFAULT_LIMITS.maxFiles);
});

test("manifest hợp lệ tối thiểu", () => {
  const r = validateManifest(body());
  assert.equal(r.ok, true, JSON.stringify(r.errors));
  assert.equal(r.manifest.files.length, 1);
  assert.equal(r.manifest.files[0].index, 1);
  assert.equal(r.manifest.total_bytes, 10);
  assert.deepEqual(r.manifest.scope, { ai_notes: true, notes: false, pagestrokes: false, annotations: false, book: false, position: false, cover: false });
});

test("manifest: sai version", () => {
  const r = validateManifest(body({ v: 2 }));
  assert.equal(r.ok, false);
  assert.ok(r.errors.includes("v"));
});

test("manifest: thiếu device_id", () => {
  const r = validateManifest(body({ from: { label: "x" } }));
  assert.equal(r.ok, false);
  assert.ok(r.errors.includes("from.device_id"));
});

test("manifest: scope rỗng bị chặn", () => {
  const r = validateManifest(body({ scope: {} }));
  assert.equal(r.ok, false);
  assert.ok(r.errors.includes("scope_empty"));
});

test("manifest: kind lạ / kind không nằm trong scope", () => {
  const r1 = validateManifest(body({ files: [file({ kind: "sach" })] }));
  assert.equal(r1.ok, false);
  assert.ok(r1.errors.some((e) => e.endsWith(".kind")));

  const r2 = validateManifest(body({ files: [file({ kind: "annotations", book_md5: MD5_A })] }));
  assert.equal(r2.ok, false);
  assert.ok(r2.errors.some((e) => e.endsWith(".kind_not_in_scope")));
});

test("manifest: size 0 / âm / quá lớn bị chặn", () => {
  for (const size of [0, -1, 2 * 1024 * 1024 * 1024]) {
    const r = validateManifest(body({ files: [file({ size })] }));
    assert.equal(r.ok, false, "size=" + size);
    assert.ok(r.errors.some((e) => e.endsWith(".size")));
  }
});

test("manifest: sha256 sai định dạng", () => {
  const r = validateManifest(body({ files: [file({ sha256: "xyz" })] }));
  assert.equal(r.ok, false);
  assert.ok(r.errors.some((e) => e.endsWith(".sha256")));
});

test("manifest: notes BẮT BUỘC book_md5", () => {
  const scope = { ai_notes: false, notes: true, pagestrokes: false, annotations: false };
  const r = validateManifest(body({ scope, files: [file({ kind: "notes" })] }));
  assert.equal(r.ok, false);
  assert.ok(r.errors.some((e) => e.endsWith(".book_md5")));
});

test("manifest: notes nhận book_key_kind=filename + book_title", () => {
  const scope = { ai_notes: false, notes: true, pagestrokes: false, annotations: false };
  const r = validateManifest(
    body({
      scope,
      files: [
        file({ kind: "notes", name: "n.json", book_md5: MD5_A, book_key_kind: "filename", book_title: "Sách A" }),
      ],
    })
  );
  assert.equal(r.ok, true, JSON.stringify(r.errors));
  assert.equal(r.manifest.files[0].book_key_kind, "filename");
  assert.equal(r.manifest.files[0].book_title, "Sách A");
});

test("manifest: ai_notes không được kèm book_md5", () => {
  const r = validateManifest(body({ files: [file({ book_md5: MD5_A })] }));
  assert.equal(r.ok, false);
  assert.ok(r.errors.some((e) => e.endsWith(".book_md5_unexpected")));
});

test("manifest: trùng file (cùng book) bị chặn", () => {
  const scope = { ai_notes: false, notes: true, pagestrokes: false, annotations: false };
  const r = validateManifest(
    body({
      scope,
      files: [
        file({ kind: "notes", name: "a.json", book_md5: MD5_A }),
        file({ kind: "notes", name: "b.json", book_md5: MD5_A }),
      ],
    })
  );
  assert.equal(r.ok, false);
  assert.ok(r.errors.some((e) => e.endsWith(".duplicate")));
});

test("manifest: cùng book_md5 nhưng khác kind thì được", () => {
  const scope = { ai_notes: false, notes: true, pagestrokes: true, annotations: false };
  const r = validateManifest(
    body({
      scope,
      files: [
        file({ kind: "notes", name: "a.json", book_md5: MD5_A }),
        file({ kind: "pagestrokes", name: "b.json", book_md5: MD5_A }),
      ],
    })
  );
  assert.equal(r.ok, true, JSON.stringify(r.errors));
});

test("manifest: total_bytes khai sai bị chặn", () => {
  const r = validateManifest(body({ total_bytes: 999 }));
  assert.equal(r.ok, false);
  assert.ok(r.errors.includes("total_mismatch"));
});

test("manifest: tổng vượt cap bị chặn", () => {
  const lim = { ...DEFAULT_LIMITS, maxTotalBytes: 15 };
  const r = validateManifest(body({ files: [file({ size: 10 }), file({ name: "b.md", size: 10 })] }), lim);
  assert.equal(r.ok, false);
  assert.ok(r.errors.includes("total_too_large"));
});

test("manifest: quá số file bị chặn", () => {
  const lim = { ...DEFAULT_LIMITS, maxFiles: 1 };
  const r = validateManifest(body({ files: [file(), file({ name: "b.md" })] }), lim);
  assert.equal(r.ok, false);
  assert.ok(r.errors.includes("files_too_many"));
});

test("manifest: bỏ ký tự điều khiển trong label", () => {
  const r = validateManifest(body({ from: { device_id: "dev-1", label: "Máy\u0000A" } }));
  assert.equal(r.ok, true);
  assert.equal(r.manifest.from.label, "MáyA");
});

test("manifest: index được đánh lại 1..n", () => {
  const r = validateManifest(
    body({ files: [file(), file({ name: "b.md" }), file({ name: "c.md" })] })
  );
  assert.equal(r.ok, true);
  assert.deepEqual(r.manifest.files.map((f) => f.index), [1, 2, 3]);
});

// ---------------------------------------------------------------------------
// v2 — register / send / publish
// ---------------------------------------------------------------------------

const DEV1 = "11111111-2222-4333-8444-555555555555";
const DEV2 = "99999999-8888-4777-8666-555555555555";
const TOKEN = "d".repeat(64);

test("isTokenHex: đúng 64 hex / sai", () => {
  assert.equal(isTokenHex(TOKEN), true);
  assert.equal(isTokenHex("d".repeat(63)), false);
  assert.equal(isTokenHex("d".repeat(65)), false);
  assert.equal(isTokenHex("g".repeat(64)), false);
  assert.equal(isTokenHex(undefined), false);
});

test("validateRegister: hợp lệ + label giữ tiếng Việt", () => {
  const r = validateRegister({ device_id: DEV1, token: TOKEN, label: "  Máy A  " });
  assert.equal(r.ok, true);
  assert.equal(r.register.device_id, DEV1);
  assert.equal(r.register.label, "Máy A");
  assert.equal(r.register.token, TOKEN);
});

test("validateRegister: thiếu token / device_id sai → lỗi", () => {
  assert.equal(validateRegister({ device_id: DEV1 }).ok, false);
  assert.equal(validateRegister({ device_id: "abc", token: TOKEN }).ok, false);
  assert.equal(validateRegister(null).ok, false);
  const r = validateRegister({ device_id: "abc", token: "xyz" });
  assert.ok(r.errors.includes("device_id"));
  assert.ok(r.errors.includes("token"));
});

test("validateSend: to_device bắt buộc phải UUID v4", () => {
  const ok = validateSend({ to_device: DEV2, manifest: body() });
  assert.equal(ok.ok, true);
  assert.equal(ok.to_device, DEV2);
  const bad = validateSend({ to_device: "dev-2", manifest: body() });
  assert.equal(bad.ok, false);
  assert.ok(bad.errors.includes("to_device"));
});

test("validateSend: manifest lỗi → lỗi có tiền tố manifest.", () => {
  const r = validateSend({ to_device: DEV2, manifest: { v: 1, files: [] } });
  assert.equal(r.ok, false);
  assert.ok(r.errors.some((e) => e.startsWith("manifest.")));
});

test("validatePublish: title BẮT BUỘC, note tuỳ ý", () => {
  const ok = validatePublish({ title: "  Sách A  ", note: "chương 1", manifest: body() });
  assert.equal(ok.ok, true);
  assert.equal(ok.title, "Sách A");
  assert.equal(ok.note, "chương 1");

  const noTitle = validatePublish({ manifest: body() });
  assert.equal(noTitle.ok, false);
  assert.ok(noTitle.errors.includes("title"));

  const emptyTitle = validatePublish({ title: "   ", manifest: body() });
  assert.equal(emptyTitle.ok, false);
  assert.ok(emptyTitle.errors.includes("title"));

  const noNote = validatePublish({ title: "Sách A", manifest: body() });
  assert.equal(noNote.ok, true);
  assert.equal(noNote.note, "");

  const longNote = validatePublish({ title: "S", note: "x".repeat(1001), manifest: body() });
  assert.equal(longNote.ok, false);
  assert.ok(longNote.errors.includes("note"));
});

test("validatePublish: manifest lỗi → lỗi có tiền tố manifest.", () => {
  const r = validatePublish({ title: "S", manifest: { v: 1, files: [] } });
  assert.equal(r.ok, false);
  assert.ok(r.errors.some((e) => e.startsWith("manifest.")));
});

// ---------------------------------------------------------------------------
// v2.1 — kind "book" (gửi file sách)
// ---------------------------------------------------------------------------

const BOOK_SCOPE = { ai_notes: false, notes: false, pagestrokes: false, annotations: false, book: true };

test("manifest: kind book hợp lệ — KHÔNG cần sha256, có book_md5", () => {
  const r = validateManifest(
    body({
      scope: BOOK_SCOPE,
      files: [{
        name: "Sach.epub", kind: "book", size: 10,
        book_md5: MD5_A, book_key_kind: "content", book_title: "Sách A",
      }],
    })
  );
  assert.equal(r.ok, true, JSON.stringify(r.errors));
  assert.equal(r.manifest.files[0].kind, "book");
  assert.equal(r.manifest.files[0].sha256, null, "book không cần sha256");
  assert.equal(r.manifest.files[0].book_title, "Sách A");
});

test("manifest: book thiếu book_md5 → lỗi", () => {
  const r = validateManifest(
    body({ scope: BOOK_SCOPE, files: [{ name: "S.epub", kind: "book", size: 10 }] })
  );
  assert.equal(r.ok, false);
  assert.ok(r.errors.includes("files[0].book_md5"));
});

test("manifest: book vượt cap sách → lỗi; dưới cap sách nhưng trên cap ghi chú → OK", () => {
  const lim = { ...DEFAULT_LIMITS, maxFileBytes: 20, maxBookBytes: 50 };
  const big = { name: "S.epub", kind: "book", size: 40, book_md5: MD5_A, book_key_kind: "content" };
  const ok = validateManifest(body({ scope: BOOK_SCOPE, files: [big] }), lim);
  assert.equal(ok.ok, true, "40MB(đơn vị test) dưới cap book 50 → OK");

  const tooBig = validateManifest(body({ scope: BOOK_SCOPE, files: [{ ...big, size: 51 }] }), lim);
  assert.equal(tooBig.ok, false);
  assert.ok(tooBig.errors.includes("files[0].size"));
});

test("manifest: ai_notes vẫn bắt sha256 (không nới theo book)", () => {
  const r = validateManifest(
    body({ files: [{ name: "a.md", kind: "ai_notes", size: 10 }] })
  );
  assert.equal(r.ok, false);
  assert.ok(r.errors.includes("files[0].sha256"));
});

test("manifest: kind position (vị trí đọc) — nhỏ, cần sha256 + book_md5", () => {
  const r = validateManifest(
    body({
      scope: { ai_notes: false, notes: false, pagestrokes: false, annotations: false, book: false, position: true },
      files: [{
        name: "position-abc.json", kind: "position", size: 40, sha256: SHA_A,
        book_md5: MD5_A, book_key_kind: "content",
      }],
    })
  );
  assert.equal(r.ok, true, JSON.stringify(r.errors));
  assert.equal(r.manifest.files[0].kind, "position");

  const noMd5 = validateManifest(
    body({
      scope: { ai_notes: false, notes: false, pagestrokes: false, annotations: false, book: false, position: true },
      files: [{ name: "p.json", kind: "position", size: 40, sha256: SHA_A }],
    })
  );
  assert.equal(noMd5.ok, false);
  assert.ok(noMd5.errors.includes("files[0].book_md5"));
});
