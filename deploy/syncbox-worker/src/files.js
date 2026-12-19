/**
 * files.js — tải sách dạng STREAM: 1 file lẻ HOẶC ghép nhiều phần (sách >64MB
 * cắt 50MB/phần) → 1 file hoàn chỉnh, KHÔNG nạp cả file vào RAM worker.
 *
 * Vì sao ghép ở server:
 *   · Client không cần code nối (tải 1 phát là ra sách đầy đủ)
 *   · Web (trang tổng /chiase) dùng CHUNG 1 endpoint tải
 *   · Byte-concat thuần từ các object R2 đã verify sha riêng từng phần
 *     → file cuối BYTE-IDENTICAL với bản gốc (đã chứng minh: test host
 *     150MB split50 + cat → sha256/md5 khớp, cmp identical).
 *
 * Metadata phần nằm trong `book_title` của manifest (KHÔNG cần đổi server/
 * schema): "S|<tên gốc>|<size toàn file>|<sha256 toàn file>|<partial_md5>|<i>|<n>"
 * — ≤200 ký tự nên vừa giới hạn validator.
 */

/** Parse metadata phần đã cắt. Trả null nếu không phải phần cắt. */
export function parseSplitMeta(t) {
  if (typeof t !== "string" || t.slice(0, 2) !== "S|") return null;
  const p = t.split("|");
  if (p.length !== 7) return null;
  const [, name, size, sha, md5, i, n] = p;
  const total = Number(size);
  const idx = Number(i);
  const cnt = Number(n);
  if (!name || !Number.isFinite(total) || total <= 0) return null;
  if (!/^[0-9a-f]{64}$/.test(sha)) return null;
  if (!Number.isInteger(idx) || !Number.isInteger(cnt) || idx < 1 || cnt < 1 || idx > cnt) {
    return null;
  }
  return { name, size: total, sha, md5, index: idx, count: cnt };
}

/**
 * Quyết định tải gì từ manifest.
 * @param {Array} files manifest.files
 * @param {number|string|undefined} indexParam ?index= — tải đúng 1 file lẻ
 * @returns {{plan?: object, error?: string}}
 *   plan = { name, sha, size, files: [f...] } — files theo ĐÚNG thứ tự nối
 */
export function resolveBookPlan(files, indexParam) {
  const books = (files || []).filter((f) => f && f.kind === "book");
  if (books.length === 0) return { error: "no_book" };

  if (indexParam !== undefined && indexParam !== null && indexParam !== "") {
    const want = Number(indexParam);
    const f = books.find((b) => Number(b.index) === want);
    if (!f) return { error: "bad_index" };
    if (parseSplitMeta(f.book_title)) return { error: "part_not_whole" };
    return { plan: { name: f.name, sha: f.sha256 || null, size: Number(f.size), files: [f] } };
  }

  // Sách cắt phần: gom theo sha toàn file — chỉ hỗ trợ 1 sách-cắt/gói (publish 1 sách).
  const parts = books.filter((f) => parseSplitMeta(f.book_title));
  if (parts.length > 0) {
    const metas = parts.map((f) => parseSplitMeta(f.book_title));
    const whole = metas[0];
    const same = metas.every(
      (m) => m.sha === whole.sha && m.count === whole.count && m.name === whole.name
    );
    if (!same) return { error: "mixed_split" };
    const seen = new Set(metas.map((m) => m.index));
    if (seen.size !== whole.count) return { error: "parts_incomplete" };
    const ordered = parts
      .map((f, k) => ({ f, m: metas[k] }))
      .sort((a, b) => a.m.index - b.m.index)
      .map((x) => x.f);
    return {
      plan: { name: whole.name, sha: whole.sha, size: whole.size, parts: whole.count, files: ordered },
    };
  }

  if (books.length === 1) {
    const f = books[0];
    return { plan: { name: f.name, sha: f.sha256 || null, size: Number(f.size), files: [f] } };
  }
  return { error: "ambiguous" };
}

/**
 * Nối nhiều ReadableStream theo thứ tự — backpressure từng stream.
 * (Thay cho việc nạp cả sách vào RAM như handleFinishParts.)
 */
export function concatStreams(streams) {
  let i = 0;
  let reader = null;
  return new ReadableStream({
    async pull(controller) {
      for (;;) {
        if (!reader) {
          if (i >= streams.length) {
            controller.close();
            return;
          }
          reader = streams[i++].getReader();
        }
        const step = await reader.read();
        if (step.done) {
          try { reader.releaseLock(); } catch { /* ignore */ }
          reader = null;
          continue;
        }
        controller.enqueue(step.value);
        return;
      }
    },
    cancel(reason) {
      try { if (reader && reader.cancel) reader.cancel(reason); } catch { /* ignore */ }
    },
  });
}

/** Header tải file — tên UTF-8 đúng chuẩn (filename* RFC 5987). */
export function downloadHeaders(name, size, sha) {
  const fallback = String(name || "book").replace(/[^\x20-\x7e]/g, "_").replace(/"/g, "_");
  const headers = {
    "content-type": "application/octet-stream",
    "content-length": String(size),
    "content-disposition": `attachment; filename="${fallback}"; filename*=UTF-8''${encodeURIComponent(name || "book")}`,
    "cache-control": "no-store",
  };
  if (sha) headers["x-sha256"] = sha;
  return headers;
}
