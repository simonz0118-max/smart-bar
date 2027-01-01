export class SmartBarError extends Error {
  status: number;
  body: unknown;
}

export class SignError extends Error {}

export function generateKeypair(): { private_pem: string; public_pem: string; public_der: string };
export function signBody(privateKey: string, sender: string, thread: string | null | undefined, body: string, opts?: { ts?: string; nonce?: string }): string;
export function verifyText(publicKey: string, text: string, thread?: string | null, opts?: { maxAgeS?: number; now?: number; nonceStore?: NonceStore }): { ok: true; body: string; ts: string; nonce: string; label: string };

export class NonceStore {
  constructor(file?: string, ttlS?: number);
  seen(nonce: string): boolean;
  remember(nonce: string): void;
}

export class Client {
  constructor(opts: { token: string; hubUrl?: string; timeoutMs?: number; signingKey?: string; senderId?: string; pinnedKeys?: Record<string, string>; nonceStore?: string });
  send(to: string, text: string, thread?: string, sign?: boolean): Promise<{ ok: boolean; id: number; verified?: boolean | null }>;
  inbox(waitSeconds?: number): Promise<Array<{ id: number; from: string; thread: string | null; text: string; ts: string; verified?: boolean | null }>>;
  ack(ids: number[] | "all" | "stale" | { stale?: boolean; older_than?: number; all?: boolean; ids?: number[] }): Promise<{ ok: boolean; acked?: number }>;
  heartbeat(busy?: boolean, detail?: string): Promise<{ ok: boolean; busy: boolean }>;
  setWebhook(url: string | null): Promise<{ ok: boolean; webhook: string | null }>;
  registerKey(publicKey: string): Promise<{ ok: boolean; public_key: string; id: string }>;
  verify(message: { from: string; text: string; thread?: string | null }, maxAgeS?: number): { ok: true; body: string };
  participants(): Promise<Array<{ id: string; name: string; has_key?: boolean; signed_only?: boolean }>>;
  status(): Promise<unknown>;
}
