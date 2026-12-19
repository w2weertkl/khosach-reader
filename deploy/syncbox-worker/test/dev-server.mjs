/**
 * Dev server local (node:http) dùng worker thật + mock D1/R2.
 * Mục đích: chạy smoke.sh bằng curl trước khi có tài khoản Cloudflare.
 *
 *   node test/dev-server.mjs            # cổng 18787
 *   PORT=9000 node test/dev-server.mjs
 */

import http from "node:http";
import worker from "../src/index.js";
import { makeEnv } from "./mocks.mjs";

const PORT = Number(process.env.PORT || 18787);
const HOST = process.env.HOST || "127.0.0.1";
const env = makeEnv();

const server = http.createServer(async (req, res) => {
  const chunks = [];
  for await (const chunk of req) chunks.push(chunk);
  const body = chunks.length > 0 ? Buffer.concat(chunks) : undefined;

  const headers = {};
  for (const [k, v] of Object.entries(req.headers)) {
    if (v !== undefined) headers[k] = Array.isArray(v) ? v.join(",") : v;
  }

  try {
    const request = new Request("http://127.0.0.1:" + PORT + req.url, {
      method: req.method,
      headers,
      body: req.method === "GET" || req.method === "HEAD" ? undefined : body,
    });
    const response = await worker.fetch(request, env, { waitUntil() {} });
    res.statusCode = response.status;
    for (const [k, v] of response.headers) res.setHeader(k, v);
    res.end(Buffer.from(await response.arrayBuffer()));
  } catch (e) {
    res.statusCode = 500;
    res.setHeader("content-type", "application/json");
    res.end(JSON.stringify({ error: "server", message: String(e && e.message || e) }));
  }
});

server.listen(PORT, HOST, () => {
  console.log("syncbox dev-server: http://" + HOST + ":" + PORT);
});
