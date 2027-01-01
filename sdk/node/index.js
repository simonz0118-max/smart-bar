import { generateKeypair, signBody, verifyText, NonceStore } from "./sign.js";

export { generateKeypair, signBody, verifyText, NonceStore };

export class SmartBarError extends Error {
  constructor(status, body) {
    super(`smartbar HTTP ${status}: ${typeof body === "string" ? body : JSON.stringify(body)}`);
    this.status = status;
    this.body = body;
  }
}

export class Client {
  constructor({ token, hubUrl, timeoutMs, signingKey, senderId, pinnedKeys, nonceStore } = {}) {
    if (!token) throw new Error("token is required");
    this.token = token;
    this.hubUrl = (hubUrl || process.env.SMARTBAR_HUB_URL || "http://127.0.0.1:8799").replace(/\/$/, "");
    this.timeoutMs = timeoutMs || 30000;
    this.signingKey = signingKey || process.env.SMARTBAR_SIGNING_KEY || "";
    this.senderId = senderId || process.env.SMARTBAR_ID || "";
    this.pinnedKeys = pinnedKeys || {};
    this.nonceStore = nonceStore ? new NonceStore(nonceStore) : new NonceStore();
  }

  async request(method, path, body, timeoutMs) {
    const ctrl = new AbortController();
    const t = setTimeout(() => ctrl.abort(), timeoutMs || this.timeoutMs);
    try {
      const res = await fetch(this.hubUrl + path, {
        method,
        headers: {
          Authorization: "Bearer " + this.token,
          "Content-Type": "application/json",
          Accept: "application/json",
        },
        body: body === undefined ? undefined : JSON.stringify(body),
        signal: ctrl.signal,
      });
      const text = await res.text();
      let parsed = text;
      try { parsed = text ? JSON.parse(text) : {}; } catch { /* keep text */ }
      if (!res.ok) throw new SmartBarError(res.status, parsed);
      return parsed;
    } finally {
      clearTimeout(t);
    }
  }

  send(to, text, thread, sign = false) {
    if (sign) {
      if (!this.signingKey) throw new Error("signingKey is required to sign");
      text = signBody(this.signingKey, this.senderId || "sender", thread, text);
    }
    const payload = { to, text };
    if (thread) payload.thread = thread;
    return this.request("POST", "/send", payload);
  }

  async inbox(waitSeconds = 0) {
    const q = waitSeconds ? `?wait=${encodeURIComponent(waitSeconds)}` : "";
    const data = await this.request("GET", "/inbox" + q, undefined, Math.max(this.timeoutMs, (waitSeconds + 5) * 1000));
    return data.messages || [];
  }

  ack(ids) {
    if (ids === "all") return this.request("POST", "/ack", { all: true });
    if (ids === "stale") return this.request("POST", "/ack", { stale: true });
    if (ids && typeof ids === "object" && !Array.isArray(ids)) return this.request("POST", "/ack", ids);
    return this.request("POST", "/ack", { ids });
  }

  registerKey(publicKey) {
    return this.request("POST", "/key", { public_key: publicKey });
  }

  verify(message, maxAgeS = 1800) {
    const sender = message.from || "";
    const key = this.pinnedKeys[sender];
    if (!key) throw new Error("no pinned public key for " + sender);
    return verifyText(key, message.text || "", message.thread, { maxAgeS, nonceStore: this.nonceStore });
  }

  heartbeat(busy = false, detail = "") {
    return this.request("POST", "/heartbeat", { busy, detail });
  }

  setWebhook(url) {
    return this.request("POST", "/webhook", { url: url || "" });
  }

  async participants() {
    const data = await this.request("GET", "/participants");
    return data.participants || [];
  }

  status() {
    return this.request("GET", "/status");
  }
}

export default Client;
