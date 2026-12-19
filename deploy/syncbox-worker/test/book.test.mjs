import test from "node:test";
import assert from "node:assert/strict";

import worker from "../src/index.js";
import { makeEnv } from "./mocks.mjs";
import { parseSplitMeta, resolveBookPlan, concatStreams } from "../src/files.js";
import { bookSummary, coverOf } from "../src/manifest.js";
import { validateManifest } from "../src/validate.js";

const DEV_A = "aaaaaaaa-1111-4111-8111-111111111111";
const DEV_B = "bbbbbbbb-2222-4222-8222-222222222222";
const TOK_B = "b".repeat(64);

async function sha256(text) {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}
async function md5fake(seed) {
  // 32 hex giả (server không verify md5 với nội dung — chỉ dùng làm khoá)
  return (await sha256(seed)).slice(0, 32);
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
  const text = bytes ? new TextDecoder().decode(bytes) : null;
  return { status: res.status, data, bytes, text, res };
}

function manifest(entries, over = {}) {
  const scope = { ai_notes: false, notes: true, pagestrokes: false, annotations: false,
                  book: false, position: false, cover: false };
  for (const e of entries) scope[e.kind] = true;
  return {
    v: 1,
    from: { device_id: DEV_A, label: "BOOX", app: "test" },
    scope,
    files: entries,
    total_bytes: entries.reduce((n, e) => n + e.size, 0),
    ...over,
  };
}

async function publishAndCommit(env, entries, title, over = {}) {
  const created = await call(env, "POST", "/v1/publish", {
    title, manifest: manifest(entries, over),
  });
  assert.equal(created.status, 201, JSON.stringify(created.data));
  const id = created.data.id;
  for (let i = 0; i < entries.length; i++) {
    const e = entries[i];
    const r = await call(env, "PUT", `/v1/pkg/${id}/f/${i + 1}`, e.content, {
      "content-type": "application/octet-stream",
      "content-length": String(e.size),
      "x-sha256": e.sha256,
    });
    assert.equal(r.status, 204, `PUT ${i + 1}: ${JSON.stringify(r.data)}`);
  }
  const commit = await call(env, "POST", `/v1/pkg/${id}/commit`, {});
  assert.equal(commit.status, 200, JSON.stringify(commit.data));
  return id;
}

async function bookEntry(name, content, idx = 1) {
  return {
    index: idx, kind: "book", name, size: nbytes(content),
    sha256: await sha256(content), book_md5: await md5fake(name), book_key_kind: "content",
    book_title: name, content,
  };
}

// ---------------------------------------------------------------------------
// files.js — thuần
// ---------------------------------------------------------------------------

test("splitMeta: parse đúng/sai", () => {
  const meta = parseSplitMeta("S|Sach.epub|157286400|" + "a".repeat(64) + "|" + "b".repeat(32) + "|2|3");
  assert.equal(meta.name, "Sach.epub");
  assert.equal(meta.size, 157286400);
  assert.equal(meta.index, 2);
  assert.equal(meta.count, 3);
  assert.equal(parseSplitMeta("không phải metadata"), null);
  assert.equal(parseSplitMeta("S|a|0|" + "a".repeat(64) + "|" + "b".repeat(32) + "|1|2"), null);
  assert.equal(parseSplitMeta("S|a|10|xx|" + "b".repeat(32) + "|1|2"), null);
  assert.equal(parseSplitMeta("S|a|10|" + "a".repeat(64) + "|" + "b".repeat(32) + "|3|2"), null);
});

test("resolveBookPlan: sách đơn / cắt phần / thiếu phần / mơ hồ / index", () => {
  const single = [{ index: 1, kind: "book", name: "a.epub", size: 10, sha256: "s" }];
  assert.equal(resolveBookPlan(single).plan.name, "a.epub");

  const sha = "a".repeat(64);
  const m = (i, n = 2) => `S|big.epub|2000|${sha}|${"b".repeat(32)}|${i}|${n}`;
  const parts = [
    { index: 2, kind: "book", name: "p2", size: 1000, book_title: m(2) },
    { index: 1, kind: "book", name: "p1", size: 1000, book_title: m(1) },
  ];
  const plan = resolveBookPlan(parts).plan;
  assert.equal(plan.name, "big.epub");
  assert.equal(plan.parts, 2);
  assert.deepEqual(plan.files.map((f) => f.index), [1, 2]); // ĐÚNG thứ tự nối

  assert.equal(resolveBookPlan([parts[1]]).error, "parts_incomplete");
  assert.equal(
    resolveBookPlan([{ index: 1, kind: "book", name: "x", size: 1, book_title: m(1, 3) },
                     { index: 2, kind: "book", name: "y", size: 1, book_title: m(2, 3) }]).error,
    "parts_incomplete");
  assert.equal(
    resolveBookPlan([single[0], { index: 2, kind: "book", name: "b", size: 1 }]).error,
    "ambiguous");
  assert.equal(resolveBookPlan(parts, 1).error, "part_not_whole");
});

