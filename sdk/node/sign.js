import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

export const PROTOCOL = "SMARTBAR-TASK-V1";
export const DEFAULT_MAX_AGE_S = 30 * 60;
const BLOCK_RE =
  /(?:\r?\n)*-----BEGIN ([A-Z0-9][A-Z0-9_-]{0,62}) SIGNATURE-----\r?\nts:\s*(\S+)\r?\nnonce:\s*([0-9a-fA-F]{32})\r?\nsig:\s*([A-Za-z0-9+/=]+)\r?\n-----END \1 SIGNATURE-----\s*$/;
const SPKI_PREFIX = Buffer.from("302a300506032b6570032100", "hex");
const PKCS8_PREFIX = Buffer.from("302e020100300506032b657004220420", "hex");

export class SignError extends Error {}

export function utcNow() {
  return new Date().toISOString().replace(/\.\d{3}Z$/, "Z");
}

export function payload(thread, ts, nonce, body) {
  return Buffer.from(`${PROTOCOL}\n${thread || ""}\n${ts}\n${nonce}\n${body}`, "utf8");
}

export function senderLabel(sender) {
  const label = String(sender || "").replace(/[^A-Za-z0-9_-]/g, "").toUpperCase();
  return label || "SENDER";
}

export function splitSigned(text) {
  const raw = String(text || "");
  const match = raw.match(BLOCK_RE);
  if (!match) return { body: raw, block: null };
  let body = raw.slice(0, match.index);
  if (body.endsWith("\n")) body = body.slice(0, -1);
  if (body.endsWith("\r")) body = body.slice(0, -1);
  return {
    body,
    block: { label: match[1], ts: match[2], nonce: match[3].toLowerCase(), sig: match[4] },
  };
}

function b64decode(raw) {
  return Buffer.from(String(raw).replace(/\s+/g, ""), "base64");
}

function pemBody(text) {
  return b64decode(
    String(text)
      .split(/\r?\n/)
      .filter((ln) => ln.trim() && !ln.startsWith("-----"))
      .join(""),
  );
}

export function parsePublicKey(raw) {
  if (Buffer.isBuffer(raw) && raw.length === 32) return raw;
  const text = Buffer.isBuffer(raw) ? raw.toString("utf8") : String(raw || "").trim();
  let data;
  if (text.startsWith("-----")) data = pemBody(text);
  else if (/^[0-9a-fA-F]{64}$/.test(text.replace(/\s+/g, ""))) data = Buffer.from(text.replace(/\s+/g, ""), "hex");
  else data = b64decode(text);
  if (data.length === 32) return data;
  if (data.length === SPKI_PREFIX.length + 32 && data.subarray(0, SPKI_PREFIX.length).equals(SPKI_PREFIX)) {
    return data.subarray(SPKI_PREFIX.length);
  }
  throw new SignError("bad public key");
}

export function parsePrivateKey(raw) {
  if (Buffer.isBuffer(raw) && raw.length === 32) return raw;
  let text = Buffer.isBuffer(raw) ? raw.toString("utf8") : String(raw || "").trim();
  if (text && fs.existsSync(text)) text = fs.readFileSync(text, "utf8");
  let data;
  if (text.startsWith("-----")) data = pemBody(text);
  else if (/^[0-9a-fA-F]{64}$/.test(text.replace(/\s+/g, ""))) data = Buffer.from(text.replace(/\s+/g, ""), "hex");
  else data = b64decode(text);
  if (data.length === 32) return data;
  if (data.length >= PKCS8_PREFIX.length + 32 && data.subarray(0, PKCS8_PREFIX.length).equals(PKCS8_PREFIX)) {
    return data.subarray(PKCS8_PREFIX.length, PKCS8_PREFIX.length + 32);
  }
  if (data.length >= 32) return data.subarray(data.length - 32);
  throw new SignError("bad private key");
}

export function publicPem(raw) {
  const der = Buffer.concat([SPKI_PREFIX, parsePublicKey(raw)]);
  const b64 = der.toString("base64");
  const lines = b64.match(/.{1,64}/g).join("\n");
  return `-----BEGIN PUBLIC KEY-----\n${lines}\n-----END PUBLIC KEY-----\n`;
}

