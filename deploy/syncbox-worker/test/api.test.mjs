import test from "node:test";
import assert from "node:assert/strict";

import worker from "../src/index.js";
import { makeEnv } from "./mocks.mjs";

const DEV_A = "aaaaaaaa-1111-4111-8111-111111111111"; // máy gửi
const DEV_B = "bbbbbbbb-2222-4222-8222-222222222222"; // máy nhận
const TOK_A = "a".repeat(64);
const TOK_B = "b".repeat(64);

async function sha256(text) {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function nbytes(text) {
  return new TextEncoder().encode(text).length;
}

async function call(env, method, path, body, headers = {}) {
  const init = { method, headers: { ...headers } };
  if (body !== undefined && body !== null) {
    if (typeof body === "string" || body instanceof Uint8Array || body instanceof ArrayBuffer) {
      init.body = body;
    } else {
      init.body = JSON.stringify(body);
      init.headers["content-type"] = "application/json";
    }
  }
  const res = await worker.fetch(new Request("https://test.local" + path, init), env, {
    waitUntil(p) { return p; },
  });
  const ct = res.headers.get("content-type") || "";
  let data = null;
  let bytes = null;
  if (res.status !== 204 && ct.includes("application/json")) data = await res.json();
  else if (res.status !== 204) bytes = new Uint8Array(await res.arrayBuffer());
  return { status: res.status, data, bytes, res };
}

function manifestWith(entries, over = {}) {
  return {
    v: 1,
    from: { device_id: DEV_A, label: "BOOX Leaf 3", app: "KhoSach V3.3.30" },
    scope: { ai_notes: true, notes: true, pagestrokes: false, annotations: false },
    files: entries,
    total_bytes: entries.reduce((n, e) => n + e.size, 0),
    ...over,
  };
}

async function register(env, device_id, token, label = "") {
  const r = await call(env, "POST", "/v1/register", { device_id, token, label });
  assert.equal(r.status, 200, "register: " + JSON.stringify(r.data));
  return r;
}

async function uploadAll(env, id, entries) {
  for (let i = 0; i < entries.length; i++) {
    const e = entries[i];
    const r = await call(env, "PUT", "/v1/pkg/" + id + "/f/" + (i + 1), e.content, {
      "content-type": "application/octet-stream",
      "content-length": String(e.size),
      "x-sha256": e.sha256,
    });
    assert.equal(r.status, 204, "PUT " + (i + 1) + " → " + JSON.stringify(r.data));
  }
}

/** Tạo gói gửi riêng DEV_B → upload → commit. */
async function sendAndCommit(env, entries, over = {}) {
  const created = await call(env, "POST", "/v1/send", {
    to_device: DEV_B,
    manifest: manifestWith(entries, over),
  });
  assert.equal(created.status, 201, JSON.stringify(created.data));
  await uploadAll(env, created.data.id, entries);
  const commit = await call(env, "POST", "/v1/pkg/" + created.data.id + "/commit", {});
  assert.equal(commit.status, 200, JSON.stringify(commit.data));
  return created.data.id;
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

test("health → version 2.5.0", async () => {
  const r = await call(makeEnv(), "GET", "/v1/health");
  assert.equal(r.status, 200);
  assert.equal(r.data.ok, true);
  assert.equal(r.data.version, "2.5.0");
});

test("register: hợp lệ, lặp lại cùng token OK, token khác bị 403", async () => {
  const env = makeEnv();
  await register(env, DEV_B, TOK_B, "May B");
  await register(env, DEV_B, TOK_B, ""); // cùng token → OK
  const other = await call(env, "POST", "/v1/register", { device_id: DEV_B, token: TOK_A });
  assert.equal(other.status, 403);
  assert.equal(other.data.reason, "token_mismatch");
  const bad = await call(env, "POST", "/v1/register", { device_id: "not-uuid", token: TOK_A });
  assert.equal(bad.status, 400);
  assert.ok(bad.data.details.includes("device_id"));
  const badTok = await call(env, "POST", "/v1/register", { device_id: DEV_A, token: "xyz" });
  assert.equal(badTok.status, 400);
  assert.ok(badTok.data.details.includes("token"));
});

test("luồng hộp thư: send → put → commit → mailbox → manifest → file → accept", async () => {
  const env = makeEnv();
  await register(env, DEV_A, TOK_A, "May A");
  await register(env, DEV_B, TOK_B, "May B");
  const c1 = "Xin chào";
  const c2 = '{"drawings":{}}';
  const entries = [
    { name: "Sách A.md", kind: "ai_notes", content: c1, size: nbytes(c1), sha256: await sha256(c1) },
    {
      name: "notes.json", kind: "notes", content: c2, size: nbytes(c2), sha256: await sha256(c2),
      book_md5: "1".repeat(32), book_key_kind: "content", book_title: "Sách A",
    },
  ];

  const created = await call(env, "POST", "/v1/send", {
    to_device: DEV_B,
    manifest: manifestWith(entries),
  });
  assert.equal(created.status, 201);
  assert.match(created.data.id, /^[0-9a-f-]{36}$/);
  assert.equal(created.data.put, "/v1/pkg/" + created.data.id + "/f/");
  assert.equal(created.data.counts.ai_notes, 1);
  assert.equal(created.data.counts.notes, 1);
  const id = created.data.id;

  // Chưa commit → chưa đọc được
  const early = await call(env, "GET", "/v1/pkg/" + id);
  assert.equal(early.status, 404);
  assert.equal(early.data.reason, "not_ready");

  // Sai sha header → 409
  const badSha = await call(env, "PUT", "/v1/pkg/" + id + "/f/1", c1, {
    "content-length": String(nbytes(c1)), "x-sha256": "0".repeat(64),
  });
  assert.equal(badSha.status, 409);

  // Sai size → 409
  const badSize = await call(env, "PUT", "/v1/pkg/" + id + "/f/1", "Xin chà", {
    "content-length": String(nbytes(c1)), "x-sha256": entries[0].sha256,
  });
  assert.equal(badSize.status, 409);

  // Sai định dạng sha header → 400
  const badHeader = await call(env, "PUT", "/v1/pkg/" + id + "/f/1", c1, {
    "content-length": String(nbytes(c1)), "x-sha256": "nothex",
  });
  assert.equal(badHeader.status, 400);

  await uploadAll(env, id, entries);

  const commit = await call(env, "POST", "/v1/pkg/" + id + "/commit", {});
  assert.equal(commit.status, 200);
  assert.equal(commit.data.bytes, nbytes(c1) + nbytes(c2));

  // Hộp thư của B: đúng token → thấy 1 gói; sai token → 403
  const wrongTok = await call(env, "GET", "/v1/mailbox?device=" + DEV_B + "&token=" + TOK_A);
  assert.equal(wrongTok.status, 403);
  const mb = await call(env, "GET", "/v1/mailbox?device=" + DEV_B + "&token=" + TOK_B);
  assert.equal(mb.status, 200);
  assert.equal(mb.data.count, 1);
  assert.equal(mb.data.items[0].id, id);
  assert.equal(mb.data.items[0].from.label, "BOOX Leaf 3");
  assert.equal(mb.data.items[0].from.device_id8, "aaaaaaaa");
  assert.equal(mb.data.items[0].file_count, 2);
  // Hộp thư của A (chưa nhận gì) → 0
  const mbA = await call(env, "GET", "/v1/mailbox?device=" + DEV_A + "&token=" + TOK_A);
  assert.equal(mbA.status, 200);
  assert.equal(mbA.data.count, 0);

  const man = await call(env, "GET", "/v1/pkg/" + id);
  assert.equal(man.status, 200);
  assert.equal(man.data.files.length, 2);
  assert.equal(man.data.from.label, "BOOX Leaf 3");
  assert.equal(man.data.from.device_id, undefined);
  assert.equal(man.data.from.device_id8, "aaaaaaaa");
  assert.equal(man.data.status, "pending");
  assert.equal(man.data.is_public, false);
  assert.equal(man.data.to_device8, "bbbbbbbb");

  const f1 = await call(env, "GET", "/v1/pkg/" + id + "/f/1");
  assert.equal(f1.status, 200);
  assert.equal(new TextDecoder().decode(f1.bytes), c1);
  assert.equal(f1.res.headers.get("x-sha256"), entries[0].sha256);

  // ack: sai token → 403; đúng token → 200
  const badAck = await call(env, "POST", "/v1/pkg/" + id + "/ack", {
    action: "accept", device_id: DEV_B, token: TOK_A,
  });
  assert.equal(badAck.status, 403);
  const wrongDev = await call(env, "POST", "/v1/pkg/" + id + "/ack", {
    action: "accept", device_id: DEV_A, token: TOK_B,
  });
  assert.equal(wrongDev.status, 403);

  const ack = await call(env, "POST", "/v1/pkg/" + id + "/ack", {
    action: "accept", device_id: DEV_B, token: TOK_B,
  });
  assert.equal(ack.status, 200);

  const after = await call(env, "GET", "/v1/pkg/" + id);
  assert.equal(after.status, 404);
  assert.equal(after.data.reason, "accepted");
  const mbAfter = await call(env, "GET", "/v1/mailbox?device=" + DEV_B + "&token=" + TOK_B);
  assert.equal(mbAfter.data.count, 0, "hộp thư trống sau ack");

  const sender = env.DB.devices.get(DEV_A);
  const receiver = env.DB.devices.get(DEV_B);
  assert.equal(sender.sent, 1);
  assert.equal(receiver.received, 1);
  assert.equal(env.INBOX.map.size, 0, "R2 đã xoá sau ack");
});

test("publish → trang tổng công khai (không cần token), không lọt hộp thư", async () => {
  const env = makeEnv();
  await register(env, DEV_B, TOK_B);
  const c = "Nội dung ghi chú";
  const entries = [{ name: "a.md", kind: "ai_notes", content: c, size: nbytes(c), sha256: await sha256(c) }];

  const pub = await call(env, "POST", "/v1/publish", {
    title: "Sách Hay",
    note: "Chương 3",
    manifest: manifestWith(entries),
  });
  assert.equal(pub.status, 201, JSON.stringify(pub.data));
  const id = pub.data.id;
  await uploadAll(env, id, entries);
  const commit = await call(env, "POST", "/v1/pkg/" + id + "/commit", {});
  assert.equal(commit.status, 200);

  // Kệ công khai: ai cũng đọc được (không token)
  const shelf = await call(env, "GET", "/v1/shelf");
  assert.equal(shelf.status, 200);
  assert.equal(shelf.data.count, 1);
  assert.equal(shelf.data.items[0].id, id);
  assert.equal(shelf.data.items[0].title, "Sách Hay");
  assert.equal(shelf.data.items[0].note, "Chương 3");
  assert.equal(shelf.data.next_offset, null);

  // Manifest công khai có title/note/is_public
  const man = await call(env, "GET", "/v1/pkg/" + id);
  assert.equal(man.status, 200);
  assert.equal(man.data.title, "Sách Hay");
  assert.equal(man.data.is_public, true);

  // Tải file không cần token
  const f = await call(env, "GET", "/v1/pkg/" + id + "/f/1");
  assert.equal(f.status, 200);
  assert.equal(new TextDecoder().decode(f.bytes), c);

  // Không lọt vào hộp thư của ai
  const mb = await call(env, "GET", "/v1/mailbox?device=" + DEV_B + "&token=" + TOK_B);
  assert.equal(mb.data.count, 0);

  // Gói công khai KHÔNG ack được (không phải hộp thư)
  const ack = await call(env, "POST", "/v1/pkg/" + id + "/ack", {
    action: "reject", device_id: DEV_B, token: TOK_B,
  });
  assert.equal(ack.status, 403);
  assert.equal(ack.data.reason, "not_mailbox");
});

test("publish thiếu title → 400 details", async () => {
  const env = makeEnv();
  const c = "abc";
  const r = await call(env, "POST", "/v1/publish", {
    manifest: manifestWith([{ name: "a.md", kind: "ai_notes", content: c, size: 3, sha256: await sha256(c) }]),
  });
  assert.equal(r.status, 400);
  assert.ok(r.data.details.includes("title"));
});

test("send tới UUID sai → 400 details", async () => {
  const env = makeEnv();
  const c = "abc";
  const r = await call(env, "POST", "/v1/send", {
    to_device: "khong-phai-uuid",
    manifest: manifestWith([{ name: "a.md", kind: "ai_notes", content: c, size: 3, sha256: await sha256(c) }]),
  });
  assert.equal(r.status, 400);
  assert.ok(r.data.details.includes("to_device"));
});

test("mailbox: chưa đăng ký / sai UUID / sai token format → 403/400", async () => {
  const env = makeEnv();
  const noReg = await call(env, "GET", "/v1/mailbox?device=" + DEV_B + "&token=" + TOK_B);
  assert.equal(noReg.status, 403);
  const badDev = await call(env, "GET", "/v1/mailbox?device=abc&token=" + TOK_B);
  assert.equal(badDev.status, 400);
  const badTok = await call(env, "GET", "/v1/mailbox?device=" + DEV_B + "&token=xyz");
  assert.equal(badTok.status, 400);
});

test("commit thiếu file → 409 incomplete", async () => {
  const env = makeEnv();
  const c = "abc";
  const created = await call(env, "POST", "/v1/send", {
    to_device: DEV_B,
    manifest: manifestWith([{ name: "a.md", kind: "ai_notes", content: c, size: 3, sha256: await sha256(c) }]),
  });
  const commit = await call(env, "POST", "/v1/pkg/" + created.data.id + "/commit", {});
  assert.equal(commit.status, 409);
  assert.equal(commit.data.error, "incomplete");
  assert.ok(commit.data.details.includes("missing:1"));
});

test("commit có object lạ → 409", async () => {
  const env = makeEnv();
  const c = "abc";
  const entries = [{ name: "a.md", kind: "ai_notes", content: c, size: 3, sha256: await sha256(c) }];
  const created = await call(env, "POST", "/v1/send", {
    to_device: DEV_B, manifest: manifestWith(entries),
  });
  await uploadAll(env, created.data.id, entries);
  await env.INBOX.put("inbox/" + created.data.id + "/f/99", new Uint8Array([1]), {});
  const commit = await call(env, "POST", "/v1/pkg/" + created.data.id + "/commit", {});
  assert.equal(commit.status, 409);
});

test("từ chối → xoá ngay, không đọc lại được", async () => {
  const env = makeEnv();
  await register(env, DEV_B, TOK_B);
  const id = await sendAndCommit(env, [
    { name: "a.md", kind: "ai_notes", content: "abc", size: 3, sha256: await sha256("abc") },
  ]);
  const ack = await call(env, "POST", "/v1/pkg/" + id + "/ack", {
    action: "reject", device_id: DEV_B, token: TOK_B,
  });
  assert.equal(ack.status, 200);
  const after = await call(env, "GET", "/v1/pkg/" + id);
  assert.equal(after.status, 404);
  assert.equal(after.data.reason, "rejected");
  assert.equal(env.INBOX.map.size, 0);
});

test("ack lần 2 → 409 already", async () => {
  const env = makeEnv();
  await register(env, DEV_B, TOK_B);
  const id = await sendAndCommit(env, [
    { name: "a.md", kind: "ai_notes", content: "abc", size: 3, sha256: await sha256("abc") },
  ]);
  const first = await call(env, "POST", "/v1/pkg/" + id + "/ack", {
    action: "accept", device_id: DEV_B, token: TOK_B,
  });
  assert.equal(first.status, 200);
  const second = await call(env, "POST", "/v1/pkg/" + id + "/ack", {
    action: "accept", device_id: DEV_B, token: TOK_B,
  });
  assert.equal(second.status, 409);
});

test("hết hạn 48h (TTL=0) → 404 expired", async () => {
  const env = makeEnv({ INBOX_TTL_SECONDS: "0" });
  const c = "abc";
  const created = await call(env, "POST", "/v1/send", {
    to_device: DEV_B,
    manifest: manifestWith([{ name: "a.md", kind: "ai_notes", content: c, size: 3, sha256: await sha256(c) }]),
  });
  assert.equal(created.status, 201);
  const got = await call(env, "GET", "/v1/pkg/" + created.data.id);
  assert.equal(got.status, 404);
  assert.equal(got.data.reason, "expired");
  // shelf/mailbox không liệt kê gói hết hạn
  const shelf = await call(env, "GET", "/v1/shelf");
  assert.equal(shelf.data.count, 0);
});

test("rate limit tạo gói (send/publish dùng chung bucket)", async () => {
  const env = makeEnv({ MAX_CREATES_PER_DAY: "1" });
  const c = "abc";
  const body = {
    to_device: DEV_B,
    manifest: manifestWith([{ name: "a.md", kind: "ai_notes", content: c, size: 3, sha256: await sha256(c) }]),
  };
  const first = await call(env, "POST", "/v1/send", body);
  assert.equal(first.status, 201);
  const second = await call(env, "POST", "/v1/send", body);
  assert.equal(second.status, 429);
  assert.equal(second.data.error, "rate_limited");
});

test("rate limit upload", async () => {
  const env = makeEnv({ MAX_PUTS_PER_DAY: "1" });
  const c = "abc";
  const entries = [{ name: "a.md", kind: "ai_notes", content: c, size: 3, sha256: await sha256(c) }];
  const created = await call(env, "POST", "/v1/send", {
    to_device: DEV_B, manifest: manifestWith(entries),
  });
  assert.equal(created.status, 201); // send tốn 1 lượt puts
  const r = await call(env, "PUT", "/v1/pkg/" + created.data.id + "/f/1", c, {
    "content-length": "3", "x-sha256": entries[0].sha256,
  });
  assert.equal(r.status, 429);
});

test("register không đụng hạn tạo gói (bucket riêng)", async () => {
  const env = makeEnv({ MAX_CREATES_PER_DAY: "1" });
  await register(env, DEV_B, TOK_B);
  const c = "abc";
  const r = await call(env, "POST", "/v1/send", {
    to_device: DEV_B,
    manifest: manifestWith([{ name: "a.md", kind: "ai_notes", content: c, size: 3, sha256: await sha256(c) }]),
  });
  assert.equal(r.status, 201, "register tốn bucket riêng, không chặn send");
});

test("manifest sai → 400 kèm details", async () => {
  const env = makeEnv();
  const r = await call(env, "POST", "/v1/send", {
    to_device: DEV_B, manifest: { v: 1, scope: {}, files: [] },
  });
  assert.equal(r.status, 400);
  assert.equal(r.data.error, "invalid");
  assert.ok(Array.isArray(r.data.details));
  assert.ok(r.data.details.some((d) => d.startsWith("manifest.")));
});

test("json hỏng → 400", async () => {
  const r = await call(makeEnv(), "POST", "/v1/send", "{oops", { "content-type": "application/json" });
  assert.equal(r.status, 400);
});

test("sai method → 405", async () => {
  assert.equal((await call(makeEnv(), "GET", "/v1/send")).status, 405);
  assert.equal((await call(makeEnv(), "POST", "/v1/health")).status, 405);
  assert.equal((await call(makeEnv(), "GET", "/v1/register")).status, 405);
});

test("id không phải uuid → 404 gone (không chạm D1)", async () => {
  const r = await call(makeEnv(), "GET", "/v1/pkg/not-a-uuid");
  assert.equal(r.status, 404);
  assert.equal(r.data.error, "gone");
});

test("endpoint cũ /v1/inbox đã gỡ → 404", async () => {
  const r = await call(makeEnv(), "POST", "/v1/inbox", {});
  assert.equal(r.status, 404);
});

test("index ngoài phạm vi → 400", async () => {
  const env = makeEnv();
  const id = await sendAndCommit(env, [
    { name: "a.md", kind: "ai_notes", content: "abc", size: 3, sha256: await sha256("abc") },
  ]);
  const r = await call(env, "GET", "/v1/pkg/" + id + "/f/9");
  assert.equal(r.status, 400);
});

test("PUT vào gói đã commit → 409 already", async () => {
  const env = makeEnv();
  const c = "abc";
  const entries = [{ name: "a.md", kind: "ai_notes", content: c, size: 3, sha256: await sha256(c) }];
  const id = await sendAndCommit(env, entries);
  const r = await call(env, "PUT", "/v1/pkg/" + id + "/f/1", c, {
    "content-length": "3", "x-sha256": entries[0].sha256,
  });
  assert.equal(r.status, 409);
  assert.equal(r.data.error, "already");
});

test("put rate_limited không làm hỏng commit sau đó", async () => {
  const env = makeEnv({ MAX_PUTS_PER_DAY: "500" });
  const c = "abc";
  const entries = [{ name: "a.md", kind: "ai_notes", content: c, size: 3, sha256: await sha256(c) }];
  const created = await call(env, "POST", "/v1/send", {
    to_device: DEV_B, manifest: manifestWith(entries),
  });
  assert.equal(created.status, 201);
  await uploadAll(env, created.data.id, entries);
  const commit = await call(env, "POST", "/v1/pkg/" + created.data.id + "/commit", {});
  assert.equal(commit.status, 200);
});

test("sách (kind=book): gửi không cần sha256 → nhận lại đúng byte, counts.book=1", async () => {
  const env = makeEnv();
  await register(env, DEV_B, TOK_B);
  const c = "EPUB-CONTENT-DATA";
  const book = {
    name: "Sách A.epub", kind: "book", content: c, size: nbytes(c),
    book_md5: "2".repeat(32), book_key_kind: "content", book_title: "Sách A",
  };
  const created = await call(env, "POST", "/v1/send", {
    to_device: DEV_B,
    manifest: manifestWith([book], { scope: { ai_notes: false, notes: false, pagestrokes: false, annotations: false, book: true } }),
  });
  assert.equal(created.status, 201, JSON.stringify(created.data));
  assert.equal(created.data.counts.book, 1);

  // PUT sách: KHÔNG gửi x-sha256
  const put = await call(env, "PUT", "/v1/pkg/" + created.data.id + "/f/1", c, {
    "content-type": "application/octet-stream",
    "content-length": String(nbytes(c)),
  });
  assert.equal(put.status, 204, JSON.stringify(put.data));

  const commit = await call(env, "POST", "/v1/pkg/" + created.data.id + "/commit", {});
  assert.equal(commit.status, 200, JSON.stringify(commit.data));

  const man = await call(env, "GET", "/v1/pkg/" + created.data.id);
  assert.equal(man.status, 200);
  assert.equal(man.data.files[0].kind, "book");
  assert.equal(man.data.files[0].sha256, null);
  assert.equal(man.data.files[0].book_title, "Sách A");

  const dl = await call(env, "GET", "/v1/pkg/" + created.data.id + "/f/1");
  assert.equal(dl.status, 200);
  assert.equal(new TextDecoder().decode(dl.bytes), c);

  const mb = await call(env, "GET", "/v1/mailbox?device=" + DEV_B + "&token=" + TOK_B);
  assert.equal(mb.data.items[0].counts.book, 1);
  assert.equal(mb.data.items[0].from.label, "BOOX Leaf 3");
});

test("sách: size sai vẫn bị chặn (409)", async () => {
  const env = makeEnv();
  const c = "EPUB-DATA";
  const book = {
    name: "B.epub", kind: "book", content: c, size: nbytes(c),
    book_md5: "3".repeat(32), book_key_kind: "content",
  };
  const created = await call(env, "POST", "/v1/send", {
    to_device: DEV_B,
    manifest: manifestWith([book], { scope: { ai_notes: false, notes: false, pagestrokes: false, annotations: false, book: true } }),
  });
  const put = await call(env, "PUT", "/v1/pkg/" + created.data.id + "/f/1", "SHORT", {
    "content-length": String(nbytes(c)),
  });
  assert.equal(put.status, 409);
});

test("shelf phân trang: next_offset null khi hết", async () => {
  const env = makeEnv();
  const c = "x";
  const e = [{ name: "a.md", kind: "ai_notes", content: c, size: 1, sha256: await sha256(c) }];
  const p = await call(env, "POST", "/v1/publish", { title: "T", manifest: manifestWith(e) });
  await uploadAll(env, p.data.id, e);
  await call(env, "POST", "/v1/pkg/" + p.data.id + "/commit", {});
  const shelf = await call(env, "GET", "/v1/shelf?offset=0");
  assert.equal(shelf.data.count, 1);
  assert.equal(shelf.data.next_offset, null, "dưới 20 item → không có trang sau");
  const shelf2 = await call(env, "GET", "/v1/shelf?offset=99");
  assert.equal(shelf2.data.count, 0);
});

test("UUID/token UPPERCASE (KOReader random.uuid %02X) → chuẩn hoá lowercase", async () => {
  const env = makeEnv();
  const DEV_UP = "AAAAAAAA-1111-4111-8111-111111111111";
  const TOK_UP = "A".repeat(64);

  // register bằng hoa → OK (server lowercase)
  await register(env, DEV_UP, TOK_UP);

  // mailbox truy vấn bằng hoa → vẫn khớp
  const mb0 = await call(env, "GET", "/v1/mailbox?device=" + DEV_UP + "&token=" + TOK_UP);
  assert.equal(mb0.status, 200, "mailbox uppercase OK");

  // send tới UUID hoa → lưu lowercase
  const c = "abc";
  const created = await call(env, "POST", "/v1/send", {
    to_device: DEV_UP,
    manifest: manifestWith([{ name: "a.md", kind: "ai_notes", content: c, size: 3, sha256: await sha256(c) }]),
  });
  assert.equal(created.status, 201, "send to_device uppercase OK");
  await uploadAll(env, created.data.id, [
    { name: "a.md", kind: "ai_notes", content: c, size: 3, sha256: await sha256(c) },
  ]);
  await call(env, "POST", "/v1/pkg/" + created.data.id + "/commit", {});

  // query bằng lowercase vẫn thấy (đã chuẩn hoá khi lưu)
  const mb = await call(env, "GET",
    "/v1/mailbox?device=" + DEV_UP.toLowerCase() + "&token=" + TOK_UP.toLowerCase());
  assert.equal(mb.status, 200);
  assert.equal(mb.data.count, 1, "hộp thư thấy gói gửi bằng UUID hoa");

  // ack bằng hoa → 200 (so sánh sau chuẩn hoá)
  const ack = await call(env, "POST", "/v1/pkg/" + created.data.id + "/ack", {
    action: "accept", device_id: DEV_UP, token: TOK_UP,
  });
  assert.equal(ack.status, 200, "ack uppercase OK");

  // token hoa khi register → hash lowercase → query hoa/lower đều pass
  const mb2 = await call(env, "GET", "/v1/mailbox?device=" + DEV_UP + "&token=" + TOK_UP);
  assert.equal(mb2.status, 200);
  assert.equal(mb2.data.count, 0, "sau ack hộp thư trống");
});

test("owner sync: tạo nhóm → join máy 2 → push → mailbox riêng → ack riêng", async () => {
  const env = makeEnv();
  const DEV_C = "cccccccc-3333-4333-8333-333333333333";
  const TOK_C = "C".repeat(64);
  const DEV_D = "dddddddd-4444-4444-8444-444444444444";
  const TOK_D = "D".repeat(64);

  const c = await call(env, "POST", "/v1/owner/create", { device_id: DEV_C, token: TOK_C, label: "May C" });
  assert.equal(c.status, 201, JSON.stringify(c.data));
  const owner = c.data.owner_id;
  const secret = c.data.owner_secret;
  assert.match(owner, /^[0-9a-f-]{36}$/);
  assert.equal(secret.length, 64, "owner_secret 64 hex");

  const j = await call(env, "POST", "/v1/owner/register", {
    owner_id: owner, owner_secret: secret, device_id: DEV_D, token: TOK_D, label: "May D",
  });
  assert.equal(j.status, 200, JSON.stringify(j.data));

  const bad = await call(env, "POST", "/v1/owner/register", {
    owner_id: owner, owner_secret: "e".repeat(64), device_id: DEV_D, token: TOK_D,
  });
  assert.equal(bad.status, 403);
  assert.equal(bad.data.reason, "secret_mismatch");

  const body = "EPUB-OWNER-SYNC";
  const man = {
    v: 1,
    from: { device_id: DEV_C, label: "May C", app: "test" },
    scope: { ai_notes: false, notes: false, pagestrokes: false, annotations: false, book: true, position: false },
    files: [{
      name: "b.epub", kind: "book", size: nbytes(body),
      book_md5: "4".repeat(32), book_key_kind: "content", book_title: "B",
    }],
    total_bytes: nbytes(body),
  };
  const p = await call(env, "POST", "/v1/owner/push", {
    owner_id: owner, device_id: DEV_C, token: TOK_C, title: "B", note: "", manifest: man,
  });
  assert.equal(p.status, 201, JSON.stringify(p.data));
  const put = await call(env, "PUT", "/v1/pkg/" + p.data.id + "/f/1", body, {
    "content-length": String(nbytes(body)),
  });
  assert.equal(put.status, 204);
  const commit = await call(env, "POST", "/v1/pkg/" + p.data.id + "/commit", {});
  assert.equal(commit.status, 200);

  const mbC = await call(env, "GET",
    "/v1/owner/mailbox?owner_id=" + owner + "&device_id=" + DEV_C + "&token=" + TOK_C);
  assert.equal(mbC.status, 200);
  assert.equal(mbC.data.count, 1);
  const mbD = await call(env, "GET",
    "/v1/owner/mailbox?owner_id=" + owner + "&device_id=" + DEV_D + "&token=" + TOK_D);
  assert.equal(mbD.data.count, 1);

  const ack = await call(env, "POST", "/v1/pkg/" + p.data.id + "/owner-ack", {
    owner_id: owner, device_id: DEV_D, token: TOK_D,
  });
  assert.equal(ack.status, 200);

  const mbD2 = await call(env, "GET",
    "/v1/owner/mailbox?owner_id=" + owner + "&device_id=" + DEV_D + "&token=" + TOK_D);
  assert.equal(mbD2.data.count, 0, "máy D đã nhận");
  const mbC2 = await call(env, "GET",
    "/v1/owner/mailbox?owner_id=" + owner + "&device_id=" + DEV_C + "&token=" + TOK_C);
  assert.equal(mbC2.data.count, 1, "máy C vẫn thấy (ack riêng từng máy)");

  const dl = await call(env, "GET",
    "/v1/owner/devices?owner_id=" + owner + "&device_id=" + DEV_C + "&token=" + TOK_C);
  assert.equal(dl.data.count, 2);
  assert.ok(dl.data.items.every((d) => d.last_used > 0), "log last_used");
  const devD = dl.data.items.find((d) => d.device_id8 === DEV_D.slice(0, 8));
  assert.ok(devD && devD.received >= 1, "owner-ack tăng received (số liệu Máy trong nhóm đúng)");

  const outsider = await call(env, "GET",
    "/v1/owner/mailbox?owner_id=" + owner + "&device_id=" + DEV_A + "&token=" + TOK_A);
  assert.equal(outsider.status, 403);
});

test("owner push: rate limit TÍNH THEO MÁY (2 máy cùng IP không cộng dồn)", async () => {
  const env = makeEnv({ MAX_OWNER_CREATES_PER_DAY: "1" });
  const DEV_C = "cccccccc-3333-4333-8333-333333333333";
  const TOK_C = "C".repeat(64);
  const DEV_D = "dddddddd-4444-4444-8444-444444444444";
  const TOK_D = "D".repeat(64);
  const c = await call(env, "POST", "/v1/owner/create", { device_id: DEV_C, token: TOK_C, label: "C" });
  assert.equal(c.status, 201);
  const owner = c.data.owner_id, secret = c.data.owner_secret;
  const j = await call(env, "POST", "/v1/owner/register", {
    owner_id: owner, owner_secret: secret, device_id: DEV_D, token: TOK_D, label: "D",
  });
  assert.equal(j.status, 200);

  const man = manifestWith([{ name: "a.md", kind: "ai_notes", content: "abc", size: 3, sha256: await sha256("abc") }]);
  const push = (dev, tok, title) => call(env, "POST", "/v1/owner/push", {
    owner_id: owner, device_id: dev, token: tok, title, note: "", manifest: man,
  });
  const first = await push(DEV_C, TOK_C, "A");
  assert.equal(first.status, 201, JSON.stringify(first.data));
  const second = await push(DEV_C, TOK_C, "B");
  assert.equal(second.status, 429, "máy C hết hạn mức riêng");
  const other = await push(DEV_D, TOK_D, "C");
  assert.equal(other.status, 201, "máy D có hạn mức riêng (không dùng chung IP)");
});

test("owner push: request bị từ chối KHÔNG ăn hạn mức (check-then-bump)", async () => {
  const env = makeEnv({ MAX_OWNER_CREATES_PER_DAY: "2" });
  const DEV_C = "cccccccc-3333-4333-8333-333333333333";
  const TOK_C = "C".repeat(64);
  const c = await call(env, "POST", "/v1/owner/create", { device_id: DEV_C, token: TOK_C, label: "C" });
  const owner = c.data.owner_id;
  // manifest sai (thiếu files) → 400, KHÔNG được tính vào hạn mức
  const bad = await call(env, "POST", "/v1/owner/push", {
    owner_id: owner, device_id: DEV_C, token: TOK_C, title: "X", note: "",
    manifest: { v: 1, from: { device_id: DEV_C }, scope: { ai_notes: true }, files: [] },
  });
  assert.equal(bad.status, 400);
  const man = manifestWith([{ name: "a.md", kind: "ai_notes", content: "abc", size: 3, sha256: await sha256("abc") }]);
  const ok1 = await call(env, "POST", "/v1/owner/push", {
    owner_id: owner, device_id: DEV_C, token: TOK_C, title: "A", note: "", manifest: man,
  });
  assert.equal(ok1.status, 201);
  const ok2 = await call(env, "POST", "/v1/owner/push", {
    owner_id: owner, device_id: DEV_C, token: TOK_C, title: "B", note: "", manifest: man,
  });
  assert.equal(ok2.status, 201, "2 lượt hợp lệ vẫn đủ hạn mức (request lỗi không chiếm chỗ)");
});

test("upload theo KHỐI: 2 part + finish → commit OK (sách lớn, không cần 1 request dài)", async () => {
  const env = makeEnv();
  const c1 = "PHAN-MOT-1234567890";
  const c2 = "PHAN-HAI-0987654321";
  const content = c1 + c2;
  const book = {
    name: "Big.epub", kind: "book", content, size: nbytes(content),
    book_md5: "3".repeat(32), book_key_kind: "content", book_title: "Big",
  };
  const created = await call(env, "POST", "/v1/send", {
    to_device: DEV_B,
    manifest: manifestWith([book], { scope: { ai_notes: false, notes: false, pagestrokes: false,
      annotations: false, book: true } }),
  });
  assert.equal(created.status, 201, JSON.stringify(created.data));
  const id = created.data.id;

  const p1 = await call(env, "PUT", `/v1/pkg/${id}/f/1/part/1`, c1, {
    "content-length": String(nbytes(c1)),
  });
  assert.equal(p1.status, 204);
  const p2 = await call(env, "PUT", `/v1/pkg/${id}/f/1/part/2`, c2, {
    "content-length": String(nbytes(c2)),
  });
  assert.equal(p2.status, 204);

  const fin = await call(env, "POST", `/v1/pkg/${id}/f/1/finish`, {});
  assert.equal(fin.status, 204, JSON.stringify(fin.data));

  const commit = await call(env, "POST", `/v1/pkg/${id}/commit`, {});
  assert.equal(commit.status, 200, JSON.stringify(commit.data));
});

test("finish sai thứ tự thiếu part → 409 size mismatch", async () => {
  const env = makeEnv();
  const content = "ABC-ABC-ABC";
  const book = {
    name: "X.epub", kind: "book", content, size: nbytes(content),
    book_md5: "4".repeat(32), book_key_kind: "content", book_title: "X",
  };
  const created = await call(env, "POST", "/v1/send", {
    to_device: DEV_B,
    manifest: manifestWith([book], { scope: { ai_notes: false, notes: false, pagestrokes: false,
      annotations: false, book: true } }),
  });
  const id = created.data.id;
  await call(env, "PUT", `/v1/pkg/${id}/f/1/part/1`, "ABC", { "content-length": "3" });
  const fin = await call(env, "POST", `/v1/pkg/${id}/f/1/finish`, {});
  assert.equal(fin.status, 409);
});