test("bookSummary: gộp phần cắt thành 1 sách; coverOf tìm bìa", () => {
  const sha = "c".repeat(64);
  const files = [
    { kind: "book", name: "p1", size: 5, book_title: `S|s.epub|10|${sha}|${"d".repeat(32)}|1|2` },
    { kind: "book", name: "p2", size: 5, book_title: `S|s.epub|10|${sha}|${"d".repeat(32)}|2|2` },
    { kind: "book", name: "b.epub", size: 7 },
    { kind: "cover", name: "cover.jpg", size: 99, index: 4 },
  ];
  const books = bookSummary(files);
  assert.equal(books.length, 2);
  assert.ok(books.some((b) => b.name === "s.epub" && b.parts === 2 && b.have === 2));
  assert.ok(books.some((b) => b.name === "b.epub" && b.parts === 1));
  assert.deepEqual(coverOf(files), { index: 4, name: "cover.jpg", size: 99 });
  assert.equal(coverOf([{ kind: "book" }]), null);
});

test("validate: cover ≤200KB, đúng đuôi ảnh, không cần book_md5", () => {
  const base = {
    v: 1, from: { device_id: DEV_A, label: "x" },
    scope: { cover: true, book: true },
  };
  const cover = { index: 1, kind: "cover", name: "c.jpg", size: 1000, sha256: "a".repeat(64) };
  const ok = validateManifest({ ...base, files: [cover], total_bytes: 1000 });
  assert.equal(ok.ok, true, JSON.stringify(ok.errors));

  const big = validateManifest({ ...base, files: [{ ...cover, size: 300 * 1024 }], total_bytes: 300 * 1024 });
  assert.equal(big.ok, false);
  assert.ok(big.errors.some((e) => e.startsWith("files[0].size")));

  const bad = validateManifest({ ...base, files: [{ ...cover, name: "c.exe" }], total_bytes: 1000 });
  assert.equal(bad.ok, false);
  assert.ok(bad.errors.some((e) => e.endsWith(".name_ext")));
});

test("concatStreams: nối 3 stream đúng thứ tự, byte-identical", async () => {
  const mk = (s) => new Response(new TextEncoder().encode(s)).body;
  const out = new Response(concatStreams([mk("AAA"), mk("BBB"), mk("CCC")]));
  assert.equal(await out.text(), "AAABBBCCC");
});

// ---------------------------------------------------------------------------
// API: tải sách (đơn + GHÉP PHẦN) + public (Trang tổng)
// ---------------------------------------------------------------------------

test("book: gói công khai 1 sách → /book stream đúng bytes + tên file", async () => {
  const env = makeEnv();
  const content = "NOI-DUNG-SACH-" + "x".repeat(500);
  const e = await bookEntry("Sach Hay.epub", content);
  const id = await publishAndCommit(env, [e], "Sách hay");

  const r = await call(env, "GET", `/v1/pkg/${id}/book`);
  assert.equal(r.status, 200);
  assert.equal(r.text, content);
  assert.match(r.res.headers.get("content-disposition"), /filename\*=UTF-8''Sach%20Hay\.epub/);
  assert.equal(r.res.headers.get("x-sha256"), e.sha256);

  const pub = await call(env, "GET", `/v1/pub/${id}/book`);
  assert.equal(pub.status, 200);
  assert.equal(pub.text, content);
});

test("book: gói KHÔNG công khai → /pub/book 403", async () => {
  const env = makeEnv();
  await call(env, "POST", "/v1/register", { device_id: DEV_B, token: TOK_B, label: "B" });
  const content = "secret";
  const e = await bookEntry("s.epub", content);
  const created = await call(env, "POST", "/v1/send", {
    to_device: DEV_B, manifest: manifest([e]),
  });
  assert.equal(created.status, 201);
  const id = created.data.id;
  await call(env, "PUT", `/v1/pkg/${id}/f/1`, e.content, {
    "content-type": "application/octet-stream", "content-length": String(e.size),
    "x-sha256": e.sha256,
  });
  await call(env, "POST", `/v1/pkg/${id}/commit`, {});
  const r = await call(env, "GET", `/v1/pub/${id}/book`);
  assert.equal(r.status, 403);
});

