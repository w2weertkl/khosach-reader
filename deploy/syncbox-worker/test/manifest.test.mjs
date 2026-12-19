import test from "node:test";
import assert from "node:assert/strict";

import { publicManifest, summarize, verifyUploads } from "../src/manifest.js";

const files = [
  { index: 1, name: "a.md", kind: "ai_notes", size: 100, sha256: "a".repeat(64), book_md5: null },
  { index: 2, name: "notes.json", kind: "notes", size: 200, sha256: "b".repeat(64), book_md5: "1".repeat(32) },
  { index: 3, name: "page.json", kind: "pagestrokes", size: 300, sha256: "c".repeat(64), book_md5: "1".repeat(32) },
  { index: 4, name: "ann.lua", kind: "annotations", size: 400, sha256: "d".repeat(64), book_md5: "2".repeat(32) },
];

test("summarize đếm đúng + số sách duy nhất + bytes", () => {
  const s = summarize(files);
  assert.equal(s.ai_notes, 1);
  assert.equal(s.notes, 1);
  assert.equal(s.pagestrokes, 1);
  assert.equal(s.annotations, 1);
  assert.equal(s.books, 2, "book_md5 trùng chỉ đếm 1");
  assert.equal(s.bytes, 1000);
});

test("publicManifest ẩn device_id đầy đủ", () => {
  const row = {
    id: "11111111-2222-4333-8444-555555555555",
    manifest: JSON.stringify({
      v: 1,
      from: { device_id: "abcdefgh-9999-4000-8000-000000000000", label: "BOOX", app: "KhoSach" },
      scope: { ai_notes: true, notes: true, pagestrokes: false, annotations: false },
      files,
      total_bytes: 1000,
    }),
    created_at: 100,
    expires_at: 200,
    status: "pending",
  };
  const m = publicManifest(row);
  assert.equal(m.from.device_id8, "abcdefgh");
  assert.equal(m.from.device_id, undefined, "không trả id đầy đủ");
  assert.equal(m.from.label, "BOOX");
  assert.equal(m.files.length, 4);
  assert.equal(m.counts.books, 2);
  assert.equal(m.total_bytes, 1000);
});

test("verifyUploads: đủ file + đúng size + đúng sha", () => {
  const objects = files.map((f) => ({
    key: "inbox/x/f/" + f.index,
    size: f.size,
    customMetadata: { sha256: f.sha256 },
  }));
  assert.deepEqual(verifyUploads(files, objects), []);
});

test("verifyUploads: thiếu file", () => {
  const objects = files.slice(0, 2).map((f) => ({
    key: "inbox/x/f/" + f.index,
    size: f.size,
    customMetadata: { sha256: f.sha256 },
  }));
  const errs = verifyUploads(files, objects);
  assert.ok(errs.includes("count_mismatch"));
  assert.ok(errs.includes("missing:3"));
  assert.ok(errs.includes("missing:4"));
});

test("verifyUploads: sai size", () => {
  const objects = files.map((f) => ({
    key: "inbox/x/f/" + f.index,
    size: f.size,
    customMetadata: { sha256: f.sha256 },
  }));
  objects[1].size = 999;
  const errs = verifyUploads(files, objects);
  assert.ok(errs.includes("size:2"));
});

test("verifyUploads: sai sha trong metadata", () => {
  const objects = files.map((f) => ({
    key: "inbox/x/f/" + f.index,
    size: f.size,
    customMetadata: { sha256: f.sha256 },
  }));
  objects[0].customMetadata.sha256 = "e".repeat(64);
  assert.ok(verifyUploads(files, objects).includes("sha:1"));
});

test("verifyUploads: object lạ (index ngoài manifest) bị báo", () => {
  const objects = [
    { key: "inbox/x/f/1", size: 100, customMetadata: { sha256: "a".repeat(64) } },
    { key: "inbox/x/f/99", size: 1, customMetadata: { sha256: "f".repeat(64) } },
  ];
  const errs = verifyUploads([files[0]], objects);
  assert.ok(errs.includes("count_mismatch"));
});
