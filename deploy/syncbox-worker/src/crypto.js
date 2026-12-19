/** Hash helpers (Web Crypto — có sẵn trong Workers và Node 19+). */

const encoder = new TextEncoder();

function toBytes(input) {
  if (typeof input === "string") return encoder.encode(input);
  if (input instanceof Uint8Array) return input;
  if (input instanceof ArrayBuffer) return new Uint8Array(input);
  throw new Error("sha256Hex: unsupported input");
}

export async function sha256Hex(input) {
  const bytes = toBytes(input);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(digest)]
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

/** Băm IP + salt → không lưu IP thô trong D1. */
export async function hashIp(ip, salt) {
  return sha256Hex(String(ip || "") + ":" + String(salt || ""));
}