export function privatePem(seed) {
  const der = Buffer.concat([PKCS8_PREFIX, parsePrivateKey(seed)]);
  return `-----BEGIN PRIVATE KEY-----\n${der.toString("base64")}\n-----END PRIVATE KEY-----\n`;
}

function publicKeyObject(raw) {
  const der = Buffer.concat([SPKI_PREFIX, parsePublicKey(raw)]);
  return crypto.createPublicKey({ key: der, format: "der", type: "spki" });
}

function privateKeyObject(raw) {
  const der = Buffer.concat([PKCS8_PREFIX, parsePrivateKey(raw)]);
  return crypto.createPrivateKey({ key: der, format: "der", type: "pkcs8" });
}

export function generateKeypair() {
  const { publicKey, privateKey } = crypto.generateKeyPairSync("ed25519");
  const public_pem = publicKey.export({ type: "spki", format: "pem" }).toString();
  const private_pem = privateKey.export({ type: "pkcs8", format: "pem" }).toString();
  return {
    private_pem,
    public_pem,
    public_der: publicKey.export({ type: "spki", format: "der" }).toString("base64"),
  };
}

export function signBody(privateKey, sender, thread, body, { ts, nonce } = {}) {
  ts = ts || utcNow();
  nonce = (nonce || crypto.randomBytes(16).toString("hex")).toLowerCase();
  const sig = crypto.sign(null, payload(thread, ts, nonce, body), privateKeyObject(privateKey)).toString("base64");
  const name = senderLabel(sender);
  const block = `-----BEGIN ${name} SIGNATURE-----\nts: ${ts}\nnonce: ${nonce}\nsig: ${sig}\n-----END ${name} SIGNATURE-----`;
  return String(body).replace(/\s+$/, "") + "\n" + block;
}

export class NonceStore {
  constructor(file, ttlS = 2 * DEFAULT_MAX_AGE_S) {
    this.path = file || path.join(process.env.SMARTBAR_HOME || path.join(os.homedir(), ".smartbar"), "nonces.json");
    this.ttlS = ttlS;
  }
  load() {
    try {
      const data = JSON.parse(fs.readFileSync(this.path, "utf8"));
      return data && typeof data === "object" ? data : {};
    } catch {
      return {};
    }
  }
  purge(data, now) {
    const out = {};
    for (const [k, v] of Object.entries(data)) {
      if (typeof v === "number" && now - v < this.ttlS) out[k] = v;
    }
    return out;
  }
  seen(nonce) {
    const now = Date.now() / 1000;
    return nonce in this.purge(this.load(), now);
  }
  remember(nonce) {
    const now = Date.now() / 1000;
    const data = this.purge(this.load(), now);
    data[nonce] = now;
    fs.mkdirSync(path.dirname(this.path), { recursive: true });
    fs.writeFileSync(this.path, JSON.stringify(data), { mode: 0o600 });
  }
}

export function verifyText(publicKey, text, thread, { maxAgeS = DEFAULT_MAX_AGE_S, now, nonceStore } = {}) {
  const { body, block } = splitSigned(text);
  if (!block) throw new SignError("unsigned");
  const stamp = Date.parse(block.ts.endsWith("Z") ? block.ts : block.ts);
  if (Number.isNaN(stamp)) throw new SignError("bad timestamp");
  const clock = now == null ? Date.now() : now * 1000;
  if (Math.abs(clock - stamp) > maxAgeS * 1000) throw new SignError("stale timestamp");
  if (nonceStore && nonceStore.seen(block.nonce)) throw new SignError("replayed nonce");
  const ok = crypto.verify(null, payload(thread, block.ts, block.nonce, body), publicKeyObject(publicKey), Buffer.from(block.sig, "base64"));
  if (!ok) throw new SignError("bad signature");
  if (nonceStore) nonceStore.remember(block.nonce);
  return { ok: true, body, ts: block.ts, nonce: block.nonce, label: block.label };
}
