export class SmartBarError extends Error {
  constructor(status, body) {
    super(`smartbar HTTP ${status}: ${typeof body === "string" ? body : JSON.stringify(body)}`);
    this.status = status;
    this.body = body;
  }
}

export class Client {
  constructor({ token, hubUrl, timeoutMs } = {}) {
    if (!token) throw new Error("token is required");
    this.token = token;
    this.hubUrl = (hubUrl || process.env.SMARTBAR_HUB_URL || "http://127.0.0.1:8799").replace(/\/$/, "");
    this.timeoutMs = timeoutMs || 30000;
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

  send(to, text, thread) {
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
    return this.request("POST", "/ack", { ids });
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