test("book: SÁCH CẮT 2 PHẦN → /book nối đúng thứ tự (byte-identical)", async () => {
  const env = makeEnv();
  const part1 = "PHAN-MOT-" + "a".repeat(300);
  const part2 = "PHAN-HAI-" + "b".repeat(200);
  const whole = part1 + part2;
  const wholeSha = await sha256(whole);
  const md5 = await md5fake("whole");
  const meta = (i) => `S|BigBook.epub|${nbytes(whole)}|${wholeSha}|${md5}|${i}|2`;
  const p1 = { ...(await bookEntry("b1.part", part1, 1)), book_title: meta(1) };
  const p2 = { ...(await bookEntry("b2.part", part2, 2)), book_title: meta(2) };
  // cố tình gửi manifest theo thứ tự XÁO (part2 trước part1) — server phải nối theo metadata
  const id = await publishAndCommit(env, [p2, p1], "Sách lớn");

  const r = await call(env, "GET", `/v1/pkg/${id}/book`);
  assert.equal(r.status, 200);
  assert.equal(r.text, whole);
  assert.equal(r.res.headers.get("x-sha256"), wholeSha);
  assert.equal(r.res.headers.get("content-length"), String(nbytes(whole)));
  assert.match(r.res.headers.get("content-disposition"), /BigBook\.epub/);
});

test("book: bìa cover → /chiase/c trả ảnh; shelf có cover + books", async () => {
  const env = makeEnv({ WEB_ENABLED: "1" });
  const content = "sach";
  const e = await bookEntry("c.epub", content);
  const coverBytes = new TextEncoder().encode("JPEGDATA");
  const cover = {
    index: 2, kind: "cover", name: "cover.jpg", size: coverBytes.length,
    sha256: await sha256("JPEGDATA"), content: coverBytes,
  };
  const id = await publishAndCommit(env, [e, cover], "Có bìa");

  const shelf = await call(env, "GET", "/v1/shelf");
  assert.equal(shelf.status, 200);
  assert.equal(shelf.data.items.length, 1);
  const item = shelf.data.items[0];
  assert.equal(item.books.length, 1);
  assert.ok(item.cover && item.cover.index === 2);
  assert.equal(item.counts.cover, 1);

  const cov = await call(env, "GET", `/chiase/c/${id}`);
  assert.equal(cov.status, 200);
  assert.equal(cov.res.headers.get("content-type"), "image/jpeg");
  assert.equal(cov.text, "JPEGDATA");
});

// ---------------------------------------------------------------------------
// Web /chiase
// ---------------------------------------------------------------------------

test("web: WEB_ENABLED=0 → 404; bật → list/chi tiết/tải/placeholder", async () => {
  const off = makeEnv();
  assert.equal((await call(off, "GET", "/chiase")).status, 404);

  const env = makeEnv({ WEB_ENABLED: "1" });
  const content = "sach-web";
  const e = await bookEntry("Web Book.epub", content);
  const id = await publishAndCommit(env, [e], "Sách Web");

  const list = await call(env, "GET", "/chiase");
  assert.equal(list.status, 200);
  assert.match(list.text, /Sách Web/);
  assert.match(list.text, new RegExp(`/chiase/b/${id}`));

  const detail = await call(env, "GET", `/chiase/b/${id}`);
  assert.equal(detail.status, 200);
  assert.match(detail.text, /Web Book\.epub/);

  const dl = await worker.fetch(new Request(`https://test.local/chiase/d/${id}`), env, {
    waitUntil(p) { return p; },
  });
  assert.equal(dl.status, 302);
  assert.equal(dl.headers.get("location"), `https://test.local/v1/pub/${id}/book`);

  const ph = await call(env, "GET", "/chiase/placeholder.svg");
  assert.equal(ph.status, 200);
  assert.match(ph.res.headers.get("content-type"), /svg/);
});

test("web: gói hết hạn/không công khai hiện 404", async () => {
  const env = makeEnv({ WEB_ENABLED: "1" });
  const r = await call(env, "GET", "/chiase/b/00000000-0000-4000-8000-000000000000");
  assert.equal(r.status, 404);
  const r2 = await call(env, "GET", "/khong-phai-chiase");
  assert.equal(r2.status, 404);
});
