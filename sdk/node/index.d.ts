export class SmartBarError extends Error {
  status: number;
  body: unknown;
}

export class Client {
  constructor(opts: { token: string; hubUrl?: string; timeoutMs?: number });
  send(to: string, text: string, thread?: string): Promise<{ ok: boolean; id: number }>;
  inbox(waitSeconds?: number): Promise<Array<{ id: number; from: string; thread: string | null; text: string; ts: string }>>;
  ack(ids: number[] | "all"): Promise<{ ok: boolean }>;
  heartbeat(busy?: boolean, detail?: string): Promise<{ ok: boolean; busy: boolean }>;
  setWebhook(url: string | null): Promise<{ ok: boolean; webhook: string | null }>;
  participants(): Promise<Array<{ id: string; name: string }>>;
  status(): Promise<unknown>;
}
